#!/usr/bin/env bash
set -euo pipefail
# Typesense: the official macOS arm64 release binary (GPL-3.0), repackaged unmodified.
#
# Official verification (in addition to the pinned SHA-256 of the .tar.gz, which
# fetch-source.sh has already checked):
#  1. the archive's SHA-256 must equal the one in Typesense's own Homebrew formula for
#     this version (github.com/typesense/homebrew-tap, Formula/typesense-server@<ver>.rb,
#     the `sha256` right after the darwin-arm64 `url`). dl.typesense.org publishes no
#     checksum file or signature and the GitHub releases carry no assets, so this is
#     the only checksum upstream publishes;
#  2. the binary must match the MD5 in the archive's own typesense-server.md5.txt
#     (integrity of the unpacked file only; the decision rests on the SHA-256s).
BIN="$SRC_DIR/typesense-server"
[[ -f "$BIN" ]] || { echo "typesense-server not found in the archive" >&2; exit 1; }

RECORD="$WORK_DIR/records/$PKG_NAME.json"
URL="$(jq -r .url "$RECORD")"
ARCHIVE_SHA="$(jq -r .sha256 "$RECORD")"
FORMULA_URL="$(jq -r .officialChecksum "$RECIPE_DIR/sources.json")"
FORMULA_URL="${FORMULA_URL//\{version\}/$PKG_VERSION}"
FORMULA="$WORK_DIR/typesense-formula.rb"
curl -fsSL --retry 4 --retry-delay 3 --retry-all-errors --connect-timeout 30 -o "$FORMULA" "$FORMULA_URL"

FORMULA_VERSION="$(awk '$1 == "version" { gsub(/"/, "", $2); print $2; exit }' "$FORMULA")"
if [[ "$FORMULA_VERSION" != "$PKG_VERSION" ]]; then
  echo "the Homebrew formula is for version '$FORMULA_VERSION', expected $PKG_VERSION ($FORMULA_URL)" >&2; exit 1
fi
# The sha256 line that directly follows `url "<our exact url>"`.
EXPECTED="$(awk -v u="\"$URL\"" '
  $1 == "url" { want = ($2 == u); next }
  want && $1 == "sha256" { gsub(/"/, "", $2); print $2; exit }
' "$FORMULA")"
if [[ ! "$EXPECTED" =~ ^[0-9a-f]{64}$ ]]; then
  echo "no SHA-256 for $URL in $FORMULA_URL" >&2; exit 1
fi
if [[ "$EXPECTED" != "$ARCHIVE_SHA" ]]; then
  echo "typesense archive SHA-256 mismatch: official Homebrew formula $EXPECTED, actual $ARCHIVE_SHA" >&2; exit 1
fi
echo "typesense: archive matches the SHA-256 in the official Homebrew formula" >&2

MD5_FILE="$SRC_DIR/typesense-server.md5.txt"
[[ -f "$MD5_FILE" ]] || { echo "typesense-server.md5.txt not found in the archive" >&2; exit 1; }
if [[ "$(tr -d ' \r\n' <"$MD5_FILE")" != "$(md5 -q "$BIN")" ]]; then
  echo "typesense-server does not match the MD5 in typesense-server.md5.txt" >&2; exit 1
fi

mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/typesense"
install -m 0755 "$BIN" "$STAGE_DIR/bin/typesense-server"
# The release archive has no license file; LICENSE.txt (GPL-3.0) is vendored from the
# upstream repository at the release tag. SOURCE says where the corresponding source is.
cp "$RECIPE_DIR/LICENSE.txt" "$STAGE_DIR/share/licenses/typesense/LICENSE.txt"
cat >"$STAGE_DIR/share/licenses/typesense/SOURCE" <<TXT
Typesense $PKG_VERSION is free software under the GNU General Public License v3.0
(LICENSE.txt). This package contains the unmodified official macOS arm64 binary
($URL).

The corresponding source code is the upstream release tag v$PKG_VERSION:
  https://github.com/typesense/typesense/tree/v$PKG_VERSION
  https://github.com/typesense/typesense/archive/refs/tags/v$PKG_VERSION.tar.gz
TXT
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://github.com/typesense/typesense",
  "officialChecksum": "$FORMULA_URL",
  "usage": "TYPESENSE_API_KEY=<key> bin/typesense-server --data-dir <dir> --api-address 127.0.0.1 --api-port 8108 --peering-address 127.0.0.1 --peering-port 8107"
}
JSON
