// Importação do pecúlio (versão 1.7): só para quem tem a permissão "Pode importar o pecúlio".
// 1) lê a planilha no navegador; 2) o banco compara campo a campo (nada é gravado);
// 3) a DGP confere, desmarca o que não quer e confirma; 4) o banco grava só o confirmado.
// Mudança de OME vira transferência registrada; matrícula nova vira inclusão (se marcada).
import { useMemo, useState } from 'react';
import { useDominios } from '../lib/dominios';
import { invalidar } from '../lib/consulta';
import { fmtData, hojeISO, matriculaValida, msgErro, rpc, semAcento } from '../lib/util';
import { Abas, Aviso, Badge, Botao, Campo, Modal, Tabela, useToast } from '../components/ui';
import type { LinhaPeculio } from '../lib/excel';

const ROTULO: Record<string, string> = {
  posto_id: 'Posto/graduação', quadro_sigla: 'Quadro', ome_id: 'OME', ordem_antiguidade: 'Antiguidade', nome: 'Nome',
  nome_guerra: 'Nome de guerra', numero_funcional: 'Nº funcional', rg_militar: 'RG militar', sexo: 'Sexo', orgao_cessao: 'Órgão de cessão',
  data_nascimento: 'Nascimento', data_ingresso: 'Data de ingresso', ano_ingresso: 'Ano de ingresso', data_promocao: 'Última promoção',
};
const IMPORTANTES = new Set(['ome_id', 'posto_id', 'quadro_sigla', 'nome']);
const PRESENTES: Record<string, string[]> = { posto: ['posto_id', 'quadro_sigla'], ome: ['ome_id'] };
// siglas do pecúlio que diferem das do sistema
const OME_ALIAS: Record<string, string> = { SG: 'SCG' };

const chaveSigla = (s: string) => semAcento(s).toUpperCase().replace(/[º°ª]/g, '').replace(/[\s./-]/g, '');
const chavePosto = (s: string) => {
  let k = semAcento(s).toUpperCase().replace(/[°ª]/g, 'º').replace(/[\s.]/g, '');
  k = k.replace(/^(\d)(TEN|SGT)$/, '$1º$2');
  return ({ TENENTECORONEL: 'TENCEL', ASPIRANTE: 'ASP', ASPOF: 'ASP', SUBTENENTE: 'SUBTEN', CABO: 'CB', SOLDADO: 'SD', CORONEL: 'CEL', MAJOR: 'MAJ', CAPITAO: 'CAP' } as Record<string, string>)[k] || k;
};

type Alteracao = { militar_id: string; matricula: string; nome: string; nome_guerra: string | null; posto: string; ome: string;
  campos: { campo: string; antes: string | null; depois: string | null; antes_txt: string | null; depois_txt: string | null }[] };
type Resultado = { total_linhas: number; iguais: number; alteracoes: Alteracao[]; novos: any[]; ausentes: any[]; fora_de_servico: any[]; duplicadas: string[];
  retornos?: { militar_id: string; matricula: string; nome: string }[];
  rg_conflitos?: { matricula: string; rg: string; motivo: string }[] };

