#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked phpMyAdmin package: smoke-test.sh <package-root>
# Serves the login page with this repository's published PHP and a minimal
# config.inc.php (cookie auth to 127.0.0.1).

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
T="$(mktemp -d /tmp/bxs-pma.XXXXXX)"
SERVER=""
smoke_php_setup
cleanup() { [[ -n "$SERVER" ]] && kill "$SERVER" 2>/dev/null || true; rm -rf "$T"; smoke_php_cleanup; }
trap cleanup EXIT
[[ -f "$PKG/share/phpmyadmin/index.php" && -f "$PKG/share/phpmyadmin/vendor/autoload.php" ]] || smoke_fail "incomplete phpMyAdmin tree"
[[ ! -e "$PKG/share/phpmyadmin/setup" ]] || smoke_fail "setup/ must not be shipped"
cp -R "$PKG/share/phpmyadmin" "$T/app"
cat >"$T/app/config.inc.php" <<'PHP'
<?php
$cfg['blowfish_secret'] = str_repeat('s', 32);
$cfg['Servers'][1]['auth_type'] = 'cookie';
$cfg['Servers'][1]['host'] = '127.0.0.1';
$cfg['TempDir'] = sys_get_temp_dir();
PHP
PORT="$(free_port)"
"$PHP" -S "127.0.0.1:$PORT" -t "$T/app" >"$T/server.log" 2>&1 &
SERVER=$!
wait_for_tcp "$PORT" || smoke_fail "PHP's server did not start"
PAGE="$(curl -fsS "http://127.0.0.1:$PORT/index.php")" || { cat "$T/server.log" >&2; smoke_fail "login page request"; }
assert_contains "$PAGE" "phpMyAdmin" "login page"
assert_contains "$PAGE" "pma_username" "login form"
echo "phpmyadmin smoke test passed" >&2
