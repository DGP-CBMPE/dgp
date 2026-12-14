import { useMemo } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { useAuth } from '../lib/auth';
import { useConsulta } from '../lib/consulta';
import { fmtData, fmtDataHora, hojeISO, somaDias } from '../lib/util';
import { Aviso, Badge, Carregando, Kpi, Tabela } from '../components/ui';
import { AcoesSaida, InformacaoOme, type Saida } from '../components/Saidas';

export default function Saidas() {
  const { escopo, gestaoGlobal, podeEditarAlguma } = useAuth();
  const nav = useNavigate();
  const [params, setParams] = useSearchParams();
  const ver = params.get('ver') || 'abertas';
  const setVer = (v: string) => { const n = new URLSearchParams(params); if (v === 'abertas') n.delete('ver'); else n.set('ver', v); setParams(n, { replace: true }); };

  const r = useConsulta(`saidas|lista|${escopo}|${ver}`, async () => {
    let q = supabase.from('v_saida_confirmar').select('*');
    q = ver === 'abertas' ? q.eq('status', 'ABERTA') : q.neq('status', 'ABERTA').gte('resolvido_em', somaDias(hojeISO(), -180));
    if (escopo) q = q.eq('ome_id', escopo);
    const { data, error } = await q.order(ver === 'abertas' ? 'referencia' : 'resolvido_em', { ascending: ver === 'abertas' }).limit(5000);
    if (error) throw error;
    return data as Saida[];
  });
  const lista = r.dados || [];
  const cont = useMemo(() => ({ semInfo: lista.filter((s) => !s.informado_em).length, comInfo: lista.filter((s) => s.informado_em).length }), [lista]);

  return (
    <div className="pagina">
      <div className="pagina-cab">
        <div>
          <h1>Saídas a confirmar</h1>
          <p className="sub">Militares que não constaram na última importação completa do pecúlio. Ficam fora do efetivo até a DGP confirmar o desligamento ou mantê-los ativos.</p>
        </div>
      </div>

      {ver === 'abertas' && (
        <Aviso tom="info">
          {gestaoGlobal
            ? <>Confirme o desligamento (motivo, data e publicação ou SEI) ou mantenha o militar ativo. Se ele voltar a constar no pecúlio seguinte, volta ao efetivo sozinho.</>
            : podeEditarAlguma
              ? <>Informe à DGP o que houve com cada militar: se saiu do serviço ativo (motivo, data, SEI) ou se continua em serviço. Quem decide é a DGP.</>
              : <>Consulta. A OME informa o que houve e a DGP decide.</>}
        </Aviso>
      )}

      <div className="kpis">
        <Kpi rotulo="A confirmar" valor={ver === 'abertas' ? lista.length : '—'} onClick={() => setVer('abertas')} tom={ver === 'abertas' ? 'ok' : undefined} />
        {ver === 'abertas' && <Kpi rotulo="Aguardando a OME" valor={cont.semInfo} tom={cont.semInfo ? 'alerta' : undefined} />}
        {ver === 'abertas' && <Kpi rotulo="Informadas pela OME" valor={cont.comInfo} />}
        <Kpi rotulo="Resolvidas (180 dias)" valor={ver === 'resolvidas' ? lista.length : 'ver'} onClick={() => setVer('resolvidas')} tom={ver === 'resolvidas' ? 'ok' : undefined} />
      </div>

      {r.erro ? <Aviso tom="erro">{r.erro}</Aviso> : !r.dados ? <Carregando /> : ver === 'abertas' ? (
        <Tabela linhas={lista} chave={(s) => s.id} onLinha={(s) => nav(`/militar/${s.militar_id}`)} vazio="Nenhuma saída a confirmar." colunas={[
          { id: 'referencia', titulo: 'Não consta desde', render: (s) => <>{fmtData(s.referencia)}<div className="nota">há {s.dias} dia(s)</div></> },
          { id: 'posto_completo', titulo: 'Posto/Grad.', valor: (s) => s.posto_ordem },
          { id: 'matricula', titulo: 'Matrícula' },
          { id: 'nome', titulo: 'Nome', render: (s) => <strong>{s.nome}</strong> },
          ...(escopo ? [] : [{ id: 'ome_sigla', titulo: 'OME' }]),
          { id: 'info', titulo: 'Informação da OME', ordenavel: false, render: (s: Saida) => <InformacaoOme s={s} /> },
          { id: 'acoes', titulo: '', ordenavel: false, render: (s: Saida) => <AcoesSaida s={s} pequeno /> },
        ]} />
      ) : (
        <Tabela linhas={lista} chave={(s) => s.id} onLinha={(s) => nav(`/militar/${s.militar_id}`)} vazio="Nenhuma saída resolvida nos últimos 180 dias." colunas={[
          { id: 'resolvido_em', titulo: 'Resolvida em', render: (s) => fmtDataHora(s.resolvido_em) },
          { id: 'referencia', titulo: 'Pecúlio', render: (s) => fmtData(s.referencia) },
          { id: 'posto_completo', titulo: 'Posto/Grad.', valor: (s) => s.posto_ordem },
          { id: 'nome', titulo: 'Nome', render: (s) => <strong>{s.nome}</strong> },
          ...(escopo ? [] : [{ id: 'ome_sigla', titulo: 'OME' }]),
          { id: 'status', titulo: 'Decisão', render: (s) => <Badge tom={s.status === 'CONFIRMADA' ? 'vermelho' : 'verde'}>{s.status === 'CONFIRMADA' ? 'desligado' : 'continua ativo'}</Badge> },
          { id: 'resolucao', titulo: 'Detalhe', render: (s) => <>{s.resolucao}<div className="nota">{s.resolvido_por_nome}</div></> },
        ]} />
      )}
    </div>
  );
}
