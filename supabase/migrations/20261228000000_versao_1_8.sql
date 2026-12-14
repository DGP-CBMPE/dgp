-- =====================================================================
-- Sistema de Controle do Efetivo (DGP/CBMPE) — versão 1.8
--   1. RG militar no cadastro (dado oficial; vem do pecúlio)
--   2. Informações adicionais: perguntas Sim/Não mantidas pela DGP, respondidas por militar.
--      Pergunta "restrita" só é vista e respondida pela DGP (ex.: dependente que necessita de
--      cuidados) e pode ser ligada a um tipo de situação funcional (ex.: horário especial).
--   3. Situação funcional informada pela OME, com validação da DGP
--   4. Natureza e CID: a OME registra nos afastamentos de saúde sem poder consultar depois
--   5. Busca rápida encontra também servidores civis
--   6. Base: índices nas chaves estrangeiras mais usadas; dois índices redundantes removidos
--
-- Requer a versão 1.7. Uma transação; não apaga dados. Para desfazer: supabase/reverter_1_8.sql
-- =====================================================================
set client_min_messages = warning;
begin;

do $$ begin
  if not exists (select 1 from versao_sistema where versao = '1.7') then
    raise exception 'Aplique antes o 20261226000000_versao_1_7.sql (versão 1.7).';
  end if;
  if exists (select 1 from versao_sistema where versao = '1.8') then
    raise exception 'A versão 1.8 já está aplicada neste banco: nada a fazer.';
  end if;
end $$;

insert into versao_sistema (versao) values ('1.8');

-- troca um trecho do corpo de uma função (falha se o trecho não existir: banco fora do esperado)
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

