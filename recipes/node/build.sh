#!/usr/bin/env bash
set -euo pipefail
# Node.js: the official macOS arm64 release (node-v<ver>-darwin-arm64.tar.gz from nodejs.org),
# repackaged without modifying any file. npm, npx and (up to Node.js 24) Corepack come with it.
#
# Verification, in addition to the pinned SHA-256 that fetch-source.sh has already checked
# (and the unsigned SHASUMS256.txt it compares as "checksumFile"):
#  1. SHASUMS256.txt is downloaded again with its detached signature SHASUMS256.txt.sig and
#     checked with gpgv against keys/upstream/node.asc only: the primary keys of the Node.js
#     releasers listed as active in github.com/nodejs/release-keys (sources.json fields
#     "checksumSignature" and "checksumKeyring", read only by this script);
#  2. the signed file must list exactly one line for node-v<ver>-darwin-arm64.tar.gz, and its
#     SHA-256 must equal the archive's (records/node.json, i.e. the pinned one);
#  3. every Mach-O file (only bin/node) must carry a valid Developer ID signature from the
#     Node.js Foundation (Team HX7739G8FX); package.sh leaves such signatures untouched.
NODE_TEAM_ID="HX7739G8FX"
S="$SRC_DIR"
[[ -x "$S/bin/node" ]] || { echo "bin/node not found in the archive" >&2; exit 1; }

RECORD="$WORK_DIR/records/$PKG_NAME.json"
ARCHIVE_SHA="$(jq -r .sha256 "$RECORD")"
ARCHIVE_NAME="$(basename "$(jq -r .url "$RECORD")")"
[[ "$ARCHIVE_NAME" == "node-v$PKG_VERSION-darwin-arm64.tar.gz" ]] \
  || { echo "unexpected archive name $ARCHIVE_NAME" >&2; exit 1; }

expand() { local t="$1"; printf '%s' "${t//\{version\}/$PKG_VERSION}"; }
SUMS_URL="$(expand "$(jq -r .checksumFile "$RECIPE_DIR/sources.json")")"
SIG_URL="$(expand "$(jq -r .checksumSignature "$RECIPE_DIR/sources.json")")"
KEYRING="$RECIPE_DIR/../../keys/upstream/$(jq -r .checksumKeyring "$RECIPE_DIR/sources.json").asc"
[[ -f "$KEYRING" ]] || { echo "missing keyring $KEYRING" >&2; exit 1; }
SUMS="$WORK_DIR/SHASUMS256.txt"
fetch() { curl -fsSL --retry 4 --retry-delay 3 --retry-all-errors --connect-timeout 30 -o "$2" "$1"; }
rm -f "$SUMS" "$SUMS.sig"
fetch "$SUMS_URL" "$SUMS"
fetch "$SIG_URL" "$SUMS.sig"

# Short path: gpg refuses socket paths longer than ~104 bytes.
GPG_TMP="$(mktemp -d /tmp/burox-gpg.XXXXXX)"
trap 'rm -rf "$GPG_TMP"' EXIT
chmod 700 "$GPG_TMP"
GNUPGHOME="$GPG_TMP" gpg --batch --quiet --dearmor <"$KEYRING" >"$GPG_TMP/ring.gpg"
STATUS="$(GNUPGHOME="$GPG_TMP" gpgv --keyring "$GPG_TMP/ring.gpg" --status-fd 1 "$SUMS.sig" "$SUMS" 2>/dev/null || true)"
if grep -q '^\[GNUPG:\] GOODSIG ' <<<"$STATUS"; then
  :
elif grep -q '^\[GNUPG:\] EXPKEYSIG ' <<<"$STATUS" && grep -q '^\[GNUPG:\] VALIDSIG ' <<<"$STATUS"; then
  # Same rule as fetch-source.sh: a key that expired later is fine for a signature made before.
  SIG_TS="$(awk '$2 == "VALIDSIG" {print $5; exit}' <<<"$STATUS")"
  KEY_EXP="$(awk '$2 == "KEYEXPIRED" {print $3; exit}' <<<"$STATUS")"
  if [[ -z "$SIG_TS" || -z "$KEY_EXP" || "$SIG_TS" -ge "$KEY_EXP" ]]; then
    echo "SHASUMS256.txt was signed after the signing key expired ($SIG_URL)" >&2; exit 1
  fi
