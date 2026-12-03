#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked Bun package: smoke-test.sh <package-root>
# Runs it the way Burox's bun and bunx shims do: bin/bun directly (bunx as "bun x"), with the
# package's bin/ first in PATH. No network: HOME and Bun's cache are temporary, the registry
# points at a closed port on 127.0.0.1, and the only dependency is a local file: package.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
BUN="$PKG/bin/bun"
[[ -x "$BUN" ]] || smoke_fail "missing $BUN"
[[ "$(readlink "$PKG/bin/bunx")" == "bun" ]] || smoke_fail "bin/bunx is not a link to bun"
[[ -f "$PKG/share/licenses/bun/LICENSE.md" ]] || smoke_fail "missing the license"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"

T="$(mktemp -d /tmp/bxs-bun.XXXXXX)"
cleanup() { cd /; rm -rf "$T"; }
trap cleanup EXIT
mkdir -p "$T/home" "$T/project/local-dep"
touch "$T/started"

run() {
  env -i HOME="$T/home" PATH="$PKG/bin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$T/" \
    BUN_INSTALL_CACHE_DIR="$T/cache" BUN_CONFIG_REGISTRY="http://127.0.0.1:9/" \
    NPM_CONFIG_REGISTRY="http://127.0.0.1:9/" DO_NOT_TRACK=1 "$@"
}

V="$(run "$BUN" --version)"
[[ "$V" == "$EXPECTED_VERSION" ]] || smoke_fail "bun --version printed '$V', expected $EXPECTED_VERSION"
smoke_ok "bun --version is $EXPECTED_VERSION"
V="$(run "$PKG/bin/bunx" --version)"
[[ "$V" == "$EXPECTED_VERSION" ]] || smoke_fail "bin/bunx --version printed '$V'"
smoke_ok "the bin/bunx link runs the same bun"

# A local dependency with a command, installed without the network.
cat >"$T/project/local-dep/package.json" <<'JSON'
{"name": "local-dep", "version": "1.0.0", "main": "index.js", "bin": {"hello-local": "cli.js"}}
JSON
printf '%s\n' 'module.exports = (name) => `hello ${name}`;' >"$T/project/local-dep/index.js"
printf '%s\n' '#!/usr/bin/env bun' 'console.log("cli " + process.argv.slice(2).join(","));' >"$T/project/local-dep/cli.js"
cat >"$T/project/package.json" <<'JSON'
{"name": "smoke", "private": true, "dependencies": {"local-dep": "file:./local-dep"},
 "scripts": {"build": "bun check.ts", "hello": "hello-local a b"}}
JSON
# TypeScript, a CommonJS dependency from an ES module, crypto, the file API, ICU (Bun uses macOS's
# libicucore), and a child process that finds the same bun in PATH.
cat >"$T/project/check.ts" <<'TS'
import greet from "local-dep";
import { createHash } from "node:crypto";
const name: string = "burox";
await Bun.write("out.json", JSON.stringify({ sha: createHash("sha256").update(name).digest("hex") }));
const sha = (await Bun.file("out.json").json()).sha;
const lower = "İSTANBUL".toLocaleLowerCase("tr-TR");
const month = new Intl.DateTimeFormat("tr-TR", { month: "long", timeZone: "UTC" }).format(new Date(Date.UTC(2026, 11, 1)));
const child = Bun.spawnSync(["bun", "--version"]).stdout.toString().trim();
console.log([greet("x"), sha, lower, month, child, process.arch].join(" "));
TS

R="$(cd "$T/project" && run "$BUN" install 2>&1)" || { printf '%s\n' "$R" >&2; smoke_fail "bun install failed"; }
[[ -f "$T/project/bun.lock" && -e "$T/project/node_modules/local-dep/package.json" ]] || smoke_fail "bun install wrote no bun.lock or node_modules"
smoke_ok "bun install of a local file: dependency works offline"
R="$(cd "$T/project" && run "$BUN" install --frozen-lockfile 2>&1)" || { printf '%s\n' "$R" >&2; smoke_fail "bun install --frozen-lockfile failed"; }
smoke_ok "bun install --frozen-lockfile (what Burox's setup step runs)"

R="$(cd "$T/project" && run "$BUN" run --silent build)"
assert_contains "$R" "hello x $(printf burox | shasum -a 256 | awk '{print $1}')" "TypeScript, the dependency, crypto and the file API"
assert_contains "$R" "istanbul Aralık" "ICU (Turkish case mapping and month name)"
assert_contains "$R" "$EXPECTED_VERSION arm64" "a child process finds the same bun in PATH, arm64"
R="$(cd "$T/project" && run "$BUN" run --silent hello)"
[[ "$R" == "cli a,b" ]] || smoke_fail "bun run hello printed '$R', expected 'cli a,b'"
smoke_ok "bun run finds the dependency's command"
R="$(cd "$T/project" && run "$BUN" x hello-local q)"
[[ "$R" == "cli q" ]] || smoke_fail "bun x printed '$R', expected 'cli q'"
smoke_ok "bun x (bunx) runs the installed command without the network"

# Nothing above wrote into the package (Burox keeps packages read-only; Bun's cache is elsewhere).
CHANGED="$(find "$PKG" -newer "$T/started" -print | head -n5)"
[[ -z "$CHANGED" ]] || { printf '%s\n' "$CHANGED" >&2; smoke_fail "files in the package changed during the test"; }
smoke_ok "the package folder is unchanged"
