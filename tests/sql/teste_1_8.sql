-- Testes da versão 1.8 — rodar num banco de TESTE (nunca na produção), com os usuários de teste
-- gestor1gb@test (GESTOR 1ºGB), gestor5gb@test (GESTOR 5ºGB), leitor1gb@test (LEITOR 1ºGB) e dgp@test (DGP).
-- psql -f teste_1_8.sql (tudo roda numa transação desfeita no fim)  →  cada linha "OK"/"FALHOU" diz o resultado; "erro esperado" mostra a mensagem do banco.
\set ON_ERROR_STOP 0
\pset pager off
\pset format unaligned
\pset tuples_only on
begin;   -- tudo é desfeito no fim (rollback): pode rodar quantas vezes quiser
create or replace function pg_temp.como(p_email text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, false); execute 'set role authenticated'; end $$;
create or replace function pg_temp.ok(p_nome text, p_cond boolean) returns text language sql as $$
  select case when p_cond then 'OK     ' else 'FALHOU ' end || p_nome $$;
create or replace function pg_temp.erro(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'sem erro'; exception when others then return 'erro esperado: ' || sqlerrm; end $$;
grant execute on function pg_temp.ok(text, boolean), pg_temp.erro(text) to authenticated;

create temp table t as select
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '1ºGB' and m.situacao = 'ATIVO' order by m.matricula limit 1) m1,
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '1ºGB' and m.situacao = 'ATIVO' order by m.matricula offset 1 limit 1) m1b,
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '5ºGB' and m.situacao = 'ATIVO' order by m.matricula limit 1) m5,
  (select id from info_adicional_pergunta where pergunta like 'É voluntário%') q_pjes,
  (select id from info_adicional_pergunta where restrita) q_dep,
  (select id from tipo_afastamento where codigo = 'LTS') t_lts,
  (select id from tipo_afastamento where codigo = 'LUTO') t_luto;
grant select on t to authenticated;
create temp table ids (k text primary key, v uuid);
grant all on ids to authenticated;

\echo == 1. RG militar
select pg_temp.como('dgp@test');
update militar set rg_militar = ' 12.345-x ' where id = (select m1 from t);
select pg_temp.ok('RG normalizado (sem espaço, maiúsculo)', (select rg_militar from militar where id = (select m1 from t)) = '12.345-X');
select pg_temp.erro($$update militar set rg_militar = '12.345-X' where id = (select m1b from t)$$) as "RG repetido";
select pg_temp.erro($$update militar set rg_militar = 'ab#1' where id = (select m1b from t)$$) as "RG fora do formato";
select pg_temp.ok('RG na v_militar', (select rg_militar from v_militar where id = (select m1 from t)) = '12.345-X');
select pg_temp.ok('busca pelo RG', exists (select 1 from buscar_pessoa('12.345-x') where id = (select m1 from t)));
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.como('gestor1gb@test');
select pg_temp.erro($$update militar set rg_militar = '999' where id = (select m1 from t)$$) as "OME não altera RG";
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null

\echo == 2. Pecúlio com RG
update perfil set pode_importar_peculio = true where email = 'dgp@test';
select pg_temp.como('dgp@test');
create temp table pec as select peculio_comparar(jsonb_build_array(
    jsonb_build_object('linha', 1, 'matricula', (select matricula from militar where id = (select m1b from t)), 'rg_militar', '777 001'),
    jsonb_build_object('linha', 2, 'matricula', (select matricula from militar where id = (select m5 from t)), 'rg_militar', '12.345-X'),
    jsonb_build_object('linha', 3, 'matricula', (select matricula from militar where id = (select m1 from t)), 'rg_militar', '12.345-X')
  ), array['rg_militar']) r;
select pg_temp.ok('RG proposto para quem não tinha', exists (select 1 from pec, jsonb_array_elements(r->'alteracoes') a, jsonb_array_elements(a->'campos') c
  where a->>'militar_id' = (select m1b from t)::text and c->>'campo' = 'rg_militar' and c->>'depois' = '777001'));
select pg_temp.ok('RG já usado por outro militar volta em rg_conflitos', exists (select 1 from pec, jsonb_array_elements(r->'rg_conflitos') x where x->>'motivo' like 'RG repetido%' or x->>'motivo' like 'RG já%'));
select pg_temp.ok('RG conflitante não é proposto', not exists (select 1 from pec, jsonb_array_elements(r->'alteracoes') a, jsonb_array_elements(a->'campos') c
  where a->>'militar_id' = (select m5 from t)::text and c->>'campo' = 'rg_militar'));
select 'aplicar' t, peculio_aplicar(current_date, 'teste RG', (select jsonb_agg(jsonb_build_object('militar_id', a->>'militar_id',
  'campos', (select jsonb_object_agg(c->>'campo', c->'depois') from jsonb_array_elements(a->'campos') c))) from pec, jsonb_array_elements(r->'alteracoes') a));
select pg_temp.ok('RG gravado pelo pecúlio', (select rg_militar from militar where id = (select m1b from t)) = '777001');
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null

