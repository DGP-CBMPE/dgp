-- =====================================================================
-- REVERSÃO DA VERSÃO 1.9 (volta à 1.8.1)
-- Militares em "saída a confirmar" voltam a ATIVO; a fila de saídas é apagada; funções e a lista de
-- desligados voltam ao texto da 1.8.1. Os desligamentos registrados continuam como estão.
-- Motivos criados na 1.9 que não foram usados são apagados; os usados ficam (com o nome novo).
-- A pergunta "É militar lactante?" é apagada com as respostas.
-- O valor A_CONFIRMAR continua existindo no tipo situacao_militar (o PostgreSQL não remove valores de enum),
-- sem uso.
-- =====================================================================
set client_min_messages = warning;
begin;
do $$ begin
  if not exists (select 1 from versao_sistema where versao = '1.9') then
    raise exception 'A versão 1.9 não está aplicada neste banco.';
  end if;
end $$;

-- militares fora do efetivo por saída não confirmada voltam ao efetivo
select set_config('app.movimentacao', 'on', true);
update militar m set situacao = 'ATIVO', data_situacao = s.data_situacao_anterior
from saida_confirmar s
where s.militar_id = m.id and s.status = 'ABERTA' and m.situacao::text = 'A_CONFIRMAR';
update militar set situacao = 'ATIVO' where situacao::text = 'A_CONFIRMAR';
select set_config('app.movimentacao', '', true);

-- informações adicionais: a pergunta da 1.9 sai com as respostas; a coluna de sexo sai
delete from militar_info_adicional where pergunta_id in (select id from info_adicional_pergunta where pergunta = 'É militar lactante?');
delete from info_adicional_pergunta where pergunta = 'É militar lactante?';
alter table info_adicional_pergunta drop column sexo;
CREATE OR REPLACE FUNCTION public.trg_info_adicional_antes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$;

delete from catalogo_campo where grupo = 'Situação' and campo in ('Categoria do desligamento', 'Saída a confirmar');

drop function if exists saida_informar(uuid, integer, date, text, text);
drop function if exists saida_descartar(uuid, text);
drop function if exists desligamento_corrigir(uuid, integer, date, text, text, text);
drop view if exists v_saida_confirmar;
drop table if exists saida_confirmar;

