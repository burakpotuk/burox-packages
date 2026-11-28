#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked Adminer package: smoke-test.sh <package-root>
# Lints it and serves the login page with this repository's published PHP.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
APP="$PKG/share/adminer"
[[ -f "$APP/adminer.php" ]] || smoke_fail "missing adminer.php"
smoke_php_setup
SERVER=""
cleanup() { [[ -n "$SERVER" ]] && kill "$SERVER" 2>/dev/null || true; smoke_php_cleanup; }
trap cleanup EXIT
assert_contains "$("$PHP" -l "$APP/adminer.php" 2>&1)" "No syntax errors" "php -l adminer.php"
PORT="$(free_port)"
"$PHP" -S "127.0.0.1:$PORT" -t "$APP" >/dev/null 2>&1 &
SERVER=$!
wait_for_tcp "$PORT" || smoke_fail "PHP's server did not start"
PAGE="$(curl -fsS "http://127.0.0.1:$PORT/adminer.php")" || smoke_fail "login page request"
assert_contains "$PAGE" "auth[server]" "login form"
assert_contains "$PAGE" "MySQL" "MySQL driver"
VERSION="$(jq -r .version "$PKG/PACKAGE.json" | sed 's/-.*//')"
assert_contains "$PAGE" "$VERSION" "version $VERSION"
echo "adminer smoke test passed" >&2
