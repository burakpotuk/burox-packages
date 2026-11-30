#!/usr/bin/env bash
set -euo pipefail
# PostgreSQL server, client tools and contrib extensions from source.
#
#   OpenSSL 3 and zlib: deps/ (static). psql line editing: macOS's libedit.
#   UUIDs (uuid-ossp): macOS's libSystem ("e2fs" API). Off: ICU, LLVM JIT, Perl,
#   Python, Tcl, LDAP, GSSAPI, PAM, Bonjour, libxml, lz4, zstd, libcurl (OAuth).
#
# Static libpq: upstream links every client program (psql, pg_dump, initdb, ...)
# and the server modules that contain a client (dblink, postgres_fdw, the
# replication walreceiver) against libpq.dylib. The package must only link
# /usr/lib and /System, so libpq is first pre-linked into one object with only
# its API global (deps/libpq/combine-libpq.sh, the same as PHP gets) and the
# `libpq` make variable points at that object for the whole build. In the server
# modules libpq then uses the server's OpenSSL; nothing else is shared. No
# PostgreSQL dylib is shipped, and ECPG (embedded SQL for C, all dylibs) is left
# out (ADR-013).
#
# Relocatability: PostgreSQL finds share/ and lib/ relative to its own binary, so
# the compiled-in prefix below never exists. A prefix without "postgres"/"pgsql"
# in it gives the conventional share/postgresql/ and lib/postgresql/ layout.
COMPILED_PREFIX="/opt/burox/pg"
# common.sh exports TARGET_ARCH=arm64; make's built-in %.o rule appends it to the
# compiler command line, where clang takes it for a file name (ADR-012).
unset TARGET_ARCH

OPTS=(
  --prefix="$COMPILED_PREFIX"
  --disable-rpath
  --with-openssl
  --with-libedit-preferred
  --with-uuid=e2fs
  --without-icu
  --without-llvm
  --without-perl --without-python --without-tcl
  --without-ldap --without-gssapi --without-pam --without-bonjour
  --without-libxml --without-libxslt
  --without-lz4 --without-zstd
)
# 18+: the OAuth client (libcurl), io_uring and NUMA support are off by default.
if ! ./configure "${OPTS[@]}"; then
  # Show the test that failed, not the confdefs.h dump at the end of config.log.
  n="$(grep -nE 'failed program was|exited with status' config.log | tail -n1 | cut -d: -f1)"
  echo "---- config.log around the failing test ----" >&2
  if [[ -n "$n" ]]; then sed -n "$(( n > 80 ? n - 80 : 1 )),$(( n + 3 ))p" config.log >&2; else tail -n 150 config.log >&2; fi
  exit 1
fi

# libpq-refs-stamp checks libpq.dylib for calls that may exit(); the static OpenSSL
# linked into it calls atexit() and pthread_exit(). That dylib is never shipped or
# used; combine-libpq.sh runs the same check on the libpq code that is used.
sed -i.bak 's/^all: all-lib libpq-refs-stamp$/all: all-lib/' src/interfaces/libpq/Makefile
grep -q '^all: all-lib$' src/interfaces/libpq/Makefile || { echo "unexpected src/interfaces/libpq/Makefile" >&2; exit 1; }
sed -i.bak 's/^SUBDIRS = libpq ecpg$/SUBDIRS = libpq/' src/interfaces/Makefile
grep -q '^SUBDIRS = libpq$' src/interfaces/Makefile || { echo "unexpected src/interfaces/Makefile" >&2; exit 1; }

SRC="$(pwd -P)"
make -j"$JOBS" -C src/interfaces/libpq
make -j"$JOBS" -C src/fe_utils
"$ROOT_DIR/deps/libpq/combine-libpq.sh" --programs "$SRC" "$WORK_DIR/libpq-combined.o"
make -j"$JOBS" world-bin libpq="$WORK_DIR/libpq-combined.o"
make install-world-bin DESTDIR="$WORK_DIR/install" libpq="$WORK_DIR/libpq-combined.o"

INST="$WORK_DIR/install$COMPILED_PREFIX"
[[ -x "$INST/bin/postgres" && -d "$INST/share/postgresql/extension" && -d "$INST/lib/postgresql" ]] || {
  echo "unexpected install layout" >&2; find "$INST" -maxdepth 2 >&2; exit 1; }

mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/lib" "$STAGE_DIR/share" "$STAGE_DIR/share/licenses/postgresql"
cp -p "$INST"/bin/* "$STAGE_DIR/bin/"
# Loadable modules (PL/pgSQL, contrib, conversion procs, replication); not the
# PGXS build kit, which only matters for compiling third-party extensions.
mkdir -p "$STAGE_DIR/lib/postgresql"
for f in "$INST"/lib/postgresql/*; do
  case "$(basename "$f")" in
    pgxs) continue ;;
  esac
  cp -R "$f" "$STAGE_DIR/lib/postgresql/"
done
cp -R "$INST/share/postgresql" "$STAGE_DIR/share/"
cp COPYRIGHT "$STAGE_DIR/share/licenses/postgresql/"

# No program may still need libpq.dylib (verify-relocatable would also catch it).
# (otool -L prints each file name, then its libraries indented with a tab.)
if otool -L "$STAGE_DIR"/bin/* "$STAGE_DIR"/lib/postgresql/*.* 2>/dev/null | grep -E $'^\t.*(libpq|libecpg|libpgtypes)'; then
  echo "a program still links a PostgreSQL dylib" >&2
  exit 1
fi

OPENSSL_VERSION="$(sed -n 's/^#[[:space:]]*define OPENSSL_FULL_VERSION_STR "\(.*\)"/\1/p' \
                   "$DEPS_PREFIX/include/openssl/opensslv.h")"
EXTENSIONS="$(find "$STAGE_DIR/share/postgresql/extension" -name '*.control' -exec basename {} .control \; \
              | LC_ALL=C sort | jq -R . | jq -sc .)"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "engine": "postgresql",
  "openssl": "$OPENSSL_VERSION",
  "extensions": $EXTENSIONS,
  "upstream": "https://www.postgresql.org/",
  "usage": "bin/initdb -D <data> --auth=scram-sha-256 --username=postgres --pwfile=<file>; bin/postgres -D <config dir with data_directory=...>; stop with SIGINT (fast shutdown)"
}
JSON
