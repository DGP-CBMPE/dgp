-- =====================================================================
-- REVERSÃO DA VERSÃO 1.8 (volta à 1.7)
-- Apaga as informações adicionais (perguntas e respostas) e o RG militar.
-- Situações funcionais: ficam todas; as colunas de validação somem e as RECUSADAS voltam a contar
-- como vigentes (revise-as antes, se for o caso). A OME volta a só consultar situações funcionais.
-- Natureza e CID gravados pelas OMEs ficam. As funções e views alteradas voltam ao texto da 1.7.
-- =====================================================================
set client_min_messages = warning;
begin;
do $$ begin
  if not exists (select 1 from versao_sistema where versao = '1.8') then
    raise exception 'A versão 1.8 não está aplicada neste banco.';
  end if;
  if exists (select 1 from versao_sistema where versao = '1.8.1') then
    raise exception 'A versão 1.8.1 está aplicada: rode antes o reverter_1_8_1.sql.';
  end if;
end $$;

-- 7. dicionário
delete from catalogo_campo where (grupo, campo) in (('Identificação', 'RG militar'), ('Informações adicionais', 'Respostas Sim/Não'),
  ('Informações adicionais', 'Dependente que necessita de cuidados'), ('Condições especiais', 'Validação da situação funcional'));
update catalogo_campo set edicao = 'Só quem tem permissão de saúde' where grupo = 'Afastamentos' and campo = 'Natureza / CID';

-- 6. índices
drop index if exists conferencia_militar_idx;
drop index if exists conferencia_ome_idx;
drop index if exists ferias_reprogramacao_militar_idx;
drop index if exists ferias_reprogramacao_civil_idx;
drop index if exists movimentacao_ome_origem_idx;
drop index if exists movimentacao_ome_destino_idx;
drop index if exists perfil_ome_ome_idx;
drop index if exists afastamento_tipo_idx;
drop index if exists militar_posto_idx;
drop index if exists solicitacao_ome_idx;
drop index if exists qod_ome_idx;
create index if not exists afastamento_militar_idx on afastamento (militar_id);
create index if not exists punicao_militar_idx on punicao (militar_id);

-- 5. busca
drop function if exists buscar_pessoa(text);

-- 2. informações adicionais
drop policy if exists auditoria_ler on auditoria;
create policy auditoria_ler on auditoria for select to authenticated
  using (
    (tabela <> 'afastamento_saude' or (select pode_ver_saude()))
    and ((select e_gestao_global())
         or (ome_id = any (array(select unnest(minhas_omes_edicao())))
             and tabela not in ('perfil', 'perfil_ome')))
  );
drop function if exists info_adicional_contagem();
drop table if exists militar_info_adicional;
drop table if exists info_adicional_pergunta;
drop function if exists pode_responder_info(uuid, smallint);
drop function if exists info_pergunta_restrita(smallint);
drop function if exists trg_info_adicional_antes();

-- 3. situação funcional
drop function if exists registro_funcional_validar(uuid[], boolean, text);
drop trigger if exists registro_funcional_validacao on registro_funcional;
drop function if exists trg_registro_funcional_validacao();
drop policy if exists registro_funcional_inserir on registro_funcional;
drop policy if exists registro_funcional_alterar on registro_funcional;
drop policy if exists registro_funcional_excluir on registro_funcional;
create policy registro_funcional_inserir on registro_funcional for insert to authenticated
  with check ((select e_gestao_global()) and pode_editar_militar(militar_id));
create policy registro_funcional_alterar on registro_funcional for update to authenticated
  using ((select e_gestao_global()) and pode_editar_militar(militar_id))
  with check ((select e_gestao_global()) and pode_editar_militar(militar_id));
create policy registro_funcional_excluir on registro_funcional for delete to authenticated
  using ((select e_gestao_global()) and pode_editar_militar(militar_id));

drop view if exists v_registro_funcional;
create view v_registro_funcional with (security_invoker = on) as
SELECT r.id,
    r.militar_id,
    r.tipo,
    r.detalhe,
    r.data_inicio,
    r.data_fim,
    r.processo_sei,
    r.criado_em,
    (((r.data_inicio IS NULL) OR (r.data_inicio <= CURRENT_DATE)) AND ((r.data_fim IS NULL) OR (r.data_fim >= CURRENT_DATE))) AS vigente,
    m.matricula,
    m.nome,
    TRIM(BOTH FROM (pg.sigla || COALESCE((' '::text || m.quadro_sigla), ''::text))) AS posto_completo,
    pg.ordem AS posto_ordem,
    m.ome_id,
    o.sigla AS ome_sigla,
    s.nome AS secao_nome,
    m.situacao
   FROM ((((registro_funcional r
     JOIN militar m ON ((m.id = r.militar_id)))
     JOIN posto_graduacao pg ON ((pg.id = m.posto_id)))
     JOIN ome o ON ((o.id = m.ome_id)))
     LEFT JOIN secao s ON ((s.id = m.secao_id)));
