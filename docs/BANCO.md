# Banco de dados

Referência rápida do banco na versão 1.9. O raio-x completo, com diagramas e o plano de evolução,
está no documento "Banco de dados do Controle do Efetivo — raio-x e plano de evolução" (28/11/2026).

Números (1.7): 43 tabelas, 15 views (todas `security_invoker`), 93 funções, 37 gatilhos, 94 políticas de RLS,
48 chaves estrangeiras, 64 restrições CHECK/UNIQUE. A 1.8 soma 2 tabelas (`info_adicional_pergunta`, `militar_info_adicional`),
7 funções, 4 gatilhos, 8 políticas e 3 chaves estrangeiras. A 1.8.1 soma a tabela `uf`, a coluna `militar.municipio_residencia` (FK)
e as funções `distancia_km` e `municipio_do_endereco`. A 1.9 soma a tabela `saida_confirmar`, a view `v_saida_confirmar`, o valor `A_CONFIRMAR`
da situação do militar, `motivo_desligamento.categoria`, `info_adicional_pergunta.sexo` e as funções `saida_informar`, `saida_descartar` e
`desligamento_corrigir`. RLS ligada em todas as tabelas.

## Tabelas por assunto

### Estrutura
| Tabela | Guarda | Observação |
|---|---|---|
| `ome` | OMEs | `comando_id` aponta para a OME superior; `regional` marca DIM, DINTER I, DINTER II e DIESP; regiões vêm dessa árvore (`v_ome_regiao`) |
| `secao` | Seções de cada OME | Única por OME + nome |
| `posto_graduacao` | Postos e graduações | `ordem` define a antiguidade entre postos |
| `quadro` | QOC, QOA... | Chave natural `sigla` |
| `municipio` | Municípios do Brasil (IBGE, com coordenadas; só PE até a 1.8) | Mapa, sede das OMEs e residência; nome único por UF |
| `uf` | Estados (1.8.1) | Sigla e nome |
| `qod`, `qod_alias` | Efetivo previsto por OME, posto e competência | Único por competência + OME + posto + quadro |
| `feriado` | Feriados | Prazo do 5º dia útil |

### Pessoas
| Tabela | Guarda | Observação |
|---|---|---|
| `militar` | Cadastro do militar (32 colunas) | Matrícula única com dígito verificador; nº funcional e RG militar (1.8) únicos quando preenchidos; município de residência (1.8.1) |
| `info_adicional_pergunta` | Perguntas Sim/Não da ficha (1.8) | Mantida pela DGP; `finalidade` obrigatória; `restrita` = só DGP vê e responde; `vincula_situacao` permite ligar a resposta a uma situação funcional; `sexo` (1.9) restringe a pergunta a um sexo |
| `militar_info_adicional` | Respostas por militar (1.8) | PK militar + pergunta; sem linha = não informado; `registro_funcional_id` (FK, `set null`) liga a um registro do tipo previsto |
| `servidor_civil` | Servidores civis | Tabela separada (ver achado 3) |
| `formacao`, `nivel_escolaridade` | Escolaridade e cursos | |
| `militar_idioma` | Idiomas | |

### Vida funcional
| Tabela | Guarda | Observação |
|---|---|---|
| `afastamento` | Licenças e afastamentos | `data_fim` calculada pelo banco; férias programadas geram afastamento por gatilho (`ferias_periodo_id`) |
| `afastamento_saude` | Natureza e CID | Acesso só com "pode ver saúde"; leituras em `acesso_sensivel` |
| `tipo_afastamento` | Lista de tipos | |
| `registro_funcional` | Readaptação, horário especial, acumulação, PcD | |
| `movimentacao` | Inclusão, transferência, desligamento, reinclusão | Guarda matrícula, nome e posto da época (fotografia de propósito) |
| `motivo_desligamento` | Lista (Lei 6.783/1974) | `categoria` (1.9): reserva, reforma, a pedido, ex officio, disciplinar, falecimento, outros |
| `saida_confirmar` | Militar que não constou no pecúlio (1.9) | Uma aberta por militar; OME informa (`saida_informar`), DGP confirma (`desligar_militar`) ou descarta (`saida_descartar`); gravação só pelas funções |
| `punicao`, `tipo_punicao` | Punições publicadas | Cancelamento exige motivo e publicação |
| `comportamento_publicado`, `comportamento_regra` | Classificação publicada e parâmetros do cálculo | |
| `solicitacao` | Pedidos das OMEs (até a 1.4) | Legado; ver achado 11 |

