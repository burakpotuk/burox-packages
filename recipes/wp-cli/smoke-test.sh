#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked WP-CLI package: smoke-test.sh <package-root>
# Runs the phar with this repository's published PHP: version, cli info, help.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
PHAR="$PKG/bin/wp-cli.phar"
[[ -f "$PHAR" ]] || smoke_fail "missing $PHAR"
smoke_php_setup
T="$(mktemp -d /tmp/bxs-wp.XXXXXX)"
trap 'rm -rf "$T"; smoke_php_cleanup' EXIT
export WP_CLI_CACHE_DIR="$T/cache" WP_CLI_PACKAGES_DIR="$T/packages" HOME="$T"

VERSION="$(jq -r .version "$PKG/PACKAGE.json" | sed 's/-.*//')"
assert_contains "$("$PHP" "$PHAR" --version 2>&1)" "WP-CLI $VERSION" "wp --version"
assert_contains "$("$PHP" "$PHAR" cli info 2>&1)" "PHP version" "wp cli info"
assert_contains "$("$PHP" "$PHAR" help core 2>&1)" "download" "wp help core"
echo "wp-cli smoke test passed" >&2