\echo == 3. Informações adicionais
select pg_temp.como('gestor1gb@test');
insert into militar_info_adicional (militar_id, pergunta_id, resposta) values ((select m1 from t), (select q_pjes from t), true);
select pg_temp.ok('OME responde pergunta da OME', exists (select 1 from militar_info_adicional where militar_id = (select m1 from t) and pergunta_id = (select q_pjes from t)));
select pg_temp.ok('OME não vê a pergunta restrita', not exists (select 1 from info_adicional_pergunta where restrita));
select pg_temp.erro($$insert into militar_info_adicional (militar_id, pergunta_id, resposta) values ((select m1 from t), (select q_dep from t), true)$$) as "OME não responde a restrita";
select pg_temp.erro($$insert into militar_info_adicional (militar_id, pergunta_id, resposta) values ((select m5 from t), (select q_pjes from t), true)$$) as "OME não responde militar de outra OME";
select pg_temp.erro($$insert into info_adicional_pergunta (pergunta, finalidade) values ('Pergunta da OME?', 'teste de permissão')$$) as "OME não cria pergunta";
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.como('leitor1gb@test');
select pg_temp.ok('leitor vê a resposta', exists (select 1 from militar_info_adicional where militar_id = (select m1 from t)));
select pg_temp.erro($$update militar_info_adicional set resposta = false where militar_id = (select m1 from t)$$) as "leitor não altera (0 linhas = sem erro)";
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.ok('leitor não alterou', (select resposta from militar_info_adicional where militar_id = (select m1 from t) and pergunta_id = (select q_pjes from t)));

select pg_temp.como('dgp@test');
insert into registro_funcional (militar_id, tipo, detalhe) values ((select m1 from t), 'HORARIO_ESPECIAL', 'dependente') returning id \gset he_
insert into ids values ('he', :'he_id');
insert into registro_funcional (militar_id, tipo) values ((select m1 from t), 'READAPTACAO') returning id \gset rd_
insert into militar_info_adicional (militar_id, pergunta_id, resposta, processo_sei, registro_funcional_id)
  values ((select m1 from t), (select q_dep from t), true, ' 3900000.000001/2026-01 ', :'he_id');
select pg_temp.ok('DGP responde a restrita ligada ao horário especial', exists (select 1 from militar_info_adicional where pergunta_id = (select q_dep from t) and registro_funcional_id = :'he_id'));
select pg_temp.erro(format($$update militar_info_adicional set registro_funcional_id = %L where pergunta_id = (select q_dep from t)$$, :'rd_id')) as "vínculo só com o tipo previsto";
select pg_temp.erro($$update militar_info_adicional set resposta = false where pergunta_id = (select q_dep from t)$$) as "Não com vínculo é recusado";
insert into info_adicional_pergunta (pergunta, finalidade, responde) values ('Possui CNH categoria D?', 'Escala de motoristas.', 'OME');
select pg_temp.ok('DGP cria pergunta', exists (select 1 from info_adicional_pergunta where pergunta like 'Possui CNH%'));
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.como('gestor1gb@test');
select pg_temp.ok('OME não vê resposta restrita', not exists (select 1 from militar_info_adicional where pergunta_id = (select q_dep from t)));
select pg_temp.ok('OME não vê resposta restrita no histórico', not exists (select 1 from auditoria where tabela = 'militar_info_adicional'
  and (coalesce(depois, antes)->>'pergunta_id')::smallint = (select q_dep from t)));
select pg_temp.ok('OME vê no histórico a resposta comum', exists (select 1 from auditoria where tabela = 'militar_info_adicional'
  and (coalesce(depois, antes)->>'pergunta_id')::smallint = (select q_pjes from t)));
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
delete from registro_funcional where id = :'he_id';
select pg_temp.ok('excluir o horário especial solta o vínculo e mantém a resposta',
  (select registro_funcional_id is null and resposta from militar_info_adicional where pergunta_id = (select q_dep from t)));

