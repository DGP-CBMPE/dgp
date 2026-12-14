# Sistema de Controle do Efetivo — DGP/CBMPE

Substitui a "Planilha de Controle de Pessoal" (uma aba por OME + aba GERAL) por um banco de dados único no **Supabase** com:

- **acesso individual por usuário**, vinculado a uma ou mais OMEs (o gestor do 1º GB só vê e edita o 1º GB);
- **cadastro, edição, exclusão e consulta** do efetivo, com histórico de **afastamentos ilimitados** (acabam as colunas fixas "Afastamento (1)/(2)");
- **painel (dashboard)**, **relatórios** em Excel/PDF e **auditoria** de toda alteração;
- **movimentações** (inclusão, transferência por SP, desligamento) que levam a ficha do militar entre OMEs sem duplicar a matrícula;
- **entrega mensal** com prazo no 5º dia útil e **fechamento da competência** (a "planilha salva pela DGP").

---

## 1. O que muda em relação à planilha

| Problema na planilha | Como o sistema resolve |
|---|---|
| A aba GERAL empilha abas com layouts diferentes (1º GB tem 41 colunas, as demais 38): colunas ficam desalinhadas e os totais saem errados | Um único banco; a "GERAL" passa a ser qualquer consulta/relatório com o seletor "Todas as OMEs" |
| 74 matrículas aparecem em duas OMEs (transferência não baixada na origem) | Matrícula é **única**. A OME de destino usa "Receber militar transferido" informando o SP, e o militar sai da origem automaticamente |
| Aba DTIC quebrada (#REF!) | Sem IMPORTRANGE; cada OME grava direto no banco |
| "Afastamento (1)" e "(2)" fixos, histórico se perde todo mês | Quantos afastamentos forem necessários; término calculado; status "em curso / previsto / encerrado" |
| Escrita livre: Operacional/OPERACIONAL/ADM, Férias/FÉRIAS, Sim/SIM, datas 0206 | Listas fixas, datas validadas, **dígito verificador da matrícula** conferido (módulo 11) |
| CID visível para todo mundo que abre a planilha | Natureza (Físico/Mental) e CID em tabela separada, visível só para quem tem permissão de saúde (LGPD, art. 11) |
| "Atualizado em" manual | Auditoria automática: quem alterou o quê e quando |
| Cópia salva no 6º dia útil | Botão "Fechar competência" grava a fotografia do efetivo do mês, consultável depois |

## 2. Estrutura do projeto

```
CLAUDE.md              instruções para quem desenvolve (pessoa ou Claude Code): stack, comandos, regras
CHANGELOG.md           o que mudou em cada versão, em uma tela
docs/                  ARQUITETURA, BANCO, PROCESSO (fluxo de desenvolvimento) e DECISOES
netlify.toml           configuração de publicação no Netlify
supabase/migrations/   uma migração por versão: 4 da 1.0, fase1 (1.1), 1.2, 1.3, 1.4, 1.4.1, 1.5, 1.6, 1.7, 1.8, 1.8.1 e 1.9
supabase/reverter_*.sql desfaz a versão correspondente (fase1, 1.2, 1.3, 1.4, 1.4.1, 1.5, 1.6, 1.7, 1.8, 1.8.1, 1.9)
tests/sql/             testes de SQL em banco local descartável, com dados fictícios (rodar.sh)
supabase/functions/    admin-usuarios: cria usuários e redefine senhas (só ADMIN)
scripts/backup.bat     backup do banco com pg_dump (Windows)
importacao/            importar_planilha.py: converte a planilha atual em carga para o banco
                       recarga_1_4.py + almanaque.py: recarga da base (pecúlio + almanaque + planilha), versão 1.4
                       atualizar_da_planilha.py: atualiza, sem apagar, as OMEs em adesão a partir da planilha
app/                   interface web (React + Vite + supabase-js)
.claude/settings.json  permissões do Claude Code no projeto (bloqueia leitura de planilhas, CSV, PDF e .env)
```

## 3. Perfis de acesso

| Perfil | Enxerga | Edita | Uso típico |
|---|---|---|---|
| **Administrador (DGP)** | todas as OMEs | tudo, usuários, exclusão definitiva | chefe/adjunto DGP |
| **Operador DGP** | todas | todas as OMEs; fecha competência; tabelas | equipe DGP |
| **Consulta geral** | todas | nada | Comando, EMG |
| **Gestor da OME** | suas OMEs | suas OMEs (inclusive seções) | responsável da SAAdm |
| **Consulta da OME** | suas OMEs | nada | comandante da OME |

"Pode ver saúde" é uma permissão à parte (natureza Físico/Mental e CID).
Todas as regras ficam **no banco** (Row Level Security): mesmo que alguém use a API diretamente, não acessa dados de outra OME.

> **Recomendação:** um login por pessoa, não um login compartilhado por OME. Assim a auditoria mostra quem fez cada alteração e um acesso é cortado sem afetar os demais. A aba CADASTROAVISOS já traz os responsáveis de cada OME: eles são os primeiros "Gestores da OME".

## 4. Implantação passo a passo

### 4.1 Criar o projeto no Supabase
1. Em supabase.com, crie um projeto (região **South America (São Paulo)**). Guarde a senha do banco.
2. **Authentication > Sign In / Providers > Email:** mantenha e-mail/senha ligado e **desligue "Allow new users to sign up"** (só o ADMIN cria usuários).
3. **Authentication > URL Configuration:** em *Site URL*, coloque o endereço onde o sistema ficará publicado (passo 4.6).

### 4.2 Criar as tabelas
No **SQL Editor**, rode, **nesta ordem**, o conteúdo de cada arquivo de `supabase/migrations/`:
1. `20261019120000_estrutura.sql`
2. `20261019120100_seguranca.sql`
3. `20261019120200_views_funcoes.sql`
4. `20261019120300_dominios.sql`

(Com a Supabase CLI: `supabase link --project-ref SEU_REF` e `supabase db push`.)

### 4.3 Importar a planilha atual

A importação é feita **uma única vez**, no banco ainda vazio. Ela tem duas etapas: gerar os arquivos de carga no seu computador e rodá-los no Supabase.

**a) Preparar o computador (Windows)**
1. Instale o Python em python.org/downloads. Na primeira tela do instalador, marque **"Add python.exe to PATH"**.
2. Abra o **Prompt de Comando** (tecla Windows, digite `cmd`) e instale a biblioteca de leitura de Excel:
   ```
   py -m pip install openpyxl
   ```

**b) Gerar os arquivos de carga**
1. Baixe a planilha do Google Sheets como Excel: *Arquivo > Fazer download > Microsoft Excel (.xlsx)*. Baixe na hora da carga, para levar os dados mais recentes.
2. Coloque o `.xlsx` na pasta do projeto (`sistema-efetivo-cbmpe`) com um nome simples, por exemplo `planilha.xlsx`.
3. No Prompt de Comando, entre na pasta e rode o script:
   ```
   cd C:\caminho\para\sistema-efetivo-cbmpe
   py importacao\importar_planilha.py planilha.xlsx saida
   ```
4. Ao final, a tela mostra os totais (militares, afastamentos, duplicidades etc.) e a pasta `saida` passa a ter:
   - `seed_1_militares.sql`: seções, militares e registro de inclusão;
   - `seed_2_detalhes.sql`: afastamentos, situações funcionais, formação, idiomas e punições;
   - `relatorio_importacao.xlsx`: tudo o que precisa de correção, por OME.

> Os arquivos da pasta `saida` têm dados pessoais e de saúde. **Não envie para o GitHub nem por e-mail aberto**; apague depois da carga.