-- o mesmo para views (só acrescenta colunas no fim ou troca expressões do mesmo tipo)
create or replace function pg_temp.trocar_view(p_view text, p_de text, p_para text) returns void
language plpgsql as $$
declare d text; re text;
begin
  d := pg_get_viewdef(p_view::regclass);
  -- tolerante a espaços e quebras de linha (o texto da view varia com a versão do PostgreSQL)
  re := regexp_replace(p_de, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g');
  re := regexp_replace(re, '\s+', '\\s+', 'g');
  if d !~ re then
    raise exception 'View %: trecho esperado não encontrado (começa com "%"). Nada foi alterado. Envie o resultado de: select pg_get_viewdef(''%'');',
      p_view, left(regexp_replace(p_de, '\s+', ' ', 'g'), 50), p_view;
  end if;
  execute format('create or replace view %s with (security_invoker = on) as %s', p_view,
                 regexp_replace(d, re, replace(p_para, '\', '\\'), 'g'));
end $$;

-- =====================================================================
-- 1. RG MILITAR
-- =====================================================================
alter table militar add column rg_militar text;
alter table militar add constraint militar_rg_militar_formato check (rg_militar ~ '^[0-9A-Z./-]{2,20}$');
create unique index militar_rg_militar_key on militar (rg_militar) where rg_militar is not null;

-- normalização e proteção (dado oficial: só a DGP altera depois da inclusão)
select pg_temp.trocar('trg_militar_antes',
  $x$new.numero_funcional := nullif(trim(coalesce(new.numero_funcional, '')), '');$x$,
  $x$new.numero_funcional := nullif(trim(coalesce(new.numero_funcional, '')), '');
  new.rg_militar := nullif(upper(regexp_replace(coalesce(new.rg_militar, ''), '\s', '', 'g')), '');$x$);
select pg_temp.trocar('trg_militar_antes',
  $x$or new.numero_funcional is distinct from old.numero_funcional$x$,
  $x$or new.numero_funcional is distinct from old.numero_funcional or new.rg_militar is distinct from old.rg_militar$x$);
select pg_temp.trocar('trg_militar_antes',
  $x$matrícula, nº funcional, sexo,$x$,
  $x$matrícula, nº funcional, RG militar, sexo,$x$);

select pg_temp.trocar_view('v_militar',
  $x$LIMIT 1) AS comportamento_data
   FROM$x$,
  $x$LIMIT 1) AS comportamento_data,
    m.rg_militar
   FROM$x$);

-- pecúlio: lê, compara e grava o RG. RG repetido na planilha, já usado por outro militar ou fora do
-- formato não é proposto: volta em "rg_conflitos" para conferência.
select pg_temp.trocar('peculio_comparar',
  $x$case when upper(trim(coalesce(x.orgao_cessao, ''))) in ('', 'CBMPE') then null else upper(trim(x.orgao_cessao)) end as orgao_cessao,$x$,
  $x$case when upper(trim(coalesce(x.orgao_cessao, ''))) in ('', 'CBMPE') then null else upper(trim(x.orgao_cessao)) end as orgao_cessao,
           nullif(upper(regexp_replace(coalesce(x.rg_militar, ''), '\s', '', 'g')), '') as rg_militar,$x$);
select pg_temp.trocar('peculio_comparar',
  $x$nome text, nome_guerra text, numero_funcional text, sexo text, orgao_cessao text, ordem_antiguidade int,$x$,
  $x$nome text, nome_guerra text, numero_funcional text, sexo text, orgao_cessao text, rg_militar text, ordem_antiguidade int,$x$);
select pg_temp.trocar('peculio_comparar',
  $x$dup as (select matricula from l group by matricula having count(*) > 1),$x$,
  $x$dup as (select matricula from l group by matricula having count(*) > 1),
  rgdup as (select rg_militar from l where rg_militar is not null group by rg_militar having count(*) > 1),
  rgc as (
    select l.matricula, l.rg_militar,
           case when l.rg_militar !~ '^[0-9A-Z./-]{2,20}$' then 'RG fora do formato'
                when l.rg_militar in (select rg_militar from rgdup) then 'RG repetido na planilha'
                when exists (select 1 from militar o2 where o2.rg_militar = l.rg_militar and o2.matricula <> l.matricula)
                  then 'RG já cadastrado para outro militar' end as motivo
    from l where l.rg_militar is not null
  ),$x$);
select pg_temp.trocar('peculio_comparar',
  $x$m.data_nascimento as m_nasc, m.data_promocao as m_promo
    from l left join militar m on m.matricula = l.matricula$x$,
  $x$m.data_nascimento as m_nasc, m.data_promocao as m_promo, m.rg_militar as m_rg,
           case when (select motivo from rgc where rgc.matricula = l.matricula) is null then l.rg_militar end as rg_ok
    from l left join militar m on m.matricula = l.matricula$x$);
select pg_temp.trocar('peculio_comparar',
  $x$(13, 'data_promocao', p.m_promo::text, p.data_promocao::text)$x$,
  $x$(13, 'data_promocao', p.m_promo::text, p.data_promocao::text),
      (14, 'rg_militar', p.m_rg, p.rg_ok)$x$);
select pg_temp.trocar('peculio_comparar',
  $x$'data_ingresso', p.data_ingresso, 'data_promocao', p.data_promocao,$x$,
  $x$'data_ingresso', p.data_ingresso, 'data_promocao', p.data_promocao, 'rg_militar', p.rg_ok,$x$);
select pg_temp.trocar('peculio_comparar',
  $x$'duplicadas', coalesce((select jsonb_agg(matricula order by matricula) from dup), '[]'),$x$,
  $x$'duplicadas', coalesce((select jsonb_agg(matricula order by matricula) from dup), '[]'),
    'rg_conflitos', coalesce((select jsonb_agg(jsonb_build_object('matricula', matricula, 'rg', rg_militar, 'motivo', motivo)
                                               order by motivo, rg_militar) from rgc where motivo is not null), '[]'),$x$);

select pg_temp.trocar('peculio_aplicar',
  $x$'sexo', 'orgao_cessao', 'data_nascimento', 'data_ingresso', 'ano_ingresso', 'data_promocao'];$x$,
  $x$'sexo', 'orgao_cessao', 'data_nascimento', 'data_ingresso', 'ano_ingresso', 'data_promocao', 'rg_militar'];$x$);
select pg_temp.trocar('peculio_aplicar',
  $x$data_promocao     = case when c ? 'data_promocao' then (c->>'data_promocao')::date else data_promocao end
    where id = v_m.id;$x$,
  $x$data_promocao     = case when c ? 'data_promocao' then (c->>'data_promocao')::date else data_promocao end,
      rg_militar        = case when c ? 'rg_militar' then nullif(c->>'rg_militar', '') else rg_militar end
    where id = v_m.id;$x$);
select pg_temp.trocar('peculio_aplicar',
  $x$numero_funcional, sexo, orgao_cessao, data_nascimento, data_ingresso, ano_ingresso, data_promocao)$x$,
  $x$numero_funcional, sexo, orgao_cessao, data_nascimento, data_ingresso, ano_ingresso, data_promocao, rg_militar)$x$);
