-- =====================================================================
-- REVERSÃO DA VERSÃO 1.7 (volta à 1.6)
-- Não apaga dados: alterações feitas pelo pecúlio e movimentações geradas ficam;
-- reprogramações EXCEPCIONAL passam a constar como INTERRUPCAO; a permissão de importar o pecúlio some.
-- As funções alteradas voltam exatamente ao texto da 1.6.
-- =====================================================================
set client_min_messages = warning;
begin;
do $$ begin
  if not exists (select 1 from versao_sistema where versao = '1.7') then
    raise exception 'A versão 1.7 não está aplicada neste banco.';
  end if;
  if exists (select 1 from versao_sistema where versao = '1.8') then
    raise exception 'A versão 1.8 está aplicada: rode antes o reverter_1_8.sql.';
  end if;
end $$;

drop function if exists peculio_comparar(jsonb, text[]);
drop function if exists peculio_aplicar(date, text, jsonb, jsonb);
drop function if exists pode_importar_peculio();
drop function if exists ferias_informar_publicacao(text, uuid[], uuid);
drop function if exists aniversariantes(integer, integer);

update ferias_reprogramacao set tipo = 'INTERRUPCAO' where tipo = 'EXCEPCIONAL';
alter table ferias_reprogramacao drop constraint if exists ferias_reprogramacao_tipo_check;
alter table ferias_reprogramacao add constraint ferias_reprogramacao_tipo_check
  check (tipo in ('A_PEDIDO', 'DE_OFICIO', 'OBRIGATORIA', 'INTERRUPCAO'));

-- registros de importação do pecúlio ficam guardados (a regra volta valendo só para registros novos)
alter table referencia_importacao drop constraint if exists referencia_importacao_tipo_check;
alter table referencia_importacao add constraint referencia_importacao_tipo_check
  check (tipo in ('QOD', 'ALMANAQUE', 'PAF')) not valid;

-- meu_contexto: como na 1.6
CREATE OR REPLACE FUNCTION public.meu_contexto()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object(
    'id', p.id, 'email', p.email, 'nome', p.nome, 'posto', p.posto, 'matricula', p.matricula,
    'papel', p.papel, 'ativo', p.ativo, 'pode_ver_saude', (p.pode_ver_saude or p.papel = 'ADMIN'),
    'deve_trocar_senha', p.deve_trocar_senha,
    'termo_pendente', case when (select max(versao) from termo_uso) is null then null
                           when exists (select 1 from termo_aceite a where a.perfil_id = p.id
                                        and a.versao = (select max(versao) from termo_uso)) then null
                           else (select max(versao) from termo_uso) end,
    'omes', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'sigla', o.sigla) order by o.ordem, o.sigla)
      from ome o
      where o.ativo and (p.papel in ('ADMIN','DGP','LEITOR_GERAL')
             or o.id = any (omes_com_subordinadas(array(select po.ome_id from perfil_ome po where po.perfil_id = p.id))))
    ), '[]'::jsonb)
  )
  from perfil p where p.id = auth.uid()
$function$;

