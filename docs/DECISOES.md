# Decisões de arquitetura

Registro curto do que foi decidido e por quê. Decisão nova entra no topo, com número próprio;
decisão revista não é apagada: ganha "Substituída por Dnn".

| Nº | Decisão | Por quê | Desde |
|---|---|---|---|
| D28 | Pergunta de informações adicionais pode valer para um só sexo; "É militar lactante?" respondida pela OME, não restrita | A OME concede os intervalos de amamentação e monta a escala; não há diagnóstico. A DGP pode torná-la restrita em Administração se preferir | 1.9 |
| D27 | Motivos de desligamento da Lei 6.783/1974, cada um com categoria (reserva, reforma, a pedido, ex officio, disciplinar, falecimento, outros); correção sem reincluir | Totais e filtros confiáveis; erro de digitação não exige reinclusão (que é ato com efeito legal) | 1.9 |
| D26 | Quem some do pecúlio completo sai na hora da contagem (situação "saída a confirmar"), sem cancelar férias nem afastamentos; a OME informa, a DGP decide; volta sozinho se reaparecer | Efetivo fiel à folha sem perder dado por erro do pecúlio; mesmo modelo da D22 (OME informa, DGP valida) | 1.9 |
| D25 | Município de residência como campo próprio (código IBGE), com o estado derivado do município; distância em linha reta; preenchimento inicial lido do endereço | Filtros e mapas confiáveis sem depender de texto livre; uma fonte só para cidade e estado; o endereço completo continua livre | 1.8.1 |
| D24 | Testes de SQL no repositório (`tests/sql`), com dados fictícios e banco descartável | Fase 0 do plano (D16): qualquer pessoa repete os testes; nada de dado real fora do banco oficial | 1.8 |
| D23 | Natureza e CID: a OME registra, só quem tem permissão de saúde consulta | A OME recebe o atestado e já lançava na planilha; gravar sem ler mantém a menor exposição (D04) | 1.8 |
| D22 | Situação funcional: a OME informa (com SEI) e a DGP valida ou recusa com motivo; recusada não vale | Tira digitação da DGP sem perder o controle; substitui em parte a D11 | 1.8 |
| D21 | Informações adicionais como lista de perguntas Sim/Não (tabela) com resposta em três estados; pergunta restrita só para a DGP, por RLS | Pergunta nova sem versão nova (regra 4); "não informado" ≠ "não". Dependente: só Sim/Não, sem diagnóstico, classificado RESTRITO; a leitura não é registrada uma a uma como a saúde (D04), por ser indicador sem dado clínico | 1.8 |
| D20 | Aniversariantes só com dia e mês, sem idade, no escopo de cada usuário | Uso social do dado de nascimento com a menor exposição (LGPD) | 1.7 |
| D19 | Gozo em acúmulo até 31/12/N+2 é alerta, não bloqueio, fora da proposta do PAF | Portaria 312, art. 6º: acúmulo nos casos do art. 10, até 2 períodos; a DGP decide e o registro fica | 1.7 |
| D18 | Publicação (Nota/BGE) opcional na inclusão e homologação, com registro posterior | A publicação sai depois do ato; o sistema não pode travar o lançamento | 1.7 |
| D17 | Pecúlio atualiza dados oficiais só depois de comparação e confirmação, com permissão própria; nunca desliga ninguém | Dado oficial de todo o efetivo: erro em massa é caro; desligamento exige ato próprio | 1.7 |
| D16 | Plano de evolução do banco em fases (processo → integridade → fonte única → limpeza → pessoa única) | O banco é sólido; o risco está no processo e em vínculos sem chave. A reforma grande só se paga com um segundo módulo para civis | 28/11/2026 |
| D15 | Sem janela de novidades da versão | Pedido da DGP: menos interrupção; mudanças vão no guia e no changelog | 1.5 |
| D14 | Fonte Schibsted Grotesk embutida no site | A CSP bloqueia fontes externas; nada carrega de outros domínios | 1.5 |
| D13 | Pendências só no sino, cada perfil vê só o que resolve | Painel menos poluído; alerta para quem pode agir | 1.5 |
| D12 | Regiões vêm da árvore de comando (`ome.comando_id` + `regional`), não de uma lista paralela | Mudar o comando de uma OME muda a região sozinho; DIM, DINTER I, DINTER II e DIESP são OMEs e regiões | 1.3 / 1.5 |
| D11 | OMEs só consultam movimentações, férias, desligamentos, situações funcionais e comportamento; pedidos vão pelo SEI (situações funcionais: substituída por D22) | Uma única fonte de alteração (DGP) e processo formal fora do sistema | 1.4.1 |
| D10 | Pecúlio geral visível a todos os usuários ativos, só com identificação e lotação | Consulta de efetivo de todo o CBMPE sem expor contato, saúde, férias ou disciplina | 1.4.1 |
| D09 | Raça/cor do pecúlio não é armazenada | Dado sensível (LGPD art. 11) sem finalidade no sistema | 1.4 |
| D08 | Comportamento calculado no banco pela legislação, com o publicado em boletim como referência oficial | O cálculo indica o que publicar; o oficial continua sendo o boletim | 1.4 |
| D07 | Período de férias programado gera o afastamento "Férias" por gatilho | Uma fonte (o PAF) e nenhuma digitação duplicada | 1.2 |
| D06 | Servidores civis em tabela própria, só para o PAF | Escopo mínimo na época; revisão prevista no plano (D16, Fase 4) | 1.2 |
| D05 | Campos oficiais (posto, quadro, nome, matrícula, antiguidade, ingresso) só pela DGP ou pelo almanaque | Evitar divergência com os documentos oficiais | 1.2 |
| D04 | Saúde (natureza e CID) em tabela separada, com permissão própria e registro de cada acesso | LGPD art. 11: menor exposição possível do dado sensível | 1.0 / 1.1 |
| D03 | Toda regra de acesso no banco (RLS), views no modo do usuário | Vale para qualquer porta de entrada, inclusive chamadas diretas à API | 1.0 |
| D02 | Escrita composta por funções SQL que fazem tudo ou nada | Nunca deixar um militar "meio transferido" ou "meio desligado" | 1.0 |
| D01 | Supabase (Postgres + Auth + API) + site estático no Netlify, código em repositório privado | Sem servidor próprio para manter, custo baixo, banco relacional completo com segurança por linha | 1.0 |
