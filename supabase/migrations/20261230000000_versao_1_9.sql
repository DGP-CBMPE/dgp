-- =====================================================================
-- VERSÃO 1.9 — DESLIGADOS E SAÍDAS A CONFIRMAR
-- * Motivos de desligamento alinhados à Lei 6.783/1974 (desligamento ou exclusão do serviço ativo),
--   cada um com uma categoria: reserva, reforma, a pedido, ex officio, disciplinar, falecimento, outros.
-- * Quem some de uma importação completa do pecúlio vira "saída a confirmar": deixa de contar no
--   efetivo na hora, a OME informa o que houve e a DGP confirma o desligamento ou mantém o militar ativo.
--   Se voltar a constar no pecúlio seguinte, volta ao efetivo sozinho.
-- * A DGP pode corrigir os dados de um desligamento (motivo, data, publicação, SEI) sem reincluir.
-- * Informações adicionais: pergunta pode valer só para um sexo; nova pergunta "É militar lactante?".
-- Exige a 1.8.1. Roda numa transação, se recusa a rodar duas vezes e não apaga dados.
-- =====================================================================
set client_min_messages = warning;
begin;

do $$ begin
  if not exists (select 1 from versao_sistema where versao = '1.8.1') then
    raise exception 'Aplique antes a versão 1.8.1.';
  end if;
  if exists (select 1 from versao_sistema where versao = '1.9') then
    raise exception 'A versão 1.9 já está aplicada.';
  end if;
end $$;
insert into versao_sistema (versao) values ('1.9');

create or replace function pg_temp.trocar(p_funcao text, p_de text, p_para text) returns void
language plpgsql as $$
declare d text;
begin
  if to_regproc(p_funcao) is null then raise exception 'Função % não encontrada (ou duplicada).', p_funcao; end if;
  d := pg_get_functiondef(to_regproc(p_funcao));
  if position(p_de in d) = 0 then
    raise exception 'Função %: trecho esperado não encontrado. Nada foi alterado.', p_funcao;
  end if;
  execute replace(d, p_de, p_para);
end $$;

-- Nova situação do militar. O valor só pode ser usado depois desta transação: por isso, nesta
-- migração, ele aparece apenas dentro de funções plpgsql (avaliadas quando forem chamadas) e
-- em comparações como texto.
alter type situacao_militar add value if not exists 'A_CONFIRMAR';

-- =====================================================================
-- 1. MOTIVOS DE DESLIGAMENTO COM CATEGORIA
-- =====================================================================
alter table motivo_desligamento add column categoria text not null default 'OUTRO'
  check (categoria in ('RESERVA', 'REFORMA', 'A_PEDIDO', 'EX_OFFICIO', 'DISCIPLINAR', 'FALECIMENTO', 'OUTRO'));
comment on column motivo_desligamento.categoria is 'Agrupamento para filtros e totais: reserva, reforma, a pedido, ex officio, disciplinar, falecimento, outros';

update motivo_desligamento set categoria = 'RESERVA', ordem = 10 where nome = 'Reserva remunerada a pedido';
update motivo_desligamento set categoria = 'RESERVA', ordem = 20, nome = 'Reserva remunerada ex officio' where nome = 'Reserva remunerada de ofício';
update motivo_desligamento set categoria = 'REFORMA', ordem = 30 where nome = 'Reforma';
update motivo_desligamento set categoria = 'DISCIPLINAR', ordem = 60, nome = 'Exclusão a bem da disciplina' where nome = 'Exclusão';
update motivo_desligamento set categoria = 'FALECIMENTO', ordem = 80 where nome = 'Falecimento';
update motivo_desligamento set categoria = 'OUTRO', ordem = 99 where nome = 'Outro';
-- genéricos da 1.1: ficam para o histórico, fora da lista de escolha
update motivo_desligamento set categoria = 'A_PEDIDO', ordem = 900, ativo = false where nome = 'Exoneração';
update motivo_desligamento set categoria = 'EX_OFFICIO', ordem = 901, ativo = false where nome = 'Demissão';
update motivo_desligamento set categoria = 'EX_OFFICIO', ordem = 902, ativo = false where nome = 'Licenciamento';

