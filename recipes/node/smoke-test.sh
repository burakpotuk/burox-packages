#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked Node.js package: smoke-test.sh <package-root>
# Runs it the way Burox's shims do: bin/node directly, npm and npx as bin/node + their
# lib/node_modules script, with the package's bin/ first in PATH. No network: HOME and the npm
# cache are temporary, the registry points at a closed port on 127.0.0.1, and npm runs --offline.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
NODE="$PKG/bin/node"
[[ -x "$NODE" ]] || smoke_fail "missing $NODE"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"
EXPECTED_NPM="$(jq -r .meta.npm "$PKG/PACKAGE.json")"
COREPACK="$(jq -r .meta.corepack "$PKG/PACKAGE.json")"

T="$(mktemp -d /tmp/bxs-node.XXXXXX)"
cleanup() { cd /; rm -rf "$T"; }
trap cleanup EXIT
mkdir -p "$T/home" "$T/project"
touch "$T/started"

# A clean environment like clean_env, plus what keeps npm off the network and out of ~/.npm.
run() {
  env -i HOME="$T/home" PATH="$PKG/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
    npm_config_cache="$T/npm-cache" npm_config_registry="http://127.0.0.1:9/" npm_config_offline=true \
    npm_config_update_notifier=false npm_config_fund=false npm_config_audit=false "$@"
}

V="$(run "$NODE" --version)"
[[ "$V" == "v$EXPECTED_VERSION" ]] || smoke_fail "node --version printed '$V', expected v$EXPECTED_VERSION"
smoke_ok "node --version is v$EXPECTED_VERSION"

cat >"$T/project/check.mjs" <<'JS'
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
const out = new URL('./out.json', import.meta.url);
writeFileSync(out, JSON.stringify({ sha: createHash('sha256').update('burox').digest('hex') }));
const sha = JSON.parse(readFileSync(out, 'utf8')).sha;
// Full ICU: Turkish case mapping and month names.
const lower = 'İSTANBUL'.toLocaleLowerCase('tr-TR');
const month = new Intl.DateTimeFormat('tr-TR', { month: 'long', timeZone: 'UTC' }).format(new Date(Date.UTC(2026, 11, 1)));
// A child process that finds the same node in PATH.
const child = execFileSync('node', ['-p', 'process.version']).toString().trim();
console.log([sha, lower, month, child, typeof WebAssembly.instantiate, process.arch].join(' '));
JS
R="$(cd "$T/project" && run "$NODE" check.mjs)"
assert_contains "$R" "$(printf burox | shasum -a 256 | awk '{print $1}')" "crypto and fs in an ES module"
assert_contains "$R" "istanbul Aralık" "full ICU (Turkish case mapping and month name)"
assert_contains "$R" "v$EXPECTED_VERSION function arm64" "child process, WebAssembly and arm64"

N="$(run "$NODE" "$PKG/lib/node_modules/npm/bin/npm-cli.js" --version)"
[[ "$N" == "$EXPECTED_NPM" ]] || smoke_fail "npm --version printed '$N', expected $EXPECTED_NPM"
smoke_ok "npm --version is $EXPECTED_NPM (through bin/node)"
N="$(run "$PKG/bin/npm" --version)"
[[ "$N" == "$EXPECTED_NPM" ]] || smoke_fail "bin/npm --version printed '$N'"
smoke_ok "bin/npm link works"
X="$(run "$NODE" "$PKG/lib/node_modules/npm/bin/npx-cli.js" --version)"
[[ "$X" == "$EXPECTED_NPM" ]] || smoke_fail "npx --version printed '$X', expected $EXPECTED_NPM"
smoke_ok "npx --version is $EXPECTED_NPM"

# npm run: a package script that calls node from PATH, offline.
(
  cd "$T/project"
  run "$NODE" "$PKG/lib/node_modules/npm/bin/npm-cli.js" init -y >/dev/null
  run "$NODE" "$PKG/lib/node_modules/npm/bin/npm-cli.js" pkg set 'scripts.hello=node -e "console.log(41 + 1)"'
)
R="$(cd "$T/project" && run "$NODE" "$PKG/lib/node_modules/npm/bin/npm-cli.js" run --silent hello)"
[[ "$R" == "42" ]] || smoke_fail "npm run printed '$R', expected 42"
smoke_ok "npm init, npm pkg set and npm run work offline"

if [[ "$COREPACK" == "true" ]]; then
  C="$(run "$NODE" "$PKG/lib/node_modules/corepack/dist/corepack.js" --version)"
  [[ "$C" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || smoke_fail "corepack --version printed '$C'"
  smoke_ok "corepack --version is $C"
else
  [[ ! -e "$PKG/bin/corepack" ]] || smoke_fail "bin/corepack exists although PACKAGE.json says no Corepack"
  smoke_ok "no Corepack in this Node.js line (as PACKAGE.json says)"
fi

# Nothing above wrote into the package (Burox keeps packages read-only; global npm installs go elsewhere).
CHANGED="$(find "$PKG" -newer "$T/started" -print | head -n5)"
[[ -z "$CHANGED" ]] || { printf '%s\n' "$CHANGED" >&2; smoke_fail "files in the package changed during the test"; }
smoke_ok "the package folder is unchanged"
