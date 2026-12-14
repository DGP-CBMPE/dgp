-- Testes da versão 1.9 (desligados e saídas a confirmar) — banco de TESTE; tudo é desfeito no fim (rollback)
\set ON_ERROR_STOP 0
\pset pager off
\pset format unaligned
\pset tuples_only on
begin;
create or replace function pg_temp.como(p_email text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, false); execute 'set role authenticated'; end $$;
create or replace function pg_temp.ok(p_nome text, p_cond boolean) returns text language sql as $$
  select case when p_cond then 'OK     ' else 'FALHOU ' end || p_nome $$;
create or replace function pg_temp.erro(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'sem erro'; exception when others then return 'erro esperado: ' || sqlerrm; end $$;
grant execute on function pg_temp.ok(text, boolean), pg_temp.erro(text) to authenticated;

update perfil set pode_importar_peculio = true where email = 'dgp@test';
create temp table t as select
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '1ºGB' and m.situacao = 'ATIVO' order by m.matricula limit 1) a1,
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '1ºGB' and m.situacao = 'ATIVO' order by m.matricula offset 1 limit 1) a2,
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '1ºGB' and m.situacao = 'ATIVO' order by m.matricula offset 2 limit 1) a3,
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '5ºGB' and m.situacao = 'ATIVO' order by m.matricula limit 1) b5,
  (select count(*) from militar where situacao = 'ATIVO') ativos_antes,
  (select id from motivo_desligamento where nome = 'Licenciamento a pedido (praça)') mot_lic,
  (select id from motivo_desligamento where nome = 'Reserva remunerada a pedido') mot_res,
  (select id from motivo_desligamento where nome = 'Exclusão a bem da disciplina') mot_exc;
grant select on t to authenticated;

\echo == 1. Motivos
select pg_temp.ok('motivos com categoria (reserva, a pedido, disciplinar)',
  (select count(distinct categoria) from motivo_desligamento where ativo) >= 6 and (select mot_lic is not null and mot_exc is not null from t));
select pg_temp.ok('genéricos antigos fora da lista', not (select ativo from motivo_desligamento where nome = 'Exoneração'));

\echo == 2. Pecúlio registra ausências
select pg_temp.como('dgp@test');
select peculio_aplicar(current_date, 'teste', '[]'::jsonb, '[]'::jsonb, array[(select a1 from t), (select a2 from t), (select b5 from t)], '{}') \g /dev/null
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null
select pg_temp.ok('três saídas abertas', (select count(*) from saida_confirmar where status = 'ABERTA') = 3);
select pg_temp.ok('saem da contagem do efetivo', (select count(*) from militar where situacao = 'ATIVO') = (select ativos_antes - 3 from t));
select pg_temp.ok('situação A_CONFIRMAR', (select situacao::text from militar where id = (select a1 from t)) = 'A_CONFIRMAR');
select pg_temp.ok('não entram na lista de desligados', not exists (select 1 from v_desligamento where militar_id = (select a1 from t)));
select pg_temp.ok('resumo da importação conta as ausências',
  (select (resumo->>'ausencias')::int from referencia_importacao where tipo = 'PECULIO' order by id desc limit 1) = 3);
select pg_temp.como('dgp@test');
select pg_temp.erro($$select peculio_aplicar(current_date, 'parcial', '[]'::jsonb, '[]'::jsonb,
  array(select id from militar where situacao = 'ATIVO' limit 200), '{}')$$) as "planilha parcial recusada";
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null
create temp table s as select (select id from saida_confirmar where militar_id = (select b5 from t)) s5;
grant select on s to authenticated;

\echo == 3. Pendências e visibilidade
select pg_temp.como('gestor1gb@test');
select pg_temp.ok('OME vê só as saídas dela', (select count(*) from v_saida_confirmar where status = 'ABERTA') = 2);
select pg_temp.ok('sino da OME: informar à DGP', exists (select 1 from minhas_pendencias() where chave = 'saidas_informar' and qtd = 2));
select pg_temp.erro($$select saida_informar((select s5 from s), null, null, 'x', null)$$) as "OME não informa sobre outra OME";
select pg_temp.erro($$select saida_informar((select id from saida_confirmar where militar_id = (select a1 from t)), null, null, '  ', null)$$) as "informação vazia";
select saida_informar((select id from saida_confirmar where militar_id = (select a1 from t)), (select mot_lic from t), current_date - 5,
  'Pediu licenciamento, tomou posse na PF', '1234.000.567/2026') \g /dev/null
select pg_temp.ok('OME informou', (select ome_motivo = 'Licenciamento a pedido (praça)' and informado_por_nome is not null from v_saida_confirmar where militar_id = (select a1 from t)));
select pg_temp.ok('sino da OME diminui', exists (select 1 from minhas_pendencias() where chave = 'saidas_informar' and qtd = 1));
select pg_temp.erro($$select saida_descartar((select id from saida_confirmar where militar_id = (select a2 from t)), 'x')$$) as "OME não decide";
select pg_temp.erro($$select desligar_militar((select a1 from t), (select mot_lic from t), current_date, 'BG 1', null)$$) as "OME não desliga";
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null
select pg_temp.como('dgp@test');
select pg_temp.ok('sino da DGP: saídas a confirmar', exists (select 1 from minhas_pendencias() where chave = 'saidas_confirmar' and qtd = 3
  and detalhe like '%1 com informação da OME%'));

