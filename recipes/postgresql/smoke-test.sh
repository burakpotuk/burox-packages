#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked PostgreSQL package: smoke-test.sh <package-root>
# Set up the way Burox runs it: initdb with SCRAM passwords and a password file,
# the configuration in its own folder (data_directory/hba_file point at the data),
# 127.0.0.1 only, a private socket folder. Then: password logins (socket + TCP),
# contrib extensions (pg_stat_statements preloaded; dblink and postgres_fdw use the
# static libpq inside the server), Turkish UTF-8 text and case mapping, pg_dump →
# psql restore, psql's restricted mode, fast shutdown (SIGINT).

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"

PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"
MAJOR="${VERSION%%.*}"
B="$PKG/bin"
for b in postgres initdb pg_ctl psql pg_dump pg_dumpall pg_restore pg_isready createdb dropdb pg_controldata \
         pg_upgrade pg_resetwal pg_basebackup pg_config; do
  [[ -x "$B/$b" ]] || smoke_fail "missing bin/$b"
done
[[ ! -e "$B/ecpg" ]] || smoke_fail "ecpg should not be packaged"
assert_contains "$(clean_env "$B/postgres" --version)" "$VERSION" "postgres --version is $VERSION"
assert_contains "$(clean_env "$B/psql" --version)" "$VERSION" "psql --version is $VERSION"

# Short path: unix socket paths are limited to 104 bytes.
T="$(mktemp -d /tmp/bxs-pg.XXXXXX)"
PG_PID=""
cleanup() {
  if [[ -n "$PG_PID" ]] && kill -0 "$PG_PID" 2>/dev/null; then
    kill -INT "$PG_PID" 2>/dev/null || true
    for _ in $(seq 1 75); do kill -0 "$PG_PID" 2>/dev/null || break; sleep 0.2; done
    kill -KILL "$PG_PID" 2>/dev/null || true
  fi
  rm -rf "$T"
}
trap cleanup EXIT
pg_log() { [[ -f "$T/server.log" ]] && tail -n 40 "$T/server.log" >&2; }

PORT="$(free_port)"
PASSWORD="Sm0kePassw0rdForPostgres"
mkdir -m 700 "$T/conf" "$T/run"
( umask 077; printf '%s\n' "$PASSWORD" >"$T/pwfile"; printf '*:*:*:postgres:%s\n*:*:*:smoke:Sm0ke-Passw0rd\n' "$PASSWORD" >"$T/pgpass" )

# --- initdb -----------------------------------------------------------------------
LOCALE_OPTS=(--locale=C --lc-ctype=en_US.UTF-8)
if [[ "$MAJOR" -ge 17 ]]; then LOCALE_OPTS=(--locale-provider=builtin --builtin-locale=C.UTF-8); fi
clean_env "$B/initdb" -D "$T/data" --encoding=UTF8 "${LOCALE_OPTS[@]}" \
  --auth=scram-sha-256 --username=postgres --pwfile="$T/pwfile" --no-instructions >"$T/initdb.log" 2>&1 \
  || { cat "$T/initdb.log" >&2; smoke_fail "initdb"; }
smoke_ok "initdb (UTF8, ${LOCALE_OPTS[*]}, SCRAM)"
[[ "$(stat -f %Lp "$T/data")" == "700" ]] || smoke_fail "data directory is not 0700"

# --- configuration in its own folder ----------------------------------------------
cat >"$T/conf/postgresql.conf" <<CONF
data_directory = '$T/data'
hba_file = '$T/conf/pg_hba.conf'
ident_file = '$T/conf/pg_ident.conf'
listen_addresses = '127.0.0.1'
port = $PORT
unix_socket_directories = '$T/run'
unix_socket_permissions = 0700
password_encryption = 'scram-sha-256'
shared_preload_libraries = 'pg_stat_statements'
logging_collector = off
log_min_duration_statement = 0
include_if_exists = '99-user.conf'
CONF
cat >"$T/conf/pg_hba.conf" <<'HBA'
local   all   all                  scram-sha-256
host    all   all   127.0.0.1/32   scram-sha-256
host    all   all   ::1/128        scram-sha-256
HBA
: >"$T/conf/pg_ident.conf"
echo "work_mem = '8MB'" >"$T/conf/99-user.conf"
assert_contains "$(clean_env "$B/postgres" -D "$T/conf" -C work_mem 2>&1)" "8192" "postgres -C reads the include file (work_mem 8MB = 8192 kB)"

