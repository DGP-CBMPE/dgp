-- =====================================================================
-- REVERSÃO DA VERSÃO 1.8.1 (volta à 1.8)
-- Apaga o município de residência dos militares, os municípios fora de PE e a tabela de estados;
-- a v_militar volta ao texto da 1.8 (cadastro completo volta a olhar só o endereço).
-- O endereço em texto não é alterado.
-- =====================================================================
set client_min_messages = warning;
begin;
do $$ begin
  if not exists (select 1 from versao_sistema where versao = '1.8.1') then
    raise exception 'A versão 1.8.1 não está aplicada neste banco.';
  end if;
  if exists (select 1 from versao_sistema where versao = '1.9') then
    raise exception 'A versão 1.9 está aplicada: rode antes o supabase/reverter_1_9.sql.';
  end if;
end $$;

delete from catalogo_campo where grupo = 'Contato' and campo in ('Município de residência', 'Distância até o trabalho');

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
          WHERE (((r.data_inicio IS NULL) OR (r.data_inicio <= CURRENT_DATE)) AND ((r.data_fim IS NULL) OR (r.data_fim >= CURRENT_DATE)) AND (r.validacao <> 'RECUSADO'::text))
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
         LIMIT 1) AS comportamento_data,
    m.rg_militar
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

do $$
declare d text := pg_get_functiondef('aplicar_lote'::regproc);
        linha text := E'\n      municipio_residencia = case when x ? ''municipio_residencia'' then nullif(x->>''municipio_residencia'', '''')::integer else municipio_residencia end,';
begin
  if position(linha in d) > 0 then execute replace(d, linha, ''); end if;   -- a planilha da OME volta a não gravar o município
end $$;
drop function if exists municipio_do_endereco(text);
drop function if exists distancia_km(integer, integer);
alter table militar drop column if exists municipio_residencia;

delete from municipio where uf <> 'PE';
alter table municipio drop constraint if exists municipio_uf_nome_key;
alter table municipio add constraint municipio_nome_key unique (nome);
alter table municipio drop constraint if exists municipio_codigo_check;
alter table municipio add constraint municipio_codigo_check check (codigo between 2600000 and 2699999);
alter table municipio drop column if exists latitude, drop column if exists longitude, drop column if exists uf;
comment on table municipio is 'Municípios de Pernambuco (código IBGE), usados no mapa e nas consultas por cidade';
drop table if exists uf;

delete from versao_sistema where versao = '1.8.1';
commit;
notify pgrst, 'reload schema';
select 'Versão 1.8.1 revertida: banco na 1.8' as resultado;