select pg_temp.trocar('peculio_aplicar',
  $x$(n->>'ano_ingresso')::smallint, (n->>'data_promocao')::date)$x$,
  $x$(n->>'ano_ingresso')::smallint, (n->>'data_promocao')::date, nullif(n->>'rg_militar', ''))$x$);

-- =====================================================================
-- 2. INFORMAÇÕES ADICIONAIS
--    Lista de perguntas mantida pela DGP (pergunta nova não exige versão nova do sistema).
--    Resposta: Sim ou Não; sem linha = "não informado". Cada pergunta declara a finalidade
--    (LGPD) e quem responde. Restrita: só a DGP vê e responde.
-- =====================================================================
create table info_adicional_pergunta (
  id               smallint generated always as identity primary key,
  pergunta         text not null unique check (length(trim(pergunta)) >= 5),
  finalidade       text not null check (length(trim(finalidade)) >= 5),
  responde         text not null default 'OME' check (responde in ('OME', 'DGP')),
  restrita         boolean not null default false,
  vincula_situacao registro_funcional_tipo,
  ativo            boolean not null default true,
  ordem            smallint not null default 100,
  criado_em        timestamptz not null default now(),
  criado_por       uuid default auth.uid(),
  check (not restrita or responde = 'DGP')
);
comment on table info_adicional_pergunta is 'Perguntas Sim/Não da ficha (aba Informações adicionais). Mantidas pela DGP.';
comment on column info_adicional_pergunta.restrita is 'Só a DGP (ADMIN/DGP) vê e responde. Usar para dado sensível.';
comment on column info_adicional_pergunta.vincula_situacao is 'Permite ligar a resposta a uma situação funcional desse tipo (ex.: horário especial).';

create table militar_info_adicional (
  militar_id            uuid not null references militar(id) on delete cascade,
  pergunta_id           smallint not null references info_adicional_pergunta(id) on delete restrict,
  resposta              boolean not null,
  processo_sei          text,
  registro_funcional_id uuid references registro_funcional(id) on delete set null,
  atualizado_em         timestamptz not null default now(),
  atualizado_por        uuid default auth.uid(),
  primary key (militar_id, pergunta_id)
);
create index militar_info_adicional_pergunta_idx on militar_info_adicional (pergunta_id, resposta);
create index militar_info_adicional_registro_idx on militar_info_adicional (registro_funcional_id) where registro_funcional_id is not null;
comment on table militar_info_adicional is 'Respostas Sim/Não por militar. Sem linha = não informado.';

create or replace function info_pergunta_restrita(p_pergunta smallint) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select restrita from info_adicional_pergunta where id = p_pergunta), false)
$$;

create or replace function pode_responder_info(p_militar uuid, p_pergunta smallint) returns boolean
language sql stable security definer set search_path = public as $$
  select pode_editar_militar(p_militar)
     and exists (select 1 from info_adicional_pergunta q where q.id = p_pergunta
                   and (e_gestao_global() or (q.responde = 'OME' and q.ativo and not q.restrita)))
$$;

create or replace function trg_info_adicional_antes() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_tipo registro_funcional_tipo;
begin
  new.atualizado_em := now();
  new.atualizado_por := auth.uid();
  new.processo_sei := nullif(trim(coalesce(new.processo_sei, '')), '');
  if new.registro_funcional_id is not null then
    if not new.resposta then
      raise exception 'Só uma resposta "Sim" pode ser ligada a uma situação funcional.';
    end if;
    select vincula_situacao into v_tipo from info_adicional_pergunta where id = new.pergunta_id;
    if v_tipo is null then raise exception 'Esta pergunta não se liga a situação funcional.'; end if;
    if not exists (select 1 from registro_funcional r where r.id = new.registro_funcional_id
                     and r.militar_id = new.militar_id and r.tipo = v_tipo) then
      raise exception 'A situação funcional ligada deve ser do mesmo militar e do tipo previsto na pergunta.';
    end if;
  end if;
  return new;
end $$;
create trigger info_adicional_antes before insert or update on militar_info_adicional
  for each row execute function trg_info_adicional_antes();

alter table info_adicional_pergunta enable row level security;
alter table militar_info_adicional enable row level security;
create policy info_pergunta_ler on info_adicional_pergunta for select to authenticated
  using (not restrita or (select e_gestao_global()));