env -i HOME=/tmp PATH=/usr/bin:/bin:/usr/sbin:/sbin "$B/postgres" -D "$T/conf" >"$T/server.log" 2>&1 &
PG_PID=$!
for _ in $(seq 1 150); do
  clean_env "$B/pg_isready" -q -h "$T/run" -p "$PORT" && break
  kill -0 "$PG_PID" 2>/dev/null || { pg_log; smoke_fail "postgres exited during start"; }
  sleep 0.2
done
clean_env "$B/pg_isready" -q -h "$T/run" -p "$PORT" || { pg_log; smoke_fail "postgres did not accept connections"; }
smoke_ok "server started"

# psql as postgres through the socket; the password comes from a 0600 password file.
q() {
  env -i HOME=/tmp PATH=/usr/bin:/bin PGPASSFILE="$T/pgpass" \
    "$B/psql" -X -q -v ON_ERROR_STOP=1 -At -h "$T/run" -p "$PORT" -U postgres -d "${2:-postgres}" -c "$1"
}
assert_contains "$(q 'SELECT version()')" "PostgreSQL $VERSION" "SQL over the socket with a SCRAM password"
assert_contains "$(q 'SHOW server_encoding')" "UTF8" "server encoding UTF8"
if env -i HOME=/tmp PATH=/usr/bin:/bin "$B/psql" -X -w -h "$T/run" -p "$PORT" -U postgres -c 'SELECT 1' >/dev/null 2>&1; then
  smoke_fail "login without a password succeeded"
fi
smoke_ok "no login without a password"

listen="$( (lsof -nP -a -p "$PG_PID" -iTCP -sTCP:LISTEN 2>/dev/null || true) | awk 'NR > 1 {print $9}' | sort -u | tr '\n' ' ')"
[[ "$listen" == "127.0.0.1:$PORT " ]] || smoke_fail "listens on '$listen', expected only 127.0.0.1:$PORT"
smoke_ok "listens only on 127.0.0.1:$PORT"
[[ "$(stat -f %Lp "$T/run/.s.PGSQL.$PORT")" == "700" ]] || smoke_fail "socket is not 0700"
smoke_ok "socket is owner-only"

# --- users, extensions, text ------------------------------------------------------
q "CREATE ROLE smoke LOGIN PASSWORD 'Sm0ke-Passw0rd'" >/dev/null
q "CREATE DATABASE smoke OWNER smoke" >/dev/null
for e in pgcrypto uuid-ossp pg_trgm citext hstore unaccent pg_stat_statements dblink postgres_fdw btree_gin btree_gist \
         fuzzystrmatch intarray ltree tablefunc; do
  q "CREATE EXTENSION \"$e\"" smoke >/dev/null || smoke_fail "CREATE EXTENSION $e"
done
smoke_ok "contrib extensions created"
assert_contains "$(q "SELECT length(gen_random_uuid()::text) + length(uuid_generate_v4()::text)" smoke)" "72" "uuid functions"
assert_contains "$(q "SELECT crypt('burox', s) = crypt('burox', crypt('burox', s)) FROM (SELECT gen_salt('bf') AS s) x" smoke)" "t" "pgcrypto bcrypt"
assert_contains "$(q "SELECT similarity('burox', 'buroks') > 0.3" smoke)" "t" "pg_trgm"
assert_contains "$(q "SELECT unaccent('çağ öğün')" smoke)" "cag ogun" "unaccent"
assert_contains "$(q "SELECT count(*) > 0 FROM pg_stat_statements" smoke)" "t" "pg_stat_statements (preloaded module)"
assert_contains "$(q "SELECT 'ÇAĞ'::citext = 'çağ'::citext" smoke)" "t" "citext compares Turkish letters case-insensitively"
assert_contains "$(q "SELECT upper('ğüşöç') || ' ' || lower('ĞÜŞÖÇ')")" "ĞÜŞÖÇ ğüşöç" "upper/lower of Turkish letters"
assert_contains "$(q "SELECT * FROM dblink('host=127.0.0.1 port=$PORT dbname=smoke user=smoke password=Sm0ke-Passw0rd', 'SELECT current_user') AS t(u text)" smoke)" \
  "smoke" "dblink connects over TCP with SCRAM (static libpq inside the server)"
