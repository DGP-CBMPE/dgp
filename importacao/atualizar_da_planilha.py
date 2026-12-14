#!/usr/bin/env python3
"""
Atualização do sistema a partir da PLANILHA DE CONTROLE DE PESSOAL, para as OMEs que ainda não
usam o sistema (adesão das OMEs, dez/2026). Não apaga nada e não recria militares.

Uso:
    python3 atualizar_da_planilha.py PLANILHA.xlsx pasta_saida/ [SIGLA_EXCLUIDA ...]

    Sem siglas, exclui as OMEs do piloto: DLog AECI DGO 4ºGB GBMar DGP.

Gera em pasta_saida/ (CONTÊM DADOS PESSOAIS: não vão para o GitHub, Netlify ou e-mail aberto):
    atualizacao_planilha.sql          roda primeiro em modo PREVIA (não grava nada) e depois em APLICAR
    relatorio_planilha.xlsx           problemas encontrados na própria planilha (antes de olhar o banco)

Regras (cada campo continua vindo da fonte que a DGP definiu como oficial):
  * Quem existe, OME, posto, quadro, nome e antiguidade: pecúlio/almanaque. A planilha NÃO altera.
  * Militar da planilha que não está no sistema: não entra (relatório).
  * Campos da OME no cadastro (seção, atividade, e-mail, telefones, endereço): a planilha preenche ou
    substitui quando tem valor; vazio na planilha não apaga. Seção só quando a OME da planilha é a
    mesma do sistema. Campo que um usuário alterou pela tela não é sobrescrito (vem da auditoria).
  * Afastamentos (exceto férias, que vêm do PAF), situações funcionais, formação, idiomas e punições:
    só INCLUI o que ainda não existe; nada é apagado nem alterado.
  * OMEs excluídas: nenhum militar delas (no sistema ou na planilha) é tocado.
"""
import sys, os, pickle, collections, datetime as dt
import openpyxl
from openpyxl.styles import Font, PatternFill, Alignment
from openpyxl.utils import get_column_letter

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, AQUI)
import importar_planilha as IP

PILOTO = ['DLog', 'AECI', 'DGO', '4ºGB', 'GBMar', 'DGP']
q = IP.q

def vals(rows, fmt, n=400):
    for i in range(0, len(rows), n):
        yield ',\n'.join('(' + ', '.join(fmt(r)) + ')' for r in rows[i:i + n])

