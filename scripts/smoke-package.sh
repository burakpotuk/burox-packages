#!/usr/bin/env bash
set -euo pipefail
# Smoke-test a packed archive: smoke-package.sh <package> <version>
# The same test build-package.sh runs, on out/<archive>.tar.xz as it is now
# (after sign-package.sh). Writes the marker publish-release.sh requires.

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

PKG="${1:?package}"
VERSION="${2:?version}"
PUBVER="$(published_version "$PKG" "$VERSION")"
BASE="$(archive_basename "$PKG" "$PUBVER")"
ARCHIVE="$OUT_DIR/$BASE.tar.xz"
[[ -f "$ARCHIVE" ]] || die "missing $ARCHIVE"
rm -f "$OUT_DIR/$BASE.smoke-passed"

# Short path on purpose: unix socket paths are limited to 104 bytes.
SMOKE_ROOT="$(mktemp -d /tmp/burox-smoke.XXXXXX)"
trap 'rm -rf "${SMOKE_ROOT:?}"' EXIT
tar -xf "$ARCHIVE" -C "$SMOKE_ROOT"
bash "$ROOT_DIR/recipes/$PKG/smoke-test.sh" "$SMOKE_ROOT" || die "smoke test FAILED for $PKG $PUBVER"
date -u +%Y-%m-%dT%H:%M:%SZ >"$OUT_DIR/$BASE.smoke-passed"
log "smoke test passed for $PKG $PUBVER"
