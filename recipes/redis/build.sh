#!/usr/bin/env bash
set -euo pipefail
# Redis: the core server and CLI, without TLS and without modules. The bundled
# dependencies (hiredis, Lua, linenoise, hdr_histogram, fpconv) are linked
# statically; on macOS Redis uses the system malloc. CFLAGS/LDFLAGS come from
# build-env.sh through the environment (never on the make command line, which
# would override the flags of the bundled dependencies).
#
# TARGET_ARCH (exported by the build scripts as "arm64") is part of make's built-in
# compile rule, which the bundled Lua uses: clang would read "arm64" as a file name.
unset TARGET_ARCH
# Only the programs Burox needs ("all" also builds the test modules, linked with
# ld directly, which rejects -mmacosx-version-min).
make -C src -j"$JOBS" BUILD_TLS=no MALLOC=libc redis-server redis-cli redis-benchmark

mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/etc-default" "$STAGE_DIR/share/licenses/redis"
for tool in redis-server redis-cli redis-benchmark; do
  install -m 0755 "src/$tool" "$STAGE_DIR/bin/$tool"
done
cp redis.conf "$STAGE_DIR/etc-default/redis.conf"
for f in LICENSE.txt COPYING REDISCONTRIBUTIONS.txt; do
  [[ -f "$f" ]] && cp "$f" "$STAGE_DIR/share/licenses/redis/"
done
[[ -n "$(ls -A "$STAGE_DIR/share/licenses/redis")" ]] || { echo "no Redis license file found" >&2; exit 1; }
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://redis.io",
  "license": "RSALv2 / SSPLv1 / AGPLv3 (Redis 8)",
  "usage": "bin/redis-server <redis.conf>"
}
JSON