\echo == 4. DGP confirma ou mantém
select desligar_militar((select a1 from t), (select mot_lic from t), current_date - 5, 'BG 210/2026', '1234.000.567/2026', null) \g /dev/null
select pg_temp.ok('confirmar = desligamento registrado', (select situacao::text = 'EXCLUIDO' and motivo_desligamento_id = (select mot_lic from t) from militar where id = (select a1 from t)));
select pg_temp.ok('saída fecha como confirmada', (select status = 'CONFIRMADA' and resolucao like 'Licenciamento%' from saida_confirmar where militar_id = (select a1 from t)));
select pg_temp.ok('entra na lista de desligados com categoria', (select categoria = 'A_PEDIDO' and registrado_por_nome is not null from v_desligamento where militar_id = (select a1 from t)));
select pg_temp.erro($$select saida_descartar((select id from saida_confirmar where militar_id = (select a2 from t)), '')$$) as "manter sem motivo";
select pg_temp.erro($$select reincluir_militar((select a2 from t), (select ome_id from militar where id = (select a2 from t)), null, current_date, 'x')$$) as "reincluir saída não confirmada";
select saida_descartar((select id from saida_confirmar where militar_id = (select a2 from t)), 'Erro no pecúlio: está em serviço') \g /dev/null
select pg_temp.ok('continua ativo volta ao efetivo', (select situacao::text from militar where id = (select a2 from t)) = 'ATIVO');
select pg_temp.ok('saída descartada com motivo', (select status = 'DESCARTADA' and resolucao like 'Continua ativo: Erro%' from saida_confirmar where militar_id = (select a2 from t)));
select pg_temp.erro($$select reincluir_militar((select a3 from t), (select ome_id from militar where id = (select a3 from t)), null, current_date, 'x')$$) as "reincluir quem está ativo";

\echo == 5. Retorno pelo pecúlio
select pg_temp.ok('comparação aponta o retorno e compara o militar', (select jsonb_array_length(c->'retornos') = 1 and jsonb_array_length(c->'alteracoes') = 1
  from (select peculio_comparar(jsonb_build_array(jsonb_build_object('linha', 1, 'matricula', m.matricula, 'nome', 'NOME NOVO DE TESTE')), array['nome']) c
        from militar m where m.id = (select b5 from t)) x));
select peculio_aplicar(current_date, 'seguinte', '[]'::jsonb, '[]'::jsonb, '{}', array[(select b5 from t)]) \g /dev/null
select pg_temp.ok('voltou ao pecúlio: volta ao efetivo', (select situacao::text from militar where id = (select b5 from t)) = 'ATIVO');
select pg_temp.ok('saída fecha sozinha', (select status = 'DESCARTADA' and resolucao like 'Voltou a constar%' from saida_confirmar where militar_id = (select b5 from t)));
select pg_temp.ok('sem saídas abertas', not exists (select 1 from saida_confirmar where status = 'ABERTA'));

\echo == 6. Correção do desligamento
select pg_temp.erro($$select desligamento_corrigir((select a1 from t), (select mot_res from t), current_date, null, null, 'x')$$) as "corrigir sem documento";
select pg_temp.erro($$select desligamento_corrigir((select a3 from t), (select mot_res from t), current_date, 'BG 1', null, 'x')$$) as "corrigir quem está ativo";
select desligamento_corrigir((select a1 from t), (select mot_exc from t), current_date - 3, 'BG 211/2026', null, 'motivo e data do BG') \g /dev/null
select pg_temp.ok('situação e motivo corrigidos', (select situacao::text = 'EXCLUIDO' and motivo_desligamento_id = (select mot_exc from t) and data_situacao = current_date - 3
  from militar where id = (select a1 from t)));
select pg_temp.ok('movimentação corrigida', (select documento = 'BG 211/2026' and observacao like '%corrigido: motivo e data do BG' and data = current_date - 3
  from movimentacao where militar_id = (select a1 from t) and tipo = 'DESLIGAMENTO'));
select pg_temp.ok('categoria disciplinar na lista', (select categoria from v_desligamento where militar_id = (select a1 from t)) = 'DISCIPLINAR');
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null
select pg_temp.como('gestor1gb@test');
select pg_temp.erro($$select desligamento_corrigir((select a1 from t), (select mot_res from t), current_date, 'BG 1', null, 'x')$$) as "OME não corrige";
select pg_temp.ok('OME vê o desligado que saiu dela', exists (select 1 from v_desligamento where militar_id = (select a1 from t)));
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null
select pg_temp.como('gestor5gb@test');
select pg_temp.ok('outra OME não vê', not exists (select 1 from v_desligamento where militar_id = (select a1 from t)));
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null

\echo == 7. Militar lactante (pergunta só para o sexo feminino)
create temp table lac as select
  (select id from info_adicional_pergunta where pergunta = 'É militar lactante?') q,
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '1ºGB' and m.situacao = 'ATIVO' and m.sexo = 'F' order by m.matricula limit 1) f,
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '1ºGB' and m.situacao = 'ATIVO' and m.sexo = 'M' order by m.matricula desc limit 1) h;
grant select on lac to authenticated;
select pg_temp.ok('pergunta cadastrada, só feminino, respondida pela OME', (select sexo = 'F' and responde = 'OME' and not restrita and vincula_situacao = 'HORARIO_ESPECIAL'
  from info_adicional_pergunta where id = (select q from lac)));
select pg_temp.como('gestor1gb@test');
insert into militar_info_adicional (militar_id, pergunta_id, resposta) values ((select f from lac), (select q from lac), true);
select pg_temp.ok('OME responde "Sim" para a militar', (select resposta from militar_info_adicional where militar_id = (select f from lac) and pergunta_id = (select q from lac)));
select pg_temp.erro($$insert into militar_info_adicional (militar_id, pergunta_id, resposta) values ((select h from lac), (select q from lac), false)$$) as "não se aplica a militar do sexo masculino";
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null

rollback;
