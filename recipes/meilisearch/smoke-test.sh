#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked Meilisearch package: smoke-test.sh <package-root>
# Version, then start on 127.0.0.1 with a master key from the environment: /health,
# 401 without the key, create an index with it.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
MEILI="$PKG/bin/meilisearch"
[[ -x "$MEILI" ]] || smoke_fail "missing $MEILI"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"

T="$(mktemp -d /tmp/bxs-meili.XXXXXX)"
MS_PID=""
cleanup() {
  if [[ -n "$MS_PID" ]]; then kill "$MS_PID" 2>/dev/null || true; wait "$MS_PID" 2>/dev/null || true; fi
  cd /
  rm -rf "$T"
}
trap cleanup EXIT

V="$(clean_env "$MEILI" --version 2>&1)"
assert_contains "$V" "$EXPECTED_VERSION" "meilisearch version $EXPECTED_VERSION"

KEY="$(openssl rand -hex 16)"
PORT="$(free_port)"
cd "$T"
env -i HOME="$T" PATH=/usr/bin:/bin MEILI_MASTER_KEY="$KEY" "$MEILI" \
  --http-addr "127.0.0.1:$PORT" --db-path "$T/db" --dump-dir "$T/dumps" --snapshot-dir "$T/snapshots" \
  --env development --no-analytics >"$T/meili.log" 2>&1 &
MS_PID=$!
if ! wait_for_tcp "$PORT"; then
  cat "$T/meili.log" >&2
  smoke_fail "meilisearch did not start"
fi
smoke_ok "meilisearch started"

assert_contains "$(curl -fsS "http://127.0.0.1:$PORT/health")" "available" "/health"
CODE="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/indexes")"
[[ "$CODE" == "401" ]] || smoke_fail "expected 401 without the master key, got $CODE"
smoke_ok "the master key is required"
R="$(curl -fsS -X POST -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' \
      --data '{"uid":"burox_smoke"}' "http://127.0.0.1:$PORT/indexes")"
assert_contains "$R" "indexCreation" "index created"