grant all on v_registro_funcional to authenticated, service_role;
revoke all on v_registro_funcional from anon;

drop view if exists v_militar;
create view v_militar with (security_invoker = on) as
WITH af AS (
         SELECT DISTINCT ON (a.militar_id) a.militar_id,
            t.codigo,
            t.nome,
            a.data_fim
           FROM (afastamento a
             JOIN tipo_afastamento t ON ((t.id = a.tipo_id)))
          WHERE ((CURRENT_DATE >= a.data_inicio) AND (CURRENT_DATE <= a.data_fim))
          ORDER BY a.militar_id, a.data_fim DESC
        ), rf AS (
         SELECT r.militar_id,
            bool_or((r.tipo = 'READAPTACAO'::registro_funcional_tipo)) AS readaptado,
            bool_or((r.tipo = 'HORARIO_ESPECIAL'::registro_funcional_tipo)) AS horario_especial,
            bool_or((r.tipo = 'ACUMULACAO_CARGO'::registro_funcional_tipo)) AS acumulacao_cargo,
            bool_or((r.tipo = 'PCD'::registro_funcional_tipo)) AS pcd
           FROM registro_funcional r
          WHERE (((r.data_inicio IS NULL) OR (r.data_inicio <= CURRENT_DATE)) AND ((r.data_fim IS NULL) OR (r.data_fim >= CURRENT_DATE)))
          GROUP BY r.militar_id
        ), fo AS (
         SELECT f.militar_id,
            max(n.ordem) AS nivel_ordem,
            (array_agg(n.nome ORDER BY n.ordem DESC))[1] AS nivel,
            string_agg(DISTINCT f.area, '; '::text) AS areas
           FROM (formacao f
             JOIN nivel_escolaridade n ON ((n.id = f.nivel_id)))
          GROUP BY f.militar_id
        ), idi AS (
         SELECT militar_idioma.militar_id,
            string_agg(militar_idioma.idioma, ', '::text ORDER BY militar_idioma.idioma) AS idiomas
           FROM militar_idioma
          GROUP BY militar_idioma.militar_id
        ), pun AS (
         SELECT punicao.militar_id,
            (count(*))::integer AS qtd
           FROM punicao
          GROUP BY punicao.militar_id
        )
 SELECT m.id,
    m.matricula,
    m.nome,
    m.nome_guerra,
    m.posto_id,
    pg.sigla AS posto_sigla,
    pg.nome AS posto_nome,
    pg.ordem AS posto_ordem,
    pg.circulo,
    pg.oficial,
    m.quadro_sigla,
    TRIM(BOTH FROM (pg.sigla || COALESCE((' '::text || m.quadro_sigla), ''::text))) AS posto_completo,
    m.ome_id,
    o.sigla AS ome_sigla,
    m.secao_id,
    s.nome AS secao_nome,
    m.atividade,
    m.ano_ingresso,
    m.ordem_antiguidade,
    m.email,
    m.telefone1,
    m.telefone2,
    m.endereco,
    m.situacao,
    m.data_situacao,
    m.documento_situacao,
    m.observacoes,
    m.criado_em,
    m.atualizado_em,
    af.codigo AS afastamento_codigo,
    af.nome AS afastamento_nome,
    af.data_fim AS afastamento_fim,
    (af.codigo IS NOT NULL) AS afastado_hoje,
    COALESCE(rf.readaptado, false) AS readaptado,
    COALESCE(rf.horario_especial, false) AS horario_especial,
    COALESCE(rf.acumulacao_cargo, false) AS acumulacao_cargo,
    COALESCE(rf.pcd, false) AS pcd,
    fo.nivel AS escolaridade,
    fo.nivel_ordem AS escolaridade_ordem,
    fo.areas AS areas_formacao,
    idi.idiomas,
    COALESCE(pun.qtd, 0) AS qtd_punicoes,
    (round(((100.0 * (((((((((m.secao_id IS NOT NULL))::integer + ((m.atividade IS NOT NULL))::integer) + ((fo.nivel IS NOT NULL))::integer) + ((m.email IS NOT NULL))::integer) + ((m.telefone1 IS NOT NULL))::integer) + ((m.endereco IS NOT NULL))::integer) + ((m.ano_ingresso IS NOT NULL))::integer))::numeric) / (7)::numeric)))::integer AS completude,
    array_remove(ARRAY[
        CASE
            WHEN (m.secao_id IS NULL) THEN 'Seção'::text
            ELSE NULL::text
        END,
        CASE
            WHEN (m.atividade IS NULL) THEN 'Atividade (Operacional/Adm.)'::text
            ELSE NULL::text
        END,
        CASE
            WHEN (fo.nivel IS NULL) THEN 'Escolaridade'::text
            ELSE NULL::text
        END,
        CASE
            WHEN (m.email IS NULL) THEN 'E-mail'::text
            ELSE NULL::text
        END,
        CASE
            WHEN (m.telefone1 IS NULL) THEN 'Telefone'::text
            ELSE NULL::text
        END,
        CASE
            WHEN (m.endereco IS NULL) THEN 'Endereço'::text
            ELSE NULL::text
        END,
        CASE
            WHEN (m.ano_ingresso IS NULL) THEN 'Ano de ingresso'::text
            ELSE NULL::text
        END], NULL::text) AS pendencias,
    m.data_ingresso,
    m.sexo,
    m.data_nascimento,
    (date_part('year'::text, age((CURRENT_DATE)::timestamp with time zone, (m.data_nascimento)::timestamp with time zone)))::integer AS idade,
    m.numero_funcional,
    m.orgao_cessao,
    m.data_promocao,
    ( SELECT cp.comportamento
           FROM comportamento_publicado cp
          WHERE ((cp.militar_id = m.id) AND (cp.data_vigencia <= CURRENT_DATE))
          ORDER BY cp.data_vigencia DESC, cp.criado_em DESC
         LIMIT 1) AS comportamento,
    ( SELECT cp.data_vigencia
           FROM comportamento_publicado cp
          WHERE ((cp.militar_id = m.id) AND (cp.data_vigencia <= CURRENT_DATE))
          ORDER BY cp.data_vigencia DESC, cp.criado_em DESC
         LIMIT 1) AS comportamento_data
   FROM ((((((((militar m
     JOIN posto_graduacao pg ON ((pg.id = m.posto_id)))
     JOIN ome o ON ((o.id = m.ome_id)))
     LEFT JOIN secao s ON ((s.id = m.secao_id)))
     LEFT JOIN af ON ((af.militar_id = m.id)))
     LEFT JOIN rf ON ((rf.militar_id = m.id)))
     LEFT JOIN fo ON ((fo.militar_id = m.id)))
     LEFT JOIN idi ON ((idi.militar_id = m.id)))
     LEFT JOIN pun ON ((pun.militar_id = m.id)));
