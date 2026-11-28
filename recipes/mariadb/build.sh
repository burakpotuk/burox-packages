#!/usr/bin/env bash
set -euo pipefail
# MariaDB Server (LTS branches) from source with CMake.
#
#   OpenSSL 3 and PCRE2: deps/ (static). zlib: MariaDB's in-tree copy (static).
#   fmt: header-only, from extras/fmt (MariaDB's build would otherwise download
#   it at build time, checked only with MD5). The client uses macOS's libedit.
#   Off: engines and plugins that need more libraries or fetch code while
#   building (ColumnStore, Mroonga, Spider, RocksDB, CONNECT, OQGRAPH, DuckDB, S3,
#   Sphinx), Galera, PAM/GSSAPI, key management services, compression providers.
#   On: InnoDB, Aria, MyISAM, the standard plugins.
#
# Relocatability: Burox starts mariadbd with basedir=<package> (my.cnf) and runs
# mariadb-install-db with --basedir; the compiled-in prefix below never exists.
COMPILED_PREFIX="/opt/burox/mariadb"
BUILD="$WORK_DIR/cmake-build"
FMT_INCLUDE="$EXTRAS_DIR/fmt/include"
[[ -f "$FMT_INCLUDE/fmt/args.h" ]] || { echo "fmt headers missing in $FMT_INCLUDE" >&2; exit 1; }

OFF_PLUGINS=(COLUMNSTORE MROONGA SPIDER ROCKSDB CONNECT OQGRAPH DUCKDB S3 SPHINX TOKUDB
             AUTH_GSSAPI AUTH_PAM AUTH_PAM_V1
             AWS_KEY_MANAGEMENT HASHICORP_KEY_MANAGEMENT CRACKLIB_PASSWORD_CHECK
             PROVIDER_BZIP2 PROVIDER_LZ4 PROVIDER_LZMA PROVIDER_LZO PROVIDER_SNAPPY
             EXAMPLE DAEMON_EXAMPLE FUNC_TEST TYPE_TEST TEST_SQL_DISCOVERY TEST_SQL_SERVICE
             AUTH_TEST_PLUGIN QA_AUTH_INTERFACE QA_AUTH_SERVER QA_AUTH_CLIENT
             DEBUG_KEY_MANAGEMENT EXAMPLE_KEY_MANAGEMENT)
PLUGIN_OPTS=()
for p in "${OFF_PLUGINS[@]}"; do PLUGIN_OPTS+=("-DPLUGIN_$p=NO"); done
# Client (Connector/C) plugins take OFF instead of NO: GSSAPI, remote_io (curl) and
# the zstd compression plugin (would need libzstd).
PLUGIN_OPTS+=(-DPLUGIN_AUTH_GSSAPI_CLIENT=OFF -DPLUGIN_REMOTE_IO=OFF -DPLUGIN_ZSTD=OFF)

cmake -S . -B "$BUILD" -G "Unix Makefiles" \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_INSTALL_PREFIX="$COMPILED_PREFIX" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_PREFIX_PATH="$DEPS_PREFIX" \
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
  -DCMAKE_FIND_FRAMEWORK=LAST \
  -DWITH_SSL="$DEPS_PREFIX" -DOPENSSL_ROOT_DIR="$DEPS_PREFIX" -DOPENSSL_USE_STATIC_LIBS=ON \
  -DWITH_PCRE=system \
  -DWITH_ZLIB=bundled \
  -DWITH_LIBFMT=system -DLIBFMT_INCLUDE_DIR="$FMT_INCLUDE" \
  -DWITH_READLINE=OFF \
  -DWITH_UNIT_TESTS=OFF -DWITH_EMBEDDED_SERVER=OFF -DWITH_WSREP=OFF \
  -DWITH_MARIABACKUP=OFF -DWITH_JEMALLOC=no -DWITH_SYSTEMD=no \
  -DINSTALL_MYSQLTESTDIR= -DINSTALL_SQLBENCHDIR= \
  "${PLUGIN_OPTS[@]}"

cmake --build "$BUILD" --parallel "$JOBS"
DESTDIR="$WORK_DIR/install" cmake --install "$BUILD"

INST="$WORK_DIR/install$COMPILED_PREFIX"
mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/lib" "$STAGE_DIR/share/mariadb" "$STAGE_DIR/share/licenses/mariadb"
# Server, client and the tools Burox uses. mariadb-install-db is a script that
# finds its helpers (mariadbd, my_print_defaults, share/) through --basedir.
PROGRAMS=(mariadbd mariadb mariadb-dump mariadb-admin mariadb-check mariadb-import mariadb-show
          mariadb-slap mariadb-binlog mariadb-upgrade mariadb-tzinfo-to-sql my_print_defaults
          resolveip perror innochecksum aria_chk)
for p in "${PROGRAMS[@]}"; do
  if [[ -f "$INST/bin/$p" ]]; then cp -p "$INST/bin/$p" "$STAGE_DIR/bin/"; fi
done
for s in "$INST/scripts/mariadb-install-db" "$INST/bin/mariadb-install-db"; do
  if [[ -f "$s" ]]; then cp -p "$s" "$STAGE_DIR/bin/mariadb-install-db"; break; fi
done
[[ -x "$STAGE_DIR/bin/mariadbd" && -x "$STAGE_DIR/bin/mariadb-install-db" ]] || {
  echo "mariadbd or mariadb-install-db missing from the install" >&2; find "$INST" -maxdepth 2 >&2; exit 1; }
cp -R "$INST/lib/plugin" "$STAGE_DIR/lib/"
# share/: error messages, character sets and the system table SQL install-db reads.
for f in "$INST"/share/*; do
  case "$(basename "$f")" in
    man|doc|aclocal|pkgconfig|mysql-test|sql-bench|policy|systemd|bash-completion) continue ;;
  esac
  cp -R "$f" "$STAGE_DIR/share/"
done
for f in COPYING README.md THIRDPARTY CREDITS; do
  if [[ -f "$f" ]]; then cp "$f" "$STAGE_DIR/share/licenses/mariadb/"; fi
done
cp "$EXTRAS_DIR/fmt/LICENSE" "$STAGE_DIR/share/licenses/mariadb/fmt-LICENSE"
rmdir "$STAGE_DIR/share/mariadb" 2>/dev/null || true

OPENSSL_VERSION="$(sed -n 's/^#[[:space:]]*define OPENSSL_FULL_VERSION_STR "\(.*\)"/\1/p' \
                   "$DEPS_PREFIX/include/openssl/opensslv.h")"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "engine": "mariadb",
  "openssl": "$OPENSSL_VERSION",
  "upstream": "https://mariadb.org/",
  "usage": "bin/mariadbd --defaults-file=<my.cnf> (first start: bin/mariadb-install-db --defaults-file=<my.cnf> --basedir=<package> --auth-root-authentication-method=normal)"
}
JSON
