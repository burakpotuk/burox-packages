#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked RustFS package: smoke-test.sh <package-root>
# Version, then start on 127.0.0.1 with credentials from the environment: /health,
# anonymous requests refused, create a bucket and list it with a SigV4 request.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
RUSTFS="$PKG/bin/rustfs"
[[ -x "$RUSTFS" ]] || smoke_fail "missing $RUSTFS"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"

T="$(mktemp -d /tmp/bxs-rustfs.XXXXXX)"
FS_PID=""
cleanup() {
  if [[ -n "$FS_PID" ]]; then kill "$FS_PID" 2>/dev/null || true; wait "$FS_PID" 2>/dev/null || true; fi
  cd /
  rm -rf "$T"
}
trap cleanup EXIT

V="$(clean_env "$RUSTFS" --version 2>&1)"
assert_contains "$V" "rustfs $EXPECTED_VERSION" "rustfs version $EXPECTED_VERSION"

ACCESS="burox$(openssl rand -hex 6)"
SECRET="$(openssl rand -hex 20)"
PORT="$(free_port)"
CONSOLE="$(free_port)"
mkdir -p "$T/data"
cd "$T"
env -i HOME="$T" PATH=/usr/bin:/bin RUSTFS_ACCESS_KEY="$ACCESS" RUSTFS_SECRET_KEY="$SECRET" "$RUSTFS" server \
  --address "127.0.0.1:$PORT" --console-enable --console-address "127.0.0.1:$CONSOLE" "$T/data" >"$T/rustfs.log" 2>&1 &
FS_PID=$!
if ! wait_for_tcp "$PORT"; then
  cat "$T/rustfs.log" >&2
  smoke_fail "rustfs did not start"
fi
smoke_ok "rustfs started"

for _ in $(seq 1 50); do
  [[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health")" == "200" ]] && break
  sleep 0.2
done
[[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health")" == "200" ]] || smoke_fail "/health"
smoke_ok "/health"
CODE="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/")"
[[ "$CODE" == "403" ]] || smoke_fail "expected 403 for an anonymous request, got $CODE"
smoke_ok "anonymous requests refused"
curl -fsS --aws-sigv4 "aws:amz:us-east-1:s3" --user "$ACCESS:$SECRET" -X PUT "http://127.0.0.1:$PORT/burox-smoke" >/dev/null \
  || smoke_fail "bucket creation failed"
R="$(curl -fsS --aws-sigv4 "aws:amz:us-east-1:s3" --user "$ACCESS:$SECRET" "http://127.0.0.1:$PORT/")"
assert_contains "$R" "<Name>burox-smoke</Name>" "bucket listed"
