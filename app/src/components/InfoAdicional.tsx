// Informações adicionais (versão 1.8): perguntas Sim/Não mantidas pela DGP, respondidas por militar.
// "Não informado" é a ausência de resposta. Pergunta restrita: só a DGP vê e responde (o banco garante).
import { useCallback, useEffect, useState } from 'react';
import { supabase } from '../lib/supabase';
import { useAuth } from '../lib/auth';
import { invalidar, useConsulta } from '../lib/consulta';
import { REGISTRO_TIPO, fmtData, fmtDataHora, msgErro } from '../lib/util';
import { Aviso, Badge, Botao, Campo, Carregando, Modal, Tabela, useToast } from './ui';

export type Pergunta = {
  id: number; pergunta: string; finalidade: string; responde: 'OME' | 'DGP'; restrita: boolean;
  vincula_situacao: string | null; ativo: boolean; ordem: number; sexo?: 'F' | 'M' | null;
};
export type Resposta = {
  militar_id: string; pergunta_id: number; resposta: boolean; processo_sei: string | null;
  registro_funcional_id: string | null; atualizado_em: string;
};

/** Perguntas que o usuário pode ver (as restritas só chegam para a DGP, pela RLS) */
export function usePerguntas(todas = false) {
  return useConsulta(`info:perguntas:${todas}`, async () => {
    let q = supabase.from('info_adicional_pergunta').select('*').order('ordem').order('id');
    if (!todas) q = q.eq('ativo', true);
    const { data, error } = await q;
    if (error) throw error;
    return (data || []) as Pergunta[];
  }, 300_000);
}

const OPCOES: { v: boolean | null; rotulo: string }[] = [{ v: true, rotulo: 'Sim' }, { v: false, rotulo: 'Não' }, { v: null, rotulo: 'Não informado' }];

