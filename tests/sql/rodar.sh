#!/bin/bash
# Testes de SQL num Postgres LOCAL e descartável (nunca no Supabase de produção).
# Cria o banco do zero, aplica todas as migrações em ordem, carrega usuários e dados fictícios
# e roda cada tests/sql/teste_*.sql. Requer psql e um Postgres 15+ acessível sem senha.
#   PGHOST=/tmp PGPORT=5432 PGUSER=postgres bash tests/sql/rodar.sh
set -u
export PGOPTIONS="-c client_min_messages=warning"
DB=${DB:-efetivo_teste}
case "$DB" in *teste*) ;; *) echo "Por segurança o banco precisa ter 'teste' no nome."; exit 1;; esac
AQUI=$(cd "$(dirname "$0")" && pwd); M="$AQUI/../../supabase/migrations"
P="psql -v ON_ERROR_STOP=1 -q -X"
$P -d postgres -c "drop database if exists $DB with (force)" -c "create database $DB" >/dev/null || exit 1
$P -d $DB -f "$AQUI/00_simula_supabase.sql" >/dev/null || exit 1
n=0
for f in $(ls "$M"/*.sql | sort); do
  $P -d $DB -f "$f" >/dev/null || { echo "FALHA ao aplicar $(basename "$f")"; exit 1; }
  n=$((n+1))
  # usuários entram depois da estrutura de segurança (perfil é criado por gatilho em auth.users)
  [ $n -eq 4 ] && { $P -d $DB -f "$AQUI/01_usuarios_teste.sql" >/dev/null || exit 1; }
done
$P -d $DB -f "$AQUI/02_dados_ficticios.sql" >/dev/null || exit 1
echo "Banco $DB: $n migrações aplicadas ($(psql -X -tA -d $DB -c "select string_agg(versao, ', ' order by aplicada_em, versao) from versao_sistema"))"
falhas=0
for t in "$AQUI"/teste_*.sql; do
  saida=$(psql -X -q -d $DB -f "$t" 2>&1)
  ok=$(grep -c '^OK' <<< "$saida"); fa=$(grep -c '^FALHOU' <<< "$saida"); er=$(grep -c 'ERROR' <<< "$saida")
  echo "$(basename "$t"): $ok OK, $fa falha(s), $er erro(s) de execução"
  [ $((fa + er)) -gt 0 ] && { grep -B1 'FALHOU\|ERROR' <<< "$saida" | head -20; falhas=1; }
done
exit $falhas
