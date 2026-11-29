#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked memcached package: smoke-test.sh <package-root>
# Version, then start on 127.0.0.1 (UDP off), set / get / stats over the text protocol.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
MEMCACHED="$PKG/bin/memcached"
[[ -x "$MEMCACHED" ]] || smoke_fail "missing $MEMCACHED"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"

MC_PID=""
cleanup() { if [[ -n "$MC_PID" ]]; then kill "$MC_PID" 2>/dev/null || true; wait "$MC_PID" 2>/dev/null || true; fi; }
trap cleanup EXIT

V="$(clean_env "$MEMCACHED" --version 2>&1)"
assert_contains "$V" "memcached $EXPECTED_VERSION" "memcached version $EXPECTED_VERSION"

PORT="$(free_port)"
# env directly (not the clean_env function): in the background a function runs in a
# subshell, and $! would name the subshell instead of memcached.
env -i HOME="${HOME:-/tmp}" PATH=/usr/bin:/bin "$MEMCACHED" -l 127.0.0.1 -p "$PORT" -U 0 -m 16 -t 2 &
MC_PID=$!
wait_for_tcp "$PORT" || smoke_fail "memcached did not start"
smoke_ok "memcached started"

exec 3<>"/dev/tcp/127.0.0.1/$PORT"
printf 'set burox 0 0 5\r\nsmoke\r\nget burox\r\nstats\r\nquit\r\n' >&3
R="$(cat <&3)"
exec 3<&-
assert_contains "$R" "STORED" "set"
assert_contains "$R" "VALUE burox 0 5" "get"
assert_contains "$R" "STAT version $EXPECTED_VERSION" "stats"