**c) Carregar no Supabase pelo SQL Editor (caminho mais simples)**
1. No painel do Supabase, abra **SQL Editor > New query**.
2. Abra `seed_1_militares.sql` no Bloco de Notas, copie tudo (Ctrl+A, Ctrl+C), cole no editor e clique **Run**. Aguarde a mensagem de sucesso.
3. Repita com `seed_2_detalhes.sql`, **nesta ordem**.
4. Confira, numa nova consulta:
   ```sql
   select (select count(*) from militar) as militares,
          (select count(*) from afastamento) as afastamentos,
          (select count(*) from formacao) as formacoes;
   ```
   Os números devem bater com os que o script mostrou na tela.

**d) Se o SQL Editor recusar o arquivo (tamanho ou tempo esgotado)**
1. Instale só o cliente do PostgreSQL: no instalador da EDB (postgresql.org/download/windows), marque apenas **Command Line Tools**.
2. No Supabase, clique em **Connect** (topo do painel) e copie a string de conexão do **Session pooler**. Troque `[YOUR-PASSWORD]` pela senha do banco criada no passo 4.1.
3. Rode:
   ```
   psql "COLE_A_STRING_AQUI" -f saida\seed_1_militares.sql
   psql "COLE_A_STRING_AQUI" -f saida\seed_2_detalhes.sql
   ```

**e) Se precisar refazer a carga**
O script se recusa a rodar em banco que já tem militares. Para recomeçar do zero (só antes de o sistema entrar em uso), rode no SQL Editor:
```sql
truncate militar, movimentacao, secao, entrega_mensal, fechamento_mensal, auditoria restart identity cascade;
```
Depois gere os arquivos de novo e repita o item c.

**f) Depois da carga**
Distribua o `relatorio_importacao.xlsx` às OMEs. A aba **Ocorrências** já vem filtrável por OME e indica, em cada linha, o que foi feito e o que a unidade precisa corrigir no sistema.

### 4.4 Publicar a função de criação de usuários

A tela de Administração cria usuários e redefine senhas por meio de uma pequena função que roda no servidor do Supabase (`admin-usuarios`). Ela usa a chave mestra (`service_role`), que **nunca** pode ficar no site, e por isso precisa estar no servidor. Há dois caminhos para publicá-la.

**Opção A: pelo painel do Supabase (sem instalar nada)**
1. No menu lateral, clique em **Edge Functions > Deploy a new function > Via Editor**.
2. Apague o código de exemplo e cole todo o conteúdo de `supabase/functions/admin-usuarios/index.ts`.
3. Dê à função o nome exato **`admin-usuarios`** (o site chama por esse nome).
4. Clique em **Deploy function** e aguarde de 10 a 30 segundos.
5. Mantenha ligada a opção de verificação de JWT ("Enforce JWT verification" / "Verify JWT"), que já vem ligada por padrão. Só usuário logado consegue chamar a função, e o código ainda confere se é ADMIN.

`SUPABASE_URL` e `SUPABASE_SERVICE_ROLE_KEY` são injetados automaticamente pelo Supabase. A partir da versão 1.2, cadastre também o segredo **`ORIGENS_PERMITIDAS`** (*Edge Functions > Secrets*) com o endereço do site, por exemplo `https://efetivo-dgp.netlify.app` (vários endereços separados por vírgula). Assim a função só aceita chamadas vindas do site oficial. Sem o segredo ela continua funcionando, mas aceita qualquer origem.

**Opção B: pela linha de comando (recomendada se o código ficar no GitHub)**
Requer Node.js 20 ou superior (nodejs.org). No Prompt de Comando, na pasta do projeto:
```
npx supabase login
npx supabase init
npx supabase link --project-ref SEU_PROJECT_REF
npx supabase functions deploy admin-usuarios
```
- `login` abre o navegador para autorizar.
- `init` cria só o arquivo de configuração; responda **N** às perguntas. Ele não apaga as migrations.
- O **project ref** é o código do endereço do projeto: em `https://abcdxyz.supabase.co`, é `abcdxyz`. Também aparece em *Project Settings > General*.

**Como testar:** depois do passo 4.6, entre como ADMIN e crie um usuário em *Administração > + Novo usuário*. Se aparecer a mensagem "A função admin-usuarios não está publicada", confira o nome da função.

**Se preferir não publicar a função agora:** crie os usuários em *Authentication > Users > Add user* (com "Auto Confirm User" marcado). Eles aparecem como **bloqueados** em Administração, onde o ADMIN define perfil, OMEs e libera o acesso. A única coisa que se perde é o botão "Nova senha".

### 4.5 Criar o primeiro administrador

Como o cadastro público fica desligado, o primeiro ADMIN é criado à mão. Os demais usuários serão criados por ele, pela tela.

1. No Supabase: **Authentication > Users > Add user > Create new user**.
   - Email: o seu e-mail (de preferência o institucional).
   - Password: uma senha forte (mínimo de 10 caracteres, com letras e números).
   - Marque **Auto Confirm User**.
   - Clique em **Create user**.
2. O banco cria sozinho o seu perfil, **bloqueado**. Para torná-lo administrador, rode no **SQL Editor**, trocando os dados:
   ```sql
   update perfil
      set papel = 'ADMIN', ativo = true, deve_trocar_senha = false,
          nome = 'MATHEUS ...', posto = '2º Ten', matricula = '000000-0'
    where email = 'seu.email@bombeiros.pe.gov.br';
   ```
   O resultado deve ser `UPDATE 1`.
3. Confira:
   ```sql
   select email, papel, ativo from perfil;
   ```
4. Se o resultado for `UPDATE 0` (usuário criado antes de rodar as migrations), crie o perfil e rode o `update` do item 2 de novo:
   ```sql
   insert into perfil (id, email) select id, email from auth.users on conflict do nothing;
   ```

Recomenda-se ter **dois administradores** (por exemplo, você e o chefe ou adjunto da DGP), para que ninguém fique sem acesso se um deles se ausentar.

### 4.6 Publicar a interface (GitHub + Netlify)

Publicar a partir do GitHub é o melhor caminho: o código fica versionado (dá para ver o que mudou e voltar atrás), e cada alteração enviada ao GitHub é publicada sozinha pelo Netlify.

**a) Colocar o código no GitHub**
1. Crie uma conta em github.com (se ainda não tiver) e um repositório **privado**, por exemplo `controle-efetivo-cbmpe`. Marque **Private**.
2. Envie o conteúdo da pasta `sistema-efetivo-cbmpe`. O jeito mais simples é o **GitHub Desktop** (desktop.github.com): *File > Add local repository*, escolha a pasta, *Publish repository* e deixe marcado *Keep this code private*.
3. **Antes de enviar**, confira que não estão indo:
   - a planilha `.xlsx`;
   - a pasta `saida/`;
   - o arquivo `app/.env`;
   - a pasta `node_modules`.

   O arquivo `.gitignore` já bloqueia esses itens, mas olhe a lista de arquivos no GitHub Desktop antes do primeiro envio.

**b) Ligar o Netlify ao repositório**
1. No Netlify: **Add new project (ou Add new site) > Import an existing project > GitHub**. Autorize o acesso ao repositório `controle-efetivo-cbmpe`.
2. As configurações de build vêm do arquivo `netlify.toml` que está na raiz do projeto, e o Netlify as preenche sozinho:
   - Base directory: `app`
   - Build command: `npm run build`
   - Publish directory: `app/dist`
