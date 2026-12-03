#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked RabbitMQ package: smoke-test.sh <package-root>
# Runs it the way Burox does (ADR-019, Burox ADR-129): only environment variables and
# generated files, every listener on 127.0.0.1 (AMQP, management, Erlang distribution,
# epmd), no `guest` (the admin user comes from a definitions file with a salted
# SHA-256 hash; the password itself is only ever on stdin here), a temporary data
# folder as HOME (the Erlang cookie), the log on stdout.
# Checks: Erlang/OTP + OpenSSL versions, every socket of the package's processes during
# startup and while running, no guest (management API and AMQP login), the admin user,
# a durable message across a restart, the CLI (rabbitmq-diagnostics), a clean SIGTERM,
# `epmd -kill` refused while the node runs and stopping epmd afterwards.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
# A command that fails under `set -e` names its line (CI logs show nothing else).
set -o errtrace
trap 'echo "smoke-test.sh: line $LINENO failed (status $?)" >&2' ERR
RECIPE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd -P)"
ERL_BIN="$PKG/lib/erlang/bin"
SERVER="$PKG/lib/rabbitmq/sbin/rabbitmq-server"
[[ -x "$ERL_BIN/erl" && -x "$SERVER" ]] || smoke_fail "missing lib/erlang/bin/erl or lib/rabbitmq/sbin/rabbitmq-server"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"
EXPECTED_OTP="$(jq -r .meta.erlang "$PKG/PACKAGE.json")"

# Short path on purpose (unix socket and Erlang node paths).
T="$(mktemp -d /tmp/bxs-rmq.XXXXXX)"
SERVER_PID=""
EPMD_PORT=""
stop_epmd() {
  [[ -n "$EPMD_PORT" ]] || return 0
  env -i PATH=/usr/bin:/bin ERL_EPMD_PORT="$EPMD_PORT" "$ERL_BIN/epmd" -kill 2>&1 || true
}
cleanup() {
  if [[ -n "$SERVER_PID" ]]; then kill "$SERVER_PID" 2>/dev/null || true; wait "$SERVER_PID" 2>/dev/null || true; fi
  stop_epmd >/dev/null
  cd /
  rm -rf "$T"
}
trap cleanup EXIT

# --- Erlang/OTP -----------------------------------------------------------------------
OTP="$(clean_env "$ERL_BIN/erl" -noshell -eval \
  'io:format("~s ~s", [erlang:system_info(otp_release), element(3, hd(crypto:info_lib()))]), halt().' 2>&1)"
assert_contains "$OTP" "${EXPECTED_OTP%%.*} OpenSSL 3." "Erlang/OTP ${EXPECTED_OTP%%.*} with its own OpenSSL 3"

# --- Configuration, as Burox writes it ------------------------------------------------
AMQP="$(free_port)"; MGMT="$(free_port)"; DIST="$(free_port)"; EPMD="$(free_port)"
[[ "$(printf '%s\n' "$AMQP" "$MGMT" "$DIST" "$EPMD" | sort -u | wc -l | tr -d ' ')" == "4" ]] || smoke_fail "free_port repeated a port"
PASSWORD="$(openssl rand -hex 32)"
mkdir -p "$T/etc" "$T/data"
chmod 700 "$T/data"
HASH="$(printf '%s' "$PASSWORD" | python3 -I -c '
import base64, hashlib, os, sys
password = sys.stdin.buffer.read()
salt = os.urandom(4)
print(base64.b64encode(salt + hashlib.sha256(salt + password).digest()).decode())')"
cat >"$T/etc/definitions.json" <<JSON
{
  "users": [{"name": "burox", "password_hash": "$HASH", "hashing_algorithm": "rabbit_password_hashing_sha256", "tags": ["administrator"], "limits": {}}],
  "vhosts": [{"name": "/"}],
  "permissions": [{"user": "burox", "vhost": "/", "configure": ".*", "write": ".*", "read": ".*"}]
}
JSON
cat >"$T/etc/rabbitmq.conf" <<CONF
listeners.tcp.default = 127.0.0.1:$AMQP
management.tcp.ip = 127.0.0.1
management.tcp.port = $MGMT
distribution.listener.interface = 127.0.0.1
distribution.listener.port_range.min = $DIST
distribution.listener.port_range.max = $DIST
definitions.import_backend = local_filesystem
definitions.local.path = $T/etc/definitions.json
cluster_formation.classic_config.nodes.1 = rabbit@localhost
log.file = false
log.console = true
log.console.level = info
CONF

