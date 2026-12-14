import { useState } from 'react';
import { supabase } from '../lib/supabase';
import { useAuth } from '../lib/auth';
import { invalidar, useConsulta } from '../lib/consulta';
import { CATEGORIA_DESLIG, fmtData, fmtDataHora, msgErro, rpc } from '../lib/util';
import { Aviso, Badge, Botao, Campo, Modal, useToast } from './ui';
import DesligamentoModal, { SelectMotivo, useMotivos } from './Desligamento';

export type Saida = {
  id: string; militar_id: string; matricula: string; nome: string; posto_completo: string; posto_ordem: number; ome_id: number; ome_sigla: string;
  referencia: string; status: 'ABERTA' | 'CONFIRMADA' | 'DESCARTADA'; situacao_atual: string; dias: number;
  ome_motivo_id: number | null; ome_motivo: string | null; ome_categoria: string | null; ome_data: string | null; ome_informacao: string | null;
  ome_processo_sei: string | null; informado_por_nome: string | null; informado_em: string | null;
  resolucao: string | null; resolvido_por_nome: string | null; resolvido_em: string | null;
};

export const invalidarSaidas = () => ['saidas', 'efetivo', 'painel', 'pendencias', 'deslig', 'conferencia'].forEach(invalidar);

/** o que a OME informou, em uma linha */
export function InformacaoOme({ s }: { s: Saida }) {
  if (!s.informado_em) return <span className="nota">aguardando a OME</span>;
  return (
    <div>
      {s.ome_motivo ? <><strong>{s.ome_motivo}</strong>{s.ome_data && <> · {fmtData(s.ome_data)}</>}</> : <strong>Continua em serviço</strong>}
      {s.ome_processo_sei && <> · SEI {s.ome_processo_sei}</>}
      <div>{s.ome_informacao}</div>
      <div className="nota">{s.informado_por_nome} · {fmtDataHora(s.informado_em)}</div>
    </div>
  );
}

/** a OME (ou a DGP) informa o que houve com o militar que não consta no pecúlio */
export function InformarSaidaModal({ s, onFechar, onFeito }: { s: Saida; onFechar: () => void; onFeito: () => void }) {
  const motivos = useMotivos().dados || [];
  const [saiu, setSaiu] = useState(s.informado_em ? !!s.ome_motivo_id : true);
  const [motivo, setMotivo] = useState(s.ome_motivo_id ? String(s.ome_motivo_id) : '');
  const [data, setData] = useState(s.ome_data || '');
  const [texto, setTexto] = useState(s.ome_informacao || '');
  const [sei, setSei] = useState(s.ome_processo_sei || '');
  const [erro, setErro] = useState<string | null>(null);
  const [salvando, setSalvando] = useState(false);
  const enviar = async () => {
    setErro(null);
    if (saiu && !motivo) return setErro('Escolha o motivo da saída (ou marque que continua em serviço).');
    if (!texto.trim()) return setErro('Descreva o que houve.');
    setSalvando(true);
    try {
      await rpc('saida_informar', { p_id: s.id, p_motivo: saiu ? Number(motivo) : null, p_data: saiu && data ? data : null, p_informacao: texto, p_processo: sei || null });
      onFeito();
    } catch (e) { setErro(msgErro(e)); } finally { setSalvando(false); }
  };
  return (
    <Modal aberto titulo="Informar à DGP" onFechar={onFechar}
      rodape={<><Botao onClick={onFechar}>Cancelar</Botao><Botao variante="primario" disabled={salvando} onClick={enviar}>Enviar à DGP</Botao></>}>
      <p><strong>{s.posto_completo} {s.nome}</strong> · {s.matricula} · {s.ome_sigla}</p>
      <p className="nota">Não consta no pecúlio de {fmtData(s.referencia)}. A DGP confirma o desligamento ou mantém o militar ativo com base no que for informado aqui.</p>
      <div className="seg seg-escolha" role="radiogroup" aria-label="O que houve">
        <button type="button" role="radio" aria-checked={saiu} className={`seg-opcao ${saiu ? "ativo" : ""}`} onClick={() => setSaiu(true)}>Saiu do serviço ativo</button>
        <button type="button" role="radio" aria-checked={!saiu} className={`seg-opcao ${!saiu ? "ativo" : ""}`} onClick={() => setSaiu(false)}>Continua em serviço na OME</button>
      </div>
      <div className="form-grade">
        {saiu && <Campo rotulo="Motivo *" largura="meia"><SelectMotivo motivos={motivos} valor={motivo} onChange={setMotivo} incluirId={s.ome_motivo_id} /></Campo>}
        {saiu && <Campo rotulo="Data da saída" dica="se souber"><input type="date" value={data} onChange={(e) => setData(e.target.value)} /></Campo>}
        <Campo rotulo="Processo SEI"><input value={sei} onChange={(e) => setSei(e.target.value)} /></Campo>
        <Campo rotulo="O que houve *" largura="inteira">
          <textarea rows={3} value={texto} onChange={(e) => setTexto(e.target.value)}
            placeholder={saiu ? 'ex.: pediu licenciamento para assumir cargo na PF; publicado no BG nº …' : 'ex.: está em serviço normalmente; possível erro no pecúlio'} />
        </Campo>
      </div>
      {erro && <Aviso tom="erro">{erro}</Aviso>}
    </Modal>
  );
}

