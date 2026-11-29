#!/usr/bin/env bash
set -euo pipefail
# memcached with libevent linked statically; no SASL, no docs.
# darwin_priv.c (used when sandbox.h exists) relies on kSBXProfileNoInternet, which
# the current SDK no longer declares; memcached's -o drop_privileges sandbox is not
# used by Burox (it binds 127.0.0.1 and runs as the user), so it is left out.
ac_cv_header_sandbox_h=no ./configure --prefix=/opt/burox/memcached --with-libevent="$DEPS_PREFIX" \
  --disable-sasl --disable-sasl-pwdb --disable-docs --disable-coverage --disable-dependency-tracking
make -j"$JOBS"
# configure adds the build machine's libevent directory as an rpath; libevent is static.
while install_name_tool -delete_rpath "$DEPS_PREFIX/lib" memcached 2>/dev/null; do :; done

mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/memcached"
install -m 0755 memcached "$STAGE_DIR/bin/memcached"
cp COPYING "$STAGE_DIR/share/licenses/memcached/"
LIBEVENT_VERSION="$(jq -r .version "$RECIPE_DIR/../../deps/libevent/sources.json" 2>/dev/null || echo unknown)"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://memcached.org",
  "libevent": "$LIBEVENT_VERSION",
  "usage": "bin/memcached -l 127.0.0.1 -p 11211 -U 0 -m 64"
}
JSON
