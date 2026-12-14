// Situações funcionais informadas pelas OMEs (versão 1.8): a DGP valida ou recusa; a OME acompanha.
import { useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { useAuth } from '../lib/auth';
import { invalidar, useConsulta } from '../lib/consulta';
import { REGISTRO_TIPO, fmtData, fmtDataHora, msgErro, rpc } from '../lib/util';
import { Aviso, Badge, Botao, Campo, Carregando, Modal, Tabela, useToast } from './ui';

export const badgeValidacao = (v?: string | null, motivo?: string | null) =>
  v === 'PENDENTE' ? <Badge tom="amarelo" title="Informada pela OME, aguardando a DGP">aguardando DGP</Badge>
    : v === 'RECUSADO' ? <Badge tom="vermelho" title={motivo || ''}>recusada</Badge>
      : <Badge tom="verde">validada</Badge>;

/** Recusa com motivo (a OME vê o motivo) */
export function RecusarModal({ ids, onFechar, onFeito }: { ids: string[]; onFechar: () => void; onFeito: () => void }) {
  const toast = useToast();
  const [motivo, setMotivo] = useState('');
  const [erro, setErro] = useState<string | null>(null);
  return (
    <Modal aberto titulo={`Recusar ${ids.length} situação(ões) funcional(is)`} onFechar={onFechar}
      rodape={<><Botao onClick={onFechar}>Cancelar</Botao><Botao variante="perigo" onClick={async () => {
        try { await rpc('registro_funcional_validar', { p_ids: ids, p_validar: false, p_motivo: motivo }); toast('Recusada(s).'); onFeito(); }
        catch (e) { setErro(msgErro(e)); }
      }}>Recusar</Botao></>}>
      <Campo rotulo="Motivo *" largura="inteira" dica="A OME verá este texto. Ex.: falta o laudo da junta no processo SEI.">
        <textarea rows={3} value={motivo} onChange={(e) => setMotivo(e.target.value)} />
      </Campo>
      {erro && <Aviso tom="erro">{erro}</Aviso>}
    </Modal>
  );
}

export function ValidacoesSituacoes() {
  const { gestaoGlobal, escopo } = useAuth();
  const toast = useToast();
  const [ver, setVer] = useState<'PENDENTE' | 'RECUSADO'>('PENDENTE');
  const [marcados, setMarcados] = useState<Set<string>>(new Set());
  const [recusar, setRecusar] = useState<string[] | null>(null);
  const lista = useConsulta(`validacoes|${escopo}`, async () => {
    let q = supabase.from('v_registro_funcional').select('*').neq('validacao', 'VALIDADO').order('informado_em', { ascending: true });
    if (escopo) q = q.eq('ome_id', escopo);
    const { data, error } = await q; if (error) throw error; return data || [];
  }, 30_000);
  const linhas = useMemo(() => (lista.dados || []).filter((r: any) => r.validacao === ver), [lista.dados, ver]);
  const feito = () => { setMarcados(new Set()); setRecusar(null); lista.recarregar(); ['pendencias', 'painel', 'efetivo'].forEach(invalidar); };
  const validar = async (ids: string[]) => {
    try { const n = await rpc<number>('registro_funcional_validar', { p_ids: ids, p_validar: true }); toast(`${n} validada(s).`); feito(); }
    catch (e) { toast(msgErro(e), 'erro'); }
  };
  const n = (v: string) => (lista.dados || []).filter((r: any) => r.validacao === v).length;
  return (
    <>
      <div className="pagina-cab">
        <p className="nota">{gestaoGlobal
          ? 'Readaptação, horário especial, acumulação de cargo e PCD informados pelas OMEs. Confira o processo SEI e valide ou recuse (com motivo). Enquanto aguarda, a situação já aparece na ficha com o selo "aguardando DGP".'
          : 'Situações funcionais que a sua OME informou e ainda não foram validadas pela DGP. As recusadas mostram o motivo: corrija na ficha (volta para a DGP) ou exclua.'}</p>
        <div className="acoes">
          <Botao variante={ver === 'PENDENTE' ? 'primario' : 'secundario'} pequeno onClick={() => { setVer('PENDENTE'); setMarcados(new Set()); }}>Aguardando ({n('PENDENTE')})</Botao>
          <Botao variante={ver === 'RECUSADO' ? 'primario' : 'secundario'} pequeno onClick={() => { setVer('RECUSADO'); setMarcados(new Set()); }}>Recusadas ({n('RECUSADO')})</Botao>
        </div>
      </div>
      {gestaoGlobal && ver === 'PENDENTE' && marcados.size > 0 && (
        <div className="acoes-lote">
          <span>{marcados.size} selecionada(s)</span>
          <Botao variante="primario" pequeno onClick={() => validar([...marcados])}>Validar</Botao>
          <Botao variante="perigo" pequeno onClick={() => setRecusar([...marcados])}>Recusar</Botao>
        </div>
      )}
      {!lista.dados ? <Carregando /> : <Tabela linhas={linhas} chave={(r: any) => r.id} compacta
        vazio={ver === 'PENDENTE' ? 'Nenhuma situação funcional aguardando validação.' : 'Nenhuma situação funcional recusada.'}
        colunas={[
          ...(gestaoGlobal && ver === 'PENDENTE' ? [{ id: '_m', titulo: '', ordenavel: false, render: (r: any) => (
            <input type="checkbox" aria-label={`Selecionar ${r.nome}`} checked={marcados.has(r.id)}
              onChange={(e) => setMarcados((s) => { const x = new Set(s); e.target.checked ? x.add(r.id) : x.delete(r.id); return x; })} />) }] : []),
          { id: 'nome', titulo: 'Militar', valor: (r: any) => r.nome, render: (r: any) => <><Link to={`/militar/${r.militar_id}?aba=situacoes`}><strong>{r.posto_completo}</strong> {r.nome}</Link><div className="nota">{r.matricula} · {r.ome_sigla}</div></> },
          { id: 'tipo', titulo: 'Situação', render: (r: any) => <>{REGISTRO_TIPO[r.tipo]}{r.detalhe && <div className="nota">{r.detalhe}</div>}</> },
          { id: 'data_inicio', titulo: 'Período', render: (r: any) => `${fmtData(r.data_inicio) || 'sem início'} a ${fmtData(r.data_fim) || 'indeterminado'}` },
          { id: 'processo_sei', titulo: 'Processo SEI', render: (r: any) => r.processo_sei || <Badge tom="amarelo">sem processo</Badge> },
          { id: 'informado_em', titulo: 'Informada em', render: (r: any) => fmtDataHora(r.informado_em) },
          ...(ver === 'RECUSADO' ? [{ id: 'motivo_recusa', titulo: 'Motivo da recusa' }] : []),
          ...(gestaoGlobal && ver === 'PENDENTE' ? [{ id: '_a', titulo: '', ordenavel: false, render: (r: any) => (
            <span className="acoes-mini"><Botao pequeno onClick={() => validar([r.id])}>Validar</Botao><Botao pequeno variante="fantasma" onClick={() => setRecusar([r.id])}>Recusar</Botao></span>) }] : []),
        ]} />}
      {recusar && <RecusarModal ids={recusar} onFechar={() => setRecusar(null)} onFeito={feito} />}
    </>
  );
}
