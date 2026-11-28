#!/usr/bin/env bash
set -euo pipefail
# phpMyAdmin: the official all-languages release, verified by fetch-source.sh (pinned
# SHA-256, official .sha256 file, GPG signature by the release key
# 3D06A59ECE730EB71B511C17CE752F178259BD92). The setup wizard and examples are left
# out (Burox writes config.inc.php with its own signon script).
mkdir -p "$STAGE_DIR/share/phpmyadmin" "$STAGE_DIR/share/licenses/phpmyadmin"
cp -R "$SRC_DIR/." "$STAGE_DIR/share/phpmyadmin/"
rm -rf "$STAGE_DIR/share/phpmyadmin/setup" "$STAGE_DIR/share/phpmyadmin/examples"
find "$STAGE_DIR/share/phpmyadmin" -name 'config.sample.inc.php' -delete
cp "$SRC_DIR/LICENSE" "$STAGE_DIR/share/licenses/phpmyadmin/LICENSE"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://www.phpmyadmin.net/",
  "usage": "share/phpmyadmin/ (config.inc.php written by Burox)",
  "phpVersions": ">=7.2,<8.4 (upstream); also runs on 8.4 with deprecation notices"
}
JSON