/** DGP: o militar continua ativo (volta ao efetivo) */
export function ManterAtivoModal({ s, onFechar, onFeito }: { s: Saida; onFechar: () => void; onFeito: () => void }) {
  const [motivo, setMotivo] = useState(!s.ome_motivo_id && s.ome_informacao ? s.ome_informacao : '');
  const [erro, setErro] = useState<string | null>(null);
  const [salvando, setSalvando] = useState(false);
  return (
    <Modal aberto titulo="Manter ativo" onFechar={onFechar}
      rodape={<><Botao onClick={onFechar}>Cancelar</Botao><Botao variante="primario" disabled={salvando} onClick={async () => {
        setErro(null);
        if (!motivo.trim()) return setErro('Informe por que o militar continua ativo.');
        setSalvando(true);
        try { await rpc('saida_descartar', { p_id: s.id, p_motivo: motivo }); onFeito(); }
        catch (e) { setErro(msgErro(e)); } finally { setSalvando(false); }
      }}>Manter ativo</Botao></>}>
      <p><strong>{s.posto_completo} {s.nome}</strong> · {s.ome_sigla}</p>
      <p className="nota">O militar volta a contar no efetivo da {s.ome_sigla}, com os afastamentos e férias que já tinha.</p>
      <Campo rotulo="Por que continua ativo *" largura="inteira"><textarea rows={2} value={motivo} onChange={(e) => setMotivo(e.target.value)} placeholder="ex.: erro no pecúlio; cedido sem constar na folha" /></Campo>
      {erro && <Aviso tom="erro">{erro}</Aviso>}
    </Modal>
  );
}

