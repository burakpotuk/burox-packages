#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked MongoDB package: smoke-test.sh <package-root>
# Runs mongod the way Burox does (ADR-128 of the Burox app):
#  1. the configuration Burox generates passes `mongod --config <file> --outputConfig`
#     (Burox's configuration test) and a bad option fails it;
#  2. a setup run listens only on a unix socket in a 0700 folder (no TCP at all), the
#     administrator is created there without sign-in, and SIGTERM stops it cleanly;
#  3. the regular run (authorization on, localhost exception off) listens only on
#     127.0.0.1:<port>; without signing in nothing can be listed or created; SCRAM-SHA-256
#     with the password writes and reads a document, a wrong password is refused;
#  4. the password is in no argument, configuration or log; SIGTERM stops it cleanly and the
#     document is still there after a restart.
# Talks to mongod with mongo_client.py (Python standard library), as Burox ships no shell.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
MONGOD="$PKG/bin/mongod"
[[ -x "$MONGOD" ]] || smoke_fail "missing $MONGOD"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"

T="$(mktemp -d /tmp/bxs-mongodb.XXXXXX)"
PID=""
cleanup() {
  if [[ -n "$PID" ]]; then kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; fi
  cd /
  rm -rf "$T"
}
trap cleanup EXIT

client() { MONGO_SMOKE_PASSWORD="$PASSWORD" /usr/bin/python3 -I "$HERE/mongo_client.py" "$@"; }

V="$(clean_env "$MONGOD" --version 2>&1 || true)"
assert_contains "$V" "db version v$EXPECTED_VERSION" "mongod version $EXPECTED_VERSION"

PASSWORD="$(openssl rand -hex 24)"
PORT="$(free_port)"
mkdir -p "$T/db" "$T/run"
chmod 700 "$T/run" "$T/db"
cd "$T"
cat >"$T/mongod.conf" <<CONF
storage:
  dbPath: "$T/db"
  wiredTiger:
    engineConfig:
      cacheSizeGB: 0.25
net:
  bindIp: "127.0.0.1"
  port: $PORT
  ipv6: false
  unixDomainSocket:
    enabled: false
security:
  authorization: "enabled"
setParameter:
  enableLocalhostAuthBypass: false
  diagnosticDataCollectionEnabled: false
CONF

OUT="$(clean_env "$MONGOD" --config "$T/mongod.conf" --outputConfig 2>&1)" || { printf '%s\n' "$OUT" >&2; smoke_fail "--outputConfig refused Burox's configuration"; }
assert_contains "$OUT" "authorization: enabled" "Burox's configuration passes --outputConfig"
printf 'net:\n  bogusOption: 1\n' >"$T/bad.conf"
if clean_env "$MONGOD" --config "$T/bad.conf" --outputConfig >/dev/null 2>&1; then smoke_fail "--outputConfig accepted an unknown option"; fi
smoke_ok "--outputConfig refuses an unknown option"
[[ -z "$(ls -A "$T/db")" ]] || smoke_fail "--outputConfig touched the data folder"

wait_gone() {
  local i
  for ((i = 0; i < 150; i++)); do
    kill -0 "$PID" 2>/dev/null || break
    sleep 0.2
  done
  if kill -0 "$PID" 2>/dev/null; then smoke_fail "mongod did not stop within 30 s of SIGTERM"; fi
  local status=0
  wait "$PID" || status=$?
  PID=""
  [[ "$status" == "0" ]] || smoke_fail "mongod exited with $status after SIGTERM"
}

# --- 2. setup run: unix socket only -------------------------------------------------------
SOCK="$T/run/setup.sock"
# Started with env directly (as clean_env does), not through the function: a backgrounded function
# is a subshell, and $! would be that shell instead of mongod.
env -i HOME="$T" PATH=/usr/bin:/bin:/usr/sbin:/sbin "$MONGOD" --dbpath "$T/db" --bind_ip "$SOCK" --nounixsocket \
  --wiredTigerCacheSizeGB 0.25 --setParameter diagnosticDataCollectionEnabled=false >"$T/setup.log" 2>&1 &
PID=$!
for ((i = 0; i < 300; i++)); do
  if [[ -S "$SOCK" ]] && client "$SOCK" ping 2>/dev/null; then break; fi
  kill -0 "$PID" 2>/dev/null || { cat "$T/setup.log" >&2; smoke_fail "setup run exited"; }
  sleep 0.2
done
client "$SOCK" ping || smoke_fail "setup run did not answer on its socket"
[[ -z "$(lsof -nP -a -p "$PID" -iTCP 2>/dev/null)" ]] || { lsof -nP -a -p "$PID" -iTCP >&2; smoke_fail "setup run has a TCP socket"; }
[[ "$(stat -f %Lp "$SOCK")" == "700" ]] || smoke_fail "setup socket is not 0700"
smoke_ok "setup run listens only on its 0700 unix socket"
client "$SOCK" create-user burox
smoke_ok "administrator created over the setup socket"
kill -TERM "$PID"
wait_gone
smoke_ok "setup run stopped cleanly"

# --- 3. regular run ----------------------------------------------------------------------
start_regular() {
  env -i HOME="$T" PATH=/usr/bin:/bin:/usr/sbin:/sbin "$MONGOD" --config "$T/mongod.conf" >"$1" 2>&1 &
  PID=$!
  wait_for_tcp "$PORT" 300 || { cat "$1" >&2; smoke_fail "mongod did not listen on 127.0.0.1:$PORT"; }
}
start_regular "$T/mongod.log"
LISTEN="$(lsof -nP -a -p "$PID" -iTCP -sTCP:LISTEN -Fn | sed -n 's/^n//p' | sort -u)"
[[ "$LISTEN" == "127.0.0.1:$PORT" ]] || { printf '%s\n' "$LISTEN" >&2; smoke_fail "expected a listener only on 127.0.0.1:$PORT"; }
[[ -z "$(lsof -nP -a -p "$PID" -iUDP 2>/dev/null)" ]] || smoke_fail "mongod has a UDP socket"
[[ ! -e "/tmp/mongodb-$PORT.sock" ]] || smoke_fail "mongod made /tmp/mongodb-$PORT.sock"
smoke_ok "listens only on 127.0.0.1:$PORT (no IPv6, UDP or unix socket)"

client "$PORT" unauthorized listDatabases
client "$PORT" unauthorized createUser
smoke_ok "nothing is listed or created without signing in (localhost exception off)"
R="$(client "$PORT" write-read burox)"
assert_contains "$R" "Merhaba dünya" "SCRAM-SHA-256 sign-in, insert and find"
client "$PORT" wrong-password burox
smoke_ok "a wrong password is refused"

case "$(ps -o command= -p "$PID")" in
  *"$PASSWORD"*) smoke_fail "the password is in mongod's arguments" ;;
esac
if grep -qF "$PASSWORD" "$T/mongod.conf" "$T/setup.log" "$T/mongod.log"; then smoke_fail "the password is in the configuration or a log"; fi
smoke_ok "the password is in no argument, configuration or log"

kill -TERM "$PID"
wait_gone
smoke_ok "clean shutdown on SIGTERM"

start_regular "$T/mongod-restart.log"
R="$(client "$PORT" read burox)"
assert_contains "$R" "Merhaba dünya" "document kept across a restart"
kill -TERM "$PID"
wait_gone
