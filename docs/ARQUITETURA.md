# Arquitetura

O site só mostra e pede; quem guarda, valida e decide é o banco. Esta é a ideia que organiza todo o resto.

## Peças

```mermaid
flowchart LR
  GH[GitHub privado<br/>código e migrações] -->|push na main| NL[Netlify<br/>build e entrega do site]
  NL -->|HTML, JS, CSS| NAV[Navegador<br/>React]
  NAV -->|login| AUTH[Supabase Auth]
  NAV -->|HTTPS + token| API[PostgREST]
  AUTH -. emite o token .-> API
  API -->|SQL como o usuário| RLS{{RLS}}
  RLS --> PG[(Postgres<br/>43 tabelas · 15 views<br/>93 funções · 37 gatilhos)]
  NAV -->|criar usuário| EF[Edge Function<br/>admin-usuarios]
  EF --> AUTH
```

| Peça | Papel | Guarda dados? |
|---|---|---|
| GitHub (repositório privado) | Código do site, migrações SQL, scripts, documentação | Não (dados pessoais proibidos) |
| Netlify | Compila o site (`npm run build`) e entrega os arquivos estáticos | Não |
| Navegador | Telas, filtros, PDF/Excel gerados localmente | Não; só cache em memória |
| Supabase Auth | Login com e-mail e senha; emite o token (JWT) com o id do usuário | Credenciais |
| PostgREST | Traduz cada pedido HTTP em SQL, executado com o papel do usuário | Não |
| Postgres | Tabelas, regras (CHECK, funções, gatilhos), RLS e auditoria | Sim, todos |
| Edge Function `admin-usuarios` | Única peça com a chave `service_role`: cria usuários e redefine senhas, só para ADMIN | Não |

## O caminho de um pedido

Exemplo: o gestor do 1º GB abre a tela Efetivo.

1. O site chama `supabase.from('v_militar').select(...)` com o token do login.
2. O PostgREST executa a consulta no Postgres **como aquele usuário** (papel `authenticated`).
3. A view `v_militar` roda no modo do usuário (`security_invoker`), então a RLS da tabela `militar` vale:
   só passam linhas cujo `ome_id` está em `minhas_omes()`.
4. O resultado volta em JSON; o site guarda em cache (`useConsulta`) e desenha a tabela.

Uma gravação composta (ex.: desligar um militar) é uma chamada `rpc('desligar_militar', {...})`:
a função confere a permissão, grava militar e movimentação juntos e a auditoria registra tudo.

## Login e permissões

| Perfil (`papel_usuario`) | Enxerga | Altera |
|---|---|---|
| ADMIN | Todas as OMEs | Tudo, inclusive usuários e exclusões |
| DGP | Todas as OMEs | Todas as OMEs; fecha competência; tabelas |
| LEITOR_GERAL | Todas as OMEs | Nada |
| GESTOR | Suas OMEs (`perfil_ome`) | Cadastro e seções das suas OMEs |
| LEITOR | Suas OMEs | Nada |

- As funções `e_admin()`, `e_gestao_global()`, `minhas_omes()`, `pode_editar_ome()` e `pode_ver_saude()`
  alimentam as políticas de RLS. Elas são o único lugar onde a regra de acesso está escrita.
- "Pode ver saúde" é permissão à parte; cada leitura de dado de saúde fica em `acesso_sensivel`.
- Desde a 1.4.1, movimentações, férias, desligamentos e comportamento são só consulta para as OMEs;
  a DGP altera. Situações funcionais (1.8): a OME informa e a DGP valida (gatilho
  `trg_registro_funcional_validacao` + função `registro_funcional_validar`).
- Natureza e CID (1.8): a OME grava por `salvar_dados_saude` mas não lê; ler exige "pode ver saúde".
- Informações adicionais (1.8): `pode_responder_info()` decide quem responde; pergunta restrita só
  aparece para ADMIN e DGP (inclusive na auditoria).
- Desligamentos (1.9): a DGP registra e corrige; quem some do pecúlio fica em `A_CONFIRMAR` (fora da
  contagem) até a DGP decidir; a OME só informa, por `saida_informar`.
- Termo de uso: todo usuário aceita a versão vigente antes de entrar.

## Interface

- Rotas em `App.tsx`; menu com 10 grupos em `components/Layout.tsx` (Painel, Efetivo, Afastamentos,
  Férias, Comportamento, Movimentações, Rotina mensal, Indicadores, Relatórios, Administração);
  páginas do mesmo assunto viram abas.
- O seletor de OME no topo define o escopo (`escopo` em `useAuth`); "Todas as OMEs" só para quem enxerga todas.
- Consultas com cache por chave (`lib/consulta.ts`); `invalidar('ferias')` após gravar.
- Leituras grandes usam `buscarTodos` (páginas de 1.000 linhas).
- Bibliotecas pesadas (ExcelJS, pdf.js) carregam sob demanda.
- Erros não tratados viram aviso na tela (toast) em vez de falha silenciosa.

## Segurança na borda

`netlify.toml` define cabeçalhos: CSP restrita ao próprio site e ao Supabase, HSTS, bloqueio de iframe,
`noindex`, Permissions-Policy. Por isso a fonte é local e nada é carregado de outros domínios.

## Limites conhecidos

- Leituras de "Todas as OMEs" trazem muitas linhas e somam no navegador; resumos no banco são o próximo passo (`docs/BANCO.md`, achado 6).
- Plano gratuito do Supabase pode pausar por inatividade e não garante backup; para uso oficial, plano pago ou `pg_dump` periódico (`scripts/backup.bat`).
