# Testes de SQL

Rodam num Postgres **local e descartável**, nunca no Supabase de produção. O script cria o banco
do zero (o nome precisa conter "teste"), aplica todas as migrações de `supabase/migrations` em ordem,
carrega usuários e dados **fictícios** e roda cada `teste_*.sql`.

```bash
PGHOST=/tmp PGPORT=5432 PGUSER=postgres bash tests/sql/rodar.sh
```

| Arquivo | O que é |
|---|---|
| `00_simula_supabase.sql` | Papéis `anon`, `authenticated`, `service_role` e o esquema `auth` mínimo (`auth.uid()` lê o usuário simulado) |
| `01_usuarios_teste.sql` | Usuários de teste (`admin@dgp.test`, `dgp@test`, `gestor1gb@test`, `leitor1gb@test`, `gestor5gb@test`, `comando@test`; senha `Senha12345`) |
| `02_dados_ficticios.sql` | 306 militares com nomes gerados (30 no 1ºGB e 6 em cada outra OME) |
| `teste_1_9.sql` | Versão 1.9: motivos com categoria, saídas a confirmar pelo pecúlio (OME informa, DGP decide, retorno automático), correção do desligamento, pergunta da lactante |
| `teste_1_8_1.sql` | Versão 1.8.1: municípios do Brasil, município de residência pelo endereço, distância, completude e pendência |
| `teste_1_8.sql` | Versão 1.8: RG e pecúlio, informações adicionais (inclusive restrita), situação funcional com validação, natureza/CID pela OME, busca de civis |

Cada teste roda numa transação desfeita no fim (pode repetir). Cada linha `OK`/`FALHOU` é uma
verificação; "erro esperado" mostra a mensagem com que o banco recusou o que não é permitido.
Teste novo: um arquivo `teste_<versão>.sql` no mesmo padrão (usuário simulado com `pg_temp.como(email)`).