create policy info_pergunta_inserir on info_adicional_pergunta for insert to authenticated with check ((select e_gestao_global()));
create policy info_pergunta_alterar on info_adicional_pergunta for update to authenticated
  using ((select e_gestao_global())) with check ((select e_gestao_global()));
create policy info_pergunta_excluir on info_adicional_pergunta for delete to authenticated using ((select e_gestao_global()));
create policy info_resposta_ler on militar_info_adicional for select to authenticated
  using (exists (select 1 from militar m where m.id = militar_id)
         and (not info_pergunta_restrita(pergunta_id) or (select e_gestao_global())));
create policy info_resposta_inserir on militar_info_adicional for insert to authenticated
  with check (pode_responder_info(militar_id, pergunta_id));
create policy info_resposta_alterar on militar_info_adicional for update to authenticated
  using (pode_responder_info(militar_id, pergunta_id)) with check (pode_responder_info(militar_id, pergunta_id));
create policy info_resposta_excluir on militar_info_adicional for delete to authenticated
  using (pode_responder_info(militar_id, pergunta_id));
revoke all on info_adicional_pergunta, militar_info_adicional from anon;
grant select, insert, update, delete on info_adicional_pergunta, militar_info_adicional to authenticated;

create trigger auditoria after insert or update or delete on info_adicional_pergunta
  for each row execute function trg_auditoria();
create trigger auditoria after insert or update or delete on militar_info_adicional
  for each row execute function trg_auditoria();

-- histórico: resposta de pergunta restrita não aparece para as OMEs
drop policy if exists auditoria_ler on auditoria;
create policy auditoria_ler on auditoria for select to authenticated
  using (
    (tabela <> 'afastamento_saude' or (select pode_ver_saude()))
    and (tabela <> 'militar_info_adicional' or (select e_gestao_global())
         or not info_pergunta_restrita((coalesce(depois, antes)->>'pergunta_id')::smallint))
    and ((select e_gestao_global())
         or (ome_id = any (array(select unnest(minhas_omes_edicao())))
             and tabela not in ('perfil', 'perfil_ome')))
  );

-- quantas respostas Sim/Não cada pergunta tem (no que o usuário pode ver)
create or replace function info_adicional_contagem()
returns table (pergunta_id smallint, sim bigint, nao bigint)
language sql stable security invoker set search_path = public as $$
  select r.pergunta_id, count(*) filter (where r.resposta), count(*) filter (where not r.resposta)
  from militar_info_adicional r join militar m on m.id = r.militar_id
  where m.situacao = 'ATIVO'
  group by r.pergunta_id
$$;
revoke execute on function info_adicional_contagem() from public, anon;
grant execute on function info_adicional_contagem() to authenticated, service_role;

insert into info_adicional_pergunta (pergunta, finalidade, responde, restrita, vincula_situacao, ordem) values
  ('É voluntário para o PJES?', 'Planejamento das escalas do Programa de Jornada Extra de Segurança (PJES).', 'OME', false, null, 10),
  ('É contribuinte do DAS?', 'Controle dos contribuintes da assistência social (DAS).', 'OME', false, null, 20),
  ('É cadastrado no SISMEPE?', 'Acompanhamento da cobertura de assistência à saúde do SISMEPE.', 'OME', false, null, 30),
  ('Possui dependente com deficiência ou que necessita de cuidados especiais?',
   'Considerar a condição familiar em movimentações, escalas e na concessão de horário especial. Não registrar diagnóstico.',
   'DGP', true, 'HORARIO_ESPECIAL', 90);

-- =====================================================================
-- 3. SITUAÇÃO FUNCIONAL INFORMADA PELA OME, VALIDADA PELA DGP
--    OME inclui, edita e exclui enquanto o registro não foi validado. A DGP valida ou recusa
--    (com motivo). Recusado não conta como vigente. Registro lançado pela DGP já nasce validado.
-- =====================================================================
alter table registro_funcional
  add column validacao     text not null default 'VALIDADO' check (validacao in ('PENDENTE', 'VALIDADO', 'RECUSADO')),
  add column informado_por uuid,
  add column informado_em  timestamptz,
  add column validado_por  uuid,
  add column validado_em   timestamptz,
  add column motivo_recusa text;
alter table registro_funcional add constraint registro_funcional_recusa_motivo
  check (validacao <> 'RECUSADO' or length(trim(coalesce(motivo_recusa, ''))) >= 3);