/** botões de uma saída aberta, conforme o perfil; os modais ficam aqui dentro */
export function AcoesSaida({ s, pequeno, onFeito }: { s: Saida; pequeno?: boolean; onFeito?: () => void }) {
  const { gestaoGlobal, podeEditarOme } = useAuth();
  const toast = useToast();
  const [modal, setModal] = useState<'' | 'informar' | 'confirmar' | 'manter'>('');
  if (s.status !== 'ABERTA') return null;
  const podeInformar = gestaoGlobal || podeEditarOme(s.ome_id);
  const feito = (msg: string) => { setModal(''); toast(msg); invalidarSaidas(); onFeito?.(); };
  return (
    <span className="acoes-mini" onClick={(e) => e.stopPropagation()}>
      {podeInformar && !gestaoGlobal && <Botao pequeno={pequeno} variante={s.informado_em ? 'secundario' : 'primario'} onClick={() => setModal('informar')}>{s.informado_em ? 'Alterar informação' : 'Informar'}</Botao>}
      {gestaoGlobal && <Botao pequeno={pequeno} variante="primario" onClick={() => setModal('confirmar')}>Confirmar desligamento</Botao>}
      {gestaoGlobal && <Botao pequeno={pequeno} onClick={() => setModal('manter')}>Manter ativo</Botao>}
      {gestaoGlobal && !pequeno && <Botao variante="secundario" onClick={() => setModal('informar')}>{s.informado_em ? 'Alterar informação' : 'Anotar informação'}</Botao>}
      {modal === 'informar' && <InformarSaidaModal s={s} onFechar={() => setModal('')} onFeito={() => feito('Informação enviada à DGP.')} />}
      {modal === 'manter' && <ManterAtivoModal s={s} onFechar={() => setModal('')} onFeito={() => feito('Militar mantido no efetivo.')} />}
      {modal === 'confirmar' && (
        <DesligamentoModal militar={{ id: s.militar_id, nome: s.nome, posto_completo: s.posto_completo, ome_sigla: s.ome_sigla }} modo="efetivar"
          inicial={{ motivo: s.ome_motivo_id, data: s.ome_data, processo: s.ome_processo_sei, obs: s.ome_informacao }}
          aviso={<Aviso tom="info">Não consta no pecúlio de {fmtData(s.referencia)}.{s.informado_em ? ' Os campos vêm do que a OME informou: confira com a publicação.' : ' A OME ainda não informou o que houve.'}</Aviso>}
          onFechar={() => setModal('')} onFeito={() => feito('Desligamento registrado.')} />
      )}
    </span>
  );
}

/** faixa no topo da ficha de quem não está ativo: saída a confirmar ou desligamento registrado */
export function FaixaSituacao({ m, onMudou, onCorrigir }: { m: any; onMudou: () => void; onCorrigir: (d: any) => void }) {
  const { gestaoGlobal } = useAuth();
  const aConfirmar = m.situacao === 'A_CONFIRMAR';
  const r = useConsulta(`saidas|ficha|${m.id}|${m.situacao}`, async () => {
    if (aConfirmar) {
      const { data, error } = await supabase.from('v_saida_confirmar').select('*').eq('militar_id', m.id).eq('status', 'ABERTA').maybeSingle();
      if (error) throw error;
      return data;
    }
    const { data, error } = await supabase.from('v_desligamento').select('*').eq('militar_id', m.id).maybeSingle();
    if (error) throw error;
    return data;
  });
  const d: any = r.dados;
  if (!d) return null;
  if (aConfirmar) {
    return (
      <div className="faixa-situacao alerta">
        <div>
          <strong>Saída a confirmar.</strong> Não consta no pecúlio de {fmtData(d.referencia)}; está fora do efetivo até a DGP confirmar o desligamento ou mantê-lo ativo.
          <div className="faixa-detalhe"><InformacaoOme s={d} /></div>
        </div>
        <AcoesSaida s={d} onFeito={onMudou} />
      </div>
    );
  }
  return (
    <div className="faixa-situacao">
      <div>
        <strong>Desligado{d.data_situacao ? ` em ${fmtData(d.data_situacao)}` : ''}</strong>
        {d.motivo && <> · {d.motivo} <Badge>{CATEGORIA_DESLIG[d.categoria] || d.categoria}</Badge></>}
        {d.anos_servico != null && <> · {d.anos_servico} anos de serviço</>}
        <div className="faixa-detalhe nota">
          {[d.publicacao_desligamento && `Publicação: ${d.publicacao_desligamento}`, d.processo_sei && `SEI: ${d.processo_sei}`,
            d.registrado_por_nome && `registrado por ${d.registrado_por_nome}${d.registrado_em ? ` em ${fmtDataHora(d.registrado_em)}` : ''}`].filter(Boolean).join(' · ') || 'sem publicação registrada'}
        </div>
      </div>
      {gestaoGlobal && <span className="acoes-mini"><Botao pequeno onClick={() => onCorrigir(d)}>Corrigir desligamento</Botao></span>}
    </div>
  );
}
