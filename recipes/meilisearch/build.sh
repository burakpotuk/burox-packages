#!/usr/bin/env bash
set -euo pipefail
# Meilisearch: the official macOS Apple silicon release binary, repackaged.
# Upstream publishes no checksum file or signature; add-version.sh pins the
# SHA-256 only after it matches the digest GitHub reports for the release asset.
mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/meilisearch"
install -m 0755 "$SRC_DIR/meilisearch" "$STAGE_DIR/bin/meilisearch"
# The release asset is a bare binary of the Community Edition (MIT; the LMDB connector
# under the OpenLDAP license); the license files are vendored from the upstream
# repository. The Enterprise Edition assets (BUSL-1.1) are never used.
for f in LICENSE LICENSE-MIT LICENSE-OPENLDAP; do
  cp "$RECIPE_DIR/$f" "$STAGE_DIR/share/licenses/meilisearch/$f"
done
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://github.com/meilisearch/meilisearch",
  "usage": "MEILI_MASTER_KEY=<key> bin/meilisearch --http-addr 127.0.0.1:7700 --db-path <dir> --env development --no-analytics"
}
JSON