insert into motivo_desligamento (nome, situacao, categoria, ordem)
select v.nome, v.situacao::situacao_militar, v.categoria, v.ordem
from (values
  ('Demissão a pedido (oficial)', 'EXCLUIDO', 'A_PEDIDO', 40),
  ('Licenciamento a pedido (praça)', 'EXCLUIDO', 'A_PEDIDO', 41),
  ('Demissão ex officio', 'EXCLUIDO', 'EX_OFFICIO', 50),
  ('Licenciamento ex officio', 'EXCLUIDO', 'EX_OFFICIO', 51),
  ('Anulação de inclusão', 'EXCLUIDO', 'EX_OFFICIO', 52),
  ('Perda do posto e da patente', 'EXCLUIDO', 'DISCIPLINAR', 61),
  ('Deserção', 'EXCLUIDO', 'DISCIPLINAR', 62),
  ('Extravio', 'OUTRO', 'OUTRO', 85)
) v(nome, situacao, categoria, ordem)
where not exists (select 1 from motivo_desligamento m where m.nome = v.nome);

-- =====================================================================
-- 2. SAÍDAS A CONFIRMAR (militar que não consta no pecúlio)
-- =====================================================================
create table saida_confirmar (
  id                     uuid primary key default gen_random_uuid(),
  militar_id             uuid not null references militar(id) on delete cascade,
  ome_id                 integer not null references ome(id),
  origem                 text not null default 'PECULIO' check (origem in ('PECULIO')),
  referencia             date not null,
  data_situacao_anterior date,
  status                 text not null default 'ABERTA' check (status in ('ABERTA', 'CONFIRMADA', 'DESCARTADA')),
  ome_motivo_id          integer references motivo_desligamento(id),
  ome_data               date,
  ome_informacao         text,
  ome_processo_sei       text,
  informado_por          uuid,
  informado_em           timestamptz,
  resolucao              text,
  resolvido_por          uuid,
  resolvido_em           timestamptz,
  criado_por             uuid default auth.uid(),
  criado_em              timestamptz not null default now(),
  check (status = 'ABERTA' or resolvido_em is not null)
);
comment on table saida_confirmar is 'Militar que não constou numa importação completa do pecúlio: fica fora do efetivo até a DGP confirmar o desligamento ou mantê-lo ativo (1.9)';
create unique index saida_confirmar_aberta_uk on saida_confirmar (militar_id) where status = 'ABERTA';
create index saida_confirmar_ome_idx on saida_confirmar (ome_id) where status = 'ABERTA';
create index saida_confirmar_militar_idx on saida_confirmar (militar_id);
create index saida_confirmar_motivo_idx on saida_confirmar (ome_motivo_id);

alter table saida_confirmar enable row level security;
-- leitura: quem vê a OME; gravação só pelas funções abaixo
create policy saida_confirmar_ler on saida_confirmar for select to authenticated
  using ((select e_gestao_global()) or ome_id = any (array(select unnest(minhas_omes()))));
revoke all on saida_confirmar from anon;
grant select on saida_confirmar to authenticated;
create trigger auditoria after insert or update or delete on saida_confirmar
  for each row execute function trg_auditoria();

create or replace view v_saida_confirmar with (security_invoker = on) as
select s.id, s.militar_id, m.matricula, m.nome, m.nome_guerra,
       trim(pg.sigla || coalesce(' ' || m.quadro_sigla, '')) as posto_completo, pg.ordem as posto_ordem,
       s.ome_id, o.sigla as ome_sigla, s.origem, s.referencia, s.status, m.situacao::text as situacao_atual,
       s.ome_motivo_id, md.nome as ome_motivo, md.categoria as ome_categoria, s.ome_data, s.ome_informacao, s.ome_processo_sei,
       s.informado_por, nome_usuario(s.informado_por) as informado_por_nome, s.informado_em,
       s.resolucao, s.resolvido_por, nome_usuario(s.resolvido_por) as resolvido_por_nome, s.resolvido_em,
       s.criado_em, (current_date - s.referencia) as dias