export function InfoAdicionalMilitar({ m, editavel }: { m: any; editavel: boolean }) {
  const { gestaoGlobal } = useAuth();
  const toast = useToast();
  const perg = usePerguntas(true);
  const [resp, setResp] = useState<Map<number, Resposta> | null>(null);
  const [situacoes, setSituacoes] = useState<any[]>([]);
  const [salvando, setSalvando] = useState<number | null>(null);
  const [detalhe, setDetalhe] = useState<{ p: Pergunta; processo: string; registro: string } | null>(null);

  const carregar = useCallback(async () => {
    const [{ data, error }, rf] = await Promise.all([
      supabase.from('militar_info_adicional').select('*').eq('militar_id', m.id),
      supabase.from('v_registro_funcional').select('id,tipo,detalhe,data_inicio,data_fim,vigente,validacao').eq('militar_id', m.id),
    ]);
    if (error) { toast(msgErro(error), 'erro'); return; }
    setResp(new Map((data || []).map((r: any) => [r.pergunta_id, r])));
    setSituacoes(rf.data || []);
  }, [m.id]); // eslint-disable-line
  useEffect(() => { carregar(); }, [carregar]);

  if (!perg.dados || !resp) return <Carregando />;
  // pergunta desativada continua aparecendo se já tiver resposta
  // pergunta de um só sexo (1.9) não aparece para o outro (sexo não informado: aparece)
  const lista = perg.dados.filter((p) => (p.ativo || resp.has(p.id)) && (!p.sexo || !m.sexo || p.sexo === m.sexo || resp.has(p.id)));
  const podeResponder = (p: Pergunta) => editavel && p.ativo && (gestaoGlobal || (p.responde === 'OME' && !p.restrita));

  const gravar = async (p: Pergunta, v: boolean | null, extra?: { processo_sei: string | null; registro_funcional_id: string | null }) => {
    setSalvando(p.id);
    try {
      if (v === null) {
        const { error } = await supabase.from('militar_info_adicional').delete().eq('militar_id', m.id).eq('pergunta_id', p.id);
        if (error) throw error;
      } else {
        const atual = resp.get(p.id);
        const dados = {
          militar_id: m.id, pergunta_id: p.id, resposta: v,
          processo_sei: extra ? extra.processo_sei : atual?.processo_sei ?? null,
          registro_funcional_id: v ? (extra ? extra.registro_funcional_id : atual?.registro_funcional_id ?? null) : null,
        };
        const { error } = await supabase.from('militar_info_adicional').upsert(dados, { onConflict: 'militar_id,pergunta_id' });
        if (error) throw error;
      }
      await carregar();
      invalidar('cl:info');
      toast('Informação salva.');
    } catch (e) { toast(msgErro(e), 'erro'); } finally { setSalvando(null); }
  };

  if (!lista.length) return <div className="cartao"><div className="cartao-corpo"><p className="nota">Nenhuma pergunta cadastrada pela DGP.</p></div></div>;
  return (
    <div className="cartao"><div className="cartao-corpo">
      <p className="nota">Perguntas definidas pela DGP, cada uma com a sua finalidade. <strong>Não informado</strong> é diferente de <strong>Não</strong>: use-o quando a OME ainda não confirmou a informação.</p>
      <ul className="info-adicional">
        {lista.map((p) => {
          const r = resp.get(p.id);
          const atual = r ? r.resposta : null;
          const pode = podeResponder(p);
          const sit = r?.registro_funcional_id ? situacoes.find((s) => s.id === r.registro_funcional_id) : null;
          return (
            <li key={p.id}>
              <div className="info-pergunta">
                <strong>{p.pergunta}</strong>
                {p.restrita && <> <Badge tom="roxo" title="Só a DGP vê e responde">restrita à DGP</Badge></>}
                {!p.ativo && <> <Badge>desativada</Badge></>}
                <div className="nota">{p.finalidade}</div>
                {r && <div className="nota">Atualizado em {fmtDataHora(r.atualizado_em)}{r.processo_sei ? ` · SEI ${r.processo_sei}` : ''}
                  {p.vincula_situacao && r.resposta && <> · {sit ? <>ligada a {REGISTRO_TIPO[sit.tipo].toLowerCase()} {sit.data_inicio ? `de ${fmtData(sit.data_inicio)}` : ''}{!sit.vigente && ' (não vigente)'}</> : `sem ${REGISTRO_TIPO[p.vincula_situacao].toLowerCase()} ligado`}</>}
                </div>}
              </div>
              <div className="seg" role="group" aria-label={p.pergunta}>
                {OPCOES.map((o) => (
                  <button key={String(o.v)} type="button" className={`seg-opcao ${atual === o.v ? 'ativo' : ''}`} aria-pressed={atual === o.v}
                    disabled={!pode || salvando === p.id} onClick={() => atual !== o.v && gravar(p, o.v)}>{o.rotulo}</button>
                ))}
                {pode && gestaoGlobal && atual === true && (p.restrita || p.vincula_situacao) && (
                  <Botao pequeno variante="fantasma" onClick={() => setDetalhe({ p, processo: r?.processo_sei || '', registro: r?.registro_funcional_id || '' })}>Detalhes</Botao>
                )}
              </div>
            </li>
          );
        })}
      </ul>
      {!editavel && <p className="nota">Somente leitura.</p>}
      {detalhe && (
        <Modal aberto titulo={detalhe.p.pergunta} onFechar={() => setDetalhe(null)}
          rodape={<><Botao onClick={() => setDetalhe(null)}>Cancelar</Botao>
            <Botao variante="primario" onClick={async () => {
              await gravar(detalhe.p, true, { processo_sei: detalhe.processo.trim() || null, registro_funcional_id: detalhe.registro || null });
              setDetalhe(null);
            }}>Salvar</Botao></>}>
          <div className="form-grade">
            <Campo rotulo="Processo SEI" largura="meia" dica="Onde está a documentação. Não registre diagnóstico.">
              <input value={detalhe.processo} onChange={(e) => setDetalhe({ ...detalhe, processo: e.target.value })} placeholder="3900000272.000000/2026-00" />
            </Campo>
            {detalhe.p.vincula_situacao && (
              <Campo rotulo={`${REGISTRO_TIPO[detalhe.p.vincula_situacao]} ligado`} largura="meia" dica="Se a situação funcional decorre desta condição">
                <select value={detalhe.registro} onChange={(e) => setDetalhe({ ...detalhe, registro: e.target.value })}>
                  <option value="">(nenhum)</option>
                  {situacoes.filter((s) => s.tipo === detalhe.p.vincula_situacao && s.validacao !== 'RECUSADO').map((s) => (
                    <option key={s.id} value={s.id}>{s.detalhe || REGISTRO_TIPO[s.tipo]} · {s.data_inicio ? fmtData(s.data_inicio) : 'sem início'}{s.data_fim ? ` a ${fmtData(s.data_fim)}` : ''}{s.vigente ? '' : ' (não vigente)'}</option>
                  ))}
                </select>
              </Campo>
            )}
          </div>
          {detalhe.p.vincula_situacao && !situacoes.some((s) => s.tipo === detalhe.p.vincula_situacao) &&
            <Aviso tom="info">O militar não tem {REGISTRO_TIPO[detalhe.p.vincula_situacao].toLowerCase()} registrado. Lance-o na aba Situações funcionais para poder ligá-lo aqui.</Aviso>}
        </Modal>
      )}
    </div></div>
  );
}

