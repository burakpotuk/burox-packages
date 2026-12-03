#!/usr/bin/env bash
set -euo pipefail
# FrankenPHP: PHP app server built on Caddy (MIT), the official static macOS arm64 build
# (frankenphp-mac-arm64 from github.com/php/frankenphp), repackaged for Burox's Laravel Octane
# sites (Burox ADR-132). One file: bin/frankenphp, with its own embedded PHP (ZTS).
#
# Verification, in addition to the pinned SHA-256 that fetch-source.sh has already checked
# (add-version.sh pins only after the GitHub release asset digest matches):
#  1. the binary's Sigstore build provenance (`gh attestation verify`): made by php/frankenphp's own
#     workflow (sources.json "attestation": repo + signerWorkflow) on a GitHub-hosted runner. Needs
#     the gh CLI and a token (GH_TOKEN in CI); without them the build stops, nothing is skipped;
#  2. the binary reports the expected FrankenPHP version (`frankenphp version`).
#
# Upstream rebuilds the newest release's binaries every night (static.yaml, cron 00:00 UTC) until the
# next release: a pin of the newest release stops matching the next day. Pin a release whose binaries
# no longer change (a newer release exists), or re-pin with a new revision.
#
# The only change: the binary carries an unused LC_RPATH /usr/local/lib (it links nothing through
# @rpath). It is removed so nothing could ever be loaded from there, then the binary is signed ad hoc
# again (upstream's signature is the Go linker's ad-hoc one; there is no Developer ID to keep).
S="$SRC_DIR/frankenphp"
[[ -f "$S" && ! -L "$S" ]] || { echo "frankenphp not found in the download" >&2; exit 1; }
file -b "$S" | grep -q '^Mach-O 64-bit executable arm64' || { file "$S" >&2; echo "frankenphp is not an arm64 executable" >&2; exit 1; }

# --- 1. build provenance ------------------------------------------------------------------
ATT_REPO="$(jq -r '.attestation.repo // empty' "$RECIPE_DIR/sources.json")"
ATT_WORKFLOW="$(jq -r '.attestation.signerWorkflow // empty' "$RECIPE_DIR/sources.json")"
[[ -n "$ATT_REPO" && -n "$ATT_WORKFLOW" ]] || { echo "sources.json: attestation.repo and .signerWorkflow are required" >&2; exit 1; }
command -v gh >/dev/null 2>&1 || { echo "the gh CLI is required to verify FrankenPHP's build provenance" >&2; exit 1; }
ATT_JSON="$WORK_DIR/attestation.json"
if ! gh attestation verify "$S" --repo "$ATT_REPO" --signer-workflow "$ATT_WORKFLOW" \
     --deny-self-hosted-runners --format json >"$ATT_JSON"; then
  echo "frankenphp $PKG_VERSION: build provenance does not verify ($ATT_REPO, $ATT_WORKFLOW)" >&2
  exit 1
fi
CERT_REPO="$(jq -r '.[0].verificationResult.signature.certificate.githubWorkflowRepository // empty' "$ATT_JSON")"
RUNNER="$(jq -r '.[0].verificationResult.signature.certificate.runnerEnvironment // empty' "$ATT_JSON")"
RUN_URL="$(jq -r '.[0].verificationResult.signature.certificate.runInvocationURI // empty' "$ATT_JSON")"
[[ "$CERT_REPO" == "$ATT_REPO" && "$RUNNER" == "github-hosted" ]] \
  || { echo "unexpected attestation (repository '$CERT_REPO', runner '$RUNNER')" >&2; exit 1; }
echo "frankenphp $PKG_VERSION: build provenance verified ($ATT_WORKFLOW, $RUN_URL)" >&2

# --- 2. version and what is inside --------------------------------------------------------
mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/share/licenses/frankenphp"
BIN="$STAGE_DIR/bin/frankenphp"
install -m 0755 "$S" "$BIN"
run() { env -i HOME="$WORK_DIR" PATH=/usr/bin:/bin PHP_INI_SCAN_DIR= "$BIN" "$@"; }
VERSION_LINE="$(run version)"
[[ "$VERSION_LINE" == "FrankenPHP v$PKG_VERSION PHP "* ]] \
  || { echo "unexpected version: $VERSION_LINE (expected FrankenPHP v$PKG_VERSION)" >&2; exit 1; }
