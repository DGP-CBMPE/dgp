# Histórico de versões

Cada versão de banco é um arquivo em `supabase/migrations/` com seu `supabase/reverter_*.sql`.
Detalhes, testes e passos de reversão de cada uma estão no `README.md` (seções 10 a 16).

| Versão | Data | Banco | Resumo |
|---|---|---|---|
| 1.9 | 14/12/2026 | `20261230000000_versao_1_9.sql` | Efetivo ganha "Desligados" (totais por categoria, filtros, exportação) e "Saídas a confirmar": quem não consta numa importação completa do pecúlio sai da contagem do efetivo, a OME informa o que houve e a DGP confirma o desligamento ou mantém ativo (volta sozinho se reaparecer no pecúlio); motivos de desligamento da Lei 6.783/1974 com categoria; correção do desligamento sem reincluir; faixa do desligamento na ficha; pergunta "É militar lactante?" (só feminino) e perguntas por sexo nas informações adicionais |
| 1.8.1 | 14/12/2026 | `20261229000000_versao_1_8_1.sql` | Município e estado de residência como campo próprio (municípios do Brasil, IBGE), preenchido a partir do endereço; distância até o município de trabalho e "mora no município de trabalho"; filtro em Efetivo, campos em Consultas, mapa "onde mora", coluna na planilha da OME, ficha em PDF; completude e pendência passam a exigir o município |
| 1.8 | 13/12/2026 | `20261228000000_versao_1_8.sql` | Informações adicionais (perguntas Sim/Não mantidas pela DGP, com pergunta restrita para dependente que necessita de cuidados, ligável ao horário especial); situação funcional informada pela OME e validada pela DGP; natureza e CID registrados pela OME sem consulta; RG militar (pecúlio); busca com servidores civis; índices nas FKs; testes de SQL no repositório (`tests/sql`) |
| 1.7 | 01/12/2026 | `20261226000000_versao_1_7.sql` | Importação do pecúlio com comparação e confirmação (permissão própria); publicação opcional na inclusão e homologação de férias; reprogramação excepcional de férias em curso; gozo em acúmulo até 31/12 do 2º ano; aniversariantes no painel |
| 1.6.1 | 26/11/2026 | — | Aba "Por mês" em Férias (todos os PAFs, com coluna PAF); quadro conta gozo fora da janela; justificativa da exceção opcional; janelas não fecham ao trocar de aba do navegador |
| 1.6 | 23/11/2026 | `20261225000000_versao_1_6.sql` | Férias: PAF de referência, incluir período, reprogramação homologada pela DGP, 7 relatórios (simplificado, cópia completa, resumo por região e OME, mapa, por mês, pendências, lote do SGP), abrangência CBMPE/região/OMEs e filtros; acessibilidade das janelas |
| 1.5 | 19/11/2026 | `20261224000000_versao_1_5.sql` | Menu com 10 itens e abas; pendências só no sino; regiões oficiais (DIM, DINTER I, DINTER II, DIESP); tema "Grafite e sinal"; avisos de erro na tela |
| 1.4.1 | 19/11/2026 | `20261223000000_versao_1_4_1.sql` | OMEs só consultam movimentações, férias, desligamentos, situações funcionais e comportamento; pedidos pela tela desativados; Pecúlio geral |
| 1.4 | 18/11/2026 | `20261222000000_versao_1_4.sql` | Recarga da base (pecúlio, almanaque, planilha); sexo, nascimento, nº funcional, cessão, promoção; motor de comportamento (Lei 11.817/2000, Decreto 50.014/2020) |
| 1.3 | — | `20261215000000_versao_1_3.sql` | Consultas livres, regiões e mapa, acesso pela hierarquia, municípios, antiguidade, dicionário de dados |
| 1.2 | — | `20261201000000_versao_1_2.sql` | Termo de uso, senha provisória, campos oficiais pela DGP, exportações registradas, módulo de Férias (Portaria 312/2025), servidores civis |
| 1.1 | — | `20261110000000_fase1.sql` | Desempenho (RLS reescrita), conferência mensal, QOD, desligamentos pela DGP, sino, indicadores, log de saúde, leitura de QOD e almanaque em PDF |
| 1.0 | — | `20261019120000` a `…120300` | Estrutura, segurança, views e listas; importação da planilha de controle |

Data = entrega da versão (— quando não registrada). O nome do arquivo de migração é só um número de ordem; a data em que cada ambiente aplicou fica em `versao_sistema.aplicada_em`.
