#!/usr/bin/env bash
set -euo pipefail
# MongoDB Community Server: the official macOS arm64 release (mongodb-macos-arm64-<ver>.tgz
# from fastdl.mongodb.org), repackaged without modifying any file. Only bin/mongod is taken:
# Burox runs a single server (no mongos), and install_compass is a Python helper script.
#
# Verification, in addition to what fetch-source.sh has already checked (the pinned SHA-256,
# the GPG signature <archive>.sig against keys/upstream/mongodb.asc only, and the official
# <archive>.sha256):
#  1. the archive is the one for this version and Apple Silicon;
#  2. mongod reports this version and carries a valid Developer ID signature from
#     MongoDB, Inc. (Team 4XWMY46275); package.sh leaves such signatures untouched.
#
# License: Server Side Public License v1 (LICENSE-Community.txt). The license files, the
# third-party notices and a SOURCE note (where the corresponding source is, SSPL §6(d)) go to
# share/licenses/mongodb/.
MONGODB_TEAM_ID="4XWMY46275"
S="$SRC_DIR"
BIN="$S/bin/mongod"
[[ -f "$BIN" ]] || { echo "bin/mongod not found in the archive" >&2; exit 1; }

RECORD="$WORK_DIR/records/$PKG_NAME.json"
URL="$(jq -r .url "$RECORD")"
ARCHIVE_NAME="$(basename "$URL")"
[[ "$ARCHIVE_NAME" == "mongodb-macos-arm64-$PKG_VERSION.tgz" ]] \
  || { echo "unexpected archive name $ARCHIVE_NAME" >&2; exit 1; }

codesign --verify --strict "$BIN"
INFO="$(codesign -dv --verbose=2 "$BIN" 2>&1)"
if ! grep -q "^TeamIdentifier=$MONGODB_TEAM_ID\$" <<<"$INFO" \
   || ! grep -q "^Authority=Developer ID Application: MongoDB, Inc. ($MONGODB_TEAM_ID)\$" <<<"$INFO"; then
  printf '%s\n' "$INFO" >&2
  echo "bin/mongod is not signed by MongoDB, Inc.'s Developer ID ($MONGODB_TEAM_ID)" >&2; exit 1
fi
echo "mongodb: bin/mongod has MongoDB, Inc.'s Developer ID signature (Team $MONGODB_TEAM_ID)" >&2

VERSION_OUT="$(env -i HOME="$WORK_DIR" PATH=/usr/bin:/bin "$BIN" --version)"
grep -q "^db version v$PKG_VERSION\$" <<<"$VERSION_OUT" \
  || { printf '%s\n' "$VERSION_OUT" >&2; echo "mongod does not report version $PKG_VERSION" >&2; exit 1; }
GIT_VERSION="$(sed -n 's/.*"gitVersion": "\([0-9a-f]\{40\}\)".*/\1/p' <<<"$VERSION_OUT" | head -n1)"
[[ "$GIT_VERSION" =~ ^[0-9a-f]{40}$ ]] || { echo "no gitVersion in mongod --version" >&2; exit 1; }

mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/mongodb"
cp -p "$BIN" "$STAGE_DIR/bin/mongod"
for f in LICENSE-Community.txt MPL-2 THIRD-PARTY-NOTICES README; do
  [[ -f "$S/$f" ]] || { echo "$f not found in the archive" >&2; exit 1; }
  cp "$S/$f" "$STAGE_DIR/share/licenses/mongodb/$f"
done
cat >"$STAGE_DIR/share/licenses/mongodb/SOURCE" <<TXT
MongoDB Community Server $PKG_VERSION is licensed under the Server Side Public License,
version 1 (LICENSE-Community.txt). This package contains the unmodified official macOS arm64
build of mongod ($URL), signed by MongoDB, Inc. (Developer ID, Team $MONGODB_TEAM_ID).

The corresponding source code is the upstream release tag r$PKG_VERSION. MongoDB mirrors its
repository to GitHub: the tag's commit records the revision this build reports
(\`mongod --version\`: gitVersion $GIT_VERSION) as "GitOrigin-RevId: $GIT_VERSION".
  https://github.com/mongodb/mongo/tree/r$PKG_VERSION
  https://github.com/mongodb/mongo/archive/refs/tags/r$PKG_VERSION.tar.gz
TXT
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://www.mongodb.com/try/download/community",
  "license": "SSPL-1.0",
  "signedBy": "Developer ID Application: MongoDB, Inc. ($MONGODB_TEAM_ID)",
  "gitVersion": "$GIT_VERSION",
  "usage": "bin/mongod --config <mongod.conf> (net.bindIp 127.0.0.1, security.authorization enabled)"
}
JSON