def gerar_sql(pasta, excl, militares, afast, saude, regs, forms, idiomas, puns, fonte):
    por_id = {m['id']: m for m in militares}
    # detalhes só de quem está em aba de OME em adesão (o banco também confere a OME do sistema)
    fora = lambda lst, k='militar_id': [x for x in lst if por_id[x[k]]['ome'] not in excl]
    afast, regs, forms, idiomas, puns = fora(afast), fora(regs), fora(forms), fora(idiomas), fora(puns)
    S = {s['afastamento_id']: s for s in saude}
    hoje = dt.date.today()
    o = [f"""-- =====================================================================
-- ATUALIZAÇÃO A PARTIR DA PLANILHA DE CONTROLE — OMEs em adesão (gerado em {hoje:%d/%m/%Y})
-- Fonte: {fonte}
-- CONTÉM DADOS PESSOAIS E DE SAÚDE (LGPD): não publique, não envie por e-mail aberto.
--
-- NÃO alteram: {', '.join(excl)} (OMEs que já atualizaram no sistema).
-- NÃO apaga nada. Não muda OME, posto, nome nem antiguidade (vêm do pecúlio e do almanaque).
-- Preenche ou substitui seção, atividade, e-mail, telefones e endereço quando a planilha tem valor
-- (campo alterado por usuário no sistema é mantido) e inclui afastamentos, situações funcionais,
-- formação, idiomas e punições que ainda não existem.
--
-- COMO RODAR (SQL Editor do Supabase, colar o arquivo inteiro):
--   1º) Como está (PREVIA): nada é gravado; o resultado lista o que seria feito.
--       Use "Export > CSV" para guardar a lista, se quiser.
--   2º) Troque PREVIA por APLICAR na linha abaixo e rode de novo.
--   Rodar de novo depois de aplicado não duplica nada.
-- =====================================================================
select set_config('imp.modo', 'PREVIA', false);

set client_min_messages = warning;
begin;
select set_config('app.origem', 'planilha', true);
do $$ begin
  if current_setting('imp.modo') not in ('PREVIA', 'APLICAR') then
    raise exception 'Modo inválido: use PREVIA ou APLICAR.';
  end if;
  if not exists (select 1 from versao_sistema where versao = '1.7') then
    raise exception 'O banco precisa estar na versão 1.7.';
  end if;
end $$;

drop table if exists pg_temp.imp_excluida, pg_temp.pl_mil, pg_temp.pl_af, pg_temp.pl_reg, pg_temp.pl_form, pg_temp.pl_idi, pg_temp.pl_pun,
  pg_temp.alvo, pg_temp.editado, pg_temp.mud, pg_temp.inc, pg_temp.novo_af, pg_temp.res;
create temp table imp_excluida (sigla text primary key);
insert into imp_excluida values {', '.join(f'({q(s)})' for s in excl)};
do $$ begin
  if exists (select 1 from imp_excluida e where not exists (select 1 from ome where sigla = e.sigla)) then
    raise exception 'Sigla de OME excluída não encontrada: %',
      (select string_agg(sigla, ', ') from imp_excluida e where not exists (select 1 from ome where sigla = e.sigla));
  end if;
end $$;

create temp table pl_mil (mat text primary key, nome text, ome text, secao text, atividade text,
  email text, t1 text, t2 text, endereco text);
"""]
    for b in vals(militares, lambda m: [q(m['matricula']), q(m['nome']), q(m['ome']), q(m['secao']), q(m['atividade']),
                                        q(m['email']), q(m['t1']), q(m['t2']), q(m['endereco'])]):
        o.append(f'insert into pl_mil values\n{b};\n')

    o.append('create temp table pl_af (n int primary key, mat text, tipo text, ini date, dias int, proc text, obs text, nat text, cid text);\n')
    linhas_af = []
    for i, a in enumerate(afast, 1):
        s = S.get(a['id'], {})
        linhas_af.append([i, por_id[a['militar_id']]['matricula'], a['tipo'], a['ini'], a['dias'], a['processo'], a['obs'], s.get('natureza'), s.get('cid')])
    for b in vals(linhas_af, lambda r: [q(r[0]), q(r[1]), q(r[2]), q(r[3]), q(r[4]), q(r[5]), q(r[6]), q(r[7]), q(r[8])]):
        o.append(f'insert into pl_af values\n{b};\n')

    o.append('create temp table pl_reg (n int primary key, mat text, tipo text, det text, proc text);\n')
    regs_n = [dict(r, n=i) for i, r in enumerate(regs, 1)]
    for b in vals(regs_n, lambda r: [q(r['n']), q(por_id[r['militar_id']]['matricula']), q(r['tipo']), q(r['detalhe']), q(r['processo'])]):
        o.append(f'insert into pl_reg values\n{b};\n')
    o.append('create temp table pl_form (mat text, nivel smallint, area text);\n')
    for b in vals(forms, lambda r: [q(por_id[r['militar_id']]['matricula']), q(r['nivel']), q(r['area'])]):
        o.append(f'insert into pl_form values\n{b};\n')
    o.append('create temp table pl_idi (mat text, idioma text);\n')
    for b in vals(idiomas, lambda r: [q(por_id[r['militar_id']]['matricula']), q(r['idioma'])]):
        o.append(f'insert into pl_idi values\n{b};\n')
    o.append('create temp table pl_pun (n int primary key, mat text, tipo text, dias int, proc text, obs text);\n')
    puns_n = [dict(r, n=i) for i, r in enumerate(puns, 1)]
    for b in vals(puns_n, lambda r: [q(r['n']), q(por_id[r['militar_id']]['matricula']), q(r['tipo']), q(r['dias']), q(r['processo']), q(r['obs'])]):
        o.append(f'insert into pl_pun values\n{b};\n')

    o.append(r"""
-- ------------------------------------------------------------------ escopo
-- militar da planilha que existe no sistema, está ATIVO e não pertence a OME excluída (nem no sistema nem na planilha)
create temp table alvo as
select m.id, m.matricula, m.nome, m.ome_id, o.sigla as ome_sis, p.ome as ome_pl, p.secao, p.atividade,
       p.email, p.t1, p.t2, p.endereco
  from pl_mil p
  join militar m on m.matricula = p.mat
  join ome o on o.id = m.ome_id
 where m.situacao = 'ATIVO'
   and o.sigla not in (select sigla from imp_excluida)
   and p.ome not in (select sigla from imp_excluida);
create index on alvo (matricula);

-- campos que um usuário alterou pela tela (auditoria de origem "tela"): não são sobrescritos
create temp table editado as
select distinct a.militar_id, k.campo
  from auditoria a
  cross join (values ('secao_id'), ('atividade'), ('email'), ('telefone1'), ('telefone2'), ('endereco')) k(campo)
 where a.tabela = 'militar' and coalesce(a.origem, 'tela') = 'tela' and a.usuario_id is not null
   and a.militar_id in (select id from alvo)
   and ((a.operacao = 'UPDATE' and (a.antes->>k.campo) is distinct from (a.depois->>k.campo))
     or (a.operacao = 'INSERT' and (a.depois->>k.campo) is not null));

-- ------------------------------------------------------------------ cadastro: o que muda
create temp table mud (militar_id uuid, ome text, matricula text, nome text, campo text, rotulo text,
  antes text, depois text, novo text, acao text);

insert into mud
select a.id, a.ome_sis, a.matricula, a.nome, c.campo, c.rotulo, c.antes, c.depois, c.novo,
       case when e.campo is not null then 'MANTIDO: alterado no sistema por usuário' else 'ATUALIZAR' end
  from alvo a
  join militar m on m.id = a.id
  cross join lateral (values
    ('atividade', 'Atividade', m.atividade::text, a.atividade, a.atividade,
       a.atividade is not null and a.atividade is distinct from m.atividade::text),
    ('email', 'E-mail', m.email, a.email, a.email,
       a.email is not null and lower(a.email) is distinct from m.email),
    ('telefone1', 'Telefone 1', m.telefone1, a.t1, a.t1,
       a.t1 is not null and regexp_replace(a.t1, '\D', '', 'g') is distinct from regexp_replace(coalesce(m.telefone1, ''), '\D', '', 'g')),
    ('telefone2', 'Telefone 2', m.telefone2, a.t2, a.t2,
       a.t2 is not null and regexp_replace(a.t2, '\D', '', 'g') is distinct from regexp_replace(coalesce(m.telefone2, ''), '\D', '', 'g')),
    ('endereco', 'Endereço', m.endereco, a.endereco, a.endereco,
       a.endereco is not null and norm_nome(a.endereco) is distinct from norm_nome(coalesce(m.endereco, '')))
  ) c(campo, rotulo, antes, depois, novo, muda)
  left join editado e on e.militar_id = a.id and e.campo = c.campo
 where c.muda;

-- seção: só quando a OME da planilha é a do sistema; aproveita seção existente com o mesmo nome
-- (sem diferenciar maiúsculas, acentos e espaços)
insert into mud
select a.id, a.ome_sis, a.matricula, a.nome, 'secao_id', 'Seção', s_at.nome, a.secao,
       coalesce(s_ex.nome, a.secao),
       case when a.ome_pl is distinct from a.ome_sis then 'NÃO ALTERADA: OME na planilha (' || a.ome_pl || ') difere do sistema'
            when e.campo is not null then 'MANTIDO: alterado no sistema por usuário'
            when s_ex.id is null then 'ATUALIZAR (seção nova na OME)'
            else 'ATUALIZAR' end
  from alvo a
  join militar m on m.id = a.id
  left join secao s_at on s_at.id = m.secao_id
  left join lateral (select s.id, s.nome from secao s
                      where s.ome_id = m.ome_id and norm_nome(s.nome) = norm_nome(a.secao)
                      order by s.ativo desc, s.id limit 1) s_ex on true
  left join editado e on e.militar_id = a.id and e.campo = 'secao_id'
 where a.secao is not null
   and (s_at.id is null or norm_nome(s_at.nome) <> norm_nome(a.secao));

-- ------------------------------------------------------------------ detalhes: o que entra
create temp table inc (item text, militar_id uuid, ome text, matricula text, nome text, descricao text,
  acao text, ref int);

insert into inc
select 'Afastamento', a.id, a.ome_sis, a.matricula, a.nome,
       coalesce(t.nome, p.tipo) || ' de ' || to_char(p.ini, 'DD/MM/YYYY') || ', ' || p.dias || ' dia(s)' || coalesce(' · ' || p.proc, ''),
       case when p.tipo = 'FERIAS' then 'IGNORADO: férias vêm do PAF'
            when t.id is null then 'IGNORADO: tipo não cadastrado'
            when exists (select 1 from afastamento x where x.militar_id = a.id
                           and x.data_inicio <= p.ini + (p.dias - 1) and x.data_fim >= p.ini) then 'JÁ EXISTE: há afastamento no mesmo período'
            else 'INCLUIR' end,
       p.n
  from pl_af p join alvo a on a.matricula = p.mat left join tipo_afastamento t on t.codigo = p.tipo;

insert into inc
select 'Situação funcional', a.id, a.ome_sis, a.matricula, a.nome,
       initcap(replace(p.tipo, '_', ' ')) || coalesce(' · ' || p.proc, ''),
       case when exists (select 1 from registro_funcional r where r.militar_id = a.id and r.tipo::text = p.tipo
                           and (r.data_fim is null or r.data_fim >= current_date)) then 'JÁ EXISTE'
            else 'INCLUIR' end, p.n
  from pl_reg p join alvo a on a.matricula = p.mat;

insert into inc
select 'Formação', a.id, a.ome_sis, a.matricula, a.nome,
       n.nome || coalesce(' · ' || p.area, ''), 'INCLUIR', p.nivel
  from pl_form p join alvo a on a.matricula = p.mat join nivel_escolaridade n on n.id = p.nivel
 where not exists (select 1 from formacao f where f.militar_id = a.id and f.nivel_id = p.nivel
                     and norm_nome(coalesce(f.area, '')) = norm_nome(coalesce(p.area, '')));

insert into inc
select 'Idioma', a.id, a.ome_sis, a.matricula, a.nome, p.idioma, 'INCLUIR', null
  from pl_idi p join alvo a on a.matricula = p.mat
 where not exists (select 1 from militar_idioma i where i.militar_id = a.id and lower(i.idioma) = lower(p.idioma));

insert into inc
select 'Punição', a.id, a.ome_sis, a.matricula, a.nome,
       p.tipo || coalesce(', ' || p.dias || ' dia(s)', '') || coalesce(' · ' || p.proc, ''),
       case when t.id is null then 'IGNORADO: tipo não cadastrado'
            when exists (select 1 from punicao x where x.militar_id = a.id and x.tipo_id = t.id
                           and coalesce(x.processo, '') = coalesce(p.proc, '')) then 'JÁ EXISTE'
            else 'INCLUIR' end, p.n
  from pl_pun p join alvo a on a.matricula = p.mat left join tipo_punicao t on t.nome = p.tipo;

-- ------------------------------------------------------------------ aplicar (só no modo APLICAR)
do $$
declare n_sec int := 0;
begin
  if current_setting('imp.modo') <> 'APLICAR' then return; end if;

  insert into secao (ome_id, nome, ordem)
  select distinct on (m.ome_id, norm_nome(d.novo)) m.ome_id, d.novo, 999
    from mud d join militar m on m.id = d.militar_id
   where d.campo = 'secao_id' and d.acao = 'ATUALIZAR (seção nova na OME)'
   order by m.ome_id, norm_nome(d.novo), d.novo
  on conflict (ome_id, nome) do nothing;

  update militar m set secao_id = s.id
    from mud d, secao s
   where d.campo = 'secao_id' and d.acao like 'ATUALIZAR%' and m.id = d.militar_id
     and s.ome_id = m.ome_id and s.id = (select s2.id from secao s2 where s2.ome_id = m.ome_id
                                           and norm_nome(s2.nome) = norm_nome(d.novo) order by s2.ativo desc, s2.id limit 1);

  update militar m set
    atividade = coalesce((select d.novo from mud d where d.militar_id = m.id and d.campo = 'atividade' and d.acao = 'ATUALIZAR')::atividade_tipo, m.atividade),
    email     = coalesce((select d.novo from mud d where d.militar_id = m.id and d.campo = 'email'     and d.acao = 'ATUALIZAR'), m.email),
    telefone1 = coalesce((select d.novo from mud d where d.militar_id = m.id and d.campo = 'telefone1' and d.acao = 'ATUALIZAR'), m.telefone1),
    telefone2 = coalesce((select d.novo from mud d where d.militar_id = m.id and d.campo = 'telefone2' and d.acao = 'ATUALIZAR'), m.telefone2),
    endereco  = coalesce((select d.novo from mud d where d.militar_id = m.id and d.campo = 'endereco'  and d.acao = 'ATUALIZAR'), m.endereco)
   where m.id in (select militar_id from mud where acao = 'ATUALIZAR' and campo <> 'secao_id');

  create temp table novo_af as
  select gen_random_uuid() as id, i.militar_id, p.* from inc i join pl_af p on p.n = i.ref
   where i.item = 'Afastamento' and i.acao = 'INCLUIR';
  insert into afastamento (id, militar_id, tipo_id, data_inicio, dias, processo_sei, observacao)
  select v.id, v.militar_id, t.id, v.ini, v.dias, v.proc, v.obs from novo_af v join tipo_afastamento t on t.codigo = v.tipo;
  perform set_config('app.importacao', 'on', true);      -- natureza e CID não vão para a auditoria
  insert into afastamento_saude (afastamento_id, natureza, cid)
  select v.id, v.nat::natureza_saude, v.cid from novo_af v
    join tipo_afastamento t on t.codigo = v.tipo
   where t.exige_saude and (v.nat is not null or v.cid is not null);
  perform set_config('app.importacao', '', true);

  insert into registro_funcional (militar_id, tipo, detalhe, processo_sei)
  select i.militar_id, p.tipo::registro_funcional_tipo, p.det, p.proc
    from inc i join pl_reg p on p.n = i.ref
   where i.item = 'Situação funcional' and i.acao = 'INCLUIR';

  insert into formacao (militar_id, nivel_id, area)
  select distinct i.militar_id, p.nivel, p.area from inc i join pl_form p on p.mat = i.matricula and p.nivel = i.ref
   where i.item = 'Formação' and i.acao = 'INCLUIR'
     and not exists (select 1 from formacao f where f.militar_id = i.militar_id and f.nivel_id = p.nivel
                       and norm_nome(coalesce(f.area, '')) = norm_nome(coalesce(p.area, '')));

  insert into militar_idioma (militar_id, idioma)
  select distinct i.militar_id, i.descricao from inc i where i.item = 'Idioma' and i.acao = 'INCLUIR'
  on conflict do nothing;

  insert into punicao (militar_id, tipo_id, dias, processo, observacao)
  select i.militar_id, t.id, p.dias, p.proc, p.obs
    from inc i join pl_pun p on p.n = i.ref join tipo_punicao t on t.nome = p.tipo
   where i.item = 'Punição' and i.acao = 'INCLUIR';
end $$;

-- ------------------------------------------------------------------ resultado
create temp table res (ordem int, seq int default 0, grupo text, ome text, matricula text, nome text, item text,
  no_sistema text, na_planilha text, acao text);

insert into res (ordem, grupo, ome, matricula, nome, item, no_sistema, na_planilha, acao)
select 2, 'Cadastro', ome, matricula, nome, rotulo, antes, depois, acao from mud
union all
select 3, 'Inclusão', ome, matricula, nome, item, null, descricao, acao from inc
union all
select 4, 'Não encontrado no sistema', p.ome, p.mat, p.nome, 'Militar', null, 'Na planilha (' || p.ome || ')',
       'NÃO ENTRA: matrícula fora do sistema (pecúlio)'
  from pl_mil p
 where p.ome not in (select sigla from imp_excluida) and not exists (select 1 from militar m where m.matricula = p.mat)
union all
select 4, 'Não alterado', o.sigla, m.matricula, m.nome, 'Militar', m.situacao::text, 'Na planilha (' || p.ome || ')',
       'NÃO ALTERADO: militar não está ATIVO no sistema'
  from pl_mil p join militar m on m.matricula = p.mat join ome o on o.id = m.ome_id
 where m.situacao <> 'ATIVO' and p.ome not in (select sigla from imp_excluida)
union all
select 4, 'Não alterado', o.sigla, m.matricula, m.nome, 'Militar', 'No sistema: ' || o.sigla, 'Na planilha: ' || p.ome,
       'NÃO ALTERADO: uma das OMEs é do piloto'
  from pl_mil p join militar m on m.matricula = p.mat join ome o on o.id = m.ome_id
 where m.situacao = 'ATIVO' and (o.sigla in (select sigla from imp_excluida)) <> (p.ome in (select sigla from imp_excluida))
union all
select 5, 'Fora da planilha', o.sigla, m.matricula, m.nome, 'Militar', 'Ativo no sistema', null,
       'INFORMATIVO: a OME completa na conferência'
  from militar m join ome o on o.id = m.ome_id
 where m.situacao = 'ATIVO' and o.sigla not in (select sigla from imp_excluida)
   and not exists (select 1 from pl_mil p where p.mat = m.matricula);

insert into res (ordem, seq, grupo, ome, matricula, nome, item, no_sistema, na_planilha, acao)
select 1, x.o, 'RESUMO', null, null, null, x.item, null, x.qtd::text,
       case current_setting('imp.modo') when 'APLICAR' then 'APLICADO' else 'PRÉVIA (nada gravado)' end
  from (
    select 'Militares da planilha no escopo' item, (select count(*) from alvo) qtd, 1 o
    union all select 'Militares com cadastro atualizado', (select count(distinct militar_id) from mud where acao like 'ATUALIZAR%'), 2
    union all select '  campos atualizados', (select count(*) from mud where acao like 'ATUALIZAR%'), 3
    union all select '  seções novas criadas nas OMEs', (select count(distinct (ome, norm_nome(novo))) from mud where acao = 'ATUALIZAR (seção nova na OME)'), 4
    union all select '  campos mantidos (alterados no sistema)', (select count(*) from mud where acao like 'MANTIDO%'), 5
    union all select '  seções não alteradas (OME diferente)', (select count(*) from mud where acao like 'NÃO ALTERADA%'), 6
    union all select 'Afastamentos incluídos', (select count(*) from inc where item = 'Afastamento' and acao = 'INCLUIR'), 7
    union all select '  já existentes no período', (select count(*) from inc where item = 'Afastamento' and acao like 'JÁ EXISTE%'), 8
    union all select '  férias ignoradas (vêm do PAF)', (select count(*) from inc where item = 'Afastamento' and acao like 'IGNORADO: férias%'), 9
    union all select 'Situações funcionais incluídas', (select count(*) from inc where item = 'Situação funcional' and acao = 'INCLUIR'), 10
    union all select 'Formações incluídas', (select count(*) from inc where item = 'Formação' and acao = 'INCLUIR'), 11
    union all select 'Idiomas incluídos', (select count(*) from inc where item = 'Idioma' and acao = 'INCLUIR'), 12
    union all select 'Punições incluídas', (select count(*) from inc where item = 'Punição' and acao = 'INCLUIR'), 13
    union all select 'Planilha: matrícula fora do sistema (não entra)', (select count(*) from res where ordem = 4 and acao like 'NÃO ENTRA%'), 14
    union all select 'Planilha: militar não ativo ou de OME do piloto', (select count(*) from res where ordem = 4 and acao like 'NÃO ALTERADO%'), 15
    union all select 'Sistema: ativos das OMEs em adesão fora da planilha', (select count(*) from res where ordem = 5), 16
  ) x order by x.o;

commit;

select grupo, ome, matricula, nome, item, no_sistema, na_planilha, acao
  from res
 order by ordem, seq, ome, nome, item, na_planilha;
""")
    sql = '\n'.join(o)
    with open(os.path.join(pasta, 'atualizacao_planilha.sql'), 'w', encoding='utf-8') as f: f.write(sql)
    return sql

