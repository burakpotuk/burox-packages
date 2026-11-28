#!/usr/bin/env bash
set -euo pipefail
# Composer: the official composer.phar, unmodified. fetch-source.sh checks the pinned
# SHA-256, the official composer.phar.sha256sum and the release's GPG signature
# (Packagist Conductors, 161DFBE342889F01DDAC4E61CBB3D576F2A0946F).
# Burox runs it with a site's PHP: php bin/composer.phar ...
mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/composer"
install -m 0755 "$SRC_DIR/composer.phar" "$STAGE_DIR/bin/composer.phar"
cp "$RECIPE_DIR/LICENSE" "$STAGE_DIR/share/licenses/composer/LICENSE"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://getcomposer.org/",
  "usage": "php bin/composer.phar <command>",
  "requiresPHP": ">=7.2.5"
}
JSON
