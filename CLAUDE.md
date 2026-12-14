# CLAUDE.md — Controle do Efetivo (DGP/CBMPE)

Instruções para quem desenvolve neste repositório: pessoa ou agente (Claude Code).
Leia antes de qualquer mudança. Detalhes em `docs/`.

## O que é

Sistema web da Diretoria de Gestão de Pessoas do CBMPE que substitui a Planilha de Controle
de Pessoal: cadastro do efetivo, afastamentos, férias (PAF), comportamento, movimentações,
rotina mensal das OMEs, indicadores e relatórios. Uso interno; dados pessoais e de saúde (LGPD).

## Stack

| Camada | Tecnologia | Onde |
|---|---|---|
| Interface | React 18 + TypeScript + Vite, sem framework de CSS | `app/` |
| Hospedagem do site | Netlify (build a cada push na `main`) | `netlify.toml` |
| Banco, login e API | Supabase: Postgres, Auth, PostgREST, RLS | `supabase/` |
| Função de servidor | Edge Function `admin-usuarios` (cria usuários, só ADMIN) | `supabase/functions/` |
| Importações pontuais | Python 3 (planilha, pecúlio, almanaque) | `importacao/` |

## Comandos

```bash
cd app
npm install
npm run dev        # site local em http://localhost:5173 (precisa de app/.env com VITE_SUPABASE_URL e VITE_SUPABASE_ANON_KEY)
npm run build      # tsc --noEmit + vite build — tem que passar antes de qualquer commit
```

Banco: cada versão é um arquivo em `supabase/migrations/` que roda numa transação.
Ordem atual: `estrutura` → `seguranca` → `views_funcoes` → `dominios` → `fase1` (1.1) → 1.2 → 1.3 → 1.4 → 1.4.1 → 1.5 → 1.6 → 1.7 → 1.8 → 1.8.1 → 1.9.
Para conferir a versão aplicada: `select versao from versao_sistema order by 1;`

## Mapa do código

```
app/src/
  App.tsx              rotas
  components/Layout    menu (10 grupos com abas), seletor de OME, sino de pendências
  components/ui.tsx    Botao, Campo, Modal, Tabela, Aviso, Badge, Kpi, toast
  lib/supabase.ts      cliente (só a chave anon)
  lib/auth.tsx         sessão, perfil, OMEs do usuário (meu_contexto)
  lib/consulta.ts      cache de consultas (useConsulta, invalidar)
  lib/util.ts          buscarTodos (paginação), rpc, datas, exportarPdf/exportarXlsx
  lib/ferias.ts        regras de exibição de férias (status, dias efetivos, janela)
  lib/feriasRelatorios carregado sob demanda (ExcelJS): cópia do PAF, mapa, lote SGP
  pages/               uma página por item de menu
supabase/migrations/   uma migração por versão
supabase/reverter_*.sql desfaz a versão correspondente sem apagar dados
importacao/            scripts Python de carga (geram SQL com dados pessoais: nunca versionar a saída)
docs/                  arquitetura, banco, processo, decisões
```

## Regras que não se quebram

1. **Dados pessoais nunca entram no repositório**: planilhas, pecúlio, almanaque, backups, arquivos
   de recarga, lote do SGP, prints com nomes reais. O `.gitignore` bloqueia `*.xlsx`, `*.csv`, `*.pdf`,
   `saida/` e `seed_*.sql`; mantenha esses arquivos **fora da pasta do projeto**.
2. **Só a chave `anon` no site.** A `service_role` não aparece em código, `.env` do app nem em log.
3. **Regra de negócio mora no banco** (CHECK, função, gatilho). O site exibe e chama funções; se
   precisar de um cálculo, lê de uma view. Não duplique regra em TypeScript sem necessidade.
4. **Escrita composta é uma função SQL** (`desligar_militar`, `ferias_reprogramar`...), tudo ou nada.
5. **Toda tabela nova**: chave primária, RLS ligada com políticas, gatilho `trg_auditoria`,
   índice em cada chave estrangeira, linhas no `catalogo_campo`.
6. **Saúde (natureza e CID) só em `afastamento_saude`**, com acesso registrado em `acesso_sensivel`.
   Raça/cor não é armazenada.
7. **OMEs só consultam** movimentações, férias, desligamentos, situações funcionais e comportamento;
   quem altera é a DGP (`e_gestao_global()`). Importar o pecúlio exige ainda `pode_importar_peculio()`.
8. **Repositório privado.** Commits só quando pedido; um commit por versão (cada push gera build no Netlify).

## Como escrever uma migração

- Nome: `supabase/migrations/AAAAMMDDhhmmss_versao_X_Y.sql`; versão nova em `versao_sistema`.
- Começa com a trava: exige a versão anterior e recusa rodar duas vezes.
- Roda inteira numa transação; nunca `drop` de dado sem cópia; colunas novas com padrão seguro.
- Junto vem `supabase/reverter_X_Y.sql`, que volta à versão anterior sem apagar dados,
  e a trava do reverter anterior passa a recusar rodar com a versão nova aplicada.
- Ao mudar uma view usada pelo site, recrie mantendo as colunas antigas na mesma ordem (só acrescente no fim).
- Teste antes em banco local ou de homologação: aplicar, testar, reverter, reaplicar.

## Como testar

- `npm run build` (tipos + build).
- SQL: aplicar todas as migrações num Postgres limpo, carregar dados fictícios e rodar os testes de `tests/sql/` (`bash tests/sql/rodar.sh`; ver `tests/sql/README.md`).
- Navegador: Playwright contra o build local e uma API de teste (`tests/e2e/`), perfis DGP, gestor e leitor.
- Dados de teste são **sempre fictícios** (matrículas com dígito verificador válido, nomes inventados).

> A pasta `tests/` ainda está sendo trazida para o repositório (ver `docs/PROCESSO.md`, Fase 0).

## Estilo

- Português do Brasil em nomes, telas, mensagens e comentários.
- Banco: `snake_case`, singular, `*_em` para data/hora de registro, `*_por` para autor, `*_id` para chave.
- Interface: tema "Grafite e sinal" (tokens em `styles.css`), fonte Schibsted Grotesk local (a CSP bloqueia Google Fonts).
- Textos de tela curtos e diretos; sem janela de novidades da versão.
- Acessibilidade: janelas com título anunciado e foco no primeiro campo; tabelas navegáveis pelo teclado.

## Onde está cada coisa

| Documento | Conteúdo |
|---|---|
| `README.md` | Implantação do zero, perfis, segurança, histórico detalhado das versões |
| `CHANGELOG.md` | O que mudou em cada versão, em uma tela |
| `docs/ARQUITETURA.md` | Como as peças se ligam, fluxo de um pedido, login e permissões |
| `docs/BANCO.md` | Tabelas por assunto, relações, regras da casa, pontos de atenção |
| `docs/PROCESSO.md` | Fluxo de desenvolvimento, homologação, publicação e rollback |
| `docs/DECISOES.md` | Decisões de arquitetura e o porquê de cada uma |
