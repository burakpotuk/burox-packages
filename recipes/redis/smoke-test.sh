#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked Redis package: smoke-test.sh <package-root>
# Version, then start on 127.0.0.1 without persistence, PING / SET / GET and shut down.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
SERVER="$PKG/bin/redis-server"
CLI="$PKG/bin/redis-cli"
[[ -x "$SERVER" && -x "$CLI" ]] || smoke_fail "missing redis-server or redis-cli"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"

T="$(mktemp -d /tmp/bxs-redis.XXXXXX)"
PORT=""
REDIS_PID=""
cleanup() {
  [[ -n "$PORT" ]] && clean_env "$CLI" -p "$PORT" shutdown nosave >/dev/null 2>&1 || true
  if [[ -n "$REDIS_PID" ]]; then kill "$REDIS_PID" 2>/dev/null || true; wait "$REDIS_PID" 2>/dev/null || true; fi
  rm -rf "$T"
}
trap cleanup EXIT

V="$(clean_env "$SERVER" --version 2>&1)"
assert_contains "$V" "v=$EXPECTED_VERSION" "redis-server version $EXPECTED_VERSION"

PORT="$(free_port)"
env -i HOME="${HOME:-/tmp}" PATH=/usr/bin:/bin "$SERVER" --port "$PORT" --bind 127.0.0.1 --protected-mode yes --save "" \
  --appendonly no --dir "$T" --daemonize no >"$T/redis.log" 2>&1 &
REDIS_PID=$!
if ! wait_for_tcp "$PORT"; then
  cat "$T/redis.log" >&2
  smoke_fail "redis-server did not start"
fi
smoke_ok "redis-server started"

assert_contains "$(clean_env "$CLI" -p "$PORT" PING)" "PONG" "PING"
assert_contains "$(clean_env "$CLI" -p "$PORT" SET burox smoke)" "OK" "SET"
assert_contains "$(clean_env "$CLI" -p "$PORT" GET burox)" "smoke" "GET"
assert_contains "$(clean_env "$CLI" -p "$PORT" INFO server)" "redis_version:$EXPECTED_VERSION" "INFO server"