create index registro_funcional_pendente_idx on registro_funcional (validacao) where validacao <> 'VALIDADO';

create or replace function trg_registro_funcional_validacao() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return coalesce(new, old); end if;            -- SQL e importações
  if e_gestao_global() then
    if tg_op = 'INSERT' then
      new.validacao := 'VALIDADO'; new.validado_por := auth.uid(); new.validado_em := now(); new.motivo_recusa := null;
    elsif tg_op = 'UPDATE' and coalesce(current_setting('app.validacao', true), '') = 'on' then
      new.validado_por := auth.uid(); new.validado_em := now();
      if new.validacao = 'VALIDADO' then new.motivo_recusa := null; end if;
    elsif tg_op = 'UPDATE' then
      new.validacao := old.validacao; new.motivo_recusa := old.motivo_recusa;   -- validar é ação própria
      new.validado_por := old.validado_por; new.validado_em := old.validado_em;
    end if;
    return coalesce(new, old);
  end if;
  -- OME
  if tg_op in ('UPDATE', 'DELETE') and old.validacao = 'VALIDADO' then
    raise exception 'Esta situação funcional já foi validada pela DGP. Para alterar ou excluir, comunique a DGP.';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  new.validacao := 'PENDENTE'; new.informado_por := auth.uid(); new.informado_em := now();
  new.validado_por := null; new.validado_em := null; new.motivo_recusa := null;
  return new;
end $$;
create trigger registro_funcional_validacao before insert or update or delete on registro_funcional
  for each row execute function trg_registro_funcional_validacao();

-- a OME volta a escrever (1.4.1 tinha restringido à DGP); o gatilho acima controla o que pode
drop policy if exists registro_funcional_inserir on registro_funcional;
drop policy if exists registro_funcional_alterar on registro_funcional;
drop policy if exists registro_funcional_excluir on registro_funcional;
create policy registro_funcional_inserir on registro_funcional for insert to authenticated
  with check (pode_editar_militar(militar_id));
create policy registro_funcional_alterar on registro_funcional for update to authenticated
  using (pode_editar_militar(militar_id)) with check (pode_editar_militar(militar_id));
create policy registro_funcional_excluir on registro_funcional for delete to authenticated
  using (pode_editar_militar(militar_id));

create or replace function registro_funcional_validar(p_ids uuid[], p_validar boolean, p_motivo text default null)
returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not e_gestao_global() then raise exception 'Somente a DGP valida situações funcionais.'; end if;
  if not p_validar and length(trim(coalesce(p_motivo, ''))) < 3 then
    raise exception 'Informe o motivo da recusa (a OME verá o motivo).';
  end if;
  perform set_config('app.validacao', 'on', true);
  update registro_funcional
     set validacao = case when p_validar then 'VALIDADO' else 'RECUSADO' end,
         motivo_recusa = case when p_validar then null else trim(p_motivo) end
   where id = any (coalesce(p_ids, '{}')) and validacao <> 'VALIDADO';
  get diagnostics n = row_count;
  perform set_config('app.validacao', '', true);
  return n;
end $$;
revoke execute on function registro_funcional_validar(uuid[], boolean, text) from public, anon;
grant execute on function registro_funcional_validar(uuid[], boolean, text) to authenticated, service_role;

-- recusado não é vigente; a lista mostra a validação
create or replace view v_registro_funcional with (security_invoker = on) as
select r.id, r.militar_id, r.tipo, r.detalhe, r.data_inicio, r.data_fim, r.processo_sei, r.criado_em,
       ((r.data_inicio is null or r.data_inicio <= current_date) and (r.data_fim is null or r.data_fim >= current_date)
        and r.validacao <> 'RECUSADO') as vigente,
       m.matricula, m.nome, trim(pg.sigla || coalesce(' ' || m.quadro_sigla, '')) as posto_completo,
       pg.ordem as posto_ordem, m.ome_id, o.sigla as ome_sigla, s.nome as secao_nome, m.situacao,
       r.validacao, r.informado_em, r.validado_em, r.motivo_recusa
from registro_funcional r
join militar m on m.id = r.militar_id
join posto_graduacao pg on pg.id = m.posto_id
join ome o on o.id = m.ome_id
left join secao s on s.id = m.secao_id;

