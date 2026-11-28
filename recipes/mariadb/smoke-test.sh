#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked MariaDB package: smoke-test.sh <package-root>
# mariadb-install-db, start on 127.0.0.1, utf8mb4 dump/restore, REGEXP (PCRE2),
# password over TCP, shutdown.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
# shellcheck source=../../scripts/lib/db_smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/db_smoke.sh"

PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
DB_ENGINE=mariadb
DB_SERVER="$PKG/bin/mariadbd"
DB_CLIENT="$PKG/bin/mariadb"
DB_DUMP="$PKG/bin/mariadb-dump"
DB_ADMIN="$PKG/bin/mariadb-admin"
DB_VERSION="$(jq -r .version "$PKG/PACKAGE.json" | sed 's/-.*//')"
for b in "$DB_SERVER" "$DB_CLIENT" "$DB_DUMP" "$DB_ADMIN" "$PKG/bin/mariadb-install-db"; do
  [[ -x "$b" ]] || smoke_fail "missing $b"
done

db_initialize() {
  clean_env "$PKG/bin/mariadb-install-db" --defaults-file="$1" --basedir="$PKG" \
    --auth-root-authentication-method=normal --skip-test-db >/dev/null
}

db_smoke
echo "mariadb smoke test passed" >&2