from saida_confirmar s
join militar m on m.id = s.militar_id
join posto_graduacao pg on pg.id = m.posto_id
join ome o on o.id = s.ome_id
left join motivo_desligamento md on md.id = s.ome_motivo_id;
revoke all on v_saida_confirmar from anon;
grant select on v_saida_confirmar to authenticated;

-- OME (ou DGP) informa o que houve
create or replace function saida_informar(p_id uuid, p_motivo integer, p_data date, p_informacao text, p_processo text)
returns void language plpgsql security definer set search_path = public as $$
declare s saida_confirmar;
begin
  select * into s from saida_confirmar where id = p_id for update;
  if s.id is null then raise exception 'Saída não encontrada.'; end if;
  if s.status <> 'ABERTA' then raise exception 'Esta saída já foi tratada pela DGP.'; end if;
  if not (e_gestao_global() or pode_editar_ome(s.ome_id)) then
    raise exception 'Sem permissão para informar sobre militar desta OME.';
  end if;
  if coalesce(trim(p_informacao), '') = '' then raise exception 'Descreva o que houve com o militar.'; end if;
  if p_motivo is not null and not exists (select 1 from motivo_desligamento where id = p_motivo and ativo) then
    raise exception 'Motivo de desligamento inválido.';
  end if;
  if p_data is not null and p_data > current_date + 365 then raise exception 'Data fora do esperado.'; end if;
  update saida_confirmar set ome_motivo_id = p_motivo, ome_data = p_data, ome_informacao = trim(p_informacao),
         ome_processo_sei = nullif(trim(coalesce(p_processo, '')), ''), informado_por = auth.uid(), informado_em = now()
  where id = p_id;
end $$;

-- DGP mantém o militar ativo (erro do pecúlio, cessão, etc.)
create or replace function saida_descartar(p_id uuid, p_motivo text)
returns void language plpgsql security definer set search_path = public as $$
declare s saida_confirmar;
begin
  if not e_gestao_global() then raise exception 'Somente a DGP decide a saída.'; end if;
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Informe por que o militar continua ativo.'; end if;
  select * into s from saida_confirmar where id = p_id for update;
  if s.id is null then raise exception 'Saída não encontrada.'; end if;
  if s.status <> 'ABERTA' then raise exception 'Esta saída já foi tratada.'; end if;
  if (select situacao::text from militar where id = s.militar_id) = 'A_CONFIRMAR' then
    perform set_config('app.movimentacao', 'on', true);
    update militar set situacao = 'ATIVO', data_situacao = s.data_situacao_anterior where id = s.militar_id;
    perform set_config('app.movimentacao', '', true);
  end if;
  update saida_confirmar set status = 'DESCARTADA', resolucao = 'Continua ativo: ' || trim(p_motivo),
         resolvido_por = auth.uid(), resolvido_em = now()
  where id = p_id;
end $$;

-- DGP corrige um desligamento já registrado, sem reincluir
create or replace function desligamento_corrigir(p_militar uuid, p_motivo integer, p_data date, p_publicacao text,
                                                 p_processo text, p_justificativa text)