select pg_temp.trocar_view('v_militar',
  $x$WHERE (((r.data_inicio IS NULL) OR (r.data_inicio <= CURRENT_DATE)) AND ((r.data_fim IS NULL) OR (r.data_fim >= CURRENT_DATE)))
          GROUP BY r.militar_id$x$,
  $x$WHERE (((r.data_inicio IS NULL) OR (r.data_inicio <= CURRENT_DATE)) AND ((r.data_fim IS NULL) OR (r.data_fim >= CURRENT_DATE)) AND (r.validacao <> 'RECUSADO'::text))
          GROUP BY r.militar_id$x$);

-- sino: DGP vê o que aguarda validação; a OME vê o que foi recusado
select pg_temp.trocar('minhas_pendencias',
  $x$  if v_global then
    -- situações funcionais vencendo em 30 dias$x$,
  $x$  if v_global then
    -- situações funcionais informadas pelas OMEs aguardando validação
    select count(*) into n from registro_funcional r join militar m on m.id = r.militar_id
    where m.ome_id = any (v_ed) and r.validacao = 'PENDENTE';
    if n > 0 then
      return query select 'situacoes_validar', 'media', n || ' situação(ões) funcional(is) informada(s) pelas OMEs',
        'Validar ou recusar', n, '/admin?aba=validacoes';
    end if;
    -- situações funcionais vencendo em 30 dias$x$);
select pg_temp.trocar('minhas_pendencias',
  $x$and r.data_fim between current_date and current_date + 30;$x$,
  $x$and r.data_fim between current_date and current_date + 30 and r.validacao <> 'RECUSADO';$x$);
select pg_temp.trocar('minhas_pendencias',
  $x$'Completar a lotação', n, '/efetivo?secao=-';
    end if;
  end if;$x$,
  $x$'Completar a lotação', n, '/efetivo?secao=-';
    end if;
    -- situações funcionais recusadas pela DGP
    if not v_global then
      select count(*) into n from registro_funcional r join militar m on m.id = r.militar_id
      where m.ome_id = any (v_ed) and m.situacao = 'ATIVO' and r.validacao = 'RECUSADO';
      if n > 0 then
        return query select 'situacoes_recusadas', 'media', n || ' situação(ões) funcional(is) recusada(s) pela DGP',
          'Ver o motivo e corrigir ou excluir', n, '/admin?aba=validacoes';
      end if;
    end if;
  end if;$x$);

-- =====================================================================
-- 4. NATUREZA E CID: a OME registra, só quem tem permissão de saúde consulta
-- =====================================================================
select pg_temp.trocar('salvar_dados_saude',
  $x$if v_mil is null or not pode_ver_saude() or not pode_editar_militar(v_mil) then
    raise exception 'Sem permissão para dados de saúde.';
  end if;$x$,
  $x$if v_mil is null or not pode_editar_militar(v_mil) then
    raise exception 'Sem permissão para dados de saúde.';
  end if;
  -- quem não tem permissão de saúde só grava (não consulta); campos vazios = manter o que está
  if not pode_ver_saude() and p_natureza is null and nullif(trim(coalesce(p_cid, '')), '') is null then
    return;
  end if;
  if (p_natureza is not null or nullif(trim(coalesce(p_cid, '')), '') is not null)
     and not exists (select 1 from afastamento a join tipo_afastamento t on t.id = a.tipo_id and t.exige_saude
                     where a.id = p_afastamento) then
    raise exception 'Este tipo de afastamento não registra natureza nem CID.';
  end if;$x$);

-- =====================================================================
-- 5. BUSCA RÁPIDA: militares e servidores civis
-- =====================================================================
create or replace function buscar_pessoa(p_texto text)
returns table (tipo text, id uuid, matricula text, nome text, nome_guerra text, posto_completo text,
               ome_sigla text, situacao text, cargo text)
