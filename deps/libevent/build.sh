#!/usr/bin/env bash
set -euo pipefail
# libevent (memcached), static library only, without OpenSSL, samples or tests.
# pipe2 exists only from macOS 27 (the SDK declares it): configure would find it
# and the -Werror=unguarded-availability-new guard stops the build, so it is
# declared missing; libevent then uses pipe + fcntl.
ac_cv_func_pipe2=no ./configure --prefix="$PREFIX" --disable-shared --enable-static \
  --disable-openssl --disable-mbedtls --disable-samples --disable-libevent-regress \
  --disable-debug-mode --disable-dependency-tracking
make -j"$JOBS"
make install DESTDIR="$DESTDIR"