returns void language plpgsql security definer set search_path = public as $$
declare v_m militar; v_mot motivo_desligamento; v_mov uuid;
begin
  if not e_gestao_global() then raise exception 'Desligamento é corrigido somente pela DGP.'; end if;
  select * into v_m from militar where id = p_militar for update;
  if v_m.id is null then raise exception 'Militar não encontrado.'; end if;
  if v_m.situacao::text in ('ATIVO', 'A_CONFIRMAR') then raise exception 'O militar não está desligado.'; end if;
  select * into v_mot from motivo_desligamento where id = p_motivo;
  if v_mot.id is null then raise exception 'Informe o motivo do desligamento.'; end if;
  if p_data is null then raise exception 'Informe a data do desligamento.'; end if;
  if coalesce(trim(p_publicacao), '') = '' and coalesce(trim(p_processo), '') = '' then
    raise exception 'Informe a publicação (BG/DOE) ou o processo SEI.';
  end if;
  if coalesce(trim(p_justificativa), '') = '' then raise exception 'Informe o que está sendo corrigido.'; end if;

  perform set_config('app.movimentacao', 'on', true);
  update militar set situacao = v_mot.situacao, data_situacao = p_data, motivo_desligamento_id = v_mot.id,
                     publicacao_desligamento = nullif(trim(coalesce(p_publicacao, '')), ''),
                     documento_situacao = nullif(trim(coalesce(p_processo, '')), '')
  where id = p_militar;
  perform set_config('app.movimentacao', '', true);

  select id into v_mov from movimentacao where militar_id = p_militar and tipo = 'DESLIGAMENTO'
  order by registrado_em desc limit 1;
  if v_mov is not null then
    update movimentacao set situacao_nova = v_mot.situacao, data = p_data,
           documento = coalesce(nullif(trim(coalesce(p_publicacao, '')), ''), trim(p_processo)),
           observacao = v_mot.nome || ' — corrigido: ' || trim(p_justificativa)
    where id = v_mov;
  end if;
end $$;

revoke execute on function saida_informar(uuid, integer, date, text, text) from public, anon;
revoke execute on function saida_descartar(uuid, text) from public, anon;
revoke execute on function desligamento_corrigir(uuid, integer, date, text, text, text) from public, anon;
grant execute on function saida_informar(uuid, integer, date, text, text) to authenticated, service_role;
grant execute on function saida_descartar(uuid, text) to authenticated, service_role;
grant execute on function desligamento_corrigir(uuid, integer, date, text, text, text) to authenticated, service_role;

-- =====================================================================
-- 3. DESLIGAR E REINCLUIR
-- =====================================================================
-- confirmar a saída = registrar o desligamento; a fila fecha sozinha
select pg_temp.trocar('desligar_militar',
  $q$if v_sit <> 'ATIVO' then raise exception 'Militar já está desligado (%).', v_sit; end if;$q$,
  $q$if v_sit::text not in ('ATIVO', 'A_CONFIRMAR') then raise exception 'Militar já está desligado (%).', v_sit; end if;$q$);
select pg_temp.trocar('desligar_militar',
  $q$v_mot.nome || coalesce(' — ' || nullif(trim(p_observacao), ''), ''), auth.uid());$q$,
  $q$v_mot.nome || coalesce(' — ' || nullif(trim(p_observacao), ''), ''), auth.uid());

  -- saída a confirmar (pecúlio): o desligamento a confirma
  update saida_confirmar set status = 'CONFIRMADA', resolucao = v_mot.nome, resolvido_por = auth.uid(), resolvido_em = now()
   where militar_id = p_militar and status = 'ABERTA';$q$);

select pg_temp.trocar('reincluir_militar',
  $q$select ome_id into v_ome from militar where id = p_militar for update;$q$,
  $q$select ome_id into v_ome from militar where id = p_militar for update;
  if v_ome is null then raise exception 'Militar não encontrado.'; end if;
  if (select situacao::text from militar where id = p_militar) = 'ATIVO' then
    raise exception 'O militar está ativo: não há o que reincluir.';
  end if;
  if (select situacao::text from militar where id = p_militar) = 'A_CONFIRMAR' then
    raise exception 'A saída deste militar ainda não foi confirmada: use "Continua ativo" em Efetivo > Saídas a confirmar.';
  end if;$q$);

