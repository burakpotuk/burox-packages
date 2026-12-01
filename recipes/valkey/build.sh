#!/usr/bin/env bash
set -euo pipefail
# Valkey: the BSD-licensed continuation of Redis (Linux Foundation). Built like the
# Redis recipe: the core server and CLI without TLS, RDMA or zstd. The bundled
# dependencies (libvalkey, Lua, linenoise, hdr_histogram, fpconv, lz4) are linked
# statically; on macOS Valkey uses the system malloc. CFLAGS/LDFLAGS come from
# build-env.sh through the environment (never on the make command line, which
# would override the flags of the bundled dependencies).
#
# TARGET_ARCH (exported by the build scripts as "arm64") is part of make's built-in
# compile rule, which the bundled Lua uses: clang would read "arm64" as a file name.
unset TARGET_ARCH
# Only the programs Burox needs, under their own names (no redis-* symlinks: the
# Redis package owns those names).
make -C src -j"$JOBS" BUILD_TLS=no BUILD_RDMA=no BUILD_ZSTD=no MALLOC=libc USE_REDIS_SYMLINKS=no \
  valkey-server valkey-cli valkey-benchmark

mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/etc-default" "$STAGE_DIR/share/licenses/valkey"
for tool in valkey-server valkey-cli valkey-benchmark; do
  install -m 0755 "src/$tool" "$STAGE_DIR/bin/$tool"
done
cp valkey.conf "$STAGE_DIR/etc-default/valkey.conf"
cp COPYING "$STAGE_DIR/share/licenses/valkey/"
if [[ -d LICENSES ]]; then
  cp LICENSES/*.txt "$STAGE_DIR/share/licenses/valkey/"
fi
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://valkey.io",
  "license": "BSD-3-Clause",
  "usage": "bin/valkey-server <valkey.conf>"
}
JSON
