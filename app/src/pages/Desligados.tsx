import { useMemo, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { useAuth } from '../lib/auth';
import { useDominios } from '../lib/dominios';
import { useConsulta } from '../lib/consulta';
import { CATEGORIA_DESLIG, SITUACAO, fmtData, hojeISO, semAcento, somaDias } from '../lib/util';
import { Aviso, Badge, Botao, Campo, Carregando, Kpi, Tabela, useToast } from '../components/ui';
import DesligamentoModal, { SelectMotivo, useMotivos } from '../components/Desligamento';
import { invalidarSaidas } from '../components/Saidas';
import { BuscarMilitar } from './Desligamentos';
import Exportar from '../components/Exportar';

const ANO = new Date().getFullYear();
const PERIODOS: { id: string; rotulo: string; de: () => string }[] = [
  { id: 'ano', rotulo: `${ANO}`, de: () => `${ANO}-01-01` },
  { id: '12m', rotulo: '12 meses', de: () => somaDias(hojeISO(), -365) },
  { id: 'tudo', rotulo: 'Tudo', de: () => '1900-01-01' },
];

export default function Desligados() {
  const { escopo, gestaoGlobal, ctx } = useAuth();
  const dom = useDominios();
  const nav = useNavigate();
  const toast = useToast();
  const motivos = useMotivos().dados || [];
  const [params, setParams] = useSearchParams();
  const p = (k: string, def = '') => params.get(k) ?? def;
  const set = (k: string, v: string) => { const n = new URLSearchParams(params); if (v) n.set(k, v); else n.delete(k); setParams(n, { replace: true }); };
  const ini = p('de', `${ANO}-01-01`), fim = p('ate', hojeISO());
  const f = { cat: p('cat'), motivo: p('motivo'), posto: p('posto'), q: p('q'), quadro: p('quadro') };
  const [buscar, setBuscar] = useState(false);
  const [alvo, setAlvo] = useState<any>(null);
  const [exp, setExp] = useState(false);

  const r = useConsulta(`deslig|lista|${escopo}|${ini}|${fim}`, async () => {
    let q = supabase.from('v_desligamento').select('*').gte('data_situacao', ini).lte('data_situacao', fim)
      .order('data_situacao', { ascending: false }).order('militar_id').limit(10000);
    if (escopo) q = q.eq('ome_id', escopo);
    const { data, error } = await q;
    if (error) throw error;
    return data as any[];
  });

  const b = semAcento(f.q.trim());
  const semCat = useMemo(() => (r.dados || []).filter((d) =>
    (!f.motivo || String(d.motivo_id) === f.motivo) && (!f.posto || String(d.posto_ordem) === f.posto) &&
    (!f.quadro || (f.quadro === 'PRACA' ? !d.oficial : d.quadro_sigla === f.quadro)) &&
    (!b || semAcento(d.nome).includes(b) || (d.matricula || '').includes(b))), [r.dados, f.motivo, f.posto, f.quadro, b]);
  const lista = useMemo(() => semCat.filter((d) => !f.cat || d.categoria === f.cat), [semCat, f.cat]);
  const porCat = useMemo(() => {
    const c: Record<string, number> = {};
    for (const d of semCat) c[d.categoria] = (c[d.categoria] || 0) + 1;
    return c;
  }, [semCat]);
  const nomeEscopo = escopo ? ctx?.omes.find((o) => o.id === escopo)?.sigla : gestaoGlobal ? 'CBMPE' : 'suas OMEs';
  const periodo = PERIODOS.find((x) => x.de() === ini && fim === hojeISO())?.id;

  return (
    <div className="pagina">
      <div className="pagina-cab">
        <div>
          <h1>Desligados</h1>
          <p className="sub">Militares que saíram do serviço ativo (reserva, reforma, a pedido, ex officio, disciplinar, falecimento) · {nomeEscopo}. {gestaoGlobal ? 'Registro exclusivo da DGP.' : 'Registro da DGP; a OME consulta quem saiu dela.'}</p>
        </div>
        <div className="acoes">
          <Botao onClick={() => setExp(true)} disabled={!lista.length}>Exportar Excel / PDF</Botao>
          {gestaoGlobal && <Botao variante="primario" onClick={() => setBuscar(true)}>Registrar desligamento</Botao>}
        </div>
      </div>

      <div className="kpis">
        <Kpi rotulo="Total no período" valor={semCat.length} onClick={() => set('cat', '')} tom={!f.cat ? 'ok' : undefined} />
        {Object.keys(CATEGORIA_DESLIG).filter((c) => porCat[c]).map((c) => (
          <Kpi key={c} rotulo={CATEGORIA_DESLIG[c]} valor={porCat[c]} onClick={() => set('cat', f.cat === c ? '' : c)} tom={f.cat === c ? 'ok' : undefined}
            detalhe={f.cat === c ? 'filtrando · clique para tirar' : undefined} />
        ))}
      </div>

      <div className="filtros">
        <Campo rotulo="De"><input type="date" value={ini} onChange={(e) => set('de', e.target.value)} /></Campo>
        <Campo rotulo="Até"><input type="date" value={fim} onChange={(e) => set('ate', e.target.value)} /></Campo>
        <div className="periodo-rapido">
          {PERIODOS.map((x) => <Botao key={x.id} pequeno variante={periodo === x.id ? 'primario' : 'secundario'}
            onClick={() => { const n = new URLSearchParams(params); n.set('de', x.de()); n.delete('ate'); setParams(n, { replace: true }); }}>{x.rotulo}</Botao>)}
        </div>
        <Campo rotulo="Buscar"><input placeholder="Nome ou matrícula" value={f.q} onChange={(e) => set('q', e.target.value)} /></Campo>
        <Campo rotulo="Motivo"><SelectMotivo motivos={motivos} valor={f.motivo} onChange={(v) => set('motivo', v)} vazio="Todos" incluirId={f.motivo ? Number(f.motivo) : null} /></Campo>
        <Campo rotulo="Posto/Grad.">
          <select value={f.posto} onChange={(e) => set('posto', e.target.value)}>
            <option value="">Todos</option>{dom?.postos.map((x) => <option key={x.id} value={x.ordem}>{x.sigla}</option>)}
          </select>
        </Campo>
        <Campo rotulo="Quadro">
          <select value={f.quadro} onChange={(e) => set('quadro', e.target.value)}>
            <option value="">Todos</option>{dom?.quadros.map((x) => <option key={x.sigla} value={x.sigla}>{x.sigla}</option>)}<option value="PRACA">Praças</option>
          </select>
        </Campo>
      </div>

      {r.erro ? <Aviso tom="erro">{r.erro}</Aviso> : !r.dados ? <Carregando /> : (
        <Tabela linhas={lista} chave={(d: any) => d.militar_id} onLinha={(d: any) => nav(`/militar/${d.militar_id}`)}
          vazio="Nenhum desligamento no período." colunas={[
            { id: 'data_situacao', titulo: 'Data', render: (d: any) => fmtData(d.data_situacao) },
            { id: 'posto_completo', titulo: 'Posto/Grad.', valor: (d: any) => d.posto_ordem },
            { id: 'matricula', titulo: 'Matrícula' },
            { id: 'nome', titulo: 'Nome', render: (d: any) => <strong>{d.nome}</strong> },
            ...(escopo ? [] : [{ id: 'ome_sigla', titulo: 'Última OME' }]),
            { id: 'motivo', titulo: 'Motivo', render: (d: any) => <>{d.motivo || SITUACAO[d.situacao]} <Badge>{CATEGORIA_DESLIG[d.categoria] || d.categoria}</Badge></> },
            { id: 'anos_servico', titulo: 'Anos de serviço', valor: (d: any) => d.anos_servico ?? -1, render: (d: any) => d.anos_servico ?? <span className="nota">—</span> },
            { id: 'publicacao_desligamento', titulo: 'Publicação' },
            { id: 'processo_sei', titulo: 'Processo SEI' },
          ]} />
      )}

      {buscar && <BuscarMilitar titulo="Registrar desligamento" onFechar={() => setBuscar(false)} onEscolher={(m) => { setBuscar(false); setAlvo(m); }} />}
      <DesligamentoModal militar={gestaoGlobal ? alvo : null} modo="efetivar" onFechar={() => setAlvo(null)}
        onFeito={() => { toast('Desligamento registrado.'); setAlvo(null); invalidarSaidas(); }} />
      <Exportar aberto={exp} onFechar={() => setExp(false)} arquivo="desligados" titulo="Desligados"
        subtitulo={`${fmtData(ini)} a ${fmtData(fim)} · ${nomeEscopo}${f.cat ? ` · ${CATEGORIA_DESLIG[f.cat]}` : ''}`}
        qtd={lista.length} obterLinhas={async () => lista} colunas={[
          { id: 'data', titulo: 'Data', valor: (d) => fmtData(d.data_situacao), padrao: true },
          { id: 'posto', titulo: 'Posto/Grad.', valor: (d) => d.posto_completo, padrao: true },
          { id: 'mat', titulo: 'Matrícula', valor: (d) => d.matricula, padrao: true },
          { id: 'nome', titulo: 'Nome', valor: (d) => d.nome, largura: 40, padrao: true },
          { id: 'ome', titulo: 'Última OME', valor: (d) => d.ome_sigla, padrao: true },
          { id: 'cat', titulo: 'Categoria', valor: (d) => CATEGORIA_DESLIG[d.categoria] || d.categoria, largura: 18, padrao: true },
          { id: 'motivo', titulo: 'Motivo', valor: (d) => d.motivo, largura: 30, padrao: true },
          { id: 'anos', titulo: 'Anos de serviço', valor: (d) => d.anos_servico ?? '', padrao: true },
          { id: 'pub', titulo: 'Publicação', valor: (d) => d.publicacao_desligamento, largura: 20, padrao: true },
          { id: 'sei', titulo: 'Processo SEI', valor: (d) => d.processo_sei, largura: 26, padrao: true },
          { id: 'reg', titulo: 'Registrado por', valor: (d) => d.registrado_por_nome, largura: 24 },
        ]} />
    </div>
  );
}