def gerar_relatorio(pasta, excl, militares, afast, regs, forms, idiomas, puns, duplicados, problemas, fonte):
    wb = openpyxl.Workbook()
    BOLD = Font(bold=True); HDR = PatternFill('solid', fgColor='DDE7F3'); WRAP = Alignment(wrap_text=True, vertical='top')
    res = wb.active; res.title = 'Resumo'
    no_esc = [m for m in militares if m['ome'] not in excl]
    ids = {m['id'] for m in no_esc}
    c = collections.Counter(m['ome'] for m in no_esc)
    linhas = [
        ['PLANILHA DE CONTROLE — LEITURA PARA A ADESÃO DAS OMEs — USO INTERNO DGP (dados pessoais, LGPD)'],
        [f'Gerado em {dt.datetime.now():%d/%m/%Y %H:%M}. Arquivo: {fonte}'],
        [f'OMEs fora da atualização (já atualizadas no sistema): {", ".join(excl)}'],
        [],
        ['Militares lidos na planilha (todas as OMEs)', len(militares)],
        ['Militares das OMEs em adesão', len(no_esc)],
        ['Afastamentos lidos (OMEs em adesão)', sum(1 for a in afast if a['militar_id'] in ids)],
        ['  …dos quais férias (ignoradas: vêm do PAF)', sum(1 for a in afast if a['militar_id'] in ids and a['tipo'] == 'FERIAS')],
        ['Situações funcionais lidas', sum(1 for r in regs if r['militar_id'] in ids)],
        ['Formações lidas', sum(1 for r in forms if r['militar_id'] in ids)],
        ['Idiomas lidos', sum(1 for r in idiomas if r['militar_id'] in ids)],
        ['Punições lidas', sum(1 for r in puns if r['militar_id'] in ids)],
        ['Problemas na planilha (aba "Problemas")', len(problemas)],
        ['Matrículas em mais de uma aba (aba "Duplicidades")', len(duplicados)],
        [],
        ['O que muda de fato no sistema só aparece ao rodar o SQL em modo PREVIA, porque depende do que já está no banco.'],
        [],
        ['Militares por OME (em adesão)', ''],
    ] + [[k, v] for k, v in sorted(c.items())]
    for i, l in enumerate(linhas, 1):
        for j, v in enumerate(l, 1): res.cell(i, j, v)
    res['A1'].font = Font(bold=True, size=12)
    res.column_dimensions['A'].width = 90; res.column_dimensions['B'].width = 12

    def aba(nome, cab, rows, larg):
        w = wb.create_sheet(nome)
        for j, h in enumerate(cab, 1):
            x = w.cell(1, j, h); x.font = BOLD; x.fill = HDR; x.alignment = WRAP
            w.column_dimensions[get_column_letter(j)].width = larg.get(j, 16)
        for i, r in enumerate(rows, 2):
            for j, v in enumerate(r, 1): w.cell(i, j, v if not isinstance(v, (dt.date,)) else v.strftime('%d/%m/%Y'))
        w.freeze_panes = 'A2'
        w.auto_filter.ref = f'A1:{get_column_letter(len(cab))}{max(2, len(rows) + 1)}'
    probs = [p for p in problemas if p[0] not in excl]
    aba('Problemas', ['OME', 'Aba', 'Linha', 'Matrícula', 'Nome', 'Campo', 'Problema', 'Valor', 'O que foi feito'],
        sorted(probs, key=lambda p: (str(p[0]), str(p[4]))), {5: 40, 6: 18, 7: 45, 8: 30, 9: 40})
    aba('Duplicidades', ['Matrícula', 'Nome', 'Onde aparece', 'Coluna OME', 'Considerado em', 'Critério'],
        duplicados, {2: 40, 3: 45, 6: 50})
    wb.save(os.path.join(pasta, 'relatorio_planilha.xlsx'))

def main():
    if len(sys.argv) < 3:
        print(__doc__); sys.exit(1)
    plan, pasta = sys.argv[1], sys.argv[2]
    excl = sys.argv[3:] or PILOTO
    os.makedirs(pasta, exist_ok=True)
    IP.problemas.clear()
    linhas = IP.ler_linhas(openpyxl.load_workbook(plan, data_only=True))
    militares, afast, saude, regs, forms, idiomas, puns, secoes, duplicados = IP.processar(linhas)
    fonte = os.path.basename(plan)
    gerar_sql(pasta, excl, militares, afast, saude, regs, forms, idiomas, puns, fonte)
    gerar_relatorio(pasta, excl, militares, afast, regs, forms, idiomas, puns, duplicados, list(IP.problemas), fonte)
    print(f'planilha {len(militares)} militares | excluídas {", ".join(excl)} | afastamentos {len(afast)} | '
          f'situações {len(regs)} | formação {len(forms)} | idiomas {len(idiomas)} | punições {len(puns)} | problemas {len(IP.problemas)}')

if __name__ == '__main__':
    main()
