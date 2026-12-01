#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked Typesense package: smoke-test.sh <package-root>
# Runs it the way Burox does: the API key only in the environment (never in argv), the
# API and the peering (Raft) listener both on 127.0.0.1, a temporary data folder.
# /health, 401 without the key or with a wrong one, a collection + document + search with
# the key, a clean SIGTERM shutdown, and the document still there after a restart.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
TS="$PKG/bin/typesense-server"
[[ -x "$TS" ]] || smoke_fail "missing $TS"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"

T="$(mktemp -d /tmp/bxs-typesense.XXXXXX)"
TS_PID=""
cleanup() {
  if [[ -n "$TS_PID" ]]; then kill "$TS_PID" 2>/dev/null || true; wait "$TS_PID" 2>/dev/null || true; fi
  cd /
  rm -rf "$T"
}
trap cleanup EXIT

V="$(clean_env "$TS" --version 2>&1 || true)"
assert_contains "$V" "Typesense $EXPECTED_VERSION" "typesense-server version $EXPECTED_VERSION"

KEY="$(openssl rand -hex 24)"
PORT="$(free_port)"
PEER="$(free_port)"
while [[ "$PEER" == "$PORT" ]]; do PEER="$(free_port)"; done
mkdir -p "$T/data"
cd "$T"

start_typesense() {
  # $1: log file. Same environment as clean_env (sysctl is in /usr/sbin), plus the key.
  env -i HOME="$T" PATH=/usr/bin:/bin:/usr/sbin:/sbin TYPESENSE_API_KEY="$KEY" "$TS" \
    --data-dir "$T/data" --api-address 127.0.0.1 --api-port "$PORT" \
    --peering-address 127.0.0.1 --peering-port "$PEER" >"$1" 2>&1 &
  TS_PID=$!
  # Raft elects the single node first; /health says {"ok":true} only after that.
  local i
  for ((i = 0; i < 300; i++)); do
    if [[ "$(curl -s "http://127.0.0.1:$PORT/health" || true)" == *'"ok":true'* ]]; then return 0; fi
    kill -0 "$TS_PID" 2>/dev/null || break
    sleep 0.2
  done
  cat "$1" >&2
  smoke_fail "typesense-server did not become healthy"
}

stop_typesense() {
  local i
  kill -TERM "$TS_PID"
  for ((i = 0; i < 150; i++)); do
    kill -0 "$TS_PID" 2>/dev/null || break
    sleep 0.2
  done
  if kill -0 "$TS_PID" 2>/dev/null; then smoke_fail "typesense-server did not stop within 30 s of SIGTERM"; fi
  local status=0
  wait "$TS_PID" || status=$?
  TS_PID=""
  [[ "$status" == "0" ]] || smoke_fail "typesense-server exited with $status after SIGTERM"
}

start_typesense "$T/typesense.log"
smoke_ok "typesense-server started and is healthy"

# Every listener on 127.0.0.1: the API and the peering port, nothing else.
LISTEN="$(lsof -nP -a -p "$TS_PID" -iTCP -sTCP:LISTEN -Fn | sed -n 's/^n//p' | sort -u)"
[[ "$(printf '%s\n' "$LISTEN" | sort)" == "$(printf '127.0.0.1:%s\n127.0.0.1:%s\n' "$PORT" "$PEER" | sort)" ]] \
  || { printf '%s\n' "$LISTEN" >&2; smoke_fail "expected listeners only on 127.0.0.1:$PORT and 127.0.0.1:$PEER"; }
smoke_ok "API and peering listen only on 127.0.0.1"
case "$(ps -o command= -p "$TS_PID")" in
  *"$KEY"*) smoke_fail "the API key is visible in the process arguments" ;;
esac
smoke_ok "the API key is not in the process arguments"

API="http://127.0.0.1:$PORT"
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
[[ "$(code "$API/collections")" == "401" ]] || smoke_fail "expected 401 without the API key"
[[ "$(code -H 'X-TYPESENSE-API-KEY: wrong' "$API/collections")" == "401" ]] || smoke_fail "expected 401 with a wrong API key"
smoke_ok "the API key is required"

auth=(-H "X-TYPESENSE-API-KEY: $KEY" -H 'Content-Type: application/json')
R="$(curl -fsS -X POST "${auth[@]}" --data '{"name":"burox_smoke","fields":[{"name":"title","type":"string"}]}' \
      "$API/collections")"
assert_contains "$R" '"name":"burox_smoke"' "collection created"
R="$(curl -fsS -X POST "${auth[@]}" --data '{"id":"1","title":"Merhaba dünya"}' "$API/collections/burox_smoke/documents")"
assert_contains "$R" '"id":"1"' "document indexed"
R="$(curl -fsS "${auth[@]}" "$API/collections/burox_smoke/documents/search?q=dunya&query_by=title")"
assert_contains "$R" '"found":1' "typo-tolerant search"

stop_typesense
smoke_ok "clean shutdown on SIGTERM"
if grep -qF "$KEY" "$T/typesense.log"; then smoke_fail "the API key appears in the log"; fi
smoke_ok "the API key is not in the log"

start_typesense "$T/typesense-restart.log"
R="$(curl -fsS "${auth[@]}" "$API/collections/burox_smoke/documents/1")"
assert_contains "$R" "Merhaba dünya" "document kept across a restart"
stop_typesense
