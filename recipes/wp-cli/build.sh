#!/usr/bin/env bash
set -euo pipefail
# WP-CLI: the official wp-cli.phar, unmodified. fetch-source.sh checks the pinned
# SHA-256, the official .sha256 file and the release's GPG signature (WP-CLI
# Releases, 63AF7AA15067C05616FDDD88A3A2E8F226F0BC06).
mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/wp-cli"
install -m 0755 "$SRC_DIR/wp-cli.phar" "$STAGE_DIR/bin/wp-cli.phar"
cp "$RECIPE_DIR/LICENSE" "$STAGE_DIR/share/licenses/wp-cli/LICENSE"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://wp-cli.org/",
  "usage": "php bin/wp-cli.phar <command> --path=<wordpress>"
}
JSON