-- =====================================================================
-- 4. PECÚLIO: AUSÊNCIAS E RETORNOS
-- =====================================================================
-- quem está como "saída a confirmar" e aparece na planilha é comparado normalmente e volta ao efetivo
select pg_temp.trocar('peculio_comparar', $q$p.situacao_atual = 'ATIVO'$q$, $q$p.situacao_atual in ('ATIVO', 'A_CONFIRMAR')$q$);
select pg_temp.trocar('peculio_comparar', $q$p.situacao_atual <> 'ATIVO'$q$, $q$p.situacao_atual not in ('ATIVO', 'A_CONFIRMAR')$q$);
select pg_temp.trocar('peculio_comparar', $q$    'ausentes', coalesce(($q$,
  $q$    'retornos', coalesce((
      select jsonb_agg(jsonb_build_object('militar_id', p.militar_id, 'matricula', p.matricula, 'nome', p.m_nome) order by p.linha)
      from par p where p.situacao_atual = 'A_CONFIRMAR'), '[]'),
    'ausentes', coalesce(($q$);

-- peculio_aplicar ganha dois parâmetros (ausentes e retornos): troca de assinatura
do $$
declare d text;
begin
  d := pg_get_functiondef('peculio_aplicar(date, text, jsonb, jsonb)'::regprocedure);
  d := replace(d, $q$p_novos jsonb DEFAULT '[]'::jsonb)$q$,
                  $q$p_novos jsonb DEFAULT '[]'::jsonb, p_ausentes uuid[] DEFAULT '{}'::uuid[], p_retornos uuid[] DEFAULT '{}'::uuid[])$q$);
  d := replace(d, $q$v_campos jsonb := '{}';$q$, $q$v_campos jsonb := '{}';
  v_aus integer := 0; v_ret integer := 0; v_ativos integer;$q$);
  d := replace(d, $q$  for a in select * from jsonb_array_elements(coalesce(p_alteracoes, '[]')) loop$q$,
$q$  -- quem estava como "saída a confirmar" e voltou a constar no pecúlio volta ao efetivo
  for v_id in select unnest(coalesce(p_retornos, '{}'::uuid[])) loop
    select * into v_m from militar where id = v_id for update;
    continue when v_m.id is null or v_m.situacao::text <> 'A_CONFIRMAR';
    perform set_config('app.movimentacao', 'on', true);
    update militar set situacao = 'ATIVO',
           data_situacao = (select s.data_situacao_anterior from saida_confirmar s where s.militar_id = v_id and s.status = 'ABERTA')
     where id = v_id;
    perform set_config('app.movimentacao', '', true);
    update saida_confirmar set status = 'DESCARTADA', resolvido_por = auth.uid(), resolvido_em = now(),
           resolucao = 'Voltou a constar no pecúlio de ' || to_char(p_referencia, 'DD/MM/YYYY')
     where militar_id = v_id and status = 'ABERTA';
    v_ret := v_ret + 1;
  end loop;

  for a in select * from jsonb_array_elements(coalesce(p_alteracoes, '[]')) loop$q$);
  d := replace(d, $q$    if v_m.situacao <> 'ATIVO' then raise exception$q$, $q$    if v_m.situacao::text <> 'ATIVO' then raise exception$q$);
  d := replace(d, $q$  insert into referencia_importacao (tipo, referencia, documento, resumo)$q$,
$q$  -- quem não consta na planilha (importação completa) sai do efetivo e vai para a fila da DGP
  if coalesce(cardinality(p_ausentes), 0) > 0 then
    select count(*) into v_ativos from militar where situacao = 'ATIVO';
    if cardinality(p_ausentes) > greatest(20, v_ativos / 10) then
      raise exception 'São % ausentes para % militares ativos: a planilha parece parcial. Importe sem registrar as ausências.',
        cardinality(p_ausentes), v_ativos;
    end if;
    for v_id in select unnest(p_ausentes) loop
      select * into v_m from militar where id = v_id for update;
      continue when v_m.id is null or v_m.situacao::text <> 'ATIVO';
      perform set_config('app.movimentacao', 'on', true);
      update militar set situacao = 'A_CONFIRMAR', data_situacao = p_referencia where id = v_id;
      perform set_config('app.movimentacao', '', true);
      insert into saida_confirmar (militar_id, ome_id, referencia, data_situacao_anterior)
      values (v_id, v_m.ome_id, p_referencia, v_m.data_situacao);
      v_aus := v_aus + 1;
    end loop;
  end if;

  insert into referencia_importacao (tipo, referencia, documento, resumo)$q$);
  d := replace(d, $q$'inclusoes', v_incl, 'campos', v_campos)$q$,
                  $q$'inclusoes', v_incl, 'ausencias', v_aus, 'retornos', v_ret, 'campos', v_campos)$q$);
  if position('p_retornos uuid[]' in d) = 0 or position('v_aus := v_aus + 1' in d) = 0
     or position('Voltou a constar' in d) = 0 or position($q$'ausencias', v_aus$q$ in d) = 0
     or position($q$v_m.situacao::text <> 'ATIVO' then raise exception$q$ in d) = 0 then
    raise exception 'peculio_aplicar: trecho esperado não encontrado. Nada foi alterado.';
  end if;
  drop function peculio_aplicar(date, text, jsonb, jsonb);
  execute d;