### Férias
| Tabela | Guarda | Observação |
|---|---|---|
| `ferias_exercicio` | PAF de cada ano (`ano` é a chave) | ELABORACAO ou PUBLICADO |
| `ferias_periodo` | Cada período | Militar **ou** civil (CHECK); situação PROPOSTA, PROGRAMADA, CANCELADA, INTERROMPIDA, NAO_GOZADA; origem PAF, REPROGRAMACAO, IMPORTACAO, INCLUSAO |
| `ferias_reprogramacao` | Pedidos e homologações (tipos A_PEDIDO, DE_OFICIO, OBRIGATORIA, INTERRUPCAO, EXCEPCIONAL) | Períodos ligados por `cancelar uuid[]`, `interromper` e `novos jsonb`, sem chave (achado 2) |
| `ferias_restricao` | Datas vetadas | |

### Rotina mensal
`conferencia`, `entrega_mensal`, `fechamento_mensal`, `fechamento_militar` (fotografia do mês em JSON), `referencia_importacao`.

### Acesso e auditoria
`perfil` (1:1 com `auth.users`; `pode_ver_saude` e `pode_importar_peculio` são permissões à parte), `perfil_ome`, `termo_uso`, `termo_aceite`, `auditoria` (antes/depois em JSON,
28 tabelas), `acesso_sensivel`, `registro_exportacao`, `consulta_salva`, `catalogo_campo` (dicionário de dados), `versao_sistema`.

## Relações que sustentam o sistema

```mermaid
erDiagram
  ome ||--o{ ome : "comando_id"
  ome ||--o{ secao : ""
  ome ||--o{ militar : ""
  ome ||--o{ servidor_civil : ""
  posto_graduacao ||--o{ militar : ""
  secao |o--o{ militar : ""
  militar ||--o{ afastamento : ""
  afastamento ||--o| afastamento_saude : ""
  militar ||--o{ punicao : ""
  militar ||--o{ movimentacao : ""
  militar ||--o{ comportamento_publicado : ""
  ferias_exercicio ||--o{ ferias_periodo : ""
  militar |o--o{ ferias_periodo : "ou"
  servidor_civil |o--o{ ferias_periodo : "ou"
  ferias_periodo |o--o| afastamento : "gera"
  ferias_exercicio ||--o{ ferias_reprogramacao : ""
  perfil ||--o{ perfil_ome : ""
  ome ||--o{ perfil_ome : ""
```

- Apagar um militar apaga os eventos dele (cascata). OME, posto e listas não podem ser apagados enquanto algo aponta para eles.
- Colunas `*_por` (autor) e as tabelas de log não têm chave estrangeira de propósito: o registro precisa sobreviver à exclusão do usuário.

## Regras da casa

1. Toda mudança é uma migração numerada, com arquivo de desfazer.
2. Homologação antes de produção.
3. Todo vínculo entre tabelas tem chave estrangeira (exceto logs, e isso fica comentado na tabela).
4. Lista nova: tabela se a DGP pode incluir valores; CHECK se muda só com o código; tipo enumerado novo, não.
5. Regra de negócio no banco; o site exibe e lê cálculos de views.
6. Escrita composta por função, tudo ou nada.
7. Estado atual e histórico gravados pela mesma função.
8. Tabela nova: PK, RLS com políticas, gatilho de auditoria, índice em cada FK, linhas no `catalogo_campo`.
9. Dado sensível em tabela separada, com acesso registrado.
10. Nomes em português, minúsculos, no singular; `*_em` para data/hora, `*_por` para autor.

## Pontos de atenção (28/11/2026)

| Nº | Ponto | Gravidade | Fase do plano |
|---|---|---|---|
| 1 | Mudanças direto em produção (os testes de SQL estão em `tests/sql` desde a 1.8; falta o projeto de homologação) | Alta | 0 |
| 2 | Reprogramação ligada a períodos sem chave estrangeira | Média | 1 |
| 3 | Militar e servidor civil em tabelas separadas (pares `militar_id`/`civil_id`) | Média | 4 |
| 4 | Sobreposição de férias checada só na função `ferias_verificar` | Média | 1 |
| 5 | Regras repetidas em SQL e TypeScript | Média | 2 |
| 6 | Leitura pesada em "Todas as OMEs" | Média | 2 |
| 7 | Situação atual guardada no cadastro e na movimentação | Baixa | 2 |
| 8 | `perfil` sem vínculo com `militar` | Baixa | 3 |
| 9 | Três jeitos de fazer lista (enum, CHECK, tabela) | Baixa | 3 |
| 10 | ~~23 FKs sem índice; 2 índices redundantes~~ resolvido na 1.8 para as 11 que pesam; os 2 redundantes saíram (sobram FKs de listas pequenas) | Baixa | 1 |
| 11 | Sobras: `solicitacao`, funções de pedido, `ferias_ome_pessoa` (a validação de situação funcional da 1.8 ficou no próprio registro; `solicitacao` segue sem uso) | Baixa | 3 |
| 12 | Auditoria sem prazo de guarda | Baixa | 3 |
