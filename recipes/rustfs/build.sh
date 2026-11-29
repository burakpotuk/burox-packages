#!/usr/bin/env bash
set -euo pipefail
# RustFS: S3-compatible object storage (Apache-2.0), the official macOS aarch64
# release binary, repackaged. Burox's local S3 service instead of MinIO, whose
# community edition is archived (ADR-012). Upstream publishes no checksum file or
# signature; add-version.sh pins the SHA-256 only after it matches the digest
# GitHub reports for the release asset.
BIN="$SRC_DIR/rustfs"
[[ -f "$BIN" ]] || { echo "rustfs binary not found in the archive" >&2; exit 1; }
mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/rustfs"
install -m 0755 "$BIN" "$STAGE_DIR/bin/rustfs"
# The release archive has no license file; LICENSE is vendored from the upstream repository.
cp "$RECIPE_DIR/LICENSE" "$STAGE_DIR/share/licenses/rustfs/LICENSE"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://github.com/rustfs/rustfs",
  "s3": true,
  "usage": "RUSTFS_ACCESS_KEY=<key> RUSTFS_SECRET_KEY=<secret> bin/rustfs server --address 127.0.0.1:9000 --console-enable --console-address 127.0.0.1:9001 <data-dir>"
}
JSON