end $$;
revoke execute on function peculio_aplicar(date, text, jsonb, jsonb, uuid[], uuid[]) from public, anon;
grant execute on function peculio_aplicar(date, text, jsonb, jsonb, uuid[], uuid[]) to authenticated, service_role;

-- =====================================================================
-- 5. PENDÊNCIAS (sino)
-- =====================================================================
select pg_temp.trocar('minhas_pendencias',
  $q$          'Ver o motivo e corrigir ou excluir', n, '/admin?aba=validacoes';
      end if;
    end if;$q$,
  $q$          'Ver o motivo e corrigir ou excluir', n, '/admin?aba=validacoes';
      end if;
    end if;
    -- militares que não constam no pecúlio: a OME informa o que houve
    if not v_global then
      select count(*) into n from saida_confirmar s where s.ome_id = any (v_ed) and s.status = 'ABERTA' and s.informado_em is null;
      if n > 0 then
        return query select 'saidas_informar', 'alta', n || ' militar(es) não constam no pecúlio',
          'Informar à DGP o que houve', n, '/saidas';
      end if;
    end if;$q$);
select pg_temp.trocar('minhas_pendencias',
  $q$        'Validar ou recusar', n, '/admin?aba=validacoes';
    end if;$q$,
  $q$        'Validar ou recusar', n, '/admin?aba=validacoes';
    end if;
    -- saídas do efetivo apontadas pelo pecúlio
    select count(*) into n from saida_confirmar s where s.ome_id = any (v_ed) and s.status = 'ABERTA';
    if n > 0 then
      return query select 'saidas_confirmar', 'media', n || ' saída(s) do efetivo a confirmar',
        'Não constam no pecúlio · ' || (select count(*) from saida_confirmar s2 where s2.ome_id = any (v_ed) and s2.status = 'ABERTA'
                                         and s2.informado_em is not null) || ' com informação da OME',
        n, '/saidas';
    end if;$q$);

-- =====================================================================
-- 6. LISTA DE DESLIGADOS
-- =====================================================================
drop view v_desligamento;
create view v_desligamento with (security_invoker = on) as
select m.id as militar_id, m.matricula, m.nome,
       trim(pg.sigla || coalesce(' ' || m.quadro_sigla, '')) as posto_completo, pg.ordem as posto_ordem,
       m.ome_id, o.sigla as ome_sigla, m.situacao, m.data_situacao,
       md.nome as motivo, m.publicacao_desligamento, m.documento_situacao as processo_sei,
       m.motivo_desligamento_id as motivo_id, coalesce(md.categoria, 'OUTRO') as categoria,
       pg.oficial, m.quadro_sigla, m.sexo, m.data_ingresso,
       case when m.data_situacao is not null and coalesce(m.data_ingresso, make_date(m.ano_ingresso, 1, 1)) is not null
            then extract(year from age(m.data_situacao, coalesce(m.data_ingresso, make_date(m.ano_ingresso, 1, 1))))::int end as anos_servico,
       mv.registrado_por_nome, mv.registrado_em
