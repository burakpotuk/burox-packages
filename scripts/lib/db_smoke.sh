#!/usr/bin/env bash
# shellcheck shell=bash
# Shared smoke test for MySQL-family servers (MariaDB, MySQL). Source after
# smoke.sh, set the variables below, then call db_smoke:
#   DB_ENGINE   mariadb | mysql
#   DB_SERVER   path of mariadbd / mysqld
#   DB_CLIENT   mariadb / mysql client
#   DB_DUMP     mariadb-dump / mysqldump
#   DB_ADMIN    mariadb-admin / mysqladmin
#   DB_VERSION  expected version prefix (e.g. 11.4.14)
#   DB_DUMP_OPTS  optional extra dump options (array), e.g. MySQL's
#               --set-gtid-purged=OFF (GTIDs are on by default in MySQL 9)
#   db_initialize <defaults-file>   function that creates the data directory
# Checks: initialize, start on 127.0.0.1 only (socket + TCP), utf8mb4 round trip
# through dump/restore, REGEXP, a password over TCP, clean shutdown.

DB_TMP=""
DB_PID=""

db_cleanup() {
  if [[ -n "$DB_PID" ]] && kill -0 "$DB_PID" 2>/dev/null; then
    kill -TERM "$DB_PID" 2>/dev/null || true
    for _ in $(seq 1 50); do kill -0 "$DB_PID" 2>/dev/null || break; sleep 0.2; done
    kill -KILL "$DB_PID" 2>/dev/null || true
  fi
  [[ -n "$DB_TMP" ]] && rm -rf "$DB_TMP"
}

db_log() { [[ -f "$DB_TMP/error.log" ]] && tail -n 40 "$DB_TMP/error.log" >&2; }

# db_sql <sql> [database]: run SQL as root over the socket, print tab-separated rows.
db_sql() {
  clean_env "$DB_CLIENT" --defaults-file="$DB_TMP/client.cnf" -N -B ${2:+"$2"} -e "$1"
}

db_smoke() {
  # Short path: unix socket paths are limited to 104 bytes.
  DB_TMP="$(mktemp -d "/tmp/bxs-$DB_ENGINE.XXXXXX")"
  trap db_cleanup EXIT
  local port sock
  port="$(free_port)"
  sock="$DB_TMP/db.sock"
  mkdir -p "$DB_TMP/data"
  {
    echo "[mysqld]"
    echo "basedir=$PKG"
    echo "datadir=$DB_TMP/data"
    echo "port=$port"
    echo "bind-address=127.0.0.1"
    echo "socket=$sock"
    echo "pid-file=$DB_TMP/db.pid"
    echo "log-error=$DB_TMP/error.log"
    echo "character-set-server=utf8mb4"
    echo "skip-name-resolve"
    [[ "$DB_ENGINE" == "mysql" ]] && echo "mysqlx=OFF"
  } >"$DB_TMP/my.cnf"
  printf '[client]\nsocket=%s\nuser=root\n' "$sock" >"$DB_TMP/client.cnf"
  chmod 600 "$DB_TMP/my.cnf" "$DB_TMP/client.cnf"

  db_initialize "$DB_TMP/my.cnf" || { db_log; smoke_fail "$DB_ENGINE: initializing the data directory failed"; }
  smoke_ok "data directory initialized"

  clean_env "$DB_SERVER" --defaults-file="$DB_TMP/my.cnf" >/dev/null 2>&1 &
  DB_PID=$!
  local i
  for ((i = 0; i < 300; i++)); do
    [[ -S "$sock" ]] && db_sql "SELECT 1" >/dev/null 2>&1 && break
    kill -0 "$DB_PID" 2>/dev/null || { db_log; smoke_fail "$DB_ENGINE server exited during start"; }
    sleep 0.2
  done
  [[ -S "$sock" ]] || { db_log; smoke_fail "$DB_ENGINE server did not open its socket"; }
  smoke_ok "server started (socket)"

  assert_contains "$(db_sql "SELECT VERSION()")" "$DB_VERSION" "version is $DB_VERSION"
  assert_contains "$(db_sql "SELECT @@bind_address")" "127.0.0.1" "bind-address is 127.0.0.1"
  # $! is the background subshell; the server's own pid is in its pid file.
  local server_pid listen
  server_pid="$(cat "$DB_TMP/db.pid" 2>/dev/null || true)"
  [[ -n "$server_pid" ]] || smoke_fail "no pid file"
  listen="$( (lsof -nP -a -p "$server_pid" -iTCP -sTCP:LISTEN 2>/dev/null || true) | awk 'NR > 1 {print $9}' | sort -u | tr '\n' ' ')"
  [[ "$listen" == "127.0.0.1:$port " ]] || smoke_fail "listens on '$listen', expected only 127.0.0.1:$port"
  smoke_ok "listens only on 127.0.0.1:$port"

  db_sql "CREATE DATABASE smoke CHARACTER SET utf8mb4;
          CREATE TABLE smoke.t (id INT PRIMARY KEY, name VARCHAR(40)) ENGINE=InnoDB;
          INSERT INTO smoke.t VALUES (1, 'Ğüşiöç İstanbul');" || smoke_fail "create/insert"
  clean_env "$DB_DUMP" --defaults-file="$DB_TMP/client.cnf" --single-transaction --routines --triggers \
    ${DB_DUMP_OPTS[@]+"${DB_DUMP_OPTS[@]}"} smoke \
    >"$DB_TMP/dump.sql" || smoke_fail "dump"
  db_sql "DROP DATABASE smoke; CREATE DATABASE smoke CHARACTER SET utf8mb4;" || smoke_fail "drop/create"
  clean_env "$DB_CLIENT" --defaults-file="$DB_TMP/client.cnf" smoke <"$DB_TMP/dump.sql" || smoke_fail "restore"
  assert_contains "$(db_sql "SELECT name FROM t WHERE id = 1" smoke)" "Ğüşiöç İstanbul" "utf8mb4 row survives dump and restore"
  assert_contains "$(db_sql "SELECT 'burox-123' REGEXP '^burox-[0-9]+\$'")" "1" "REGEXP works"

  db_sql "CREATE USER 'smoke'@'127.0.0.1' IDENTIFIED BY 'Sm0ke-Passw0rd!'; GRANT ALL ON smoke.* TO 'smoke'@'127.0.0.1';" \
    || smoke_fail "create user"
  printf '[client]\nhost=127.0.0.1\nport=%s\nuser=smoke\npassword=Sm0ke-Passw0rd!\n' "$port" >"$DB_TMP/tcp.cnf"
  chmod 600 "$DB_TMP/tcp.cnf"
  assert_contains "$(clean_env "$DB_CLIENT" --defaults-file="$DB_TMP/tcp.cnf" --protocol=TCP -N -B smoke -e "SELECT COUNT(*) FROM t")" \
    "1" "password login over TCP to 127.0.0.1"

  clean_env "$DB_ADMIN" --defaults-file="$DB_TMP/client.cnf" shutdown || { db_log; smoke_fail "admin shutdown"; }
  for ((i = 0; i < 150; i++)); do kill -0 "$DB_PID" 2>/dev/null || break; sleep 0.2; done
  kill -0 "$DB_PID" 2>/dev/null && smoke_fail "server still running after shutdown"
  DB_PID=""
  smoke_ok "clean shutdown"
}