export default function ImportarPeculio({ onFechar }: { onFechar: () => void }) {
  const dom = useDominios();
  const toast = useToast();
  const [etapa, setEtapa] = useState<'arquivo' | 'revisao' | 'confirmar' | 'feito'>('arquivo');
  const [referencia, setReferencia] = useState(hojeISO());
  const [documento, setDocumento] = useState('');
  const [lendo, setLendo] = useState('');
  const [erro, setErro] = useState<string | null>(null);
  const [leitura, setLeitura] = useState<{ arquivo: string; aba: string; colunas: { campo: string; rotulo: string }[]; ignoradas: string[]; problemas: { linha: number; matricula: string; problema: string }[] } | null>(null);
  const [res, setRes] = useState<Resultado | null>(null);
  const [desmarcados, setDesmarcados] = useState<Set<string>>(new Set());
  const [camposOff, setCamposOff] = useState<Set<string>>(new Set());
  const [novosOk, setNovosOk] = useState<Set<string>>(new Set());
  const [aba, setAba] = useState('alteracoes');
  const [filtroCampo, setFiltroCampo] = useState('');
  const [busca, setBusca] = useState('');
  const [conferi, setConferi] = useState(false);
  const [semAusencias, setSemAusencias] = useState(false);   // marcado = não registrar as ausências
  const [gravando, setGravando] = useState(false);
  const [feito, setFeito] = useState<any>(null);

  const postoPorChave = useMemo(() => new Map((dom?.postos || []).map((p) => [chavePosto(p.sigla), p.id])), [dom]);
  const omePorChave = useMemo(() => new Map((dom?.omes || []).map((o) => [chaveSigla(o.sigla), o.id])), [dom]);

  const ler = async (f: File) => {
    setErro(null); setLendo(`Lendo ${f.name}…`);
    try {
      const { lerPlanilhaPeculio } = await import('../lib/excel');
      const lido = await lerPlanilhaPeculio(f);
      const problemas: { linha: number; matricula: string; problema: string }[] = [];
      const vistos = new Set<string>();
      const linhas = lido.linhas.map((l: LinhaPeculio) => {
        const posto_id = l.posto ? postoPorChave.get(chavePosto(l.posto)) ?? null : null;
        const omeK = chaveSigla(OME_ALIAS[l.ome.toUpperCase()] || l.ome);
        const ome_id = l.ome ? omePorChave.get(omeK) ?? null : null;
        if (!/^\d{6}-\d$/.test(l.matricula) || !matriculaValida(l.matricula)) problemas.push({ linha: l.linha, matricula: l.matricula, problema: 'Matrícula fora do formato ou com dígito verificador inválido' });
        if (l.posto && posto_id == null) problemas.push({ linha: l.linha, matricula: l.matricula, problema: `Posto/graduação "${l.posto}" não reconhecido: não será comparado` });
        if (l.ome && ome_id == null) problemas.push({ linha: l.linha, matricula: l.matricula, problema: `OME "${l.ome}" não existe no sistema: não será comparada` });
        if (vistos.has(l.matricula)) problemas.push({ linha: l.linha, matricula: l.matricula, problema: 'Matrícula repetida na planilha: não será comparada' });
        vistos.add(l.matricula);
        return { linha: l.linha, matricula: l.matricula, posto_id, quadro_sigla: l.quadro, ome_id, nome: l.nome, nome_guerra: l.nome_guerra,
          numero_funcional: l.numero_funcional, rg_militar: l.rg_militar, sexo: l.sexo, orgao_cessao: l.orgao_cessao, ordem_antiguidade: l.ordem_antiguidade,
          ano_ingresso: l.ano_ingresso, data_nascimento: l.data_nascimento, data_ingresso: l.data_ingresso, data_promocao: l.data_promocao };
      });
      if (!linhas.length) throw new Error('A planilha não tem linhas com matrícula.');
      const presentes = lido.colunas.flatMap((c) => PRESENTES[c.campo] || [c.campo]).filter((c) => c !== 'matricula');
      setLendo(`Comparando ${linhas.length.toLocaleString('pt-BR')} linhas com o cadastro…`);
      const r = await rpc<Resultado>('peculio_comparar', { p_linhas: linhas, p_presentes: presentes });
      setLeitura({ arquivo: f.name, aba: lido.aba, colunas: lido.colunas, ignoradas: lido.ignoradas, problemas });
      setRes(r); setDesmarcados(new Set()); setCamposOff(new Set()); setNovosOk(new Set()); setConferi(false);
      setAba(r.alteracoes.length ? 'alteracoes' : r.novos.length ? 'novos' : 'ausentes');
      setEtapa('revisao');
    } catch (e) { setErro(msgErro(e)); } finally { setLendo(''); }
  };

  // contagens por campo (para o resumo e para ligar/desligar um tipo de alteração)
  const porCampo = useMemo(() => {
    const m = new Map<string, number>();
    res?.alteracoes.forEach((a) => a.campos.forEach((c) => m.set(c.campo, (m.get(c.campo) || 0) + 1)));
    return [...m.entries()].sort((a, b) => Number(IMPORTANTES.has(b[0])) - Number(IMPORTANTES.has(a[0])) || b[1] - a[1]);
  }, [res]);
  const camposValidos = (a: Alteracao) => a.campos.filter((c) => !camposOff.has(c.campo));
  const selecionadas = (res?.alteracoes || []).filter((a) => !desmarcados.has(a.militar_id) && camposValidos(a).length > 0);
  const novosSel = (res?.novos || []).filter((n) => novosOk.has(n.matricula) && !n.problema);
  const resumoSel = {
    transferencias: selecionadas.filter((a) => camposValidos(a).some((c) => c.campo === 'ome_id')).length,
    postos: selecionadas.filter((a) => camposValidos(a).some((c) => c.campo === 'posto_id')).length,
  };
  const b = semAcento(busca).toLowerCase();
  const visiveis = (res?.alteracoes || []).filter((a) => (!filtroCampo || a.campos.some((c) => c.campo === filtroCampo))
    && (!b || semAcento(`${a.nome} ${a.nome_guerra || ''} ${a.matricula}`).toLowerCase().includes(b)));
  const ativosAprox = res ? res.total_linhas - res.novos.length + res.ausentes.length : 0;
  const parcial = !!res && res.ausentes.length > 0 && (res.total_linhas < ativosAprox * 0.8 || res.ausentes.length > Math.max(20, ativosAprox / 10));
  const registrarAus = !!res && res.ausentes.length > 0 && !parcial && !semAusencias;
  const retornos = res?.retornos || [];
  const temAlgo = selecionadas.length + novosSel.length + (registrarAus ? res!.ausentes.length : 0) + retornos.length > 0;

  const marcarTodos = (on: boolean) => setDesmarcados((d) => { const n = new Set(d); visiveis.forEach((a) => (on ? n.delete(a.militar_id) : n.add(a.militar_id))); return n; });
  const exportar = async () => {
    if (!res) return;
    const { exportarComparacaoPeculio } = await import('../lib/excel');
    await exportarComparacaoPeculio({
      alteracoes: res.alteracoes.map((a) => ({ ...a, marcado: selecionadas.includes(a), campos: a.campos.map((c) => ({ ...c, rotulo: ROTULO[c.campo] || c.campo })) })),
      novos: res.novos.map((n) => ({ ...n, marcado: novosOk.has(n.matricula) })), ausentes: res.ausentes, fora: res.fora_de_servico,
    }, referencia);
  };
  const aplicar = async () => {
    setGravando(true); setErro(null);
    try {
      const alteracoes = selecionadas.map((a) => ({ militar_id: a.militar_id, campos: Object.fromEntries(camposValidos(a).map((c) => [c.campo, c.depois])) }));
      const r = await rpc('peculio_aplicar', { p_referencia: referencia, p_documento: documento || null, p_alteracoes: alteracoes, p_novos: novosSel,
        p_ausentes: registrarAus ? res!.ausentes.map((a) => a.militar_id) : [], p_retornos: retornos.map((x) => x.militar_id) });
      setFeito(r); setEtapa('feito');
      invalidar('');
      toast('Pecúlio aplicado.');
    } catch (e) { setErro(msgErro(e)); } finally { setGravando(false); }
  };

  const valorTxt = (c: Alteracao['campos'][number], lado: 'antes' | 'depois') => {
    const v = lado === 'antes' ? c.antes_txt : c.depois_txt;
    return v == null || v === '' ? <span className="nota">vazio</span> : c.campo === 'sexo' ? (v === 'M' ? 'Masculino' : 'Feminino') : v;
  };

  // ------------------------------------------------------------------ telas
  if (etapa === 'feito') return (
    <Modal aberto titulo="Pecúlio aplicado" onFechar={onFechar} rodape={<Botao variante="primario" onClick={onFechar}>Fechar</Botao>}>
      <div className="mini-kpis">
        <div><strong>{feito?.militares_atualizados ?? 0}</strong><span>militares atualizados</span></div>
        <div><strong>{feito?.transferencias ?? 0}</strong><span>transferências registradas</span></div>
        <div><strong>{feito?.mudancas_de_posto ?? 0}</strong><span>mudanças de posto</span></div>
        <div><strong>{feito?.inclusoes ?? 0}</strong><span>inclusões</span></div>
        <div><strong>{feito?.ausencias ?? 0}</strong><span>saídas a confirmar</span></div>
        {!!feito?.retornos && <div><strong>{feito.retornos}</strong><span>voltaram ao efetivo</span></div>}
      </div>
      {!!feito?.ausencias && <Aviso tom="info">Os {feito.ausencias} militares que não constam no pecúlio saíram da contagem do efetivo e estão em Efetivo &gt; Saídas a confirmar. As OMEs foram avisadas pelo sino para informar o que houve.</Aviso>}
      <p className="nota">Tudo ficou no histórico de alterações com a origem "pecúlio". As transferências e inclusões aparecem em Movimentações com o documento "Pecúlio de {fmtData(referencia)}".
        {feito?.mudancas_de_posto ? ' Quem mudou de posto sem número de antiguidade na planilha ficou sem antiguidade até o próximo almanaque.' : ''}</p>
    </Modal>
  );

  if (etapa === 'arquivo' || !res || !leitura) return (
    <Modal aberto titulo="Importar o pecúlio" onFechar={onFechar} rodape={<Botao onClick={onFechar}>Cancelar</Botao>}>
      <p>O sistema lê a planilha, compara cada militar com o cadastro e mostra as diferenças. <strong>Nada é gravado antes da sua confirmação.</strong></p>
      <div className="form-grade">
        <Campo rotulo="Data do pecúlio *" dica="Data em que o pecúlio foi extraído"><input type="date" value={referencia} max={hojeISO()} onChange={(e) => setReferencia(e.target.value)} /></Campo>
        <Campo rotulo="Documento ou observação" largura="meia"><input value={documento} onChange={(e) => setDocumento(e.target.value)} placeholder="Ex.: SEI 3900000000.000000/2026-00" /></Campo>
        <Campo rotulo="Planilha do pecúlio (.xlsx) *" largura="inteira">
          <input type="file" accept=".xlsx,.xlsm,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" disabled={!!lendo || !referencia}
            onChange={(e) => { const f = e.target.files?.[0]; if (f) ler(f); e.target.value = ''; }} />
        </Campo>
      </div>
      {lendo && <Aviso tom="info">{lendo}</Aviso>}
      {erro && <Aviso tom="erro">{erro}</Aviso>}
      <p className="nota">Colunas reconhecidas pelo título: Matrícula, Posto/ Grad (com o quadro), OME, Nome, Nome de Guerra, nº Funcional, SEXO, ÓRGÃO e, se houver,
        Antiguidade, Data de nascimento, Data de ingresso/praça, Ano de ingresso e Data da última promoção. Célula vazia não apaga o que está no sistema
        (exceto ÓRGÃO: vazio ou CBMPE = não cedido). Seção, atividade, contato, endereço e afastamentos não são tocados.</p>
    </Modal>
  );

  if (etapa === 'confirmar') return (
    <Modal aberto titulo="Confirmar a atualização pelo pecúlio" onFechar={() => setEtapa('revisao')}
      rodape={<><Botao onClick={() => setEtapa('revisao')}>Voltar à conferência</Botao>
        <Botao variante="primario" disabled={!conferi || gravando || !temAlgo} onClick={aplicar}>{gravando ? 'Gravando…' : 'Gravar'}</Botao></>}>
      <p>Pecúlio de <strong>{fmtData(referencia)}</strong>{documento ? ` · ${documento}` : ''}. Serão gravados:</p>
      <ul className="lista-simples">
        <li><strong>{selecionadas.length}</strong> militar(es) com dados atualizados</li>
        <li><strong>{resumoSel.transferencias}</strong> transferência(s) de OME, registradas em Movimentações (a seção da OME antiga é retirada)</li>
        <li><strong>{resumoSel.postos}</strong> mudança(s) de posto/graduação</li>
        <li><strong>{novosSel.length}</strong> inclusão(ões) de militar novo</li>
        {res.ausentes.length > 0 && (parcial
          ? <li>Os <strong>{res.ausentes.length}</strong> fora do pecúlio <strong>não</strong> serão registrados: a planilha parece parcial.</li>
          : <li>
              <strong>{registrarAus ? res.ausentes.length : 0}</strong> saída(s) a confirmar: quem não consta no pecúlio deixa de contar no efetivo até a DGP decidir (Efetivo &gt; Saídas a confirmar)
              <label className="check"><input type="checkbox" checked={semAusencias} onChange={(e) => setSemAusencias(e.target.checked)} /> Não registrar as ausências desta vez</label>
            </li>)}
        {retornos.length > 0 && <li><strong>{retornos.length}</strong> militar(es) com saída a confirmar voltam ao efetivo por constarem nesta planilha</li>}
        {camposOff.size > 0 && <li>Campos que <strong>não</strong> serão atualizados: {[...camposOff].map((c) => ROTULO[c] || c).join(', ')}</li>}
      </ul>
      <label className="check"><input type="checkbox" checked={conferi} onChange={(e) => setConferi(e.target.checked)} /> Conferi as alterações e confirmo que vêm do pecúlio oficial</label>
      {erro && <Aviso tom="erro">{erro}</Aviso>}
    </Modal>
  );

  return (
    <Modal aberto largo titulo={`Conferir o pecúlio de ${fmtData(referencia)}`} onFechar={onFechar}
      rodape={<>
        <Botao onClick={() => setEtapa('arquivo')}>Trocar arquivo</Botao>
        <Botao onClick={exportar}>Baixar comparação (Excel)</Botao>
        <Botao variante="primario" disabled={!temAlgo} onClick={() => setEtapa('confirmar')}>
          Revisar e gravar
        </Botao>
      </>}>
      <p className="nota">{leitura.arquivo} · aba "{leitura.aba}" · colunas usadas: {leitura.colunas.map((c) => c.rotulo).join(', ')}</p>
      <div className="mini-kpis">
        <div><strong>{res.total_linhas.toLocaleString('pt-BR')}</strong><span>linhas lidas</span></div>
        <div><strong>{res.iguais.toLocaleString('pt-BR')}</strong><span>sem diferença</span></div>
        <div><strong>{res.alteracoes.length}</strong><span>com diferença</span></div>
        <div><strong>{res.novos.length}</strong><span>não cadastrados</span></div>
        <div><strong>{res.ausentes.length}</strong><span>fora do pecúlio</span></div>
        {retornos.length > 0 && <div><strong>{retornos.length}</strong><span>voltaram ao pecúlio</span></div>}
      </div>
      {parcial && <Aviso tom="alerta">A planilha parece ter só parte do efetivo: os {res.ausentes.length} "fora do pecúlio" podem ser apenas quem não estava no arquivo.</Aviso>}
      {porCampo.length > 0 && <div className="campo campo-inteira">
        <span className="campo-rotulo">Campos a atualizar (desmarque para manter o que está no sistema)</span>
        <div className="chips-campos">
          {porCampo.map(([c, n]) => (
            <label key={c} className={`check ${IMPORTANTES.has(c) ? 'forte' : ''}`}>
              <input type="checkbox" checked={!camposOff.has(c)} onChange={(e) => setCamposOff((s) => { const x = new Set(s); e.target.checked ? x.delete(c) : x.add(c); return x; })} />
              {ROTULO[c] || c} <span className="nota">({n})</span>
            </label>
          ))}
        </div>
      </div>}
      <Abas ativa={aba} onChange={setAba} abas={[
        { id: 'alteracoes', rotulo: `Diferenças (${res.alteracoes.length})` },
        { id: 'novos', rotulo: `Não cadastrados (${res.novos.length})` },
        { id: 'ausentes', rotulo: `Fora do pecúlio (${res.ausentes.length})` },
        { id: 'problemas', rotulo: `Problemas de leitura (${leitura.problemas.length + res.fora_de_servico.length + res.duplicadas.length + (res.rg_conflitos?.length || 0)})` },
      ]} />

      {aba === 'alteracoes' && <>
        <div className="filtros">
          <Campo rotulo="Buscar"><input value={busca} onChange={(e) => setBusca(e.target.value)} placeholder="nome ou matrícula" /></Campo>
          <Campo rotulo="Só quem muda"><select value={filtroCampo} onChange={(e) => setFiltroCampo(e.target.value)}>
            <option value="">qualquer campo</option>{porCampo.map(([c, n]) => <option key={c} value={c}>{ROTULO[c] || c} ({n})</option>)}</select></Campo>
          <div className="acoes-filtro">
            <Botao pequeno onClick={() => marcarTodos(true)}>Marcar {visiveis.length}</Botao>
            <Botao pequeno onClick={() => marcarTodos(false)}>Desmarcar {visiveis.length}</Botao>
          </div>
        </div>
        <Tabela linhas={visiveis} chave={(a) => a.militar_id} compacta porPagina={50} vazio="Nenhuma diferença."
          colunas={[
            { id: 'ok', titulo: 'Aplicar', ordenavel: false, render: (a) => (
              <input type="checkbox" aria-label={`Aplicar a ${a.nome}`} checked={!desmarcados.has(a.militar_id)}
                onChange={(e) => setDesmarcados((d) => { const n = new Set(d); e.target.checked ? n.delete(a.militar_id) : n.add(a.militar_id); return n; })} />) },
            { id: 'nome', titulo: 'Militar', valor: (a) => a.nome, render: (a) => <><strong>{a.posto}</strong> {a.nome}<div className="nota">{a.matricula} · {a.ome}</div></> },
            { id: 'campos', titulo: 'No sistema → no pecúlio', ordenavel: false, render: (a) => (
              <ul className="lista-diferencas">{a.campos.map((c) => (
                <li key={c.campo} className={camposOff.has(c.campo) ? 'desligado' : ''}>
                  {IMPORTANTES.has(c.campo) ? <Badge tom="amarelo">{ROTULO[c.campo]}</Badge> : <span className="campo-nome">{ROTULO[c.campo] || c.campo}</span>}{' '}
                  {valorTxt(c, 'antes')} → <strong>{valorTxt(c, 'depois')}</strong>
                </li>))}</ul>) },
          ]} />
      </>}

      {aba === 'novos' && <>
        <Aviso tom="info">Matrículas do pecúlio que não existem no sistema. Só entram as que você marcar; cada uma vira inclusão em Movimentações.</Aviso>
        <Tabela linhas={res.novos} chave={(n) => n.matricula} compacta vazio="Todas as matrículas do pecúlio já estão cadastradas."
          colunas={[
            { id: 'ok', titulo: 'Incluir', ordenavel: false, render: (n) => (
              <input type="checkbox" aria-label={`Incluir ${n.nome || n.matricula}`} disabled={!!n.problema} checked={novosOk.has(n.matricula)}
                onChange={(e) => setNovosOk((s) => { const x = new Set(s); e.target.checked ? x.add(n.matricula) : x.delete(n.matricula); return x; })} />) },
            { id: 'matricula', titulo: 'Matrícula' }, { id: 'posto', titulo: 'Posto' }, { id: 'nome', titulo: 'Nome' }, { id: 'ome', titulo: 'OME' },
            { id: 'problema', titulo: 'Situação', render: (n) => (n.problema ? <Badge tom="vermelho">{n.problema}</Badge> : <span className="nota">pode ser incluído</span>) },
          ]} />
      </>}

      {aba === 'ausentes' && <>
        {parcial
          ? <Aviso tom="alerta">Militares ativos no sistema que não aparecem na planilha. Como a planilha parece parcial, <strong>nada muda para eles</strong>.</Aviso>
          : <Aviso tom="info">Militares ativos no sistema que não aparecem na planilha. Ao gravar, eles <strong>deixam de contar no efetivo</strong> e vão para Efetivo &gt; Saídas a confirmar: a OME informa o que houve e a DGP confirma o desligamento ou os mantém ativos. Se voltarem no próximo pecúlio, voltam ao efetivo sozinhos. Você pode desligar isso na tela de confirmação.</Aviso>}
        <Tabela linhas={res.ausentes} chave={(n) => n.militar_id} compacta vazio="Todos os militares ativos estão no pecúlio."
          colunas={[{ id: 'matricula', titulo: 'Matrícula' }, { id: 'posto', titulo: 'Posto' }, { id: 'nome', titulo: 'Nome' }, { id: 'ome', titulo: 'OME' }]} />
      </>}

      {aba === 'problemas' && <>
        {res.fora_de_servico.length > 0 && <Aviso tom="alerta">{res.fora_de_servico.length} matrícula(s) do pecúlio estão desligadas no sistema e não foram comparadas: {res.fora_de_servico.slice(0, 8).map((x) => `${x.matricula} (${x.situacao.toLowerCase()})`).join(', ')}{res.fora_de_servico.length > 8 ? '…' : ''}</Aviso>}
        {res.duplicadas.length > 0 && <Aviso tom="alerta">Matrículas repetidas na planilha (não comparadas): {res.duplicadas.join(', ')}</Aviso>}
        {!!res.rg_conflitos?.length && <Aviso tom="alerta">RG militar não atualizado em {res.rg_conflitos.length} linha(s), para conferência: {res.rg_conflitos.slice(0, 10).map((x) => `${x.matricula} (${x.rg}: ${x.motivo.toLowerCase()})`).join('; ')}{res.rg_conflitos.length > 10 ? '…' : ''}</Aviso>}
        <Tabela linhas={leitura.problemas} chave={(p) => `${p.linha}-${p.problema}`} compacta vazio="Nenhum problema de leitura."
          colunas={[{ id: 'linha', titulo: 'Linha' }, { id: 'matricula', titulo: 'Matrícula' }, { id: 'problema', titulo: 'Problema' }]} />
      </>}
      {erro && <Aviso tom="erro">{erro}</Aviso>}
    </Modal>
  );
}
