import { useEffect, useState, type ReactNode } from 'react';
import { supabase } from '../lib/supabase';
import { useConsulta } from '../lib/consulta';
import { CATEGORIA_DESLIG, hojeISO, msgErro, rpc } from '../lib/util';
import { Aviso, Botao, Campo, Modal } from './ui';

export type Motivo = { id: number; nome: string; situacao: string; ativo: boolean; categoria?: string; ordem: number };
export const useMotivos = () => useConsulta('motivos', async () => {
  const { data, error } = await supabase.from('motivo_desligamento').select('*').order('ordem');
  if (error) throw error;
  return data as Motivo[];
}, 600_000);

/** lista de motivos agrupada pela categoria (Lei 6.783/1974); o motivo atual aparece mesmo se inativo */
export function SelectMotivo({ motivos, valor, onChange, incluirId, vazio = 'Selecione' }: {
  motivos: Motivo[]; valor: string; onChange: (v: string) => void; incluirId?: number | null; vazio?: string;
}) {
  const lista = motivos.filter((m) => m.ativo || m.id === incluirId);
  const cats = Object.keys(CATEGORIA_DESLIG).filter((c) => lista.some((m) => (m.categoria || 'OUTRO') === c));
  return (
    <select value={valor} onChange={(e) => onChange(e.target.value)} aria-label="Motivo">
      <option value="">{vazio}</option>
      {cats.map((c) => (
        <optgroup key={c} label={CATEGORIA_DESLIG[c]}>
          {lista.filter((m) => (m.categoria || 'OUTRO') === c).map((m) => <option key={m.id} value={m.id}>{m.nome}{m.ativo ? '' : ' (antigo)'}</option>)}
        </optgroup>
      ))}
    </select>
  );
}

type Inicial = { motivo?: number | null; data?: string | null; publicacao?: string | null; processo?: string | null; obs?: string | null };

/**
 * modo 'efetivar' = DGP registra (também confirma uma saída a confirmar);
 * modo 'corrigir' = DGP corrige um desligamento já registrado, sem reincluir;
 * modo 'pedido' = legado (OME pedia à DGP, desativado desde a 1.4.1).
 */
export default function DesligamentoModal({ militar, modo, inicial, aviso, onFechar, onFeito }: {
  militar: { id: string; nome: string; posto_completo: string; ome_sigla: string } | null; modo: 'efetivar' | 'pedido' | 'corrigir';
  inicial?: Inicial; aviso?: ReactNode; onFechar: () => void; onFeito: () => void;
}) {
  const motivos = useMotivos().dados || [];
  const [f, setF] = useState<any>({});
  const [erro, setErro] = useState<string | null>(null);
  const [salvando, setSalvando] = useState(false);
  useEffect(() => {
    setF({ data: inicial?.data || hojeISO(), motivo: inicial?.motivo ? String(inicial.motivo) : '', publicacao: inicial?.publicacao || '',
           processo: inicial?.processo || '', obs: inicial?.obs || '', just: '' });
    setErro(null);
  }, [militar?.id]); // eslint-disable-line
  if (!militar) return null;
  const set = (k: string, v: string) => setF((x: any) => ({ ...x, [k]: v }));
  const corrigir = modo === 'corrigir';
  const enviar = async () => {
    setErro(null);
    if (!f.motivo) return setErro('Escolha o motivo.');
    if (!f.data) return setErro('Informe a data.');
    if (modo !== 'pedido' && !f.publicacao.trim() && !f.processo.trim()) return setErro('Informe a publicação (BG/DOE) ou o processo SEI.');
    if (corrigir && !f.just.trim()) return setErro('Diga o que está sendo corrigido.');
    setSalvando(true);
    try {
      if (corrigir) {
        await rpc('desligamento_corrigir', { p_militar: militar.id, p_motivo: Number(f.motivo), p_data: f.data, p_publicacao: f.publicacao || null,
          p_processo: f.processo || null, p_justificativa: f.just });
      } else {
        const args = { p_militar: militar.id, p_motivo: Number(f.motivo), p_data: f.data, p_publicacao: f.publicacao || null, p_processo: f.processo || null, p_observacao: f.obs || null };
        await rpc(modo === 'efetivar' ? 'desligar_militar' : 'solicitar_desligamento', args);
      }
      onFeito();
    } catch (e) { setErro(msgErro(e)); } finally { setSalvando(false); }
  };
  const titulo = corrigir ? 'Corrigir desligamento' : modo === 'efetivar' ? 'Registrar desligamento' : 'Comunicar desligamento à DGP';
  return (
    <Modal aberto titulo={titulo} onFechar={onFechar}
      rodape={<><Botao onClick={onFechar}>Cancelar</Botao><Botao variante={modo === 'efetivar' ? 'perigo' : 'primario'} disabled={salvando} onClick={enviar}>
        {corrigir ? 'Salvar correção' : modo === 'efetivar' ? 'Desligar do efetivo' : 'Enviar pedido'}</Botao></>}>
      <p><strong>{militar.posto_completo} {militar.nome}</strong> · {militar.ome_sigla}</p>
      {aviso}
      {modo === 'pedido' && <Aviso tom="info">O desligamento é registrado pela DGP. Este pedido entra na fila da DGP, que confere e efetiva (ou devolve com observação).</Aviso>}
      <div className="form-grade">
        <Campo rotulo="Motivo *" largura="meia">
          <SelectMotivo motivos={motivos} valor={f.motivo} onChange={(v) => set('motivo', v)} incluirId={inicial?.motivo} />
        </Campo>
        <Campo rotulo="Data *"><input type="date" value={f.data} onChange={(e) => set('data', e.target.value)} /></Campo>
        <Campo rotulo={`Publicação (BG/DOE)${modo !== 'pedido' ? ' *' : ''}`} dica="ex.: BG nº 210/2026 · basta a publicação ou o SEI"><input value={f.publicacao} onChange={(e) => set('publicacao', e.target.value)} /></Campo>
        <Campo rotulo="Processo SEI"><input value={f.processo} onChange={(e) => set('processo', e.target.value)} /></Campo>
        {corrigir
          ? <Campo rotulo="O que está sendo corrigido *" largura="inteira"><input value={f.just} onChange={(e) => set('just', e.target.value)} placeholder="ex.: data conforme o BG; motivo era licenciamento a pedido" /></Campo>
          : <Campo rotulo="Observação" largura="inteira"><input value={f.obs} onChange={(e) => set('obs', e.target.value)} /></Campo>}
      </div>
      {modo === 'efetivar' && <Aviso tom="alerta">Afastamentos e situações funcionais em aberto serão encerrados na véspera da data do desligamento e as férias programadas a partir dela, canceladas. O militar sai do efetivo ativo, mas a ficha e o histórico são mantidos.</Aviso>}
      {corrigir && <Aviso tom="info">A correção muda os dados do desligamento e da movimentação correspondente. Férias, afastamentos e situações funcionais encerrados no registro original não são recalculados.</Aviso>}
      {erro && <Aviso tom="erro">{erro}</Aviso>}
    </Modal>
  );
}