# Every program of this package started in this environment (the server, the epmd starter,
# epmd) binds the distribution and syslog sockets to 127.0.0.1 too (ERL_ZFLAGS).
ZFLAGS="-kernel inet_dist_use_interface {127,0,0,1} -syslog protocol {rfc3164,udp,[{ip,{127,0,0,1}}]}"
EPMD_PORT="$EPMD"
start_server() {
  # $1: log file
  env -i HOME="$T/data" PATH="$ERL_BIN:/usr/bin:/bin:/usr/sbin:/sbin" LANG=en_US.UTF-8 \
    RUNNING_UNDER_SYSTEMD=true RABBITMQ_CONF_ENV_FILE=/dev/null \
    RABBITMQ_CONFIG_FILE="$T/etc/rabbitmq.conf" RABBITMQ_ADVANCED_CONFIG_FILE="$T/etc/advanced.config" \
    RABBITMQ_MNESIA_BASE="$T/data/mnesia" RABBITMQ_LOG_BASE="$T/data/log" RABBITMQ_NODENAME=rabbit@localhost \
    RABBITMQ_ENABLED_PLUGINS=rabbitmq_management RABBITMQ_DIST_PORT="$DIST" \
    ERL_EPMD_ADDRESS=127.0.0.1 ERL_EPMD_PORT="$EPMD" ERL_ZFLAGS="$ZFLAGS" \
    "$SERVER" >"$1" 2>&1 &
  SERVER_PID=$!
}