-- ferias_verificar: como na 1.6
CREATE OR REPLACE FUNCTION public.ferias_verificar(p_militar uuid, p_civil uuid, p_exercicio smallint, p_novos jsonb, p_ignorar uuid[] DEFAULT '{}'::uuid[], p_tipo text DEFAULT 'PAF'::text, p_requerimento date DEFAULT NULL::date, p_parcial jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r jsonb := '[]'; v_ome integer; v_ensino boolean; v_tipo_ome text; v_sit text; v_ing date; v_ano_ing smallint;
  v_ini_jan date := make_date(p_exercicio, 12, 1); v_fim_jan date := make_date(p_exercicio + 1, 12, 31);
  n jsonb; v_i date; v_d integer; v_f date; v_total integer := 0; v_dias integer[] := '{}';
  v_mes date; v_min_novo date; v_efetivo integer; v_lim integer; v_ocup integer; v_txt text; q record; v_min_antigo date;
  v_pessoa uuid := coalesce(p_militar, p_civil);
begin
  v_ome := ferias_ome_pessoa(p_militar, p_civil);
  if v_ome is null then
    return jsonb_build_array(jsonb_build_object('codigo', 'pessoa', 'nivel', 'bloqueio', 'msg', 'Militar ou servidor não encontrado.'));
  end if;
  select orgao_ensino, tipo into v_ensino, v_tipo_ome from ome where id = v_ome;
  if p_militar is not null then
    select situacao::text, data_ingresso, ano_ingresso into v_sit, v_ing, v_ano_ing from militar where id = p_militar;
    if v_sit <> 'ATIVO' then
      r := r || jsonb_build_object('codigo', 'situacao', 'nivel', 'bloqueio', 'msg', 'Militar não está ativo.');
    end if;
    if v_tipo_ome = 'ADIDOS' then
      r := r || jsonb_build_object('codigo', 'adido', 'nivel', 'info',
        'msg', 'Militar à disposição de outro órgão: o período deve ser definido com consulta prévia ao órgão (art. 2º, III).');
    end if;
  end if;
  if not exists (select 1 from ferias_exercicio where ano = p_exercicio) then
    return r || jsonb_build_object('codigo', 'exercicio', 'nivel', 'bloqueio', 'msg', 'Exercício ' || p_exercicio || ' não foi aberto pela DGP.');
  end if;

  -- dias já programados no exercício (fora os que deixam de valer)
  select coalesce(sum(case when f.id = (p_parcial->>'id')::uuid then (p_parcial->>'dias')::int
                           when f.situacao = 'INTERROMPIDA' then coalesce(f.dias_gozados, 0) else f.dias end), 0),
         coalesce(array_agg(case when f.id = (p_parcial->>'id')::uuid then (p_parcial->>'dias')::int
                                 when f.situacao = 'INTERROMPIDA' then coalesce(f.dias_gozados, 0) else f.dias end), '{}')
    into v_total, v_dias
  from ferias_periodo f
  where coalesce(f.militar_id, f.civil_id) = v_pessoa and f.exercicio = p_exercicio
    and f.situacao in ('PROPOSTA', 'PROGRAMADA', 'INTERROMPIDA') and not (f.id = any (coalesce(p_ignorar, '{}')));

  for n in select * from jsonb_array_elements(coalesce(p_novos, '[]')) loop
    v_i := (n->>'inicio')::date; v_d := (n->>'dias')::int; v_f := v_i + v_d - 1;
    v_total := v_total + v_d; v_dias := v_dias || v_d;
    v_txt := to_char(v_i, 'DD/MM/YYYY') || ' (' || v_d || ' dias)';
    if extract(day from v_i) not in (1, 16) then
      r := r || jsonb_build_object('codigo', 'dia_inicio', 'nivel', 'bloqueio',
        'msg', v_txt || ': as férias começam sempre no dia 1º ou 16 (art. 2º, II).');
    end if;
    if v_d not in (15, 30) then
      r := r || jsonb_build_object('codigo', 'dias', 'nivel', 'bloqueio',
        'msg', v_txt || ': o período deve ser de 30 dias ou de 15 dias (art. 2º, II).');
    end if;
    if v_i < v_ini_jan or v_f > v_fim_jan then
      r := r || jsonb_build_object('codigo', 'janela', 'nivel', 'bloqueio',
        'msg', v_txt || ': fora do período de gozo do exercício ' || p_exercicio || ' (01/12/' || p_exercicio || ' a 31/12/' || (p_exercicio + 1)
               || ', art. 1º). Acumulação só nos casos do art. 10 (art. 6º).');
    end if;
    -- sobreposição com outras férias da mesma pessoa (qualquer exercício)
    if exists (select 1 from ferias_periodo f where coalesce(f.militar_id, f.civil_id) = v_pessoa
               and f.situacao in ('PROPOSTA', 'PROGRAMADA') and not (f.id = any (coalesce(p_ignorar, '{}')))
               and f.id is distinct from (p_parcial->>'id')::uuid
               and f.data_inicio <= v_f and f.data_fim >= v_i) then
      r := r || jsonb_build_object('codigo', 'sobreposicao', 'nivel', 'bloqueio', 'msg', v_txt || ': coincide com outras férias já programadas.');
    end if;
    -- períodos restritos pela DGP (art. 12)
    for q in select * from ferias_restricao x where x.inicio <= v_f and x.fim >= v_i loop
      r := r || jsonb_build_object('codigo', 'restricao', 'nivel', 'bloqueio',
        'msg', v_txt || ': período restrito pela DGP (' || q.motivo || ', ' || to_char(q.inicio, 'DD/MM') || ' a ' || to_char(q.fim, 'DD/MM/YYYY') || ', art. 12).');
    end loop;
    -- outros afastamentos (art. 11, I, b)
    if p_militar is not null then
      for q in select t.nome, a.data_inicio, a.data_fim from afastamento a join tipo_afastamento t on t.id = a.tipo_id
               where a.militar_id = p_militar and t.codigo <> 'FERIAS' and a.data_inicio <= v_f and a.data_fim >= v_i loop
        r := r || jsonb_build_object('codigo', 'afastamento', 'nivel', 'alerta',
          'msg', v_txt || ': coincide com ' || q.nome || ' (' || to_char(q.data_inicio, 'DD/MM/YYYY') || ' a ' || to_char(q.data_fim, 'DD/MM/YYYY')
                 || '). Se já estiver afastado no 1º dia, a reprogramação é obrigatória (art. 11, I, b).');
      end loop;
      -- 12 meses de serviço (art. 2º, I)
      if coalesce(v_ing, case when v_ano_ing is not null then make_date(v_ano_ing, 1, 1) end) is not null
         and v_i < (coalesce(v_ing, make_date(v_ano_ing, 1, 1)) + interval '12 months')::date then
        r := r || jsonb_build_object('codigo', 'direito', 'nivel', 'alerta',
          'msg', v_txt || ': o militar ainda não terá 12 meses de serviço' || case when v_ing is null then ' (pela data de ingresso, só o ano é conhecido)' else '' end || ' (art. 2º, I).');
      end if;
    end if;
    -- limite de 10% da OME por mês (art. 5º e art. 14, § 2º)
    if not v_ensino then
      select (select count(*) from militar m where m.ome_id = v_ome and m.situacao = 'ATIVO')
           + (select count(*) from servidor_civil c where c.ome_id = v_ome and c.ativo) into v_efetivo;
      v_lim := greatest(1, floor(v_efetivo * 0.10)::int);
      v_mes := date_trunc('month', v_i)::date;
      while v_mes <= v_f loop
        select count(distinct coalesce(f.militar_id, f.civil_id)) into v_ocup
        from ferias_periodo f
        left join militar m on m.id = f.militar_id left join servidor_civil c on c.id = f.civil_id
        where coalesce(m.ome_id, c.ome_id) = v_ome and f.situacao in ('PROPOSTA', 'PROGRAMADA')
          and coalesce(f.militar_id, f.civil_id) <> v_pessoa
          and not (f.id = any (coalesce(p_ignorar, '{}')))
          and f.data_inicio <= (v_mes + interval '1 month - 1 day')::date and f.data_fim >= v_mes;
        if v_ocup + 1 > v_lim then
          r := r || jsonb_build_object('codigo', 'limite_10', 'nivel', 'bloqueio',
            'msg', to_char(v_mes, 'MM/YYYY') || ': a OME passaria a ter ' || (v_ocup + 1) || ' de ' || v_efetivo
                   || ' em férias no mês (limite de 10% = ' || v_lim || ', art. 5º).');
        end if;
        v_mes := (v_mes + interval '1 month')::date;
      end loop;
    end if;
    v_min_novo := least(coalesce(v_min_novo, v_i), v_i);
    -- abono (art. 7º)
    if p_tipo <> 'PAF' and v_i - current_date < 60 then
      r := r || jsonb_build_object('codigo', 'abono', 'nivel', 'info',
        'msg', v_txt || ': menos de 60 dias de antecedência; o abono pode ser pago no mês seguinte ao gozo (art. 7º, parágrafo único).');
    end if;
  end loop;

  -- antecedência de 60 dias para reprogramação facultativa (art. 11, II)
  if p_tipo in ('A_PEDIDO', 'DE_OFICIO') then
    select min(f.data_inicio) into v_min_antigo from ferias_periodo f where f.id = any (coalesce(p_ignorar, '{}'));
    if p_requerimento is null then
      r := r || jsonb_build_object('codigo', 'antecedencia', 'nivel', 'bloqueio', 'msg', 'Informe a data do requerimento (ou da comunicação de ofício).');
    elsif least(coalesce(v_min_antigo, v_min_novo), coalesce(v_min_novo, v_min_antigo)) - p_requerimento < 60 then
      r := r || jsonb_build_object('codigo', 'antecedencia', 'nivel', 'bloqueio',
        'msg', 'Requerimento em ' || to_char(p_requerimento, 'DD/MM/YYYY') || ': menos de 60 dias antes de '
          || to_char(least(coalesce(v_min_antigo, v_min_novo), coalesce(v_min_novo, v_min_antigo)), 'DD/MM/YYYY')
          || case when v_min_antigo is not null and v_min_antigo <= coalesce(v_min_novo, v_min_antigo) then ', início das férias que seriam reprogramadas' else ', início do novo período' end
          || ' (art. 11, II).');
    end if;
  end if;

  if v_total > 30 then
    r := r || jsonb_build_object('codigo', 'total', 'nivel', 'bloqueio', 'msg', 'O exercício ficaria com ' || v_total || ' dias (máximo de 30).');
  end if;
  if jsonb_array_length(coalesce(p_novos, '[]')) > 0 and p_parcial is null and v_total <= 30
     and not exists (select 1 from jsonb_array_elements(r) e where e->>'codigo' in ('dias', 'total')) then
    if v_total < 30 then
      r := r || jsonb_build_object('codigo', 'composicao', 'nivel', 'alerta',
        'msg', 'O exercício soma ' || v_total || ' dias: faltam ' || (30 - v_total) || ' para completar os 30 (art. 2º, II).');
    elsif not (cardinality(v_dias) = 1 or (cardinality(v_dias) = 2 and v_dias <@ array[15])) then
      r := r || jsonb_build_object('codigo', 'composicao', 'nivel', 'alerta',
        'msg', 'O exercício deve ter um período de 30 dias ou dois de 15 (art. 2º, II).');
    end if;
  end if;
  -- acúmulo (art. 6º): exercícios anteriores com saldo e prazo vencido
  if exists (select 1 from ferias_exercicio e where e.ano < p_exercicio and make_date(e.ano + 1, 12, 31) < current_date
             and e.ano >= p_exercicio - 2
             and coalesce((select sum(case when f.situacao = 'INTERROMPIDA' then coalesce(f.dias_gozados, 0) else f.dias end)
                           from ferias_periodo f where coalesce(f.militar_id, f.civil_id) = v_pessoa and f.exercicio = e.ano
                             and f.situacao in ('PROGRAMADA', 'INTERROMPIDA')), 0) < 30
             and exists (select 1 from ferias_periodo f where coalesce(f.militar_id, f.civil_id) = v_pessoa and f.exercicio = e.ano)) then
    r := r || jsonb_build_object('codigo', 'acumulo', 'nivel', 'alerta',
      'msg', 'Há exercício anterior com saldo e prazo vencido. Acumulação só nos casos do art. 10, até 2 períodos, justificada (art. 6º).');
  end if;
  return r;
end $function$;

-- ferias_reprogramar: como na 1.6
CREATE OR REPLACE FUNCTION public.ferias_reprogramar(p_militar uuid, p_civil uuid, p_exercicio smallint, p_tipo text, p_motivo text, p_requerimento date, p_processo text, p_publicacao_ome text, p_cancelar uuid[], p_novos jsonb, p_interromper uuid DEFAULT NULL::uuid, p_interrupcao_em date DEFAULT NULL::date, p_excecao text DEFAULT NULL::text, p_observacao text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_ome integer; v_ver jsonb; v_id uuid; v_parcial jsonb; v_int ferias_periodo; v_gozados integer; v_novos_dias integer;
begin
  v_ome := ferias_ome_pessoa(p_militar, p_civil);
  if v_ome is null or not e_gestao_global() then raise exception 'Férias são lançadas e alteradas somente pela DGP.'; end if;
  if p_tipo not in ('A_PEDIDO', 'DE_OFICIO', 'OBRIGATORIA', 'INTERRUPCAO') then raise exception 'Tipo de reprogramação inválido.'; end if;
  if coalesce(trim(p_processo), '') = '' then raise exception 'Informe o processo SEI da reprogramação.'; end if;
  if p_tipo in ('OBRIGATORIA', 'INTERRUPCAO') and coalesce(trim(p_motivo), '') = '' then
    raise exception 'Informe o motivo (art. 10 ou militar já afastado no 1º dia, art. 11, I).';
  end if;
  if not exists (select 1 from ferias_exercicio where ano = p_exercicio and situacao = 'PUBLICADO') then
    raise exception 'O PAF % ainda não foi publicado: altere a proposta.', p_exercicio;
  end if;
  if exists (select 1 from ferias_reprogramacao where coalesce(militar_id, civil_id) = coalesce(p_militar, p_civil)
             and exercicio = p_exercicio and status = 'AGUARDANDO_DGP') then
    raise exception 'Já existe reprogramação deste exercício aguardando a DGP.';
  end if;
  if exists (select 1 from ferias_periodo where id = any (coalesce(p_cancelar, '{}'))
             and (coalesce(militar_id, civil_id) <> coalesce(p_militar, p_civil) or exercicio <> p_exercicio
                  or situacao <> 'PROGRAMADA' or data_inicio <= current_date)) then
    raise exception 'Só podem ser reprogramados períodos programados deste exercício que ainda não começaram.';
  end if;
  if p_tipo = 'INTERRUPCAO' then
    select * into v_int from ferias_periodo where id = p_interromper;
    if v_int.id is null or coalesce(v_int.militar_id, v_int.civil_id) <> coalesce(p_militar, p_civil) or v_int.situacao <> 'PROGRAMADA' then
      raise exception 'Escolha o período de férias a interromper.';
    end if;
    if p_interrupcao_em is null or p_interrupcao_em < v_int.data_inicio or p_interrupcao_em > v_int.data_fim then
      raise exception 'A data da interrupção deve estar dentro do período em gozo.';
    end if;
    v_gozados := p_interrupcao_em - v_int.data_inicio;
    select coalesce(sum((e->>'dias')::int), 0) into v_novos_dias from jsonb_array_elements(coalesce(p_novos, '[]')) e;
    if v_novos_dias < v_int.dias - v_gozados then
      raise exception 'Informe o período futuro para os % dias restantes (art. 11, § 5º).', v_int.dias - v_gozados;
    end if;
    v_parcial := jsonb_build_object('id', v_int.id, 'dias', v_gozados);
  end if;
  v_ver := ferias_verificar(p_militar, p_civil, p_exercicio, p_novos, coalesce(p_cancelar, '{}'), p_tipo, p_requerimento, v_parcial);
  -- na interrupção, as regras de dia 1º/16 e de 15/30 dias não se aplicam ao restante
  if p_tipo = 'INTERRUPCAO' then
    v_ver := coalesce((select jsonb_agg(e) from jsonb_array_elements(v_ver) e where e->>'codigo' not in ('dia_inicio', 'dias', 'composicao')), '[]');
  end if;
  if ferias_bloqueios(v_ver) > 0 and coalesce(trim(p_excecao), '') = '' then
    raise exception 'Reprogramação fora das regras da Portaria 312: %. Para pedir exceção ao Diretor da DGP, informe a justificativa.',
      (select string_agg(e->>'msg', ' | ') from jsonb_array_elements(v_ver) e where e->>'nivel' = 'bloqueio');
  end if;
  insert into ferias_reprogramacao (exercicio, militar_id, civil_id, ome_id, tipo, motivo, requerimento_em, processo_sei,
         publicacao_ome, cancelar, interromper, interrupcao_em, novos, excecao, verificacoes, observacao)
  values (p_exercicio, p_militar, p_civil, v_ome, p_tipo, nullif(trim(coalesce(p_motivo, '')), ''), p_requerimento, trim(p_processo),
          nullif(trim(coalesce(p_publicacao_ome, '')), ''), coalesce(p_cancelar, '{}'), p_interromper, p_interrupcao_em,
          coalesce(p_novos, '[]'), case when ferias_bloqueios(v_ver) > 0 then trim(p_excecao) end, v_ver,
          nullif(trim(coalesce(p_observacao, '')), ''))
  returning id into v_id;
  return v_id;
end $function$;

-- ferias_decidir_reprogramacao: como na 1.6
CREATE OR REPLACE FUNCTION public.ferias_decidir_reprogramacao(p_id uuid, p_acao text, p_publicacao text DEFAULT NULL::text, p_resposta text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s ferias_reprogramacao; v_ver jsonb; v_parcial jsonb; v_int ferias_periodo; n jsonb;
begin
  select * into s from ferias_reprogramacao where id = p_id for update;
  if s.id is null then raise exception 'Reprogramação não encontrada.'; end if;
  if s.status <> 'AGUARDANDO_DGP' then raise exception 'Esta reprogramação já foi decidida.'; end if;
  if p_acao = 'CANCELAR' then
    if not e_gestao_global() then raise exception 'Somente a DGP trata reprogramações.'; end if;
    update ferias_reprogramacao set status = 'CANCELADA', decidido_por = auth.uid(), decidido_em = now(), resposta = p_resposta where id = p_id;
    return;
  end if;
  if not e_gestao_global() then raise exception 'Somente a DGP homologa reprogramações (art. 13, II).'; end if;
  if p_acao = 'DEVOLVER' then
    if coalesce(trim(p_resposta), '') = '' then raise exception 'Informe o que a OME deve corrigir (art. 13, parágrafo único).'; end if;
    update ferias_reprogramacao set status = 'DEVOLVIDA', decidido_por = auth.uid(), decidido_em = now(), resposta = p_resposta where id = p_id;
    return;
  end if;
  if p_acao <> 'HOMOLOGAR' then raise exception 'Ação inválida.'; end if;
  if coalesce(trim(p_publicacao), '') = '' then raise exception 'Informe a publicação da homologação (BGE nº).'; end if;
  -- confere de novo: a situação pode ter mudado desde o pedido
  if exists (select 1 from ferias_periodo where id = any (s.cancelar) and situacao <> 'PROGRAMADA') then
    raise exception 'Um dos períodos a reprogramar mudou desde o pedido. Devolva à OME para refazer.';
  end if;
  if s.tipo = 'INTERRUPCAO' then
    select * into v_int from ferias_periodo where id = s.interromper;
    v_parcial := jsonb_build_object('id', v_int.id, 'dias', s.interrupcao_em - v_int.data_inicio);
  end if;
  v_ver := ferias_verificar(s.militar_id, s.civil_id, s.exercicio, s.novos, s.cancelar, 'HOMOLOGACAO', s.requerimento_em, v_parcial);
  if s.tipo = 'INTERRUPCAO' then
    v_ver := coalesce((select jsonb_agg(e) from jsonb_array_elements(v_ver) e where e->>'codigo' not in ('dia_inicio', 'dias', 'composicao')), '[]');
  end if;
  if ferias_bloqueios(v_ver) > 0 and s.excecao is null then
    raise exception 'A reprogramação deixou de atender à Portaria 312: %',
      (select string_agg(e->>'msg', ' | ') from jsonb_array_elements(v_ver) e where e->>'nivel' = 'bloqueio');
  end if;
  perform set_config('app.ferias', 'on', true);
  perform set_config('app.origem', 'ferias', true);
  update ferias_periodo set situacao = 'CANCELADA', reprogramacao_id = s.id, atualizado_em = now() where id = any (s.cancelar);
  if s.tipo = 'INTERRUPCAO' then
    update ferias_periodo set situacao = 'INTERROMPIDA', dias_gozados = s.interrupcao_em - data_inicio,
           reprogramacao_id = s.id, observacao = concat_ws(' · ', observacao, 'Interrompida em ' || to_char(s.interrupcao_em, 'DD/MM/YYYY') || ': ' || s.motivo),
           atualizado_em = now()
     where id = s.interromper;
  end if;
  for n in select * from jsonb_array_elements(s.novos) loop
    insert into ferias_periodo (exercicio, militar_id, civil_id, data_inicio, dias, situacao, origem, excecao,
                                excecao_aprovada_por, excecao_aprovada_em, processo_sei, publicacao, reprogramacao_id)
    values (s.exercicio, s.militar_id, s.civil_id, (n->>'inicio')::date, (n->>'dias')::int, 'PROGRAMADA', 'REPROGRAMACAO',
            s.excecao, case when s.excecao is not null then auth.uid() end, case when s.excecao is not null then now() end,
            s.processo_sei, trim(p_publicacao), s.id);
  end loop;
  update ferias_reprogramacao set status = 'HOMOLOGADA', decidido_por = auth.uid(), decidido_em = now(),
         publicacao_dgp = trim(p_publicacao), resposta = p_resposta, verificacoes = v_ver
   where id = p_id;
end $function$;

-- ferias_reprogramar_homologar: como na 1.6
CREATE OR REPLACE FUNCTION public.ferias_reprogramar_homologar(p_militar uuid, p_civil uuid, p_exercicio smallint, p_tipo text, p_motivo text, p_requerimento date, p_processo text, p_publicacao_ome text, p_cancelar uuid[], p_novos jsonb, p_publicacao_dgp text, p_interromper uuid DEFAULT NULL::uuid, p_interrupcao_em date DEFAULT NULL::date, p_excecao text DEFAULT NULL::text, p_observacao text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_id uuid;
begin
  if not e_gestao_global() then raise exception 'Somente a DGP homologa reprogramações (art. 13, II).'; end if;
  if coalesce(trim(p_publicacao_dgp), '') = '' then raise exception 'Informe a publicação da homologação (BGE nº).'; end if;
  v_id := ferias_reprogramar(p_militar, p_civil, p_exercicio, p_tipo, p_motivo, p_requerimento, p_processo, p_publicacao_ome,
                             p_cancelar, p_novos, p_interromper, p_interrupcao_em, p_excecao, p_observacao);
  perform ferias_decidir_reprogramacao(v_id, 'HOMOLOGAR', p_publicacao_dgp, null);
  return v_id;
end $function$;

-- ferias_incluir: como na 1.6
CREATE OR REPLACE FUNCTION public.ferias_incluir(p_militar uuid, p_civil uuid, p_exercicio smallint, p_periodos jsonb, p_publicacao text DEFAULT NULL::text, p_processo text DEFAULT NULL::text, p_excecao text DEFAULT NULL::text, p_observacao text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_ome integer; v_ex ferias_exercicio; v_ver jsonb; n jsonb; v_bloq integer;
begin
  if not e_gestao_global() then raise exception 'Férias são lançadas e alteradas somente pela DGP.'; end if;
  v_ome := ferias_ome_pessoa(p_militar, p_civil);
  if v_ome is null then raise exception 'Militar ou servidor não encontrado.'; end if;
  select * into v_ex from ferias_exercicio where ano = p_exercicio;
  if v_ex.ano is null then raise exception 'O exercício % do PAF não foi aberto. Abra-o em "Exercícios e regras".', p_exercicio; end if;
  if jsonb_array_length(coalesce(p_periodos, '[]')) = 0 then raise exception 'Informe ao menos um período.'; end if;
  if v_ex.situacao = 'PUBLICADO' and coalesce(trim(p_publicacao), '') = '' and coalesce(trim(p_processo), '') = '' then
    raise exception 'PAF % já publicado: informe a publicação (BGE/Nota) ou o processo SEI da inclusão.', p_exercicio;
  end if;
  v_ver := ferias_verificar(p_militar, p_civil, p_exercicio, p_periodos, '{}', 'INCLUSAO');
  v_bloq := ferias_bloqueios(v_ver);
  if v_bloq > 0 and coalesce(trim(p_excecao), '') = '' then
    raise exception 'Período fora das regras da Portaria 312: %. Para lançar mesmo assim, informe a justificativa da exceção.',
      (select string_agg(e->>'msg', ' | ') from jsonb_array_elements(v_ver) e where e->>'nivel' = 'bloqueio');
  end if;
  perform set_config('app.ferias', 'on', true);
  for n in select * from jsonb_array_elements(p_periodos) loop
    insert into ferias_periodo (exercicio, militar_id, civil_id, data_inicio, dias, previsto_inicio, situacao, origem,
                                excecao, excecao_aprovada_por, excecao_aprovada_em, processo_sei, publicacao, observacao)
    values (p_exercicio, p_militar, p_civil, (n->>'inicio')::date, (n->>'dias')::int,
            case when v_ex.situacao = 'PUBLICADO' then (n->>'inicio')::date end,
            case when v_ex.situacao = 'PUBLICADO' then 'PROGRAMADA' else 'PROPOSTA' end, 'INCLUSAO',
            case when v_bloq > 0 then trim(p_excecao) end,
            case when v_bloq > 0 then auth.uid() end, case when v_bloq > 0 then now() end,
            nullif(trim(coalesce(p_processo, '')), ''), nullif(trim(coalesce(p_publicacao, '')), ''),
            nullif(trim(coalesce(p_observacao, '')), ''));
  end loop;
  return v_ver;
end $function$;

drop view if exists v_perfil;
create view v_perfil with (security_invoker = on) as
 SELECT id, email, nome, matricula, posto, telefone, papel, pode_ver_saude, ativo, deve_trocar_senha, criado_em, ultimo_acesso,
    COALESCE(( SELECT array_agg(po.ome_id ORDER BY po.ome_id) AS array_agg
           FROM perfil_ome po
          WHERE (po.perfil_id = p.id)), '{}'::integer[]) AS omes_ids,
    COALESCE(( SELECT string_agg(o.sigla, ', '::text ORDER BY o.ordem, o.sigla) AS string_agg
           FROM (perfil_ome po
             JOIN ome o ON ((o.id = po.ome_id)))
          WHERE (po.perfil_id = p.id)), ''::text) AS omes_siglas
   FROM perfil p;
grant select on v_perfil to authenticated, service_role;
alter table perfil drop column if exists pode_importar_peculio;

delete from versao_sistema where versao = '1.7';
commit;
notify pgrst, 'reload schema';
select 'Versão 1.7 revertida: banco na 1.6' as resultado;
