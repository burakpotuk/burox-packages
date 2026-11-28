#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked Composer package: smoke-test.sh <package-root>
# Runs the phar with this repository's published PHP: version, command list,
# validate a composer.json, and an offline install from a local path repository.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
PHAR="$PKG/bin/composer.phar"
[[ -f "$PHAR" ]] || smoke_fail "missing $PHAR"
smoke_php_setup
T="$(mktemp -d /tmp/bxs-composer.XXXXXX)"
trap 'rm -rf "$T"; smoke_php_cleanup' EXIT
export COMPOSER_HOME="$T/home" COMPOSER_CACHE_DIR="$T/cache" COMPOSER_NO_INTERACTION=1 COMPOSER_DISABLE_NETWORK=1

VERSION="$(jq -r .version "$PKG/PACKAGE.json" | sed 's/-.*//')"
assert_contains "$("$PHP" "$PHAR" --version 2>&1)" "Composer version $VERSION" "composer --version"
assert_contains "$("$PHP" "$PHAR" list --raw 2>&1)" "require" "command list"

mkdir -p "$T/lib/src" "$T/app"
cat >"$T/lib/composer.json" <<'JSON'
{"name": "burox/smoke-lib", "version": "1.0.0", "autoload": {"psr-4": {"Smoke\\": "src/"}}}
JSON
printf '<?php\nnamespace Smoke;\nfinal class Hello { public static function say(): string { return "merhaba"; } }\n' >"$T/lib/src/Hello.php"
cat >"$T/app/composer.json" <<JSON
{"name": "burox/smoke-app", "repositories": [{"type": "path", "url": "$T/lib", "options": {"symlink": false}}],
 "require": {"burox/smoke-lib": "1.0.0"}}
JSON
( cd "$T/app" && "$PHP" "$PHAR" validate --no-check-publish >/dev/null 2>&1 ) || smoke_fail "composer validate"
smoke_ok "composer validate"
( cd "$T/app" && "$PHP" "$PHAR" install --no-progress >/dev/null 2>&1 ) || smoke_fail "composer install from a path repository"
assert_contains "$("$PHP" -r "require '$T/app/vendor/autoload.php'; echo Smoke\\Hello::say();")" "merhaba" "autoload after install"
echo "composer smoke test passed" >&2