3. Ainda nessa tela, clique em **Add environment variables** (ou, depois, em *Site configuration > Environment variables*) e crie:

   | Nome | Valor (Supabase > Project Settings > API) |
   |---|---|
   | `VITE_SUPABASE_URL` | Project URL, ex.: `https://abcdxyz.supabase.co` |
   | `VITE_SUPABASE_ANON_KEY` | chave **anon / public** (ou a "publishable key", conforme o painel) |

   Use **somente** a chave pública. Nunca use a `service_role` / secret key.
4. Clique em **Deploy**. Em cerca de 1 minuto o site fica no ar num endereço como `https://nome-aleatorio.netlify.app`. Você pode trocar o nome em *Site configuration > Change site name*, por exemplo para `efetivo-dgp.netlify.app`.
5. Se as variáveis foram criadas depois do primeiro deploy, clique em *Deploys > Trigger deploy > Deploy site* para recompilar com elas.

**c) Avisar o Supabase do endereço do site**
Em **Authentication > URL Configuration**:
- **Site URL:** `https://efetivo-dgp.netlify.app`.
- **Redirect URLs:** adicione `https://efetivo-dgp.netlify.app/**`.

Sem isso, o link de "Esqueci minha senha" leva para o endereço errado.

**d) Primeiro acesso e conferência**
Abra o endereço, entre com o ADMIN do passo 4.5 e confira:
- se o painel mostra o total do efetivo importado;
- se uma ficha abre;
- se a criação de usuário funciona (passo 4.4).

**e) Atualizações futuras**
Cada envio (*push*) para a branch `main` do GitHub gera uma nova publicação automática. Se algo der errado, em **Deploys** escolha uma publicação anterior e clique **Publish deploy** para voltar.

> **Atenção ao plano gratuito do Netlify.** Contas criadas a partir de setembro de 2025 usam o modelo de créditos: 300 créditos por mês, 15 por publicação em produção e 20 por GB de tráfego. Se os créditos acabam, **todos os sites da conta ficam fora do ar** até o mês seguinte. Este sistema gasta pouco tráfego (cerca de 300 KB por acesso), mas convém:
> - agrupar alterações em poucos envios para a `main`, ou desligar a publicação automática em *Site configuration > Build & deploy > Stop builds* e publicar manualmente;
> - acompanhar em *Usage & billing*;
> - se você já tem outros sites na mesma conta, considerar uma conta ou equipe separada para o sistema oficial.
>
> Contas antigas (anteriores a setembro de 2025) seguem o modelo de 100 GB de tráfego e 300 minutos de build por mês.

### 4.7 Cadastrar as OMEs
Em **Administração > Usuários e acessos > + Novo usuário**: e-mail (de preferência o institucional da SAAdm), perfil "Gestor da OME" e a(s) OME(s). O sistema gera uma senha provisória para enviar por canal seguro; no primeiro acesso ela é trocada obrigatoriamente.

## 5. Rotina de uso

- **Dia a dia (OMEs):** lançar afastamentos, situações funcionais, formação, punições; incluir militar novo; receber transferido (com o nº do SP); desligar (reserva, reforma etc.).
- **Até o 5º dia útil:** cada OME confere os dados e clica **Entrega mensal > Confirmar entrega**. O painel da DGP mostra quem entregou no prazo, quem atrasou e quem está pendente.
- **6º dia útil (DGP):** **Fechar competência** grava a fotografia do mês; o relatório "Efetivo de competência fechada" a consulta depois.
- **Relatórios:** efetivo nominal, quadro resumo OME × posto, afastamentos no período, situações funcionais, formação acadêmica (ex.: todos os engenheiros civis, que hoje exigem a aba "ArquitEng Civil"), pendências de cadastro, contatos, movimentações, punições. Todos exportam para Excel e imprimem/geram PDF.

## 6. Decisões tomadas na importação (conferir)

