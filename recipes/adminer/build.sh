#!/usr/bin/env bash
set -euo pipefail
# Adminer: the official single-file build (all drivers and languages), unmodified.
# Burox serves it from its internal PHP pool on db.burox.test with its own login
# plugin (one-time tokens); nothing here is configured.
mkdir -p "$STAGE_DIR/share/adminer" "$STAGE_DIR/share/licenses/adminer"
cp "$SRC_DIR/adminer.php" "$STAGE_DIR/share/adminer/adminer.php"
cp "$RECIPE_DIR/LICENSE" "$STAGE_DIR/share/licenses/adminer/LICENSE"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://www.adminer.org/",
  "usage": "share/adminer/adminer.php (plugins: adminer-plugins.php next to it)"
}
JSON