# lsof lines "<pid> <command> <proto> <address>" of every internet socket (TCP listeners
# and UDP) of a process whose program lives in this package.
package_sockets() {
  local pid cmd proto name path
  # lsof exits 1 when it can't read some other user's process (as on CI runners); its output still counts.
  { lsof -nP -iTCP -sTCP:LISTEN -iUDP -FpcPn 2>/dev/null || true; } | while IFS= read -r line; do
    case "$line" in
      p*) pid="${line#p}" ;;
      c*) cmd="${line#c}" ;;
      P*) proto="${line#P}" ;;
      n*)
        name="${line#n}"
        path="$(ps -o comm= -p "$pid" 2>/dev/null || true)"
        case "$path" in "$PKG"/*) printf '%s %s %s %s\n' "$pid" "$cmd" "$proto" "$name" ;; esac ;;
    esac
  done
}

amqp_login() {
  # $1 user, $2 password (stdin only)
  printf '%s\n' "$2" | python3 -I "$RECIPE/amqp_login.py" "$AMQP" "$1"
}

api() { curl -fsS -u "burox:$PASSWORD" -H 'content-type: application/json' "$@"; }

start_server "$T/rabbitmq.log"
: >"$T/sockets.txt"
ready=0
for ((i = 0; i < 1200; i++)); do
  package_sockets >>"$T/sockets.txt"
  if (exec 3<>"/dev/tcp/127.0.0.1/$AMQP") 2>/dev/null; then ready=1; break; fi
  kill -0 "$SERVER_PID" 2>/dev/null || break
  sleep 0.05
done
[[ "$ready" == "1" ]] || { cat "$T/rabbitmq.log" >&2; smoke_fail "RabbitMQ did not open its AMQP listener"; }
smoke_ok "RabbitMQ started (AMQP listener open)"
for ((i = 0; i < 20; i++)); do package_sockets >>"$T/sockets.txt"; sleep 0.1; done

# --- Loopback only ----------------------------------------------------------------------
SOCKETS="$(sort -u "$T/sockets.txt")"
printf '%s\n' "$SOCKETS" >&2
EXPOSED="$(printf '%s\n' "$SOCKETS" | awk '$4 !~ /^(127\.0\.0\.1|\[::1\]):[0-9]+$/' | sed '/^$/d')"
[[ -z "$EXPOSED" ]] || { printf '%s\n' "$EXPOSED" >&2; smoke_fail "a socket of the package is not on loopback"; }
for want in "TCP 127.0.0.1:$AMQP" "TCP 127.0.0.1:$MGMT" "TCP 127.0.0.1:$DIST" "TCP 127.0.0.1:$EPMD"; do
  assert_contains "$SOCKETS" "$want" "listens on ${want#TCP }"
done
smoke_ok "every socket during startup and while running is on 127.0.0.1 / ::1"
# (pgrep never matches itself; the password is hex, so it is a literal pattern.)
if pgrep -f -- "$PASSWORD" >/dev/null; then smoke_fail "the password is visible in the process list"; fi
smoke_ok "the password is in no process's arguments"

# --- No guest, the admin user -------------------------------------------------------------
[[ "$(curl -s -o /dev/null -w '%{http_code}' -u guest:guest "http://127.0.0.1:$MGMT/api/whoami")" == "401" ]] \
  || smoke_fail "guest:guest got into the management API"
[[ "$(curl -s -o /dev/null -w '%{http_code}' -u "burox:wrong" "http://127.0.0.1:$MGMT/api/whoami")" == "401" ]] \
  || smoke_fail "a wrong password got into the management API"
assert_contains "$(api "http://127.0.0.1:$MGMT/api/whoami")" '"administrator"' "the admin user signs in to the management API"
[[ "$(api "http://127.0.0.1:$MGMT/api/users" | jq -c '[.[].name]')" == '["burox"]' ]] || smoke_fail "users other than burox exist"
smoke_ok "the only user is burox (no guest)"
[[ "$(amqp_login guest guest)" == "refused" ]] || smoke_fail "AMQP login as guest was accepted"
[[ "$(amqp_login burox wrong)" == "refused" ]] || smoke_fail "AMQP login with a wrong password was accepted"
[[ "$(amqp_login burox "$PASSWORD")" == "ok" ]] || smoke_fail "AMQP login as burox failed"
smoke_ok "AMQP: guest and a wrong password refused, burox accepted"
OVERVIEW="$(api "http://127.0.0.1:$MGMT/api/overview")"
[[ "$(jq -r .rabbitmq_version <<<"$OVERVIEW")" == "$EXPECTED_VERSION" ]] || smoke_fail "rabbitmq_version is not $EXPECTED_VERSION"
smoke_ok "RabbitMQ $EXPECTED_VERSION on Erlang $(jq -r .erlang_version <<<"$OVERVIEW")"
[[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$MGMT/")" == "200" ]] || smoke_fail "the management UI page did not load"
smoke_ok "management UI served on 127.0.0.1"

# --- A durable message ----------------------------------------------------------------------
api -X PUT "http://127.0.0.1:$MGMT/api/queues/%2F/burox_smoke" --data '{"durable":true}' >/dev/null
R="$(api -X POST "http://127.0.0.1:$MGMT/api/exchanges/%2F/amq.default/publish" \
      --data '{"properties":{"delivery_mode":2},"routing_key":"burox_smoke","payload":"Merhaba dünya","payload_encoding":"string"}')"
assert_contains "$R" '"routed":true' "persistent message published to a durable queue"

# --- CLI, epmd ------------------------------------------------------------------------------
PING="$(env -i HOME="$T/data" PATH="$ERL_BIN:/usr/bin:/bin" LANG=en_US.UTF-8 ERL_EPMD_PORT="$EPMD" ERL_ZFLAGS="$ZFLAGS" \
        RABBITMQ_CONF_ENV_FILE=/dev/null "$PKG/lib/rabbitmq/sbin/rabbitmq-diagnostics" -q -n rabbit@localhost ping 2>&1 || true)"
assert_contains "$PING" "Ping succeeded" "rabbitmq-diagnostics reaches the node over loopback"
KILL="$(stop_epmd)"
case "$KILL" in *Killed*) smoke_fail "epmd let itself be killed while the node was registered" ;; esac
kill -0 "$SERVER_PID" 2>/dev/null || smoke_fail "the server died when epmd -kill was refused"
smoke_ok "epmd -kill is refused while the node runs"

stop_server() {
  local i status=0
  kill -TERM "$SERVER_PID"
  for ((i = 0; i < 300; i++)); do kill -0 "$SERVER_PID" 2>/dev/null || break; sleep 0.1; done
  kill -0 "$SERVER_PID" 2>/dev/null && smoke_fail "RabbitMQ did not stop within 30 s of SIGTERM"
  wait "$SERVER_PID" || status=$?
  SERVER_PID=""
  [[ "$status" == "0" ]] || smoke_fail "RabbitMQ exited with $status after SIGTERM"
}
stop_server
smoke_ok "clean shutdown on SIGTERM"
assert_contains "$(stop_epmd)" "Killed" "epmd stops once the node is gone"
sleep 0.3
LEFT="$(package_sockets)"
[[ -z "$LEFT" ]] || { printf '%s\n' "$LEFT" >&2; smoke_fail "a program of the package still listens after the stop"; }
smoke_ok "nothing of the package listens any more"
if grep -qF -- "$PASSWORD" "$T/rabbitmq.log"; then smoke_fail "the password appears in the log"; fi
smoke_ok "the password is not in the log"
[[ "$(stat -f '%Lp' "$T/data/.erlang.cookie")" =~ ^[46]00$ ]] || smoke_fail "the Erlang cookie is readable by others"
smoke_ok "the Erlang cookie is owner-only"

# --- Restart ---------------------------------------------------------------------------------
start_server "$T/rabbitmq-restart.log"
for ((i = 0; i < 1200; i++)); do
  if (exec 3<>"/dev/tcp/127.0.0.1/$AMQP") 2>/dev/null; then break; fi
  kill -0 "$SERVER_PID" 2>/dev/null || { cat "$T/rabbitmq-restart.log" >&2; smoke_fail "RabbitMQ did not restart"; }
  sleep 0.05
done
R="$(api -X POST "http://127.0.0.1:$MGMT/api/queues/%2F/burox_smoke/get" \
      --data '{"count":1,"ackmode":"ack_requeue_false","encoding":"auto"}')"
assert_contains "$R" "Merhaba dünya" "the durable message survived a restart"
[[ "$(api "http://127.0.0.1:$MGMT/api/users" | jq -c '[.[].name]')" == '["burox"]' ]] || smoke_fail "guest appeared after a restart"
smoke_ok "still no guest after a restart"
stop_server
assert_contains "$(stop_epmd)" "Killed" "epmd stopped after the restart"
EPMD_PORT=""
