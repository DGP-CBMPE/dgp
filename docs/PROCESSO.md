# Processo de desenvolvimento

Como uma mudança sai de uma ideia e chega ao sistema oficial sem quebrar nada nem gastar crédito à toa.

## Hoje × proposto

| Etapa | Hoje | Proposto |
|---|---|---|
| Onde se programa | Conversa com o Claude, que entrega um zip | Claude Code com o repositório clonado (no computador ou na nuvem), lendo o `CLAUDE.md` |
| Como o código chega ao GitHub | Upload manual pelo site, um commit por versão | `git` em uma branch por assunto e Pull Request; o histórico mostra cada linha mudada |
| Testes | Rodam no ambiente do Claude e ficam lá | Ficam em `tests/` e rodam sozinhos a cada Pull Request (GitHub Actions) |
| Banco | SQL colado no editor do projeto oficial | Migração aplicada primeiro no projeto de **homologação**, depois na produção |
| Publicação | Cada upload gera um build no Netlify | Só o merge na `main` publica; commits só de documentação não geram build |
| Desfazer | Arquivo `reverter_X.sql` e reenvio do zip anterior | O mesmo `reverter`, mais "Revert" do Pull Request no GitHub e "Publish deploy" de um deploy anterior no Netlify |

## Ambientes

| Ambiente | Para quê | Dados |
|---|---|---|
| Local | Programar e testar rápido | Fictícios, gerados pelos scripts de teste |
| Homologação | Segundo projeto Supabase + site de teste; a DGP confere antes de liberar | Fictícios. Nunca uma cópia da produção |
| Produção | Uso oficial | Reais |

Cada ambiente tem sua URL e sua chave `anon`. O site de homologação pode ser um segundo site no Netlify
apontando para a branch `homologacao`, ou o próprio `npm run dev` apontando para o projeto de homologação.

## O ciclo de uma mudança

1. **Pedido.** Descreva em português o que quer ("na aba Por mês, incluir filtro por seção"). No Claude Code,
   peça primeiro um plano (modo de planejamento) quando a mudança tocar o banco.
2. **Branch.** O trabalho acontece numa branch (`ferias-filtro-secao`), nunca direto na `main`.
3. **Implementação.** Claude Code altera o código, escreve a migração e o `reverter` se houver banco,
   e roda `npm run build` e os testes.
4. **Pull Request.** Commit e PR com descrição do que muda e como testar. O GitHub Actions roda build,
   testes de SQL e de navegador. PR vermelho não entra.
5. **Homologação.** Aplicar a migração no projeto de homologação e conferir as telas. Quem confere é a DGP.
6. **Produção, banco primeiro.** Migrações são aditivas (só acrescentam), então o site antigo continua
   funcionando com o banco novo. Aplique a migração na produção.
7. **Produção, site.** Merge do PR na `main`. O Netlify publica em 2 a 3 minutos.
8. **Registro.** `CHANGELOG.md` atualizado no mesmo PR; versão em `app/package.json`.

## Economizar créditos do Netlify

- **Publicar só a `main`:** em Site configuration > Build & deploy, desligue *Deploy Previews* e *Branch deploys*
  (ou limite a uma branch de homologação).
- **Não compilar quando só mudou documentação**, com um comando de ignorar no `netlify.toml`
  (sai com 0 = pula o build; o comando roda na pasta base `app`). Teste numa branch antes de confiar:

  ```toml
  [build]
    ignore = "git diff --quiet $CACHED_COMMIT_REF $COMMIT_REF -- . ../netlify.toml"
  ```
- **Juntar mudanças num PR por versão**, como já é feito hoje com o zip.

## Testes

```
tests/
  sql/         um arquivo por versão: aplica cenários e confere resultados (falha = erro)
  e2e/         Playwright: login com perfis DGP, gestor e leitor; telas principais; downloads
  dados/       gerador de dados fictícios (306 militares, PAF publicado e em elaboração)
```

Rodar localmente: subir um Postgres (Docker ou `supabase start`), aplicar `supabase/migrations/` em ordem,
carregar os dados fictícios e rodar `tests/sql/` (`bash tests/sql/rodar.sh` faz as três coisas) e depois `npx playwright test`.

Exemplo de verificação automática a cada Pull Request (`.github/workflows/verificar.yml`), para ativar quando a pasta `tests/` existir:

```yaml
name: verificar
on: pull_request
jobs:
  verificar:
    runs-on: ubuntu-latest
    services:
      postgres:
        image: postgres:16
        env: { POSTGRES_PASSWORD: teste }
        ports: ['5432:5432']
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with: { node-version: 20 }
      - run: cd app && npm ci && npm run build
      - run: bash tests/sql/rodar.sh          # aplica migrações + dados fictícios + testes SQL
        env: { PGHOST: localhost, PGUSER: postgres, PGPASSWORD: teste }
```

O GitHub oferece uma cota mensal gratuita de minutos de Actions para repositórios privados; confira o plano da conta.

## Claude Code no projeto

- **`CLAUDE.md`** na raiz é lido no início de cada sessão: stack, comandos, regras e mapa do código.
  Quando uma regra nova surgir ("toda tela nova tem exportação"), ela entra lá.
- **`.claude/settings.json`** define permissões do projeto. Ele já nega leitura de planilhas, CSV, PDF,
  `.env` e da pasta `saida/`. Essas regras valem para as ferramentas de leitura do Claude Code, não para
  todo comando de terminal: a proteção real é **não ter dado pessoal dentro da pasta do projeto**.
- **Comandos recorrentes** podem virar skills do projeto em `.claude/skills/` (ex.: "nova migração"
  com a trava de versão e o reverter; "fechar versão" com changelog, versão e checklist).
- **Revisão independente:** antes do PR de uma versão grande, peça uma revisão por um subagente que
  não escreveu o código ("revise este PR contra o CLAUDE.md e o docs/BANCO.md").

## Checklist de versão

- [ ] `npm run build` sem erro
- [ ] Testes SQL e de navegador passando
- [ ] Migração com trava de versão e `reverter_X_Y.sql`
- [ ] Aplicada e conferida na homologação
- [ ] `CHANGELOG.md` e `app/package.json` atualizados
- [ ] Guia do usuário revisado, se a tela mudou
- [ ] Nenhum arquivo com dado pessoal no PR
- [ ] Backup da produção feito antes de aplicar a migração

## Desfazer

| Problema | Ação |
|---|---|
| Site com defeito, banco ok | Netlify > Deploys > deploy anterior > *Publish deploy* (volta em segundos); depois "Revert" do PR |
| Migração com defeito | `supabase/reverter_X_Y.sql` (não apaga dados) e o site anterior |
| Dado corrompido | Restaurar o backup feito antes da migração |