grant all on v_militar to authenticated, service_role;
revoke all on v_militar from anon;

alter table registro_funcional drop constraint if exists registro_funcional_recusa_motivo;
drop index if exists registro_funcional_pendente_idx;
alter table registro_funcional
  drop column if exists validacao, drop column if exists informado_por, drop column if exists informado_em,
  drop column if exists validado_por, drop column if exists validado_em, drop column if exists motivo_recusa;

-- 1. RG militar e funções alteradas: texto da 1.7
alter table militar drop constraint if exists militar_rg_militar_formato;
drop index if exists militar_rg_militar_key;
alter table militar drop column if exists rg_militar;

CREATE OR REPLACE FUNCTION public.trg_militar_antes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_secao_ome integer;
begin
  new.nome        := upper(regexp_replace(trim(new.nome), '\s+', ' ', 'g'));
  new.nome_guerra := nullif(upper(trim(coalesce(new.nome_guerra, ''))), '');
  new.email       := nullif(lower(trim(coalesce(new.email, ''))), '');
  new.sexo        := nullif(upper(trim(coalesce(new.sexo, ''))), '');
  new.orgao_cessao := nullif(upper(trim(coalesce(new.orgao_cessao, ''))), '');
  if new.orgao_cessao = 'CBMPE' then new.orgao_cessao := null; end if;
  new.numero_funcional := nullif(trim(coalesce(new.numero_funcional, '')), '');
  new.atualizado_em  := now();
  new.atualizado_por := auth.uid();
  if new.data_ingresso is not null then new.ano_ingresso := extract(year from new.data_ingresso); end if;

  if new.secao_id is not null then
    select ome_id into v_secao_ome from secao where id = new.secao_id;
    if v_secao_ome is distinct from new.ome_id then
      raise exception 'A seção informada não pertence à OME do militar.';
    end if;
  end if;

  if (tg_op = 'INSERT' or new.matricula is distinct from old.matricula)
     and not matricula_valida(new.matricula) and auth.uid() is not null and not e_admin() then
    raise exception 'Matrícula % inválida (dígito verificador não confere).', new.matricula;
  end if;

  if tg_op = 'INSERT' then
    new.criado_por := auth.uid();
    if auth.uid() is not null and new.situacao <> 'ATIVO' then
      raise exception 'Novo militar deve ser cadastrado como ATIVO.';
    end if;
  elsif tg_op = 'UPDATE' and auth.uid() is not null then
    if coalesce(current_setting('app.movimentacao', true), '') <> 'on'
       and (new.ome_id is distinct from old.ome_id or new.situacao is distinct from old.situacao) then
      raise exception 'Alteração de OME ou situação deve ser feita por Transferência ou Desligamento.';
    end if;
    if not e_gestao_global()
       and (new.posto_id is distinct from old.posto_id or new.quadro_sigla is distinct from old.quadro_sigla
            or new.nome is distinct from old.nome or new.nome_guerra is distinct from old.nome_guerra
            or new.ano_ingresso is distinct from old.ano_ingresso or new.matricula is distinct from old.matricula
            or new.ordem_antiguidade is distinct from old.ordem_antiguidade
            or new.data_ingresso is distinct from old.data_ingresso
            or new.sexo is distinct from old.sexo or new.data_nascimento is distinct from old.data_nascimento
            or new.numero_funcional is distinct from old.numero_funcional
            or new.orgao_cessao is distinct from old.orgao_cessao
            or new.data_promocao is distinct from old.data_promocao) then
      raise exception 'Posto/graduação, quadro, nome, nome de guerra, matrícula, nº funcional, sexo, nascimento, antiguidade, ano e data de ingresso, data de promoção e órgão de cessão são mantidos pela DGP.';
    end if;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.peculio_comparar(p_linhas jsonb, p_presentes text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v jsonb;
begin
  if not pode_importar_peculio() then
    raise exception 'Importar o pecúlio exige a permissão "Pode importar o pecúlio" (Administração > Usuários).';
  end if;
  with l as (
    select x.linha, trim(x.matricula) as matricula, x.posto_id, nullif(upper(trim(x.quadro_sigla)), '') as quadro_sigla, x.ome_id,
           nullif(upper(regexp_replace(trim(coalesce(x.nome, '')), '\s+', ' ', 'g')), '') as nome,
           nullif(upper(trim(coalesce(x.nome_guerra, ''))), '') as nome_guerra,
           nullif(trim(coalesce(x.numero_funcional, '')), '') as numero_funcional,
           nullif(left(upper(trim(coalesce(x.sexo, ''))), 1), '') as sexo,
           case when upper(trim(coalesce(x.orgao_cessao, ''))) in ('', 'CBMPE') then null else upper(trim(x.orgao_cessao)) end as orgao_cessao,
           x.ordem_antiguidade, x.ano_ingresso, x.data_nascimento, x.data_ingresso, x.data_promocao
    from jsonb_to_recordset(coalesce(p_linhas, '[]')) as x(linha int, matricula text, posto_id smallint, quadro_sigla text, ome_id int,
         nome text, nome_guerra text, numero_funcional text, sexo text, orgao_cessao text, ordem_antiguidade int,
         ano_ingresso smallint, data_nascimento date, data_ingresso date, data_promocao date)
    where coalesce(trim(x.matricula), '') <> ''
  ),
  dup as (select matricula from l group by matricula having count(*) > 1),
  par as (
    select l.*, m.id as militar_id, m.situacao::text as situacao_atual,
           m.nome as m_nome, m.posto_id as m_posto, m.ome_id as m_ome, m.data_ingresso as m_data_ingresso,
           m.quadro_sigla as m_quadro, m.nome_guerra as m_guerra, m.numero_funcional as m_nfunc, m.sexo as m_sexo,
           m.orgao_cessao as m_orgao, m.ordem_antiguidade as m_antig, m.ano_ingresso as m_ano,
           m.data_nascimento as m_nasc, m.data_promocao as m_promo
    from l left join militar m on m.matricula = l.matricula
    where l.matricula not in (select matricula from dup)
  ),
  dif as (
    select p.militar_id, d.ordem, d.campo, d.antes, d.depois
    from par p
    cross join lateral (values
      (1, 'posto_id', p.m_posto::text, p.posto_id::text),
      (2, 'quadro_sigla', p.m_quadro, p.quadro_sigla),
      (3, 'ome_id', p.m_ome::text, p.ome_id::text),
      (4, 'ordem_antiguidade', p.m_antig::text, p.ordem_antiguidade::text),
      (5, 'nome', p.m_nome, p.nome),
      (6, 'nome_guerra', p.m_guerra, p.nome_guerra),
      (7, 'numero_funcional', p.m_nfunc, p.numero_funcional),
      (8, 'sexo', p.m_sexo, p.sexo),
      (9, 'orgao_cessao', p.m_orgao, p.orgao_cessao),
      (10, 'data_nascimento', p.m_nasc::text, p.data_nascimento::text),
      (11, 'data_ingresso', p.m_data_ingresso::text, p.data_ingresso::text),
      (12, 'ano_ingresso', p.m_ano::text, case when p.m_data_ingresso is null then p.ano_ingresso::text end),
      (13, 'data_promocao', p.m_promo::text, p.data_promocao::text)
    ) d(ordem, campo, antes, depois)
    where p.militar_id is not null and p.situacao_atual = 'ATIVO'
      and d.campo = any (coalesce(p_presentes, '{}'))
      and (d.depois is not null or d.campo = 'orgao_cessao')
      and d.antes is distinct from d.depois
  ),
  txt as (
    select f.*,
      case f.campo when 'posto_id' then (select sigla from posto_graduacao where id = f.antes::smallint)
                   when 'ome_id' then (select sigla from ome where id = f.antes::int)
                   when 'data_nascimento' then to_char(f.antes::date, 'DD/MM/YYYY')
                   when 'data_ingresso' then to_char(f.antes::date, 'DD/MM/YYYY')
                   when 'data_promocao' then to_char(f.antes::date, 'DD/MM/YYYY')
                   else f.antes end as antes_txt,
      case f.campo when 'posto_id' then (select sigla from posto_graduacao where id = f.depois::smallint)
                   when 'ome_id' then (select sigla from ome where id = f.depois::int)
                   when 'data_nascimento' then to_char(f.depois::date, 'DD/MM/YYYY')
                   when 'data_ingresso' then to_char(f.depois::date, 'DD/MM/YYYY')
                   when 'data_promocao' then to_char(f.depois::date, 'DD/MM/YYYY')
                   else f.depois end as depois_txt
    from dif f
  )
  select jsonb_build_object(
    'total_linhas', (select count(*) from l),
    'iguais', (select count(*) from par p where p.militar_id is not null and p.situacao_atual = 'ATIVO'
                 and not exists (select 1 from dif where dif.militar_id = p.militar_id)),
    'alteracoes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'militar_id', m.id, 'matricula', m.matricula, 'nome', m.nome, 'nome_guerra', m.nome_guerra,
               'posto', pg.sigla, 'ome', o.sigla, 'posto_ordem', pg.ordem, 'antiguidade', m.ordem_antiguidade,
               'campos', (select jsonb_agg(jsonb_build_object('campo', t.campo, 'antes', t.antes, 'depois', t.depois,
                                                               'antes_txt', t.antes_txt, 'depois_txt', t.depois_txt) order by t.ordem)
                          from txt t where t.militar_id = m.id))
             order by o.ordem, o.sigla, pg.ordem, m.ordem_antiguidade nulls last, m.nome)
      from militar m join posto_graduacao pg on pg.id = m.posto_id join ome o on o.id = m.ome_id
      where m.id in (select militar_id from dif)), '[]'),
    'novos', coalesce((
      select jsonb_agg(jsonb_build_object('linha', p.linha, 'matricula', p.matricula, 'nome', p.nome, 'nome_guerra', p.nome_guerra,
               'posto_id', p.posto_id, 'posto', pg.sigla, 'quadro_sigla', p.quadro_sigla, 'ome_id', p.ome_id, 'ome', o.sigla,
               'numero_funcional', p.numero_funcional, 'sexo', p.sexo, 'orgao_cessao', p.orgao_cessao,
               'ordem_antiguidade', p.ordem_antiguidade, 'ano_ingresso', p.ano_ingresso, 'data_nascimento', p.data_nascimento,
               'data_ingresso', p.data_ingresso, 'data_promocao', p.data_promocao,
               'problema', case when not matricula_valida(p.matricula) then 'Matrícula inválida (dígito verificador)'
                                when p.posto_id is null then 'Posto/graduação não reconhecido'
                                when p.ome_id is null then 'OME não reconhecida'
                                when p.nome is null then 'Sem nome' end)
             order by p.linha)
      from par p left join posto_graduacao pg on pg.id = p.posto_id left join ome o on o.id = p.ome_id
      where p.militar_id is null), '[]'),
    'fora_de_servico', coalesce((
      select jsonb_agg(jsonb_build_object('militar_id', p.militar_id, 'matricula', p.matricula, 'nome', p.m_nome,
               'situacao', p.situacao_atual) order by p.linha)
      from par p where p.militar_id is not null and p.situacao_atual <> 'ATIVO'), '[]'),
    'duplicadas', coalesce((select jsonb_agg(matricula order by matricula) from dup), '[]'),
    'ausentes', coalesce((
      select jsonb_agg(jsonb_build_object('militar_id', m.id, 'matricula', m.matricula, 'nome', m.nome,
               'posto', pg.sigla, 'ome', o.sigla) order by o.ordem, o.sigla, pg.ordem, m.nome)
      from militar m join posto_graduacao pg on pg.id = m.posto_id join ome o on o.id = m.ome_id
      where m.situacao = 'ATIVO' and m.matricula not in (select matricula from l)), '[]')
  ) into v;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.peculio_aplicar(p_referencia date, p_documento text, p_alteracoes jsonb, p_novos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a jsonb; c jsonb; n jsonb; v_m militar; v_doc text; v_id uuid; k text;
  v_alt integer := 0; v_transf integer := 0; v_promo integer := 0; v_incl integer := 0; v_campos jsonb := '{}';
  permitidos text[] := array['posto_id', 'quadro_sigla', 'ome_id', 'ordem_antiguidade', 'nome', 'nome_guerra', 'numero_funcional',
                             'sexo', 'orgao_cessao', 'data_nascimento', 'data_ingresso', 'ano_ingresso', 'data_promocao'];
begin
  if not pode_importar_peculio() then
    raise exception 'Importar o pecúlio exige a permissão "Pode importar o pecúlio" (Administração > Usuários).';
  end if;
  if p_referencia is null then raise exception 'Informe a data do pecúlio.'; end if;
  if p_referencia > current_date then raise exception 'A data do pecúlio não pode ser futura.'; end if;
  v_doc := 'Pecúlio de ' || to_char(p_referencia, 'DD/MM/YYYY') || coalesce(' · ' || nullif(trim(coalesce(p_documento, '')), ''), '');
  perform set_config('app.origem', 'peculio', true);

  for a in select * from jsonb_array_elements(coalesce(p_alteracoes, '[]')) loop
    c := coalesce(a->'campos', '{}');
    for k in select jsonb_object_keys(c) loop
      if not (k = any (permitidos)) then raise exception 'Campo % não pode ser atualizado pelo pecúlio.', k; end if;
      v_campos := jsonb_set(v_campos, array[k], to_jsonb(coalesce((v_campos->>k)::int, 0) + 1));
    end loop;
    if c = '{}' then continue; end if;
    select * into v_m from militar where id = (a->>'militar_id')::uuid for update;
    if v_m.id is null then raise exception 'Militar % não encontrado.', a->>'militar_id'; end if;
    if v_m.situacao <> 'ATIVO' then raise exception 'Militar % não está ativo: não foi atualizado.', v_m.matricula; end if;

    -- mudança de OME = transferência registrada (a seção da OME antiga deixa de valer)
    if c ? 'ome_id' and (c->>'ome_id')::int is distinct from v_m.ome_id then
      if not exists (select 1 from ome where id = (c->>'ome_id')::int and ativo) then
        raise exception 'OME % não existe ou está inativa (matrícula %).', c->>'ome_id', v_m.matricula;
      end if;
      perform set_config('app.movimentacao', 'on', true);
      update militar set ome_id = (c->>'ome_id')::int, secao_id = null where id = v_m.id;
      perform set_config('app.movimentacao', '', true);
      insert into movimentacao (militar_id, tipo, ome_origem_id, ome_destino_id, data, documento, observacao, registrado_por)
      values (v_m.id, 'TRANSFERENCIA', v_m.ome_id, (c->>'ome_id')::int, p_referencia, v_doc, 'Atualização pelo pecúlio', auth.uid());
      v_transf := v_transf + 1;
    end if;
    if c ? 'posto_id' and (c->>'posto_id')::smallint is distinct from v_m.posto_id then v_promo := v_promo + 1; end if;

    update militar set
      posto_id          = case when c ? 'posto_id' then (c->>'posto_id')::smallint else posto_id end,
      quadro_sigla      = case when c ? 'quadro_sigla' then nullif(c->>'quadro_sigla', '') else quadro_sigla end,
      -- antiguidade do posto antigo não vale no novo: sem número no pecúlio, fica para o almanaque
      ordem_antiguidade = case when c ? 'ordem_antiguidade' then (c->>'ordem_antiguidade')::int
                               when c ? 'posto_id' and (c->>'posto_id')::smallint is distinct from posto_id then null
                               else ordem_antiguidade end,
      nome              = case when c ? 'nome' then c->>'nome' else nome end,
      nome_guerra       = case when c ? 'nome_guerra' then c->>'nome_guerra' else nome_guerra end,
      numero_funcional  = case when c ? 'numero_funcional' then c->>'numero_funcional' else numero_funcional end,
      sexo              = case when c ? 'sexo' then c->>'sexo' else sexo end,
      orgao_cessao      = case when c ? 'orgao_cessao' then c->>'orgao_cessao' else orgao_cessao end,
      data_nascimento   = case when c ? 'data_nascimento' then (c->>'data_nascimento')::date else data_nascimento end,
      data_ingresso     = case when c ? 'data_ingresso' then (c->>'data_ingresso')::date else data_ingresso end,
      ano_ingresso      = case when c ? 'ano_ingresso' and data_ingresso is null then (c->>'ano_ingresso')::smallint else ano_ingresso end,
      data_promocao     = case when c ? 'data_promocao' then (c->>'data_promocao')::date else data_promocao end
    where id = v_m.id;
    v_alt := v_alt + 1;
  end loop;

  for n in select * from jsonb_array_elements(coalesce(p_novos, '[]')) loop
    if exists (select 1 from militar where matricula = trim(n->>'matricula')) then
      raise exception 'Matrícula % já está cadastrada.', n->>'matricula';
    end if;
    if not matricula_valida(trim(n->>'matricula')) then raise exception 'Matrícula % inválida.', n->>'matricula'; end if;
    if (n->>'posto_id') is null or (n->>'ome_id') is null or coalesce(trim(n->>'nome'), '') = '' then
      raise exception 'Matrícula %: faltam posto, OME ou nome para incluir.', n->>'matricula';
    end if;
    insert into militar (matricula, nome, nome_guerra, posto_id, quadro_sigla, ome_id, situacao, ordem_antiguidade,
                         numero_funcional, sexo, orgao_cessao, data_nascimento, data_ingresso, ano_ingresso, data_promocao)
    values (trim(n->>'matricula'), n->>'nome', nullif(n->>'nome_guerra', ''), (n->>'posto_id')::smallint, nullif(n->>'quadro_sigla', ''),
            (n->>'ome_id')::int, 'ATIVO', (n->>'ordem_antiguidade')::int, nullif(n->>'numero_funcional', ''),
            nullif(n->>'sexo', ''), nullif(n->>'orgao_cessao', ''), (n->>'data_nascimento')::date, (n->>'data_ingresso')::date,
            (n->>'ano_ingresso')::smallint, (n->>'data_promocao')::date)
    returning id into v_id;
    insert into movimentacao (militar_id, tipo, ome_destino_id, data, documento, observacao, registrado_por)
    values (v_id, 'INCLUSAO', (n->>'ome_id')::int, p_referencia, v_doc, 'Incluído pelo pecúlio', auth.uid());
    v_incl := v_incl + 1;
  end loop;

  insert into referencia_importacao (tipo, referencia, documento, resumo)
  values ('PECULIO', p_referencia, nullif(trim(coalesce(p_documento, '')), ''),
          jsonb_build_object('militares_atualizados', v_alt, 'transferencias', v_transf, 'mudancas_de_posto', v_promo,
                             'inclusoes', v_incl, 'campos', v_campos));
  return jsonb_build_object('militares_atualizados', v_alt, 'transferencias', v_transf, 'mudancas_de_posto', v_promo,
                            'inclusoes', v_incl, 'campos', v_campos);
end $function$;

CREATE OR REPLACE FUNCTION public.salvar_dados_saude(p_afastamento uuid, p_natureza natureza_saude, p_cid text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_mil uuid;
begin
  v_mil := militar_do_afastamento(p_afastamento);
  if v_mil is null or not pode_ver_saude() or not pode_editar_militar(v_mil) then
    raise exception 'Sem permissão para dados de saúde.';
  end if;
  if p_natureza is null and nullif(trim(coalesce(p_cid, '')), '') is null then
    delete from afastamento_saude where afastamento_id = p_afastamento;
  else
    insert into afastamento_saude (afastamento_id, natureza, cid)
    values (p_afastamento, p_natureza, nullif(upper(trim(p_cid)), ''))
    on conflict (afastamento_id) do update set natureza = excluded.natureza, cid = excluded.cid;
  end if;
  insert into acesso_sensivel (usuario_id, militar_id, afastamento_id, acao)
  values (auth.uid(), v_mil, p_afastamento, 'GRAVACAO');
end $function$;

CREATE OR REPLACE FUNCTION public.minhas_pendencias(p_ome integer DEFAULT NULL::integer)
 RETURNS TABLE(chave text, gravidade text, titulo text, detalhe text, qtd integer, link text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare
  v_comp date := competencia_atual(); v_prazo date := prazo_entrega(competencia_atual());
  v_ed integer[] := minhas_omes_edicao(); v_global boolean := e_gestao_global(); n integer;
  v_da_ome boolean := not e_gestao_global() or p_ome is not null;   -- visão de uma OME (gestor, ou DGP com uma OME escolhida)
begin
  if p_ome is not null then v_ed := array(select unnest(v_ed) intersect select p_ome); end if;
  if coalesce(array_length(v_ed, 1), 0) = 0 then return; end if;

  -- entrega mensal
  select count(*) into n from ome o
  where o.ativo and o.id = any (v_ed)
    and exists (select 1 from militar m where m.ome_id = o.id and m.situacao = 'ATIVO')
    and not exists (select 1 from entrega_mensal e where e.ome_id = o.id and e.competencia = v_comp);
  if n > 0 then
    return query select 'entrega', case when current_date > v_prazo then 'alta' when v_prazo - current_date <= 5 then 'media' else 'info' end,
      case when v_global and p_ome is null then n || ' OME(s) sem entrega mensal confirmada' else 'Entrega mensal não confirmada' end,
      'Competência ' || to_char(v_comp, 'MM/YYYY') || ' — prazo ' || to_char(v_prazo, 'DD/MM/YYYY'), n, '/entregas';
  end if;

  if v_da_ome then
    -- conferência mensal
    select count(*) into n from militar m
    where m.ome_id = any (v_ed) and m.situacao = 'ATIVO'
      and not exists (select 1 from conferencia c where c.competencia = v_comp and c.militar_id = m.id);
    if n > 0 then
      return query select 'conferencia', case when v_prazo - current_date <= 5 then 'media' else 'info' end,
        n || ' militar(es) ainda não conferido(s)', 'Conferência mensal da competência ' || to_char(v_comp, 'MM/YYYY'), n, '/conferencia';
    end if;
    -- cadastro sem seção
    select count(*) into n from militar m where m.ome_id = any (v_ed) and m.situacao = 'ATIVO' and m.secao_id is null;
    if n > 0 then
      return query select 'sem_secao', 'info', n || ' militar(es) sem seção definida', 'Completar a lotação', n, '/efetivo?secao=-';
    end if;
  end if;

  if v_global then
    -- situações funcionais vencendo em 30 dias
    select count(*) into n from registro_funcional r join militar m on m.id = r.militar_id
    where m.ome_id = any (v_ed) and m.situacao = 'ATIVO' and r.data_fim between current_date and current_date + 30;
    if n > 0 then
      return query select 'situacoes', 'media', n || ' readaptação/horário especial/acumulação vencendo em 30 dias',
        'Providenciar renovação ou encerramento', n, '/relatorios?r=situacoes';
    end if;
    -- LTS em curso há mais de 90 dias
    select count(distinct a.militar_id) into n from afastamento a
    join tipo_afastamento t on t.id = a.tipo_id and t.codigo = 'LTS'
    join militar m on m.id = a.militar_id
    where m.ome_id = any (v_ed) and m.situacao = 'ATIVO' and current_date between a.data_inicio and a.data_fim
      and a.data_inicio <= current_date - 90;
    if n > 0 then
      return query select 'lts_longa', 'media', n || ' militar(es) em LTS há mais de 90 dias',
        'Verificar necessidade de junta / acompanhamento', n, '/afastamentos?tipo=LTS';
    end if;
    -- pedidos antigos das OMEs ainda não tratados
    select count(*) into n from solicitacao s where s.status = 'PENDENTE' and s.tipo = 'DESLIGAMENTO' and s.ome_id = any (v_ed);
    if n > 0 then
      return query select 'solicitacoes', 'alta', n || ' pedido(s) antigo(s) de desligamento aguardando a DGP', 'Atender ou devolver', n, '/desligamentos?aba=pedidos';
    end if;
    if p_ome is null then
      -- competência anterior com prazo vencido e não fechada
      if current_date > prazo_entrega((v_comp - interval '1 month')::date)
         and not exists (select 1 from fechamento_mensal f where f.competencia = (v_comp - interval '1 month')::date) then
        return query select 'fechamento', 'media', 'Competência ' || to_char((v_comp - interval '1 month')::date, 'MM/YYYY') || ' não fechada',
          'Gerar a fotografia do mês em Entrega mensal', 1, '/entregas';
      end if;
      if not exists (select 1 from qod where competencia = v_comp) then
        return query select 'qod', 'info', 'QOD da competência ' || to_char(v_comp, 'MM/YYYY') || ' não lançado',
          case when qod_competencia_vigente(v_comp) is null then 'Nenhum QOD cadastrado' else 'Usando o QOD de ' || to_char(qod_competencia_vigente(v_comp), 'MM/YYYY') end,
          1, '/atualizacao-mensal';
      end if;
    end if;
  end if;
end $function$;

delete from versao_sistema where versao = '1.8';
commit;
notify pgrst, 'reload schema';
select 'Versão 1.8 revertida: banco na 1.7' as resultado;