\echo == 4. Situação funcional pela OME
select pg_temp.como('gestor1gb@test');
insert into registro_funcional (militar_id, tipo, detalhe, validacao) values ((select m1 from t), 'PCD', 'informada pela OME', 'VALIDADO') returning id \gset pcd_
select pg_temp.ok('OME inclui: fica PENDENTE (ignora o que mandou)', (select validacao from registro_funcional where id = :'pcd_id') = 'PENDENTE');
update registro_funcional set detalhe = 'corrigida' where id = :'pcd_id';
select pg_temp.ok('OME edita enquanto pendente', (select detalhe from registro_funcional where id = :'pcd_id') = 'corrigida');
select pg_temp.erro($$select registro_funcional_validar(array[(select id from registro_funcional limit 1)], true)$$) as "OME não valida";
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.como('dgp@test');
select pg_temp.ok('DGP vê no sino', exists (select 1 from minhas_pendencias() where chave = 'situacoes_validar'));
select pg_temp.erro(format($$select registro_funcional_validar(array[%L]::uuid[], false, '')$$, :'pcd_id')) as "recusa sem motivo";
select pg_temp.ok('DGP recusa com motivo', registro_funcional_validar(array[:'pcd_id']::uuid[], false, 'Falta o laudo da junta') = 1);
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.ok('recusado não é vigente', not (select vigente from v_registro_funcional where id = :'pcd_id'));
select pg_temp.ok('recusado não conta como PCD', not coalesce((select pcd from v_militar where id = (select m1 from t)), false));
select pg_temp.como('gestor1gb@test');
select pg_temp.ok('OME vê a recusa no sino', exists (select 1 from minhas_pendencias() where chave = 'situacoes_recusadas'));
update registro_funcional set processo_sei = '3900000.000002/2026-01' where id = :'pcd_id';
select pg_temp.ok('OME corrige: volta a PENDENTE sem motivo', (select validacao = 'PENDENTE' and motivo_recusa is null from registro_funcional where id = :'pcd_id'));
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.como('dgp@test');
update registro_funcional set detalhe = 'DGP mexeu' where id = :'pcd_id';
select pg_temp.ok('edição da DGP não valida sozinha', (select validacao from registro_funcional where id = :'pcd_id') = 'PENDENTE');
select pg_temp.ok('DGP valida', registro_funcional_validar(array[:'pcd_id']::uuid[], true) = 1);
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.ok('validado conta como PCD', (select pcd from v_militar where id = (select m1 from t)));
select pg_temp.como('gestor1gb@test');
select pg_temp.erro(format($$update registro_funcional set detalhe = 'x' where id = %L$$, :'pcd_id')) as "OME não altera validado";
select pg_temp.erro(format($$delete from registro_funcional where id = %L$$, :'pcd_id')) as "OME não exclui validado";
insert into registro_funcional (militar_id, tipo) values ((select m1 from t), 'READAPTACAO') returning id \gset rd2_
delete from registro_funcional where id = :'rd2_id';
select pg_temp.ok('OME exclui o pendente', not exists (select 1 from registro_funcional where id = :'rd2_id'));
select pg_temp.erro($$insert into registro_funcional (militar_id, tipo) values ((select m5 from t), 'PCD')$$) as "OME não inclui em outra OME";
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.como('leitor1gb@test');
select pg_temp.erro($$insert into registro_funcional (militar_id, tipo) values ((select m1 from t), 'PCD')$$) as "leitor não inclui";
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null

\echo == 5. Natureza e CID pela OME
select pg_temp.como('gestor1gb@test');
insert into afastamento (militar_id, tipo_id, data_inicio, dias) values ((select m1 from t), (select t_lts from t), current_date - 1, 10) returning id \gset lts_
insert into afastamento (militar_id, tipo_id, data_inicio, dias) values ((select m1b from t), (select t_luto from t), current_date - 1, 8) returning id \gset luto_
select salvar_dados_saude(:'lts_id', 'FISICO', 'm54.5');
select pg_temp.erro(format($$select * from ver_dados_saude(%L)$$, :'lts_id')) as "OME não consulta";
select salvar_dados_saude(:'lts_id', null, null);
select pg_temp.erro(format($$select salvar_dados_saude(%L, 'FISICO', 'M54')$$, :'luto_id')) as "tipo sem saúde";
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.ok('gravado pela OME; vazio não apagou', (select natureza = 'FISICO' and cid = 'M54.5' from afastamento_saude where afastamento_id = :'lts_id'));
select pg_temp.ok('gravação registrada (LGPD)', exists (select 1 from acesso_sensivel where afastamento_id = :'lts_id' and acao = 'GRAVACAO'));
select pg_temp.como('gestor5gb@test');
select pg_temp.erro(format($$select salvar_dados_saude(%L, 'MENTAL', 'F32')$$, :'lts_id')) as "outra OME não grava";
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.como('dgp@test');
select pg_temp.ok('DGP consulta', (select cid from ver_dados_saude(:'lts_id')) = 'M54.5');
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null

\echo == 6. Busca de servidores civis
insert into servidor_civil (matricula, nome, ome_id, cargo) values ('C-0001', 'MARIA CIVIL DE TESTE', (select id from ome where sigla = '1ºGB'), 'Assistente')
  on conflict (matricula) do nothing;
insert into servidor_civil (matricula, nome, ome_id) values ('C-0002', 'JOSE CIVIL DE TESTE', (select id from ome where sigla = '5ºGB'))
  on conflict (matricula) do nothing;
select pg_temp.como('gestor1gb@test');
select pg_temp.ok('gestor acha civil da OME', exists (select 1 from buscar_pessoa('civil de teste') where tipo = 'CIVIL' and matricula = 'C-0001'));
select pg_temp.ok('gestor não acha civil de outra OME', not exists (select 1 from buscar_pessoa('civil de teste') where matricula = 'C-0002'));
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null
select pg_temp.como('dgp@test');
select pg_temp.ok('DGP acha os dois', (select count(*) from buscar_pessoa('civil de teste') where tipo = 'CIVIL') = 2);
reset role; select set_config('request.jwt.claims', '', false) as sem_usuario \g /dev/null

rollback;
