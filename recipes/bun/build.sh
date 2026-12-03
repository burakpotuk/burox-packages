#!/usr/bin/env bash
set -euo pipefail
# Bun: the official macOS arm64 release (bun-darwin-aarch64.zip from github.com/oven-sh/bun),
# repackaged without modifying the binary. One file: bin/bun; bin/bunx is a link to it, as
# Bun's own installer makes (bun runs as "bun x" when called as bunx).
#
# Verification, in addition to the pinned SHA-256 that fetch-source.sh has already checked
# (and the unsigned SHASUMS256.txt it compares as "checksumFile"):
#  1. SHASUMS256.txt.asc (the same list, clear-signed) is downloaded and checked with gpgv
#     against keys/upstream/bun.asc only: Bun's release key "Robobun <robobun@oven.sh>",
#     F3DCC08A8572C0749B3E18888EAB4D40A7B22B59, as Bun's official Docker images check it
#     (sources.json fields "checksumSignature" and "checksumKeyring", read only by this script);
#  2. in the text gpgv says is signed, there must be exactly one line for
#     bun-darwin-aarch64.zip, and its SHA-256 must equal the archive's (records/bun.json,
#     i.e. the pinned one);
#  3. the only Mach-O file (bin/bun) must carry a valid Developer ID signature from Bun's
#     publisher (Team 7FRXF46ZSN); package.sh leaves such signatures untouched.
BUN_TEAM_ID="7FRXF46ZSN"
BUN_AUTHORITY="Developer ID Application: Jarred Sumner ($BUN_TEAM_ID)"
BUN_SIGNER="F3DCC08A8572C0749B3E18888EAB4D40A7B22B59"
S="$SRC_DIR"
[[ -f "$S/bun" && ! -L "$S/bun" ]] || { echo "bun not found in the archive" >&2; exit 1; }
EXTRA="$(find "$S" -mindepth 1 ! -name bun -print | head -n5)"
[[ -z "$EXTRA" ]] || { printf '%s\n' "$EXTRA" >&2; echo "the archive holds more than bun" >&2; exit 1; }

RECORD="$WORK_DIR/records/$PKG_NAME.json"
ARCHIVE_SHA="$(jq -r .sha256 "$RECORD")"
ARCHIVE_NAME="$(basename "$(jq -r .url "$RECORD")")"
[[ "$ARCHIVE_NAME" == "bun-darwin-aarch64.zip" ]] || { echo "unexpected archive name $ARCHIVE_NAME" >&2; exit 1; }

expand() { local t="$1"; printf '%s' "${t//\{version\}/$PKG_VERSION}"; }
SIG_URL="$(expand "$(jq -r .checksumSignature "$RECIPE_DIR/sources.json")")"
KEYRING="$RECIPE_DIR/../../keys/upstream/$(jq -r .checksumKeyring "$RECIPE_DIR/sources.json").asc"
[[ -f "$KEYRING" ]] || { echo "missing keyring $KEYRING" >&2; exit 1; }
SIGNED="$WORK_DIR/SHASUMS256.txt.asc"
rm -f "$SIGNED"
curl -fsSL --retry 4 --retry-delay 3 --retry-all-errors --connect-timeout 30 -o "$SIGNED" "$SIG_URL"

# Short path: gpg refuses socket paths longer than ~104 bytes.
GPG_TMP="$(mktemp -d /tmp/burox-gpg.XXXXXX)"
trap 'rm -rf "$GPG_TMP"' EXIT
chmod 700 "$GPG_TMP"
GNUPGHOME="$GPG_TMP" gpg --batch --quiet --dearmor <"$KEYRING" >"$GPG_TMP/ring.gpg"
# The status goes to its own descriptor, the signed text to a file: only what gpgv verified is read below.
VERIFIED="$GPG_TMP/verified.txt"
GNUPGHOME="$GPG_TMP" gpgv --keyring "$GPG_TMP/ring.gpg" --status-fd 3 --output - "$SIGNED" \
  3>"$GPG_TMP/status" >"$VERIFIED" 2>/dev/null || true
