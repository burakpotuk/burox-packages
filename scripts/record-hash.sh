#!/usr/bin/env bash
set -euo pipefail
# Record the hash of a package this run published, for the manifest job.
#
#   record-hash.sh <package> <version> <out-dir>
#
# Writes <out-dir>/<archive>.hash.json: {name, channel, version, arch, sha256,
# size}, computed from the archive itself (and checked against its sidecar).
# make-manifest.py --fresh signs a new or changed package only when its hash is
# in such a record from the same run (Burox security audit F-13).

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
require_cmd jq

PKG="${1:?package}"
VERSION="${2:?version}"
DEST="${3:?out-dir}"
PUBVER="$(published_version "$PKG" "$VERSION")"
BASE="$(archive_basename "$PKG" "$PUBVER")"
ARCHIVE="$OUT_DIR/$BASE.tar.xz"
SIDECAR="$OUT_DIR/$BASE.package.json"
[[ -f "$ARCHIVE" && -f "$SIDECAR" ]] || die "missing build output for $BASE"

SHA="$(sha256_file "$ARCHIVE")"
SIZE="$(file_size "$ARCHIVE")"
[[ "$SHA" == "$(jq -r .sha256 "$SIDECAR")" ]] || die "$BASE: archive does not match its sidecar (sha256)"
[[ "$SIZE" == "$(jq -r .size "$SIDECAR")" ]] || die "$BASE: archive does not match its sidecar (size)"

mkdir -p "$DEST"
jq --arg sha "$SHA" --argjson size "$SIZE" \
  '{name, channel, version, arch, sha256: $sha, size: $size}' "$SIDECAR" >"$DEST/$BASE.hash.json"
log "recorded $BASE: sha256 $SHA, $SIZE bytes"
