#!/usr/bin/env bash
set -euo pipefail
# Sign a built package with Developer ID (Burox prompt 31, docs/SIGNING.md).
#
#   sign-package.sh <package> <version>
#
# Unpacks out/<archive>.tar.xz, signs every Mach-O file with Hardened Runtime and
# a secure timestamp (entitlements from recipes/<package>/entitlements.txt),
# checks each against the team, packs the archive again the same way
# package.sh does, and writes the new sha256/size and "signedBy" (the Team ID)
# into the sidecar. The smoke test has to run again on the signed archive
# (smoke-package.sh), so the old marker is removed.
#
# Env: SIGNING_IDENTITY (e.g. "Developer ID Application"), SIGNING_TEAM (Team ID).
# Runs only our scripts and codesign: the signing key never meets third-party code.

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
require_cmd codesign jq tar xz file

PKG="${1:?package}"
VERSION="${2:?version}"
IDENTITY="${SIGNING_IDENTITY:?SIGNING_IDENTITY}"
TEAM="${SIGNING_TEAM:?SIGNING_TEAM}"
[[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || die "SIGNING_TEAM is not a Team ID"
PUBVER="$(published_version "$PKG" "$VERSION")"
BASE="$(archive_basename "$PKG" "$PUBVER")"
ARCHIVE="$OUT_DIR/$BASE.tar.xz"
SIDECAR="$OUT_DIR/$BASE.package.json"
[[ -f "$ARCHIVE" && -f "$SIDECAR" ]] || die "missing build output for $BASE"
[[ "$(sha256_file "$ARCHIVE")" == "$(jq -r .sha256 "$SIDECAR")" ]] || die "archive does not match its sidecar"

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE:?}"' EXIT
tar -xf "$ARCHIVE" -C "$STAGE"

# "<glob> <plist>" per line: which files get which entitlements (PHP: JIT and its own extensions).
ENTITLEMENTS_LIST="$ROOT_DIR/recipes/$PKG/entitlements.txt"
entitlements_for() {
  local relative="$1" pattern plist
  [[ -f "$ENTITLEMENTS_LIST" ]] || return 0
  while read -r pattern plist; do
    [[ -z "$pattern" || "$pattern" == \#* ]] && continue
    # shellcheck disable=SC2053 # the pattern is a glob on purpose
    if [[ "$relative" == $pattern ]]; then
      printf '%s' "$ROOT_DIR/recipes/$PKG/$plist"
      return 0
    fi
  done <"$ENTITLEMENTS_LIST"
}

REQUIREMENT="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\""
SIGNED=0
while IFS= read -r -d '' f; do
  [[ "$(file -b "$f")" == Mach-O* ]] || continue
  relative="${f#"$STAGE"/}"
  args=(--force --options runtime --timestamp --sign "$IDENTITY")
  plist="$(entitlements_for "$relative")"
  if [[ -n "$plist" ]]; then
    [[ -f "$plist" ]] || die "entitlements file missing: $plist"
    args+=(--entitlements "$plist")
  fi
  codesign "${args[@]}" "$f"
  codesign --verify --strict -R="$REQUIREMENT" "$f" || die "$relative: signature does not verify"
  SIGNED=$((SIGNED + 1))
done < <(find "$STAGE" -type f -print0)
log "signed $SIGNED Mach-O file(s) for team $TEAM"

# Same entries, owner and compression as package.sh.
ENTRIES=()
for e in PACKAGE.json bin sbin lib include share etc-default; do
  [[ -e "$STAGE/$e" ]] && ENTRIES+=("$e")
done
TAR_OPTS=(--uid 0 --gid 0 --uname root --gname wheel --no-mac-metadata --no-xattrs --no-acls --no-fflags)
COPYFILE_DISABLE=1 tar -C "$STAGE" "${TAR_OPTS[@]}" -cf - "${ENTRIES[@]}" \
  | xz --lzma2=preset=9,dict=128MiB -T0 -c >"$ARCHIVE.signed"
mv "$ARCHIVE.signed" "$ARCHIVE"

SHA="$(sha256_file "$ARCHIVE")"
SIZE="$(file_size "$ARCHIVE")"
printf '%s  %s\n' "$SHA" "$BASE.tar.xz" >"$ARCHIVE.sha256"
jq --arg sha "$SHA" --argjson size "$SIZE" --arg team "$TEAM" '.sha256 = $sha | .size = $size | .signedBy = $team' \
  "$SIDECAR" >"$SIDECAR.new"
mv "$SIDECAR.new" "$SIDECAR"
rm -f "$OUT_DIR/$BASE.smoke-passed"
log "signed package: $ARCHIVE ($SIZE bytes, sha256 $SHA)"