STATUS="$(cat "$GPG_TMP/status")"
if ! grep -q '^\[GNUPG:\] GOODSIG ' <<<"$STATUS"; then
  printf '%s\n' "$STATUS" >&2
  echo "bun $PKG_VERSION: GPG signature of SHASUMS256.txt.asc does not verify against keys/upstream/$(basename "$KEYRING") ($SIG_URL)" >&2
  exit 1
fi
SIGNER="$(awk '$2 == "VALIDSIG" {print $NF; exit}' <<<"$STATUS")"
[[ "$SIGNER" == "$BUN_SIGNER" ]] || { echo "SHASUMS256.txt.asc signed by $SIGNER, expected $BUN_SIGNER" >&2; exit 1; }
echo "bun $PKG_VERSION: SHASUMS256.txt.asc signed by $SIGNER" >&2

LINES="$(awk -v f="$ARCHIVE_NAME" '$2 == f' "$VERIFIED")"
[[ "$(grep -c . <<<"$LINES")" == "1" ]] || { echo "expected one line for $ARCHIVE_NAME in the signed list" >&2; exit 1; }
EXPECTED="$(awk '{print $1}' <<<"$LINES")"
[[ "$EXPECTED" =~ ^[0-9a-f]{64}$ ]] || { echo "malformed SHA-256 for $ARCHIVE_NAME in the signed list" >&2; exit 1; }
if [[ "$EXPECTED" != "$ARCHIVE_SHA" ]]; then
  echo "bun archive SHA-256 mismatch: signed list $EXPECTED, actual $ARCHIVE_SHA" >&2; exit 1
fi
echo "bun $PKG_VERSION: archive matches the signed SHASUMS256.txt.asc" >&2

# Bun's publisher signed the binary (Hardened Runtime, JIT entitlements); it stays untouched.
file -b "$S/bun" | grep -q '^Mach-O 64-bit executable arm64' || { file "$S/bun" >&2; echo "bun is not an arm64 executable" >&2; exit 1; }
codesign --verify --strict "$S/bun"
INFO="$(codesign -dv --verbose=2 "$S/bun" 2>&1)"
if ! grep -q "^TeamIdentifier=$BUN_TEAM_ID\$" <<<"$INFO" || ! grep -qF "Authority=$BUN_AUTHORITY" <<<"$INFO"; then
  printf '%s\n' "$INFO" >&2
  echo "bun is not signed by Bun's Developer ID ($BUN_TEAM_ID)" >&2; exit 1
fi
echo "bun: valid Developer ID signature ($BUN_AUTHORITY)" >&2

# The release archive has no license file. LICENSE.md is vendored from the upstream repository at
# the release's tag (recipes/bun/licenses/<version>/LICENSE.md): Bun itself is MIT; it lists the
# statically linked libraries and how to relink JavaScriptCore (LGPL-2).
LICENSE="$RECIPE_DIR/licenses/$PKG_VERSION/LICENSE.md"
[[ -f "$LICENSE" ]] || { echo "missing $LICENSE (copy LICENSE.md from the bun-v$PKG_VERSION tag)" >&2; exit 1; }
mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/bun"
install -m 0755 "$S/bun" "$STAGE_DIR/bin/bun"
ln -s bun "$STAGE_DIR/bin/bunx"
cp "$LICENSE" "$STAGE_DIR/share/licenses/bun/LICENSE.md"

cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://github.com/oven-sh/bun/releases/tag/bun-v$PKG_VERSION",
  "signedBy": "$BUN_AUTHORITY",
  "checksumSigner": "$SIGNER",
  "license": "MIT (Bun); statically linked libraries in share/licenses/bun/LICENSE.md",
  "usage": "bin/bun <command>; bunx: bin/bun x <package> (or the bin/bunx link)"
}
JSON