- **Lotação** = aba onde o militar está listado. Se a matrícula aparece em duas abas, fica na aba que coincide com a coluna "OME"; a outra linha vai para o relatório (aba "Duplicidades").
- **Ordem de antiguidade** = ordem das linhas na aba (a planilha já é organizada assim). Pode ser ajustada na ficha.
- **Término do afastamento** é recalculado (início + dias − 1). Afastamentos sem data de início ou sem dias (ex.: vários RTS) **não** foram importados e estão no relatório para cadastro.
- **Físico/Mental** só é mantido para LTS, RTS e Laudo médico (na planilha aparecia até em férias e dispensa).
- **Aba DTIC** (#REF!) foi recuperada a partir da aba GERAL: conferir.
- **Ano de ingresso** só existia na aba do 1º GB; nas demais OMEs fica como pendência de cadastro.
- 4 linhas não foram importadas (posto "#N/A" ou matrícula inválida): ver relatório.

## 7. Ajustes recomendados após a carga

- **Administração > OMEs e seções:** preencher os nomes por extenso das OMEs e revisar as seções (vieram do texto da planilha).
- **Administração > Tabelas:** conferir o nome por extenso de RTS e de outros tipos de afastamento; incluir feriados municipais e pontos facultativos (usados no cálculo do 5º dia útil); incluir quadros de oficiais além de QOC/QOA, se houver.

## 8. Segurança, LGPD e operação

- O sistema guarda dados pessoais e **dados sensíveis de saúde** (CID). Antes de colocar em produção, recomenda-se formalizar com a DTIC e com o encarregado de dados (LGPD) do CBMPE: hospedagem em nuvem, base legal, prazo de guarda e quem pode ver saúde.
- Banco hospedado em São Paulo; acesso por HTTPS; senhas com no mínimo 10 caracteres; senha provisória trocada no 1º acesso.
- Toda inclusão, alteração e exclusão fica na tabela `auditoria`, com o usuário e o conteúdo antes/depois.
- Exclusão definitiva só pelo ADMIN. Para saída do efetivo use **Desligar** (o histórico é preservado).
- **Termo de responsabilidade:** desde a 1.2, todo usuário aceita o termo vigente antes de entrar; uma nova versão (Administração > Termo de uso) exige novo aceite de todos.
- **Senha provisória:** o banco guarda a "impressão" da senha provisória e só libera o acesso quando ela muda de fato.
- **Exportações registradas:** todo Excel/PDF sai com a marca "uso interno, LGPD" e o nome de quem gerou, e fica em Histórico > Exportações.
- **Cabeçalhos de segurança** (`netlify.toml`): CSP restrita ao próprio site e ao Supabase, HSTS, bloqueio de iframe, Permissions-Policy.
- **Backup:** confira os planos vigentes do Supabase. Os planos pagos incluem backups diários automáticos, e projetos do plano gratuito podem ser pausados por inatividade. Para uso oficial, use um plano pago ou exporte com `pg_dump` periodicamente.

## 9. Testes realizados

- Migrations executadas em PostgreSQL 16, com a carga real (2.507 militares, 184 afastamentos, 2.306 formações).
- Testes de permissão: gestor não insere nem vê militar de outra OME; não muda OME por edição direta; não grava CID sem permissão; não se promove a ADMIN; leitor não edita; usuário bloqueado não vê nada; transferência e recebimento exigem documento.
- Interface testada no navegador contra o banco real: login, painel, efetivo, ficha, lançamento de afastamento, histórico, entrega mensal, relatórios, criação de usuário e recebimento de militar transferido, em desktop e celular.

## 10. Versão 1.1 (Fase 1)

Atualização incremental e sem apagar dados: `supabase/migrations/20261110000000_fase1.sql` roda numa transação (ou aplica tudo, ou nada) e registra a versão na tabela `versao_sistema`. Se for executado duas vezes, para com a mensagem "versão 1.1 já aplicada". Quem está na 1.0 aplica a 1.1 e a 1.2 em seguida, na mesma janela de manutenção (ver seção 11 e o "Guia da atualização").

| Área | O que entrou |
|---|---|
| Desempenho | Regras de acesso (RLS) reescritas e índices novos: lista de todas as OMEs de ~1,7 s para ~40 ms no banco; painel de ~2 s para ~70 ms; telas guardam os dados em cache e só recarregam o que mudou |
| Efetivo | Filtros na URL (link compartilhável), atalhos com contagem, resumo do resultado, seleção com ações em lote (seção, atividade, afastamento, conferido), edição direta na tabela, exportação Excel/PDF com escolha de colunas e agrupamento, ficha individual em PDF |
| Conferência mensal | Lista "conferido" por militar com progresso, comparação com o mês anterior, planilha da OME para baixar, preencher e reenviar com prévia antes de gravar; a entrega mensal exige 100% conferido ou justificativa |
| QOD | Previsto × existente × pronto por OME e posto (QOC/QOA opcional), claros, histórico mensal, importação por planilha, edição em grade e impacto do QOD ao transferir |
| Desligamentos | Só a DGP registra (motivo da lista, publicação BG/DOE ou SEI obrigatória); OMEs comunicam por pedido que a DGP efetiva ou devolve; agregação e cessão viram tipos de afastamento (não desligam) |
| Alertas | Sino com pendências por perfil, dentro do sistema |
| Indicadores e boletim | Disponibilidade, cobertura do QOD, prontidão, taxa de afastamento, qualidade cadastral e pontualidade, cada um com ficha de definição; boletim mensal em PDF |
| Segurança (LGPD) | Natureza/CID só por consulta registrada: cada visualização ou gravação fica em "Histórico > Acessos a dados de saúde" (visível ao ADMIN) |
| QOD e almanaque em PDF | Tela "QOD e almanaque" (DGP): o QOD do mês e os 3 volumes do almanaque são lidos no navegador (pdf.js), sem guardar o arquivo; o QOD tem somas e total conferidos antes de gravar; o almanaque atualiza posto (com confirmação), quadro, antiguidade, ano de ingresso e nome de guerra, e lista quem está sem cadastro ou fora do almanaque. Novas OMEs CG, SCG e CPP |
| Operação | Busca rápida Ctrl+K, processo SEI clicável (opcional, `VITE_SEI_PESQUISA`), quadro resumo separando QOC/QOA, origem "planilha" na auditoria, rotina de backup (`scripts/backup.bat`) |

**Reverter:** `supabase/reverter_fase1.sql` desfaz as mudanças de estrutura (dados lançados nas tabelas novas da 1.1 são perdidos; os da 1.0 ficam) e, no Netlify, publica-se de novo o deploy anterior.

**Testes da 1.1:** migração aplicada, revertida e reaplicada sobre a carga real (2.507 militares); testes SQL por perfil (RLS, conferência, lote, desligamento por pedido, log de saúde, QOD, boletim, pendências); 24 fluxos testados no navegador (gestor, DGP, admin e leitor), sem erros no console, incluindo ida e volta da planilha da OME, importação de QOD e geração dos PDFs.

## 11. Versão 1.2 (segurança + Férias/PAF)

Aplicada logo depois da 1.1, na mesma manutenção: `supabase/migrations/20261201000000_versao_1_2.sql`. Exige a 1.1, roda numa transação e se recusa a rodar duas vezes.

| Área | O que entrou |
|---|---|
| Termo de uso | Aceite obrigatório no primeiro acesso e a cada nova versão; o ADMIN publica versões novas |
| Senha provisória | Acesso só depois da troca real da senha (conferida no banco, não só na tela) |
| Campos oficiais | Posto, quadro, nome, matrícula, antiguidade e data de ingresso só mudam pela DGP (ou pelo almanaque); a OME usa "Pedir correção à DGP", que a DGP aplica ou devolve em "Desligamentos e pedidos > Correções cadastrais" |
| Data de ingresso | Nova, vinda do almanaque (data de praça); o ano de ingresso passa a ser calculado dela |
| Exportações | Marca LGPD e registro de cada arquivo gerado (Histórico > Exportações) |
| Auditoria | Varredura de CID/saúde escrito em texto livre; acessos por OME |
| Férias (PAF) | Módulo novo pela Portaria do CG nº 312/2025: exercícios (gozo de 01/12/N a 31/12/N+1), proposta da OME (30 dias ou 2 × 15, início no dia 1º ou 16), limite de 10% por mês por OME (órgãos de ensino fora), períodos restritos, 12 meses de serviço, acúmulo, reprogramação a pedido/de ofício (60 dias)/obrigatória e interrupção, exceções decididas pelo Diretor da DGP, homologação, publicação e marcação de inserção no SGP |
| Férias = afastamento | Cada período programado vira afastamento "Férias" sozinho; férias não se lançam mais como afastamento avulso |
| Servidores civis | Cadastro simples, só para o PAF |
| Importação do PAF | A planilha do PAF é lida no navegador e gravada uma única vez (histórico); exercícios com erro de digitação são marcados e podem ficar de fora |
| Ajuda | Página de ajuda por perfil |
| Celular | Tabelas viram cartões em telas estreitas |

**Reverter:** `supabase/reverter_1_2.sql` volta à 1.1 (os dados de férias, civis, termo e pedidos de correção são perdidos; o resto fica). Para voltar à 1.0, rode em seguida `supabase/reverter_fase1.sql`.

**Testes da 1.2:** 1.1 + 1.2 aplicadas, revertidas e reaplicadas sobre a carga real; testes SQL de segurança (troca de senha, termo, campos oficiais, exportações, permissões) e de todas as regras da Portaria 312; importação da planilha real do PAF (6.659 períodos lidos, cerca de 6.200 gravados em segundos, ~450 de matrículas sem cadastro listadas para conferência); fluxo completo no navegador (importar, abrir exercício, restrição, proposta com exceção, reprogramação, homologação, SGP, pedido de correção, novo termo, celular) e os 24 fluxos da 1.1, sem erros de console e com a CSP ativa.

## 12. Versão 1.3 (consultas, regiões, antiguidade)

Script: `supabase/migrations/20261215000000_versao_1_3.sql`. Exige a 1.2, roda numa transação e se recusa a rodar duas vezes. Não apaga dados.

| Área | O que entrou |
|---|---|
| Consultas | Tela nova: assunto (militares, afastamentos, férias, movimentações), filtros livres combinados com E/OU, agrupamento em linhas × colunas, quantidade, pessoas distintas, soma ou média, percentuais, gráfico, mapa e lista nominal (clique em qualquer número). Consultas salvas (a DGP pode compartilhar) e link copiável. Roda no navegador sobre o que o usuário já pode ver: nenhuma consulta passa da permissão de quem pergunta. Data de referência: hoje ou um mês fechado |
| Regiões | Cadeia de comando (`ome.comando_id`) e OMEs regionais (`ome.regional`: DIM, DInter/1, DInter/2). Painel por região com existente × QOD, disponíveis, afastados e férias, e mapa de Pernambuco por município (malha do IBGE embutida, sem serviço externo) |
| Acesso pela hierarquia | Quem tem uma OME passa a consultar, sem editar, as OMEs subordinadas a ela |
| Municípios | Tabela `municipio` (185, código IBGE); cidade da sede da OME e de cada seção (preenchidas automaticamente pelo nome "1ª SB (Cidade)") |
| Antiguidade | Função `antiguidade_lista()`: posição no posto/quadro, na OME, no posto dentro da OME, na região e geral. Na ficha, na coluna "Antig." do Efetivo e na "Lista de antiguidade" em Relatórios |
| QOC × QOA | Filtro por quadro e por região no Efetivo; quadro como dimensão nas consultas |
| Férias | Filtros do quadro de férias (situação no exercício, posto, quadro, seção, ano de ingresso, mês) e indicador de gozo no mês planejado por OME |
| Dicionário de dados | Tabela `catalogo_campo` e tela própria: definição, fonte oficial, responsável, quem edita e sensibilidade de cada informação, exportável para o regimento |

**Depois de aplicar:** em Administração > Estrutura e regiões, conferir/aplicar a sugestão de regiões, ajustar o comando superior de cada OME e o município das OMEs sem cidade.

**Reverter:** `supabase/reverter_1_3.sql` (perde a hierarquia, os municípios, as consultas salvas e o dicionário; o resto fica).

**Testes da 1.3:** aplicada, revertida e reaplicada sobre a carga real; testes SQL de hierarquia (ciclos bloqueados, leitura das subordinadas sem edição), antiguidade, consultas salvas, dicionário e acesso anônimo; fluxo completo no navegador (estrutura, regiões, mapa, consultas prontas e montadas, salvar e compartilhar, efetivo por quadro, ficha, lista de antiguidade, filtros do PAF, dicionário, gestor restrito à OME, celular) e os 24 fluxos da 1.1, sem erros de console, com a CSP ativa.

## 13. Versão 1.4 (recarga da base, novos dados, comportamento)

Script: `supabase/migrations/20261222000000_versao_1_4.sql`. Exige a 1.3, roda numa transação e se recusa a rodar duas vezes. Não apaga dados.

| Área | O que entrou |
|---|---|
| Novos dados do militar | `sexo`, `data_nascimento` (idade), `numero_funcional`, `orgao_cessao` (vazio = no CBMPE) e `data_promocao` (tempo no posto). Só a DGP altera (a OME pede correção pela ficha). Raça/cor do pecúlio **não** é armazenada (LGPD art. 11) |
| Fonte de cada campo | Pecúlio: matrícula, nome, posto, quadro, OME, sexo, nº funcional, órgão de cessão, nome de guerra. Almanaque: nascimento, data de praça, nº de antiguidade, data da última promoção. Planilha/OME: seção, atividade, afastamentos, situações funcionais, escolaridade, idiomas, contato (telefone do pecúlio só onde a planilha está vazia) |
| Comportamento | Tabelas `comportamento_publicado` (histórico do publicado em boletim; o mais recente é o oficial) e `comportamento_regra` (parâmetros); `punicao` ganha publicação, natureza, fim do cumprimento, data de contagem (calculada) e cancelamento. Motor `comportamento_avaliar`/`comportamento_situacao` e visão `v_comportamento`: classe calculada pela escala móvel, desde quando, próxima mudança, situação (em dia, melhoria ou reclassificação a publicar, sem base) e "base estimada" |
| Regras do cálculo | Lei 11.817/2000: inclusão no Bom (art. 45 §2); classes do art. 46 avaliadas da melhor para a pior; 2 detenções = 1 prisão (art. 49), repreensão como sanção menor; condenação por crime = prisão e por contravenção = detenção (art. 47); contagem do fim do cumprimento (art. 48); cancelamento e anulação por elogio (arts. 60-64, 67 §9). Decreto 50.014/2020: desde 27/12/2020 a pena conta da publicação após os recursos (art. 9º); oficiais e aspirantes não são classificados (art. 6º §2) |
| Telas | "Comportamento" (KPIs, a publicar com registro em lote e exportação para a nota do boletim, próximas mudanças, todas as praças, importação por planilha do publicado e das punições, regras e parâmetros); na ficha, a aba "Comportamento e punições" e os campos novos; consultas com sexo, idade, faixa etária, tempo no posto, órgão de cessão e comportamento |
| PAF | Importação entende "2025.0" e, sem código, usa a janela de gozo (art. 1º da Portaria 312) para achar o exercício; exercícios suspeitos (antes de 2000, muito à frente ou com 1 a 3 períodos antigos) vêm marcados como "não importar" |
| Almanaque | A leitura mensal passa a trazer nascimento e data da última promoção; antiguidade e promoção só se aplicam no posto em que almanaque e sistema concordam |
| Matrícula de 5 dígitos | "12345-6" vira "012345-6" (o dígito verificador continua válido) na recarga e nas importações |

**Recarga da base (uma vez, antes do uso oficial):** `importacao/recarga_1_4.py PECULIO.xlsx PLANILHA.xlsx ALM_OF.txt ALM_SGT.txt ALM_CBSD.txt saida/` (almanaques convertidos com `pdftotext -layout`). Gera `recarga_1_4_parte1.sql`, `recarga_1_4_parte2.sql` e `relatorio_recarga_1_4.xlsx`, **que contêm dados pessoais e não vão para o repositório**. A parte 1 exige confirmação explícita (troca de NAO por SIM), apaga os militares e o que depende deles (afastamentos, férias, punições, movimentações, conferências, solicitações, entregas e fechamentos de teste) e recarrega; mantém usuários, OMEs, seções, regiões, QOD, servidores civis e configurações. Depois, reimportar o PAF pela tela de Férias.

**Atualização pela planilha (adesão das OMEs, sem apagar):** `importacao/atualizar_da_planilha.py PLANILHA.xlsx saida/ [SIGLAS EXCLUÍDAS]` (sem siglas, exclui as OMEs do piloto: DLog, AECI, DGO, 4ºGB, GBMar, DGP). Gera `atualizacao_planilha.sql` e `relatorio_planilha.xlsx`, **com dados pessoais, fora do repositório**. O SQL roda primeiro em modo PREVIA (não grava; lista o que mudaria) e depois em APLICAR. Não muda OME, posto, nome nem antiguidade; preenche ou substitui seção, atividade, e-mail, telefones e endereço quando a planilha tem valor, sem sobrescrever campo alterado por usuário na tela (auditoria); só inclui afastamentos (exceto férias), situações funcionais, formação, idiomas e punições que ainda não existem. Rodar de novo não duplica nada.

**Reverter:** `supabase/reverter_1_4.sql` (remove o cálculo e devolve as regras de cadastro da 1.3; todos os dados ficam guardados e a 1.4 pode ser reaplicada).

**Testes da 1.4:** aplicada, revertida e reaplicada sobre a base da 1.3; 18 casos do motor de comportamento (classes, janelas, cancelamento, sanções menores, tempo de serviço) e regras de acesso (OME só registra nas próprias praças, leitor não registra, oficial recusado, só a DGP altera os dados oficiais, só o administrador altera os parâmetros, anônimo bloqueado); a visão em conjunto confere com o cálculo individual nas 2.277 praças; recarga real (2.651 militares) com as duas partes e as travas de confirmação e de repetição; 72 verificações no navegador (ficha, comportamento, publicação em lote, importação das planilhas, consultas prontas, importação do PAF 2026, leitura dos três almanaques conferindo com a recarga, gestor, leitor, administrador, celular, todas as telas), sem erros de console, com a CSP ativa.

## 14. Versão 1.4.1 (ajuste de acesso)

Script: `supabase/migrations/20261223000000_versao_1_4_1.sql`. Exige a 1.4, roda numa transação, se recusa a rodar duas vezes e não apaga dados.

| Quem | Altera | Consulta |
|---|---|---|
| DGP (papéis DGP e ADMIN) | Tudo: inclusão, transferência, desligamento e reinclusão; férias (PAF, propostas, reprogramações, servidores civis); situações funcionais; comportamento e punições; dados oficiais (posto, quadro, nome, nome de guerra, matrícula, nº funcional, sexo, nascimento, antiguidade, ano e data de ingresso, promoção, órgão de cessão) | Todo o CBMPE |
| Gestor da OME | Seção, atividade, contato, endereço e observações; afastamentos (com saúde, se tiver permissão); formação e idiomas; seções da OME; conferência e entrega mensal; planilha da OME (sem nome de guerra e ano de ingresso) | Fichas das suas OMEs (e subordinadas) e pecúlio geral |
| Leitor da OME | Nada | Fichas das suas OMEs (e subordinadas) e pecúlio geral |

- **Pedidos à DGP pela tela** (comunicar desligamento, pedir correção, pedir reprogramação): desativados; a DGP ainda decide os que estavam pendentes.
- **Pecúlio geral:** função `peculio_geral()` (security definer, só para usuários ativos) com identificação e lotação do efetivo ativo: matrícula, nº funcional, nome, nome de guerra, posto, quadro, OME, município da sede, órgão de cessão, sexo, ingresso e antiguidade. Sem contato, endereço, nascimento, saúde, férias ou disciplina. Tela "Pecúlio geral" com filtros, ordem de antiguidade e exportação registrada.
- **Movimentações:** a lista deixa de mostrar as inclusões da recarga.

**Reverter:** `supabase/reverter_1_4_1.sql` devolve as funções e regras exatamente como na 1.4 (conferido por comparação) e remove o pecúlio geral.

**Testes da 1.4.1:** aplicada, revertida e reaplicada; corpos das funções e regras de acesso idênticos aos da 1.4 depois da reversão; 11 recusas para o gestor (transferir, receber, incluir, comunicar desligamento, pedir correção, propor férias, situação funcional, punição, comportamento, nome de guerra, servidor civil) e as alterações que continuam com a OME (telefone, afastamento, formação, planilha com nome de guerra ignorado); pecúlio geral com 2.651 militares para gestor e leitor, ficha só nas próprias OMEs, anônimo bloqueado; fluxo no navegador por perfil.

## 15. Versão 1.5 (menu, painel, regiões, pendências)

Script: `supabase/migrations/20261224000000_versao_1_5.sql`. Exige a 1.4.1, roda numa transação, se recusa a rodar duas vezes e não apaga dados.

| Assunto | O que muda |
|---|---|
| Menu | De até 20 para 10 itens: Painel, Efetivo (suas OMEs · pecúlio geral), Afastamentos, Férias (PAF), Comportamento, Movimentações (inclusões e transferências · desligamentos), Rotina mensal (1. conferência · 2. entrega), Indicadores (indicadores · regiões e mapa · QOD), Relatórios (relatórios prontos · consultas) e Administração (usuários e estrutura · QOD e almanaque · histórico · dicionário). As páginas do grupo aparecem como abas no topo; as rotas antigas continuam valendo. Ajuda e Dicionário de dados no rodapé |
| Painel | Sem a faixa de pendências (ficam só no sino) |
| Pendências | `minhas_pendencias` e `pendencias_extra` refeitas: a OME vê entrega mensal, conferência e militares sem seção; a DGP vê também situações funcionais vencendo, LTS longa, pedidos antigos, fechamento, QOD e todas as de férias. Saem os pedidos devolvidos e os retornos de afastamento (já no painel) |
| Regiões | Cadeia de comando oficial gravada pelo script: DIM (GBI, GBMar, GBS, GBAPH), DINTER I (1º, 2º, 6º e 7º GB), DINTER II (3º, 4º, 5º e 9º GB) e DIESP (CAT RMR, Agreste, Zona da Mata e Sertão). A DIESP passa a ser regional. As regionais são OMEs e regiões ao mesmo tempo; nas telas, a OME sede aparece primeiro na sua região. Sai o botão de "sugestão de regiões" |
| Visual | Tema "Grafite e sinal": menu claro, neutros frios, fonte Schibsted Grotesk (embutida no sistema, sem serviço externo), ações em tinta escura e o vermelho do CBMPE só no item ativo, no logotipo e nos alertas; modo escuro acompanha o do computador. Só aparência: telas, menus e funções iguais |
| Erros | Erro não tratado em qualquer tela vira aviso no canto (nada falha em silêncio); a importação do PAF mostra o arquivo em leitura, aceita abas e títulos com variações e explica quando não consegue abrir a planilha |

**Reverter:** `supabase/reverter_1_5.sql` devolve as funções de pendências da 1.4.1 e tira a DIESP das regiões; a cadeia de comando gravada fica (ajuste na tela, se preciso).

**Testes da 1.5:** aplicada sobre a 1.4.1 com uma sugestão antiga errada já gravada (corrigida pelo script), recusa na 2ª vez, reversão e reaplicação; pendências por perfil (gestor só vê entrega, conferência e sem seção; DGP vê as demais); 29 verificações no navegador (menu e abas por perfil, regiões com DIESP, ficha, rodapé, aviso de erro, celular), sem erros de console.

## 16. Versão 1.6 (Férias: inclusão, PAF de referência, relatórios e lote do SGP)

Script: `supabase/migrations/20261225000000_versao_1_6.sql`. Exige a 1.5, roda numa transação, se recusa a rodar duas vezes e não apaga dados.

| Assunto | O que muda |
|---|---|
| PAF de referência | A janela de férias da pessoa tem o seletor "PAF de referência" (ex.: PAF 2025 · gozo de 01/12/2025 a 31/12/2026). Inclusão, reprogramação e interrupção valem para o exercício escolhido |
| Incluir período | DGP: botão "+ Incluir férias" no quadro (busca a pessoa) e "Incluir período" na janela; também "Incluir / reprogramar férias" na aba Férias da ficha. PAF publicado: o período entra como programado, com origem "Inclusão pela DGP", e vira afastamento; exige publicação ou SEI. PAF em elaboração: entra como proposta |
| Reprogramar / interromper | Botões separados, só quando cabem (período futuro / em gozo). A DGP pode "Homologar agora" informando a publicação (BGE): cancela o período antigo e já lança o novo como programado |
| Relatórios | Botão "Relatórios" na tela de Férias: relação simplificada (PDF/Excel), relação completa (Excel com resumo por pessoa, todos os períodos, reprogramações e dados do exercício — serve de cópia), resumo por região e OME (efetivo, 30 dias, menos de 30, sem previsão, em gozo hoje, pico mensal, limite de 10% e meses acima, com subtotais e total), mapa mensal, de férias em um mês, pendências do exercício e, para a DGP, o lote do SGP |
| Abrangência e filtros | Todos os relatórios saem para todo o CBMPE, uma região (DIM, DINTER I, DINTER II, DIESP ou demais OMEs) ou OMEs escolhidas (com "marcar todas" por região), agrupados por região e OME, só por OME ou sem grupos. Filtros: situação no exercício, posto/graduação, quadro, seção (quando é uma OME só), ano de ingresso e mês de férias. A janela abre com o que está na tela (OME do topo, região do resumo e filtros do quadro); o arquivo traz no nome e no subtítulo a abrangência e os filtros. Quem tem uma OME só não vê a escolha |
| Lote do SGP (layout SAD) | Gera o .csv da transação 131 "Atualização de gozo de férias em lote" (27 colunas, `;`, cabeçalho igual ao modelo GERAL_layout_ferias_importacao) e a planilha para conferência. Datas em dd/mm/aaaa ou número do Excel; publicação do PAF ou a do próprio período; filtro "todos", "reprogramações ainda não lançadas" ou "a partir de uma data". Quem não tem nº funcional com vínculo (ex.: 2441616/01) fica na aba "Fora do lote" |
| Acessibilidade | Janelas com título anunciado, foco no primeiro campo e retorno ao fechar; linhas do quadro abrem com Enter |
| Banco | Origem `INCLUSAO`; funções `ferias_incluir` e `ferias_reprogramar_homologar`; `v_ferias` ganha nº funcional, quadro, seção e situação da pessoa |

**Reverter:** `supabase/reverter_1_6.sql` (antes de reverter a 1.5). Nenhum período é apagado: os de origem INCLUSAO passam a constar como PAF.

**Testes da 1.6:** inclusão em PAF publicado e em elaboração, recusa sem publicação/SEI e para gestor, reprogramação homologada, recusa na 2ª vez, reversão e reaplicação; 60 verificações no navegador (inclusão, PAF de referência, teclado, os 7 relatórios baixados, .csv conferido campo a campo contra o modelo, abrangência por CBMPE, região e OMEs escolhidas com contagens conferidas, filtros herdados do quadro, perfil gestor), sem erros de console.

### 16.1 Versão 1.6.1 (só o site, sem SQL)

| Assunto | O que muda |
|---|---|
| Férias por mês | Aba **Por mês** na tela de Férias: escolhe qualquer mês (de dez do PAF mais antigo até dois anos depois do mais recente) e lista quem está de férias, de qualquer PAF, com a coluna PAF, início, fim, dias, situação e origem; filtro por PAF, busca, PDF/Excel e clique para abrir a pessoa já no PAF do período. O relatório "De férias em um mês" segue a mesma regra |
| Gozo fora da janela | O quadro e as pendências passam a contar os períodos do PAF gozados depois da janela (reprogramação ou acúmulo, até 2 períodos, art. 6º): a linha mostra, por exemplo, "30d em mar/27" e a pessoa deixa de aparecer como "sem previsão" |
| Justificativa da exceção | Opcional na proposta, na inclusão e na reprogramação. Sem texto, o registro guarda "Exceção registrada sem justificativa informada." (o banco continua marcando que houve exceção) |
| Janelas abertas | Sair da aba do navegador e voltar não fecha mais janelas nem apaga o que foi digitado (o Supabase avisa "SIGNED_IN" ao voltar e o sistema recarregava a tela inteira) |

**Testes da 1.6.1:** 14 verificações novas no navegador (aba Por mês com PAF 2024, 2025 e 2026 no mesmo mês, navegação, filtro, exportação, abertura no PAF do período, janela e texto digitado preservados ao trocar de aba — o defeito foi reproduzido na versão anterior —, reprogramação com bloqueio gravada sem justificativa) e as 89 verificações anteriores.

## 17. Versão 1.7 (pecúlio com conferência, férias e aniversariantes)

Script: `supabase/migrations/20261226000000_versao_1_7.sql`. Exige a 1.6, roda numa transação, se recusa a rodar duas vezes e não apaga dados.

| Assunto | O que muda |
|---|---|
| Importar o pecúlio | Permissão nova "Pode importar o pecúlio" (Administração > Usuários, só para perfis ADMIN e DGP). Em Efetivo > Pecúlio geral, botão **Importar pecúlio**: a planilha é lida no navegador, o banco compara cada militar (`peculio_comparar`, nada é gravado) e mostra as diferenças por campo, os não cadastrados, os que estão fora do pecúlio e os problemas de leitura. A DGP desmarca militares ou tipos de campo, baixa a comparação em Excel e confirma; `peculio_aplicar` grava só o confirmado |
| Regras do pecúlio | Mudança de OME vira transferência em Movimentações ("Pecúlio de dd/mm/aaaa"), e a seção da OME antiga sai. Mudança de posto sem número de antiguidade na planilha deixa a antiguidade vazia até o almanaque. Célula vazia não apaga dado (exceto ÓRGÃO: vazio ou CBMPE = não cedido). Matrícula nova só entra se marcada, como inclusão. Quem está fora do pecúlio não é desligado. Seção, atividade, contato, endereço e afastamentos não são tocados. Tudo fica na auditoria com origem "pecúlio" e em `referencia_importacao` |
| Publicação opcional | Na inclusão e na homologação de reprogramação, a publicação (Nota/BGE) deixa de ser obrigatória. Pode ser informada depois: na janela da pessoa ("informar publicação") ou em Reprogramações > "Sem publicação" (`ferias_informar_publicacao`) |
| Férias em curso | Novo tipo de reprogramação **EXCEPCIONAL** (botão "Reprogramar em curso"): as férias em gozo terminam na data informada, os dias restantes vão para o novo período, e tudo fica registrado como exceção autorizada pela DGP |
| Gozo em acúmulo | Período depois de 31/12 do ano seguinte ao exercício e até 31/12 do 2º ano seguinte (ex.: PAF 2026 até 31/12/2028) passa a ser alerta de acúmulo (art. 6º), não bloqueio, na inclusão e na reprogramação; os meses aparecem marcados "· acúmulo". Na proposta do PAF continua a janela normal; depois do 2º ano continua bloqueado |
| Aniversariantes | Quadro no painel com os aniversariantes do dia (e dos próximos 7 dias), só dia e mês, sem idade; cada usuário vê as OMEs que já enxerga; clique abre a ficha |

**Reverter:** `supabase/reverter_1_7.sql` devolve as funções exatamente como na 1.6 (conferido por comparação), remove as funções novas e a permissão. As atualizações já feitas pelo pecúlio ficam; reprogramações EXCEPCIONAL passam a constar como INTERRUPCAO.

**Testes da 1.7:** comparação e gravação do pecúlio (transferência com movimentação, mudança de posto zerando antiguidade, antiguidade nova, inclusão, matrícula inválida, repetida, OME desconhecida, fora do pecúlio, desligado no sistema), recusa sem permissão e para gestor com a marca; inclusão e homologação sem publicação e publicação informada depois; reprogramação excepcional de férias em curso com o afastamento ajustado; acúmulo como alerta na inclusão e bloqueio na proposta e depois do 2º ano; aniversariantes por perfil; travas de versão, reversão idêntica à 1.6 e reaplicação; 33 verificações no navegador (painel, importação completa do pecúlio pela tela, administração, férias), sem erros de console.

## 18. Versão 1.8 (informações adicionais, situação funcional pela OME, RG militar)

Script: `supabase/migrations/20261228000000_versao_1_8.sql`. Exige a 1.7, roda numa transação, se recusa a rodar duas vezes e não apaga dados.

| Assunto | O que muda |
|---|---|
| Informações adicionais | Nova aba na ficha com perguntas Sim / Não / Não informado. A DGP mantém a lista em Administração > Informações adicionais (pergunta, finalidade, quem responde, ativa, ordem); pergunta nova não exige versão nova. Vêm cadastradas: voluntário para o PJES, contribuinte do DAS, cadastrado no SISMEPE (respondidas pela OME) e dependente com deficiência ou que necessita de cuidados (restrita) |
| Pergunta restrita | Só a DGP vê e responde, inclusive no histórico de alterações (RLS). Na resposta "Sim", a DGP pode informar o processo SEI e ligar a um horário especial do militar (`vincula_situacao`). Sem diagnóstico |
| Consultas | Cada pergunta vira um campo do assunto Militares (grupo Informações adicionais), com "(não informado)" para quem não tem resposta |
| Situação funcional | A OME volta a incluir, editar e excluir readaptação, horário especial, acumulação e PCD, com processo SEI obrigatório na tela. O registro fica PENDENTE ("aguardando DGP"); a DGP valida ou recusa com motivo (ficha ou Administração > Validação de situações, também em lote). Recusada não conta como vigente; a OME corrige (volta a pendente) ou exclui. Validada só a DGP altera. Lançada pela DGP já nasce validada. Sino: a DGP vê as pendentes, a OME as recusadas |
| Natureza e CID | Nos afastamentos de saúde (LTS, RTS, laudo), a OME registra natureza e CID; depois de salvos, só quem tem permissão de saúde consulta. Campo em branco mantém o registrado. Cada gravação fica em `acesso_sensivel` |
| RG militar | Campo `rg_militar` no cadastro (único, formato `0-9 A-Z . / -`), mantido pela DGP. A importação do pecúlio reconhece a coluna RG (ou "RG militar", "Identidade") e compara; RG repetido na planilha, já usado por outro militar ou fora do formato não é proposto e aparece em "Problemas de leitura" |
| Busca | Ctrl+K encontra servidores civis (abre os dados e as férias do servidor) e militares pelo RG |
| Base | Índices em 11 chaves estrangeiras usadas em consultas e exclusões; 2 índices redundantes removidos (achado 10 do raio-x). Testes de SQL no repositório (`tests/sql`) |

**Reverter:** `supabase/reverter_1_8.sql` devolve funções e views exatamente como na 1.7 (conferido por comparação), apaga perguntas e respostas e o RG, e volta as situações funcionais a só DGP. As recusadas voltam a contar como vigentes: revise-as antes de reverter. O `reverter_1_7.sql` se recusa a rodar com a 1.8 aplicada.

**Testes da 1.8:** `tests/sql/teste_1_8.sql` (35 verificações e 17 recusas esperadas: RG, pecúlio com RG e conflitos, respostas por perfil, restrita invisível à OME também no histórico, vínculo com horário especial, validação e recusa, natureza/CID pela OME sem consulta, busca de civis por OME); reversão idêntica à 1.7 e reaplicação; 42 verificações no navegador (gestor, DGP e leitor), sem erros de console; suítes da 1.6 e da 1.7 repetidas.

## 19. Versão 1.8.1 (município e estado de residência)

Script: `supabase/migrations/20261229000000_versao_1_8_1.sql`. Exige a 1.8, roda numa transação, se recusa a rodar duas vezes e não apaga dados.

| Assunto | O que muda |
|---|---|
| Municípios | A lista `municipio` passa a ter todos os municípios do Brasil (IBGE, com coordenadas) e a tabela `uf` (27 estados). Os de PE continuam com os mesmos códigos |
| Residência | Campo `militar.municipio_residencia`, separado do endereço. O estado vem do município (uma fonte só). Na ficha: Estado, Município e o botão "Pelo endereço", que sugere o município a partir do texto do endereço |
| Preenchimento inicial | A migração lê o endereço já cadastrado e preenche o município quando o reconhece (na planilha atual, cerca de 93% dos endereços). Os demais ficam para a OME, na pendência "Município de residência" |
| Distância | `distancia_km(a, b)` em linha reta entre os municípios de residência e de trabalho (o da seção, se houver, senão o da OME). Em `v_militar`: `residencia_municipio`, `residencia_uf`, `distancia_km`, `mesmo_municipio` |
| Efetivo | Filtro "Onde mora": no município de trabalho, em outro, a mais de 50 km, a mais de 100 km, fora de PE, não informado. Colunas na exportação |
| Consultas | Campos Município de residência, UF de residência, Mora no município de trabalho, Distância (km) e Faixa de distância |
| Regiões e mapa | Alternância "onde trabalha" / "onde mora", com contagem de quem mora fora de PE |
| Conferência mensal | Coluna "Município de residência (Cidade/UF)" na planilha da OME; município desconhecido é apontado como erro |
| Completude | O endereço só conta como preenchido com o município |

**Reverter:** `supabase/reverter_1_8_1.sql` devolve `v_militar` e `aplicar_lote` como na 1.8, apaga a coluna, as funções, os municípios fora de PE e a tabela `uf`. O `reverter_1_8.sql` se recusa a rodar com a 1.8.1 aplicada.

**Testes da 1.8.1:** `tests/sql/teste_1_8_1.sql` (19 verificações: municípios e UFs, leitura do endereço com CEP, sigla e nomes compostos, distância, colunas da view, completude e pendência, permissão da OME, lote da conferência); reversão idêntica à 1.8 e reaplicação; 17 verificações no navegador; suíte da 1.8 repetida (42/42).

## 20. Versão 1.9 (desligados e saídas a confirmar)

Script: `supabase/migrations/20261230000000_versao_1_9.sql`. Exige a 1.8.1, roda numa transação, se recusa a rodar duas vezes e não apaga dados.

| Assunto | O que muda |
|---|---|
| Efetivo > Desligados | Lista de quem saiu do serviço ativo, com totais por categoria (reserva, reforma, a pedido, ex officio, disciplinar, falecimento, outros), período (ano, 12 meses, tudo), motivo, posto, quadro e exportação. A OME vê quem saiu dela; a DGP registra o desligamento ali ou na ficha. Substitui Movimentações > Desligamentos (o endereço antigo leva para cá; os pedidos antigos das OMEs seguem acessíveis pelo sino) |
| Motivos | Alinhados à Lei 6.783/1974 (desligamento ou exclusão do serviço ativo), cada um com `categoria`: reserva remunerada a pedido e ex officio, reforma, demissão e licenciamento a pedido e ex officio, anulação de inclusão, exclusão a bem da disciplina, perda do posto e da patente, deserção, falecimento, extravio e outro. Os genéricos da 1.1 (Exoneração, Demissão, Licenciamento) ficam só para o histórico. A categoria é editável em Administração > Tabelas |
| Saídas a confirmar | Na importação do pecúlio completo, quem não consta vira situação `A_CONFIRMAR`: sai na hora da contagem do efetivo (e da conferência), sem cancelar férias nem afastamentos. A OME é avisada pelo sino e informa o que houve (saiu: motivo, data, SEI; ou continua em serviço). A DGP confirma (o desligamento abre preenchido com o que a OME informou) ou "Mantém ativo" com o motivo. Quem reaparecer no pecúlio seguinte volta sozinho. Planilha parcial não registra ausências (aviso na tela e trava no banco acima de 10% do efetivo) e a DGP pode desmarcar o registro na confirmação |
| Ficha | Faixa no topo com a saída a confirmar (e as ações) ou com o desligamento (data, motivo, categoria, anos de serviço, publicação, SEI, quem registrou). "Corrigir desligamento" (DGP) muda motivo, data, publicação e SEI e a movimentação correspondente, sem reincluir. Reincluir não vale para quem está ativo ou com saída a confirmar |
| Informações adicionais | Pergunta pode valer para um só sexo (campo "Aplica-se a"); vem cadastrada "É militar lactante?" (só feminino, respondida pela OME, ligável a horário especial). Nas Consultas, quem não se enquadra aparece como "Não se aplica" |

**Reverter:** `supabase/reverter_1_9.sql` devolve funções e a lista de desligados como na 1.8.1 (conferido por comparação), volta a ATIVO quem estava com saída a confirmar, apaga a fila, a pergunta da lactante (com as respostas) e a coluna de sexo. Desligamentos registrados continuam; motivos novos já usados ficam. O valor `A_CONFIRMAR` permanece no tipo do banco, sem uso. O `reverter_1_8_1.sql` se recusa a rodar com a 1.9 aplicada.

**Testes da 1.9:** `tests/sql/teste_1_9.sql` (28 verificações e 12 recusas esperadas: motivos e categorias, ausências e trava de planilha parcial, sino da OME e da DGP, informação só da própria OME, confirmação, manter ativo, retorno pelo pecúlio, correção, visibilidade por OME, lactante só para o sexo feminino); reversão idêntica à 1.8.1 e reaplicação; 39 verificações no navegador (importação do pecúlio pela tela, OME informando, DGP decidindo, retorno, desligados, correção, lactante), sem erros de console; suítes da 1.6, 1.7, 1.8 e 1.8.1 repetidas.