from militar m
join posto_graduacao pg on pg.id = m.posto_id
join ome o on o.id = m.ome_id
left join motivo_desligamento md on md.id = m.motivo_desligamento_id
left join lateral (
  select nome_usuario(x.registrado_por) as registrado_por_nome, x.registrado_em
  from movimentacao x where x.militar_id = m.id and x.tipo = 'DESLIGAMENTO'
  order by x.registrado_em desc limit 1
) mv on true
where m.situacao::text not in ('ATIVO', 'A_CONFIRMAR');
revoke all on v_desligamento from anon;
grant select on v_desligamento to authenticated;

-- =====================================================================
-- 7. INFORMAÇÕES ADICIONAIS: PERGUNTA POR SEXO E MILITAR LACTANTE
-- =====================================================================
alter table info_adicional_pergunta add column sexo char(1) check (sexo in ('F', 'M'));
comment on column info_adicional_pergunta.sexo is 'Se preenchido, a pergunta só aparece (e só aceita resposta) para militares desse sexo (1.9)';
select pg_temp.trocar('trg_info_adicional_antes',
  $q$  new.processo_sei := nullif(trim(coalesce(new.processo_sei, '')), '');$q$,
  $q$  new.processo_sei := nullif(trim(coalesce(new.processo_sei, '')), '');
  if exists (select 1 from info_adicional_pergunta q join militar m on m.id = new.militar_id
             where q.id = new.pergunta_id and q.sexo is not null and m.sexo is not null and m.sexo <> q.sexo) then
    raise exception 'Esta pergunta não se aplica a este militar.';
  end if;$q$);
insert into info_adicional_pergunta (pergunta, finalidade, responde, restrita, vincula_situacao, sexo, ordem)
select 'É militar lactante?',
       'Garantir os intervalos para amamentação e uma escala de serviço compatível enquanto durar a lactação. Responder "Não" quando a amamentação terminar.',
       'OME', false, 'HORARIO_ESPECIAL', 'F', 40
where not exists (select 1 from info_adicional_pergunta where pergunta = 'É militar lactante?');

-- =====================================================================
-- 8. DICIONÁRIO DE DADOS
-- =====================================================================
insert into catalogo_campo (grupo, campo, definicao, fonte, responsavel, edicao, sensibilidade, atualizacao, situacao, ordem) values
  ('Situação', 'Categoria do desligamento',
   'Agrupamento do motivo de desligamento (Lei 6.783/1974): reserva remunerada, reforma, a pedido, ex officio, disciplinar, falecimento ou outros.',
   'DGP (desligamento)', 'DGP', 'DGP', 'PESSOAL', 'No desligamento', 'EM_USO', 90),
  ('Situação', 'Saída a confirmar',
   'Militar que não constou numa importação completa do pecúlio. Deixa de contar no efetivo; a OME informa o que houve e a DGP confirma o desligamento ou o mantém ativo. Volta sozinho se constar no pecúlio seguinte.',
   'Pecúlio', 'DGP', 'OME informa; DGP decide', 'PESSOAL', 'A cada pecúlio', 'EM_USO', 91);

commit;
notify pgrst, 'reload schema';
select 'Versão 1.9 aplicada com sucesso' as resultado,
       (select count(*) from motivo_desligamento where ativo) as motivos_ativos,
       (select count(*) from militar where situacao::text not in ('ATIVO', 'A_CONFIRMAR')) as desligados_no_cadastro;
