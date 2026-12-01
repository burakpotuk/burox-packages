#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked Valkey package: smoke-test.sh <package-root>
# Version, then start on 127.0.0.1 without persistence and with a password set the way Burox
# sets it (an ACL line with the SHA-256): NOAUTH, AUTH, PING / SET / GET, a Lua script (Laravel's
# queues and locks need EVAL; Lua is a module in Valkey 9) and shut down.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
SERVER="$PKG/bin/valkey-server"
CLI="$PKG/bin/valkey-cli"
[[ -x "$SERVER" && -x "$CLI" ]] || smoke_fail "missing valkey-server or valkey-cli"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"

T="$(mktemp -d /tmp/bxs-valkey.XXXXXX)"
PORT=""
PASS=""
VALKEY_PID=""
cleanup() {
  [[ -n "$PORT" ]] && clean_env "$CLI" -p "$PORT" --user default --pass "$PASS" --no-auth-warning shutdown nosave >/dev/null 2>&1 || true
  if [[ -n "$VALKEY_PID" ]]; then kill "$VALKEY_PID" 2>/dev/null || true; wait "$VALKEY_PID" 2>/dev/null || true; fi
  rm -rf "$T"
}
trap cleanup EXIT

V="$(clean_env "$SERVER" --version 2>&1)"
assert_contains "$V" "v=$EXPECTED_VERSION" "valkey-server version $EXPECTED_VERSION"

PASS="burox-smoke-$$"
HASH="$(printf '%s' "$PASS" | shasum -a 256 | awk '{print $1}')"
printf 'user default on resetpass #%s ~* &* +@all\n' "$HASH" >"$T/valkey.conf"
PORT="$(free_port)"
env -i HOME="${HOME:-/tmp}" PATH=/usr/bin:/bin "$SERVER" "$T/valkey.conf" --port "$PORT" --bind 127.0.0.1 \
  --protected-mode yes --save "" --appendonly no --dir "$T" --daemonize no >"$T/valkey.log" 2>&1 &
VALKEY_PID=$!
if ! wait_for_tcp "$PORT"; then
  cat "$T/valkey.log" >&2
  smoke_fail "valkey-server did not start"
fi
smoke_ok "valkey-server started"

# Burox's health check: without the password the server answers NOAUTH.
assert_contains "$(printf 'PING\r\n' | nc -w 2 127.0.0.1 "$PORT" || true)" "NOAUTH" "NOAUTH without the password"
vcli() { clean_env "$CLI" -p "$PORT" --user default --pass "$PASS" --no-auth-warning "$@"; }
assert_contains "$(vcli PING)" "PONG" "PING"
assert_contains "$(vcli SET burox smoke)" "OK" "SET"
assert_contains "$(vcli GET burox)" "smoke" "GET"
assert_contains "$(vcli EVAL "return redis.call('GET', KEYS[1]) .. '-lua'" 1 burox)" "smoke-lua" "EVAL (Lua)"
assert_contains "$(vcli INFO server)" "valkey_version:$EXPECTED_VERSION" "INFO server"