language sql stable security invoker set search_path = public as $$
  (select 'MILITAR'::text, m.id, m.matricula, m.nome, m.nome_guerra, trim(pg.sigla || coalesce(' ' || m.quadro_sigla, '')),
          o.sigla, m.situacao::text, null::text
     from militar m join posto_graduacao pg on pg.id = m.posto_id join ome o on o.id = m.ome_id
    where length(trim(p_texto)) >= 2
      and (m.matricula like regexp_replace(p_texto, '\D', '', 'g') || '%' and length(regexp_replace(p_texto, '\D', '', 'g')) >= 3
           or sem_acento(m.nome) like '%' || sem_acento(trim(p_texto)) || '%'
           or sem_acento(m.nome_guerra) like '%' || sem_acento(trim(p_texto)) || '%'
           or m.matricula like trim(p_texto) || '%'
           or m.rg_militar = upper(regexp_replace(p_texto, '\s', '', 'g')))
    order by (m.situacao = 'ATIVO') desc, pg.ordem, m.nome
    limit 15)
  union all
  (select 'CIVIL'::text, c.id, c.matricula, c.nome, null::text, 'Servidor civil'::text, o.sigla,
          case when c.ativo then 'ATIVO' else 'INATIVO' end, c.cargo
     from servidor_civil c join ome o on o.id = c.ome_id
    where length(trim(p_texto)) >= 2
      and (sem_acento(c.nome) like '%' || sem_acento(trim(p_texto)) || '%'
           or c.matricula like trim(p_texto) || '%'
           or regexp_replace(c.matricula, '\D', '', 'g') like regexp_replace(p_texto, '\D', '', 'g') || '%'
              and length(regexp_replace(p_texto, '\D', '', 'g')) >= 3)
    order by c.ativo desc, c.nome
    limit 5)
$$;
revoke execute on function buscar_pessoa(text) from public, anon;
grant execute on function buscar_pessoa(text) to authenticated, service_role;

-- =====================================================================
-- 6. BASE: índices nas chaves estrangeiras usadas em consultas e exclusões (raio-x, achado 10)
-- =====================================================================
create index if not exists conferencia_militar_idx on conferencia (militar_id);
create index if not exists conferencia_ome_idx on conferencia (ome_id);
create index if not exists ferias_reprogramacao_militar_idx on ferias_reprogramacao (militar_id) where militar_id is not null;
create index if not exists ferias_reprogramacao_civil_idx on ferias_reprogramacao (civil_id) where civil_id is not null;
create index if not exists movimentacao_ome_origem_idx on movimentacao (ome_origem_id);
create index if not exists movimentacao_ome_destino_idx on movimentacao (ome_destino_id);
create index if not exists perfil_ome_ome_idx on perfil_ome (ome_id);
create index if not exists afastamento_tipo_idx on afastamento (tipo_id);
create index if not exists militar_posto_idx on militar (posto_id);
create index if not exists solicitacao_ome_idx on solicitacao (ome_id);
create index if not exists qod_ome_idx on qod (ome_id);
-- cobertos por afastamento_militar_fim_idx e punicao_contagem_idx (mesma 1ª coluna)
drop index if exists afastamento_militar_idx;
drop index if exists punicao_militar_idx;

-- =====================================================================
-- 7. DICIONÁRIO DE DADOS
-- =====================================================================
insert into catalogo_campo (grupo, campo, definicao, fonte, responsavel, edicao, sensibilidade, atualizacao, situacao, ordem) values
  ('Identificação', 'RG militar', 'Número da identidade militar.', 'Pecúlio (SGP)', 'DGP', 'Somente DGP (pecúlio)', 'PESSOAL', 'Na inclusão', 'EM_USO', 14),
  ('Informações adicionais', 'Respostas Sim/Não',
   'Perguntas mantidas pela DGP (Administração > Informações adicionais); cada uma com finalidade declarada. Sem resposta = não informado.',
   'OME ou DGP, conforme a pergunta', 'Conforme a pergunta', 'OME ou DGP, conforme a pergunta', 'PESSOAL', 'Quando mudar', 'EM_USO', 80),
  ('Informações adicionais', 'Dependente que necessita de cuidados',
   'Sim/Não, sem diagnóstico. Pergunta restrita: só a DGP vê e responde. Pode ligar-se ao horário especial.',
   'Documentação apresentada à DGP', 'DGP', 'Somente DGP', 'RESTRITO', 'Quando mudar', 'EM_USO', 81),
  ('Condições especiais', 'Validação da situação funcional',
   'Situação funcional informada pela OME fica "aguardando validação" até a DGP validar ou recusar (com motivo).',
   'OME (informa) e DGP (valida)', 'DGP', 'OME informa; DGP valida', 'INTERNO', 'A cada registro', 'EM_USO', 62)
on conflict (grupo, campo) do nothing;
update catalogo_campo set edicao = 'OME registra; só quem tem permissão de saúde consulta'
 where grupo = 'Afastamentos' and campo = 'Natureza / CID';

commit;
notify pgrst, 'reload schema';
select 'Versão 1.8 aplicada com sucesso' as resultado;