drop function if exists peculio_aplicar(date, text, jsonb, jsonb, uuid[], uuid[]);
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
                             'sexo', 'orgao_cessao', 'data_nascimento', 'data_ingresso', 'ano_ingresso', 'data_promocao', 'rg_militar'];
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
      data_promocao     = case when c ? 'data_promocao' then (c->>'data_promocao')::date else data_promocao end,
      rg_militar        = case when c ? 'rg_militar' then nullif(c->>'rg_militar', '') else rg_militar end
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
                         numero_funcional, sexo, orgao_cessao, data_nascimento, data_ingresso, ano_ingresso, data_promocao, rg_militar)
    values (trim(n->>'matricula'), n->>'nome', nullif(n->>'nome_guerra', ''), (n->>'posto_id')::smallint, nullif(n->>'quadro_sigla', ''),
            (n->>'ome_id')::int, 'ATIVO', (n->>'ordem_antiguidade')::int, nullif(n->>'numero_funcional', ''),
            nullif(n->>'sexo', ''), nullif(n->>'orgao_cessao', ''), (n->>'data_nascimento')::date, (n->>'data_ingresso')::date,
            (n->>'ano_ingresso')::smallint, (n->>'data_promocao')::date, nullif(n->>'rg_militar', ''))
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
revoke execute on function peculio_aplicar(date, text, jsonb, jsonb) from public, anon;
grant execute on function peculio_aplicar(date, text, jsonb, jsonb) to authenticated, service_role;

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
           nullif(upper(regexp_replace(coalesce(x.rg_militar, ''), '\s', '', 'g')), '') as rg_militar,
           x.ordem_antiguidade, x.ano_ingresso, x.data_nascimento, x.data_ingresso, x.data_promocao
    from jsonb_to_recordset(coalesce(p_linhas, '[]')) as x(linha int, matricula text, posto_id smallint, quadro_sigla text, ome_id int,
         nome text, nome_guerra text, numero_funcional text, sexo text, orgao_cessao text, rg_militar text, ordem_antiguidade int,
         ano_ingresso smallint, data_nascimento date, data_ingresso date, data_promocao date)
    where coalesce(trim(x.matricula), '') <> ''
  ),
  dup as (select matricula from l group by matricula having count(*) > 1),
  rgdup as (select rg_militar from l where rg_militar is not null group by rg_militar having count(*) > 1),
  rgc as (
    select l.matricula, l.rg_militar,
           case when l.rg_militar !~ '^[0-9A-Z./-]{2,20}$' then 'RG fora do formato'
                when l.rg_militar in (select rg_militar from rgdup) then 'RG repetido na planilha'
                when exists (select 1 from militar o2 where o2.rg_militar = l.rg_militar and o2.matricula <> l.matricula)
                  then 'RG já cadastrado para outro militar' end as motivo
    from l where l.rg_militar is not null
  ),
  par as (
    select l.*, m.id as militar_id, m.situacao::text as situacao_atual,
           m.nome as m_nome, m.posto_id as m_posto, m.ome_id as m_ome, m.data_ingresso as m_data_ingresso,
           m.quadro_sigla as m_quadro, m.nome_guerra as m_guerra, m.numero_funcional as m_nfunc, m.sexo as m_sexo,
           m.orgao_cessao as m_orgao, m.ordem_antiguidade as m_antig, m.ano_ingresso as m_ano,
           m.data_nascimento as m_nasc, m.data_promocao as m_promo, m.rg_militar as m_rg,
           case when (select motivo from rgc where rgc.matricula = l.matricula) is null then l.rg_militar end as rg_ok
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
      (13, 'data_promocao', p.m_promo::text, p.data_promocao::text),
      (14, 'rg_militar', p.m_rg, p.rg_ok)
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
               'data_ingresso', p.data_ingresso, 'data_promocao', p.data_promocao, 'rg_militar', p.rg_ok,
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
    'rg_conflitos', coalesce((select jsonb_agg(jsonb_build_object('matricula', matricula, 'rg', rg_militar, 'motivo', motivo)
                                               order by motivo, rg_militar) from rgc where motivo is not null), '[]'),
    'ausentes', coalesce((
      select jsonb_agg(jsonb_build_object('militar_id', m.id, 'matricula', m.matricula, 'nome', m.nome,
               'posto', pg.sigla, 'ome', o.sigla) order by o.ordem, o.sigla, pg.ordem, m.nome)
      from militar m join posto_graduacao pg on pg.id = m.posto_id join ome o on o.id = m.ome_id
      where m.situacao = 'ATIVO' and m.matricula not in (select matricula from l)), '[]')
  ) into v;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.desligar_militar(p_militar uuid, p_motivo integer, p_data date, p_publicacao text, p_processo text, p_observacao text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_ome integer; v_sit situacao_militar; v_mot motivo_desligamento;
begin
  if not e_gestao_global() then raise exception 'Desligamento é registrado somente pela DGP.'; end if;
  select ome_id, situacao into v_ome, v_sit from militar where id = p_militar for update;
  if v_ome is null then raise exception 'Militar não encontrado.'; end if;
  if v_sit <> 'ATIVO' then raise exception 'Militar já está desligado (%).', v_sit; end if;
  select * into v_mot from motivo_desligamento where id = p_motivo;
  if v_mot.id is null then raise exception 'Informe o motivo do desligamento.'; end if;
  if p_data is null then raise exception 'Informe a data do desligamento.'; end if;
  if coalesce(trim(p_publicacao), '') = '' and coalesce(trim(p_processo), '') = '' then
    raise exception 'Informe a publicação (BG/DOE) ou o processo SEI.';
  end if;

  -- férias: canceladas a partir da data; a que estiver em gozo é interrompida (art. 10, IV)
  perform set_config('app.ferias', 'on', true);
  update ferias_periodo set situacao = 'CANCELADA', observacao = concat_ws(' · ', observacao, 'Cancelada pelo desligamento'), atualizado_em = now()
   where militar_id = p_militar and situacao in ('PROPOSTA', 'PROGRAMADA') and data_inicio >= p_data;
  update ferias_periodo set situacao = 'INTERROMPIDA', dias_gozados = p_data - data_inicio,
         observacao = concat_ws(' · ', observacao, 'Interrompida pelo desligamento'), atualizado_em = now()
   where militar_id = p_militar and situacao = 'PROGRAMADA' and data_inicio < p_data and data_fim >= p_data;
  -- encerra afastamentos e situações funcionais em aberto na data do desligamento
  delete from afastamento where militar_id = p_militar and data_inicio >= p_data;
  update afastamento set dias = (p_data - data_inicio)
   where militar_id = p_militar and data_inicio < p_data and data_fim >= p_data;
  update registro_funcional set data_fim = p_data - 1
   where militar_id = p_militar and (data_fim is null or data_fim >= p_data)
     and (data_inicio is null or data_inicio < p_data);

  perform set_config('app.movimentacao', 'on', true);
  update militar set situacao = v_mot.situacao, data_situacao = p_data,
                     motivo_desligamento_id = v_mot.id,
                     publicacao_desligamento = nullif(trim(p_publicacao), ''),
                     documento_situacao = nullif(trim(p_processo), '')
  where id = p_militar;
  perform set_config('app.movimentacao', '', true);

  insert into movimentacao (militar_id, tipo, ome_origem_id, situacao_nova, data, documento, observacao, registrado_por)
  values (p_militar, 'DESLIGAMENTO', v_ome, v_mot.situacao, p_data,
          coalesce(nullif(trim(p_publicacao), ''), trim(p_processo)),
          v_mot.nome || coalesce(' — ' || nullif(trim(p_observacao), ''), ''), auth.uid());
end $function$;

CREATE OR REPLACE FUNCTION public.reincluir_militar(p_militar uuid, p_ome integer, p_secao integer, p_data date, p_documento text, p_observacao text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_ome integer;
begin
  if not e_gestao_global() then raise exception 'Reinclusão é feita pela DGP.'; end if;
  if coalesce(trim(p_documento), '') = '' then raise exception 'Informe o documento da reinclusão.'; end if;
  select ome_id into v_ome from militar where id = p_militar for update;
  perform set_config('app.movimentacao', 'on', true);
  update militar set situacao = 'ATIVO', ome_id = p_ome, secao_id = p_secao,
                     data_situacao = coalesce(p_data, current_date), documento_situacao = p_documento,
                     motivo_desligamento_id = null, publicacao_desligamento = null
  where id = p_militar;
  perform set_config('app.movimentacao', '', true);
  insert into movimentacao (militar_id, tipo, ome_origem_id, ome_destino_id, secao_destino_id, situacao_nova, data, documento, observacao, registrado_por)
  values (p_militar, 'REINCLUSAO', v_ome, p_ome, p_secao, 'ATIVO', coalesce(p_data, current_date), p_documento, p_observacao, auth.uid());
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
    -- situações funcionais recusadas pela DGP
    if not v_global then
      select count(*) into n from registro_funcional r join militar m on m.id = r.militar_id
      where m.ome_id = any (v_ed) and m.situacao = 'ATIVO' and r.validacao = 'RECUSADO';
      if n > 0 then
        return query select 'situacoes_recusadas', 'media', n || ' situação(ões) funcional(is) recusada(s) pela DGP',
          'Ver o motivo e corrigir ou excluir', n, '/admin?aba=validacoes';
      end if;
    end if;
  end if;

  if v_global then
    -- situações funcionais informadas pelas OMEs aguardando validação
    select count(*) into n from registro_funcional r join militar m on m.id = r.militar_id
    where m.ome_id = any (v_ed) and r.validacao = 'PENDENTE';
    if n > 0 then
      return query select 'situacoes_validar', 'media', n || ' situação(ões) funcional(is) informada(s) pelas OMEs',
        'Validar ou recusar', n, '/admin?aba=validacoes';
    end if;
    -- situações funcionais vencendo em 30 dias
    select count(*) into n from registro_funcional r join militar m on m.id = r.militar_id
    where m.ome_id = any (v_ed) and m.situacao = 'ATIVO' and r.data_fim between current_date and current_date + 30 and r.validacao <> 'RECUSADO';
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

drop view v_desligamento;
create view v_desligamento with (security_invoker = on) as
 SELECT m.id AS militar_id,
    m.matricula,
    m.nome,
    TRIM(BOTH FROM (pg.sigla || COALESCE((' '::text || m.quadro_sigla), ''::text))) AS posto_completo,
    pg.ordem AS posto_ordem,
    m.ome_id,
    o.sigla AS ome_sigla,
    m.situacao,
    m.data_situacao,
    md.nome AS motivo,
    m.publicacao_desligamento,
    m.documento_situacao AS processo_sei
   FROM (((militar m
     JOIN posto_graduacao pg ON ((pg.id = m.posto_id)))
     JOIN ome o ON ((o.id = m.ome_id)))
     LEFT JOIN motivo_desligamento md ON ((md.id = m.motivo_desligamento_id)))
  WHERE (m.situacao <> 'ATIVO'::situacao_militar);
revoke all on v_desligamento from anon;
grant select on v_desligamento to authenticated;

-- motivos
delete from motivo_desligamento md
where md.nome in ('Demissão a pedido (oficial)', 'Licenciamento a pedido (praça)', 'Demissão ex officio', 'Licenciamento ex officio',
                  'Anulação de inclusão', 'Perda do posto e da patente', 'Deserção', 'Extravio')
  and not exists (select 1 from militar m where m.motivo_desligamento_id = md.id)
  and not exists (select 1 from solicitacao s where (s.dados->>'motivo_id') = md.id::text);
update motivo_desligamento set nome = 'Reserva remunerada de ofício' where nome = 'Reserva remunerada ex officio';
update motivo_desligamento set nome = 'Exclusão' where nome = 'Exclusão a bem da disciplina';
update motivo_desligamento set ativo = true where nome in ('Exoneração', 'Demissão', 'Licenciamento');
update motivo_desligamento set ordem = case nome
  when 'Reserva remunerada a pedido' then 1 when 'Reserva remunerada de ofício' then 2 when 'Reforma' then 3
  when 'Falecimento' then 4 when 'Exoneração' then 5 when 'Demissão' then 6 when 'Licenciamento' then 7
  when 'Exclusão' then 8 when 'Outro' then 99 else ordem end;
alter table motivo_desligamento drop column categoria;

delete from versao_sistema where versao = '1.9';
commit;
notify pgrst, 'reload schema';
select 'Versão 1.9 revertida' as resultado;