q "CREATE SERVER self FOREIGN DATA WRAPPER postgres_fdw OPTIONS (host '$T/run', port '$PORT', dbname 'smoke');
   CREATE USER MAPPING FOR postgres SERVER self OPTIONS (user 'smoke', password 'Sm0ke-Passw0rd');
   CREATE FOREIGN TABLE remote_roles (rolname name) SERVER self OPTIONS (schema_name 'pg_catalog', table_name 'pg_roles')" smoke >/dev/null \
  || smoke_fail "postgres_fdw setup"
assert_contains "$(q "SELECT count(*) > 0 FROM remote_roles WHERE rolname = 'smoke'" smoke)" "t" "postgres_fdw queries over the socket"
# Module suffix: .so up to 15, .dylib since 16.
compgen -G "$PKG/lib/postgresql/libpqwalreceiver.*" >/dev/null || smoke_fail "libpqwalreceiver missing"

# --- password over TCP, dump and restore ------------------------------------------
tcp() {
  env -i HOME=/tmp PATH=/usr/bin:/bin PGPASSFILE="$T/pgpass" \
    "$B/psql" -X -q -v ON_ERROR_STOP=1 -At -h 127.0.0.1 -p "$PORT" -U smoke -d "${2:-smoke}" -c "$1"
}
tcp "CREATE TABLE t (id int PRIMARY KEY, name text); INSERT INTO t VALUES (1, 'Ğüşıöç İstanbul')" >/dev/null \
  || smoke_fail "create/insert as the user over TCP"
assert_contains "$(tcp 'SELECT name FROM t WHERE id = 1')" "Ğüşıöç İstanbul" "UTF-8 row written over TCP with a password"
if env -i HOME=/tmp PATH=/usr/bin:/bin PGPASSWORD=wrong "$B/psql" -X -w -h 127.0.0.1 -p "$PORT" -U smoke -d smoke -c 'SELECT 1' >/dev/null 2>&1; then
  smoke_fail "wrong password accepted"
fi
smoke_ok "wrong password refused"

env -i HOME=/tmp PATH=/usr/bin:/bin PGPASSFILE="$T/pgpass" \
  "$B/pg_dump" -h "$T/run" -p "$PORT" -U postgres --format=plain smoke >"$T/dump.sql" || smoke_fail "pg_dump"
q "CREATE DATABASE restored OWNER smoke" >/dev/null
env -i HOME=/tmp PATH=/usr/bin:/bin PGPASSFILE="$T/pgpass" \
  "$B/psql" -X -q -v ON_ERROR_STOP=1 -h "$T/run" -p "$PORT" -U postgres -d restored -f "$T/dump.sql" >/dev/null \
  || smoke_fail "restore with psql"
assert_contains "$(q 'SELECT name FROM t WHERE id = 1' restored)" "Ğüşıöç İstanbul" "UTF-8 row survives pg_dump and psql restore"
assert_contains "$(q "SELECT tableowner FROM pg_tables WHERE tablename = 't'" restored)" "smoke" "ownership restored"

# --- psql restricted mode: no meta-commands from untrusted SQL ---------------------
printf '\\restrict BuroxSmokeKey\nSELECT 1;\n\\! touch %s/escaped\nSELECT 2;\n' "$T" >"$T/untrusted.sql"
set +e
out="$(env -i HOME=/tmp PATH=/usr/bin:/bin PGPASSFILE="$T/pgpass" \
  "$B/psql" -X -v ON_ERROR_STOP=1 -At -h "$T/run" -p "$PORT" -U postgres -f "$T/untrusted.sql" 2>&1)"
status=$?
set -e
[[ ! -e "$T/escaped" ]] || smoke_fail "\\! ran a shell command in restricted mode"
[[ "$status" -ne 0 ]] || smoke_fail "restricted psql did not stop at the meta-command"
assert_contains "$out" "restricted" "psql restricted mode refuses meta-commands"

# --- fast shutdown ------------------------------------------------------------------
kill -INT "$PG_PID"
for _ in $(seq 1 150); do kill -0 "$PG_PID" 2>/dev/null || break; sleep 0.2; done
kill -0 "$PG_PID" 2>/dev/null && { pg_log; smoke_fail "postgres still running after SIGINT"; }
PG_PID=""
smoke_ok "fast shutdown (SIGINT)"
echo "postgresql smoke test passed" >&2