// ======================================================================= Administração > Informações adicionais (DGP)
export function PerguntasAdmin() {
  const toast = useToast();
  const perg = usePerguntas(true);
  const [edit, setEdit] = useState<any>(null);
  const contagem = useConsulta('info:contagem', async () => {
    const { data, error } = await supabase.rpc('info_adicional_contagem');
    if (error) return new Map<number, any>();
    return new Map((data || []).map((x: any) => [x.pergunta_id, x]));
  }, 60_000);
  const salvar = async () => {
    try {
      if ((edit.pergunta || '').trim().length < 5 || (edit.finalidade || '').trim().length < 5) throw new Error('Escreva a pergunta e a finalidade.');
      const d = {
        pergunta: edit.pergunta.trim(), finalidade: edit.finalidade.trim(),
        responde: edit.restrita ? 'DGP' : edit.responde, restrita: !!edit.restrita,
        vincula_situacao: edit.vincula_situacao || null, ativo: edit.ativo !== false, ordem: Number(edit.ordem) || 100,
        ...('sexo' in (perg.dados?.[0] || {}) ? { sexo: edit.sexo || null } : {}),
      };
      const { error } = edit.id ? await supabase.from('info_adicional_pergunta').update(d).eq('id', edit.id) : await supabase.from('info_adicional_pergunta').insert(d);
      if (error) throw error;
      toast('Pergunta salva.'); setEdit(null); perg.recarregar(); invalidar('info:perguntas'); invalidar('cl:info');
    } catch (e) { toast(msgErro(e), 'erro'); }
  };
  return (
    <>
      <div className="pagina-cab">
        <p className="nota">Perguntas Sim/Não que aparecem na aba <strong>Informações adicionais</strong> da ficha e nas Consultas. Só crie uma pergunta com finalidade clara (LGPD) e prefira importar de um sistema oficial quando o dado existir lá. Pergunta <strong>restrita</strong>: só a DGP vê e responde. Para tirar de uso, desative (as respostas ficam guardadas).</p>
        <div className="acoes"><Botao variante="primario" onClick={() => setEdit({ pergunta: '', finalidade: '', responde: 'OME', restrita: false, vincula_situacao: '', ativo: true, ordem: 100 })}>+ Pergunta</Botao></div>
      </div>
      {!perg.dados ? <Carregando /> : <Tabela linhas={perg.dados} chave={(p) => String(p.id)} onLinha={(p) => setEdit({ ...p, vincula_situacao: p.vincula_situacao || '', sexo: p.sexo || '' })} vazio="Nenhuma pergunta cadastrada."
        colunas={[
          { id: 'ordem', titulo: 'Ordem' },
          { id: 'pergunta', titulo: 'Pergunta', render: (p) => <>{p.pergunta}<div className="nota">{p.finalidade}</div></> },
          { id: 'responde', titulo: 'Quem responde', render: (p) => (p.restrita ? <Badge tom="roxo">DGP · restrita</Badge> : p.responde === 'DGP' ? 'DGP' : 'OME') },
          { id: 'vincula_situacao', titulo: 'Liga a', render: (p) => (p.vincula_situacao ? REGISTRO_TIPO[p.vincula_situacao] : '') },
          { id: 'sexo', titulo: 'Para', render: (p) => (p.sexo === 'F' ? 'Só feminino' : p.sexo === 'M' ? 'Só masculino' : 'Todos') },
          { id: 'resp', titulo: 'Respostas', ordenavel: false, render: (p) => { const c = contagem.dados?.get(p.id); return c ? `${c.sim} sim · ${c.nao} não` : <span className="nota">—</span>; } },
          { id: 'ativo', titulo: 'Situação', render: (p) => (p.ativo ? <Badge tom="verde">ativa</Badge> : <Badge>desativada</Badge>) },
        ]} />}
      {edit && (
        <Modal aberto titulo={edit.id ? 'Editar pergunta' : 'Nova pergunta'} onFechar={() => setEdit(null)}
          rodape={<><Botao onClick={() => setEdit(null)}>Cancelar</Botao><Botao variante="primario" onClick={salvar}>Salvar</Botao></>}>
          <div className="form-grade">
            <Campo rotulo="Pergunta *" largura="inteira" dica="Que se responda com Sim ou Não"><input value={edit.pergunta} onChange={(e) => setEdit({ ...edit, pergunta: e.target.value })} placeholder="Ex.: É voluntário para o PJES?" /></Campo>
            <Campo rotulo="Finalidade *" largura="inteira" dica="Para que a DGP usa esta informação (aparece para quem responde)"><input value={edit.finalidade} onChange={(e) => setEdit({ ...edit, finalidade: e.target.value })} /></Campo>
            <Campo rotulo="Quem responde">
              <select value={edit.restrita ? 'DGP' : edit.responde} disabled={edit.restrita} onChange={(e) => setEdit({ ...edit, responde: e.target.value })}>
                <option value="OME">OME (e DGP)</option><option value="DGP">Só a DGP</option>
              </select>
            </Campo>
            <Campo rotulo="Ligar a situação funcional" dica="Opcional: permite indicar que a situação decorre desta resposta">
              <select value={edit.vincula_situacao} onChange={(e) => setEdit({ ...edit, vincula_situacao: e.target.value })}>
                <option value="">(não)</option>{Object.entries(REGISTRO_TIPO).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select>
            </Campo>
            <Campo rotulo="Aplica-se a" dica="Pergunta de um só sexo não aparece na ficha dos demais">
              <select value={edit.sexo || ''} onChange={(e) => setEdit({ ...edit, sexo: e.target.value })}>
                <option value="">Todos</option><option value="F">Só militares do sexo feminino</option><option value="M">Só militares do sexo masculino</option>
              </select>
            </Campo>
            <Campo rotulo="Ordem"><input type="number" value={edit.ordem} onChange={(e) => setEdit({ ...edit, ordem: e.target.value })} /></Campo>
            <label className="check"><input type="checkbox" checked={!!edit.restrita} onChange={(e) => setEdit({ ...edit, restrita: e.target.checked })} /> Restrita: só a DGP vê e responde (dado sensível)</label>
            <label className="check"><input type="checkbox" checked={edit.ativo !== false} onChange={(e) => setEdit({ ...edit, ativo: e.target.checked })} /> Ativa</label>
          </div>
          {edit.id && <Aviso tom="info">Mudar o texto muda a pergunta para todas as respostas já dadas. Se o sentido mudar, desative esta e crie outra.</Aviso>}
        </Modal>
      )}
    </>
  );
}
