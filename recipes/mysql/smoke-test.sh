#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked MySQL package: smoke-test.sh <package-root>
# Initialize (insecure: Burox sets the root password right after), start on
# 127.0.0.1, utf8mb4 dump/restore, REGEXP (ICU data), password over TCP, shutdown.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
# shellcheck source=../../scripts/lib/db_smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/db_smoke.sh"

PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
DB_ENGINE=mysql
DB_SERVER="$PKG/bin/mysqld"
DB_CLIENT="$PKG/bin/mysql"
DB_DUMP="$PKG/bin/mysqldump"
DB_ADMIN="$PKG/bin/mysqladmin"
# A dump restored into a server with GTIDs on must not carry GTID_PURGED.
DB_DUMP_OPTS=(--set-gtid-purged=OFF)
# The server reports major.minor.patch: Oracle's rebuilds (8.4.13.1) keep 8.4.13.
DB_VERSION="$(jq -r .version "$PKG/PACKAGE.json" | sed 's/-.*//' | cut -d. -f1-3)"
for b in "$DB_SERVER" "$DB_CLIENT" "$DB_DUMP" "$DB_ADMIN"; do [[ -x "$b" ]] || smoke_fail "missing $b"; done

db_initialize() {
  clean_env "$DB_SERVER" --defaults-file="$1" --initialize-insecure
}

db_smoke
echo "mysql smoke test passed" >&2