EMBEDDED_PHP="$(sed -E 's/^FrankenPHP v[^ ]+ PHP ([0-9]+\.[0-9]+\.[0-9]+).*/\1/' <<<"$VERSION_LINE")"
CADDY_VERSION="$(sed -E 's/.* Caddy (v[0-9]+\.[0-9]+\.[0-9]+).*/\1/' <<<"$VERSION_LINE")"
[[ "$EMBEDDED_PHP" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$CADDY_VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] \
  || { echo "could not read the PHP and Caddy versions from: $VERSION_LINE" >&2; exit 1; }
run php-cli -v | grep -q "^PHP $EMBEDDED_PHP (cli).*ZTS" || { echo "embedded PHP is not $EMBEDDED_PHP (ZTS)" >&2; exit 1; }
EXTENSIONS="$(run php-cli -m | awk '/^\[Zend Modules\]/ {exit} /^[A-Za-z]/ {print tolower($0)}' | sort -u | jq -Rsc 'split("\n") | map(select(length > 0))')"
INI_PATH="$(run php-cli --ini | awk -F': *' '/^Configuration File \(php.ini\) Path/ {gsub(/"/, "", $2); print $2}')"
run build-info >"$STAGE_DIR/share/licenses/frankenphp/BUILD-INFO.txt"

# --- 3. the unused rpath ------------------------------------------------------------------
RPATHS="$(otool -l "$BIN" | awk '$1 == "cmd" && $2 == "LC_RPATH" {getline; getline; print $2}')"
if otool -L "$BIN" | tail -n +2 | awk '{print $1}' | grep -q '^@rpath/'; then
  echo "frankenphp links a library through @rpath; review before removing its LC_RPATH" >&2; exit 1
fi
while IFS= read -r rp; do
  [[ -n "$rp" ]] || continue
  [[ "$rp" == "/usr/local/lib" ]] || { echo "unexpected LC_RPATH $rp" >&2; exit 1; }
  install_name_tool -delete_rpath "$rp" "$BIN" 2>/dev/null
  echo "frankenphp: removed the unused LC_RPATH $rp" >&2
done <<<"$RPATHS"
codesign --force --sign - --timestamp=none "$BIN"
[[ "$(run version)" == "$VERSION_LINE" ]] || { echo "frankenphp does not run after the rpath change" >&2; exit 1; }

# --- 4. licenses and metadata ---------------------------------------------------------------
LIC_SRC="$RECIPE_DIR/licenses/$PKG_VERSION"
for f in LICENSE PHP-LICENSE CADDY-LICENSE THIRD-PARTY.md; do
  [[ -f "$LIC_SRC/$f" ]] || { echo "missing $LIC_SRC/$f (copy it from the v$PKG_VERSION tags)" >&2; exit 1; }
  cp "$LIC_SRC/$f" "$STAGE_DIR/share/licenses/frankenphp/$f"
done

jq -n --arg upstream "https://github.com/php/frankenphp/releases/tag/v$PKG_VERSION" \
      --arg php "$EMBEDDED_PHP" --arg caddy "$CADDY_VERSION" --argjson extensions "$EXTENSIONS" \
      --arg ini "$INI_PATH" --arg provenance "$RUN_URL" \
  '{
     upstream: $upstream,
     php: $php,
     phpThreadSafe: true,
     phpExtensions: $extensions,
     caddy: $caddy,
     compiledIniPath: $ini,
     provenance: $provenance,
     license: "MIT (FrankenPHP); PHP BSD-3-Clause, Caddy Apache-2.0, statically linked libraries in share/licenses/frankenphp/THIRD-PARTY.md",
     usage: "PHPRC=<dir with php.ini> PHP_INI_SCAN_DIR= bin/frankenphp run --config <Caddyfile> --adapter caddyfile"
   }' >"$WORK_DIR/meta.json"
