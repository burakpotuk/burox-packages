#!/usr/bin/env bash
set -euo pipefail
# libpq (PostgreSQL's client library) as a static library for PHP's pgsql and
# pdo_pgsql. Only the client side is built and installed:
#   lib/libpq.a      one pre-linked object (combine-libpq.sh): libpq plus the
#                    libpgcommon/libpgport code it uses, only libpq's API global
#   lib/pkgconfig/libpq.pc  Requires.private: libssl, libcrypto
#   include/         the client headers (libpq-fe.h, pg_config.h, ...)
#   bin/pg_config    PHP < 8.4's configure asks it for the include/lib folders
# Kept identical in deps/libpq and deps/libpq-legacy (OpenSSL 1.1.1, PHP 7.4/8.0);
# recipes/php/build.sh checks it.

# common.sh exports TARGET_ARCH=arm64; make's built-in %.o rule appends it to the
# compiler command line, where clang takes it for a file name (ADR-012).
unset TARGET_ARCH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

./configure --prefix="$PREFIX" --with-openssl \
  --without-icu --without-readline --without-zlib --without-llvm \
  --without-gssapi --without-ldap --without-pam --without-bonjour

# libpq-refs-stamp checks libpq.dylib for calls that may exit(); the static OpenSSL
# linked into it calls atexit() and pthread_exit(). Only the static library is
# installed; combine-libpq.sh checks the libpq code itself.
sed -i.bak 's/^all: all-lib libpq-refs-stamp$/all: all-lib/' src/interfaces/libpq/Makefile
grep -q '^all: all-lib$' src/interfaces/libpq/Makefile || { echo "unexpected src/interfaces/libpq/Makefile" >&2; exit 1; }

make -j"$JOBS" -C src/interfaces/libpq
make -j"$JOBS" -C src/bin/pg_config
for dir in src/include src/interfaces/libpq src/bin/pg_config; do
  make -C "$dir" install DESTDIR="$DESTDIR"
done

LIB="$DESTDIR$PREFIX/lib"
"$HERE/combine-libpq.sh" "$(pwd -P)" "$LIB/libpq-combined.o"
rm -f "$LIB/libpq.a"
ar rcs "$LIB/libpq.a" "$LIB/libpq-combined.o"
rm -f "$LIB/libpq-combined.o"
# libpgcommon/libpgport are inside libpq.a now.
sed -i.bak -E 's/ ?-lpgcommon(_shlib)?//g; s/ ?-lpgport(_shlib)?//g' "$LIB/pkgconfig/libpq.pc"
rm -f "$LIB/pkgconfig/libpq.pc.bak"
# Server headers are not needed by any client.
rm -rf "$DESTDIR$PREFIX/include/postgresql/server"