else
  printf '%s\n' "$STATUS" >&2
  echo "node $PKG_VERSION: GPG signature of SHASUMS256.txt does not verify against keys/upstream/$(basename "$KEYRING") ($SIG_URL)" >&2
  exit 1
fi
SIGNER="$(awk '$2 == "VALIDSIG" {print $NF; exit}' <<<"$STATUS")"
[[ "$SIGNER" =~ ^[0-9A-F]{40}$ ]] || { echo "no signer fingerprint in the gpgv status" >&2; exit 1; }
echo "node $PKG_VERSION: SHASUMS256.txt signed by $SIGNER" >&2

LINES="$(awk -v f="$ARCHIVE_NAME" '$2 == f' "$SUMS")"
[[ "$(grep -c . <<<"$LINES")" == "1" ]] || { echo "expected one line for $ARCHIVE_NAME in SHASUMS256.txt" >&2; exit 1; }
EXPECTED="$(awk '{print $1}' <<<"$LINES")"
[[ "$EXPECTED" =~ ^[0-9a-f]{64}$ ]] || { echo "malformed SHA-256 for $ARCHIVE_NAME in SHASUMS256.txt" >&2; exit 1; }
if [[ "$EXPECTED" != "$ARCHIVE_SHA" ]]; then
  echo "node archive SHA-256 mismatch: signed SHASUMS256.txt $EXPECTED, actual $ARCHIVE_SHA" >&2; exit 1
fi
echo "node $PKG_VERSION: archive matches the signed SHASUMS256.txt" >&2

# The official layout, unchanged: bin/ (node and the npm, npx and corepack links), include/node
# (headers for native addons), lib/node_modules (npm, Corepack), share/ (man page, debugger helpers).
mkdir -p "$STAGE_DIR/share/licenses/node"
for d in bin include lib share; do
  [[ -d "$S/$d" ]] && cp -RP "$S/$d" "$STAGE_DIR/"
done
cp "$S/LICENSE" "$STAGE_DIR/share/licenses/node/LICENSE"

# Every Mach-O must be the Node.js Foundation's, untouched.
COUNT=0
while IFS= read -r -d '' f; do
  file -b "$f" | grep -q '^Mach-O' || continue
  codesign --verify --strict "$f"
  info="$(codesign -dv --verbose=2 "$f" 2>&1)"
  if ! grep -q "^TeamIdentifier=$NODE_TEAM_ID\$" <<<"$info" \
     || ! grep -q "^Authority=Developer ID Application: Node.js Foundation ($NODE_TEAM_ID)\$" <<<"$info"; then
    printf '%s\n' "$info" >&2
    echo "${f#"$STAGE_DIR"/} is not signed by the Node.js Foundation's Developer ID ($NODE_TEAM_ID)" >&2; exit 1
  fi
  COUNT=$((COUNT + 1))
done < <(find "$STAGE_DIR" -type f -print0)
[[ "$COUNT" -ge 1 ]] || { echo "no Mach-O file found" >&2; exit 1; }
echo "node: $COUNT Mach-O file(s), all with the Node.js Foundation's Developer ID signature (Team $NODE_TEAM_ID)" >&2

NPM_VERSION="$(jq -r .version "$STAGE_DIR/lib/node_modules/npm/package.json")"
COREPACK=false
[[ -f "$STAGE_DIR/lib/node_modules/corepack/package.json" ]] && COREPACK=true
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://nodejs.org/dist/v$PKG_VERSION/",
  "signedBy": "Developer ID Application: Node.js Foundation ($NODE_TEAM_ID)",
  "checksumSigner": "$SIGNER",
  "npm": "$NPM_VERSION",
  "corepack": $COREPACK,
  "usage": "bin/node <script>; npm: bin/node lib/node_modules/npm/bin/npm-cli.js; npx: bin/node lib/node_modules/npm/bin/npx-cli.js"
}
JSON
