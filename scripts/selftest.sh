#!/usr/bin/env bash
set -euo pipefail
# Offline self-tests for the pipeline's safety checks (runs in CI on every push):
#   1. manifest: sign + verify round trip, 1-byte tamper is rejected, garbage
#      signature is rejected, unknown signing key is refused, backup key works
#   2. fetch-source: wrong pinned SHA-256 is rejected, right one extracts
#   3. verify-relocatable (macOS only): a binary linked to a non-system dylib
#      is rejected, a system-only binary passes
#   4. security data: advisories from canned NVD/endoflife.date answers, embedding,
#      signing, tamper rejection, invalid data refused, outage fallback, version rules
# Uses throwaway keys; never touches keys/ or the real signing key.

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
require_cmd jq python3
OPENSSL="$(find_openssl3)" || die "OpenSSL 3 is required (macOS: brew install openssl@3)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0
ok()   { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*" >&2; exit 1; }
expect_fail() { local what="$1"; shift; if "$@" >"$TMP/out.log" 2>&1; then cat "$TMP/out.log" >&2; bad "$what (should have failed)"; else ok "$what"; fi; }
expect_ok()   { local what="$1"; shift; if "$@" >"$TMP/out.log" 2>&1; then ok "$what"; else cat "$TMP/out.log" >&2; bad "$what"; fi; }

S="$ROOT_DIR/scripts"

# --- 1. manifest signing ------------------------------------------------------------
mkdir -p "$TMP/keys" "$TMP/other" "$TMP/pkgs"
for k in primary backup; do
  "$OPENSSL" genpkey -algorithm ED25519 -out "$TMP/$k.key.pem" 2>/dev/null
  "$OPENSSL" pkey -in "$TMP/$k.key.pem" -pubout -out "$TMP/keys/manifest-public-$k.pem"
done
"$OPENSSL" genpkey -algorithm ED25519 -out "$TMP/stranger.key.pem" 2>/dev/null

printf 'fake archive\n' >"$TMP/pkgs/demo-1.0.0-darwin-arm64.tar.xz"
jq -n --arg sha "$(sha256_file "$TMP/pkgs/demo-1.0.0-darwin-arm64.tar.xz")" \
      --argjson size "$(file_size "$TMP/pkgs/demo-1.0.0-darwin-arm64.tar.xz")" \
  '{name: "demo", channel: "stable", version: "1.0.0", arch: "arm64",
    file: "demo-1.0.0-darwin-arm64.tar.xz", sha256: $sha, size: $size,
    minMacOS: "14.0", meta: {}}' >"$TMP/pkgs/demo-1.0.0-darwin-arm64.package.json"

M="$TMP/manifest.json"
expect_ok "make-manifest (local mode)" python3 "$S/make-manifest.py" --local-dir "$TMP/pkgs" \
  --base-url https://example.invalid/ --out "$M"
jq -e '.schemaVersion == 1 and (.packages | length == 1) and .packages[0].url == "https://example.invalid/demo-1.0.0-darwin-arm64.tar.xz"' "$M" >/dev/null \
  || bad "manifest content"
ok "manifest content"

export MANIFEST_PUBLIC_KEYS_DIR="$TMP/keys"
expect_ok "sign with primary key" env MANIFEST_SIGNING_KEY="$(cat "$TMP/primary.key.pem")" "$S/sign-manifest.sh" "$M"
expect_ok "verify signed manifest" "$S/verify-manifest.sh" "$M"

cp "$M" "$TMP/tampered.json"
python3 - "$TMP/tampered.json" <<'PY'
import sys
p = sys.argv[1]
b = bytearray(open(p, "rb").read())
b[len(b) // 2] ^= 0x01          # flip one bit in one byte
open(p, "wb").write(bytes(b))
PY
cp "$M.sig" "$TMP/tampered.json.sig"
expect_fail "1-byte tampered manifest is rejected" "$S/verify-manifest.sh" "$TMP/tampered.json"

printf 'bm90IGEgc2lnbmF0dXJl\n' >"$TMP/garbage.sig"
expect_fail "garbage signature is rejected" "$S/verify-manifest.sh" "$M" "$TMP/garbage.sig"

expect_fail "unknown signing key is refused" env MANIFEST_SIGNING_KEY="$(cat "$TMP/stranger.key.pem")" \
  "$S/sign-manifest.sh" "$M" "$TMP/stranger.sig"
"$OPENSSL" pkeyutl -sign -rawin -inkey "$TMP/stranger.key.pem" -in "$M" -out "$TMP/stranger.bin"
"$OPENSSL" base64 -A -in "$TMP/stranger.bin" >"$TMP/stranger.sig"
expect_fail "signature by an unknown key is rejected" "$S/verify-manifest.sh" "$M" "$TMP/stranger.sig"

expect_ok "sign with backup key" env MANIFEST_SIGNING_KEY_FILE="$TMP/backup.key.pem" "$S/sign-manifest.sh" "$M"
expect_ok "backup-key signature verifies" "$S/verify-manifest.sh" "$M"
unset MANIFEST_PUBLIC_KEYS_DIR

# --- 2. fetch-source pinning ---------------------------------------------------------
mkdir -p "$TMP/src/demo-1.0" "$TMP/build"
echo "hello" >"$TMP/src/demo-1.0/README"
tar -C "$TMP/src" -czf "$TMP/demo-1.0.tar.gz" demo-1.0
GOOD="$(sha256_file "$TMP/demo-1.0.tar.gz")"
WRONG="$(printf 'x' | sha256_stdin)"
for v in good wrong; do
  sha="$GOOD"; [[ "$v" == "wrong" ]] && sha="$WRONG"
  jq -n --arg url "file://$TMP/demo-{version}.tar.gz" --arg sha "$sha" \
    '{name: "demo", url: $url, versions: {"1.0": $sha}}' >"$TMP/sources-$v.json"
done
expect_fail "wrong pinned SHA-256 is rejected" env BUILD_ROOT="$TMP/build" \
  "$S/fetch-source.sh" "$TMP/sources-wrong.json" 1.0 "$TMP/x-wrong"
expect_ok "correct pinned SHA-256 is accepted" env BUILD_ROOT="$TMP/build" \
  "$S/fetch-source.sh" "$TMP/sources-good.json" 1.0 "$TMP/x-good"
[[ "$(cat "$TMP/x-good/README")" == "hello" ]] || bad "extraction"
ok "extraction strips the top-level directory"
expect_fail "unpinned version is refused" env BUILD_ROOT="$TMP/build" \
  "$S/fetch-source.sh" "$TMP/sources-good.json" 2.0 "$TMP/x-none"

# An official SHA-1 checksum file (memcached publishes nothing stronger) is checked too.
SHA1="$(shasum -a 1 "$TMP/demo-1.0.tar.gz" | awk '{print $1}')"
printf '%s  ./demo-1.0.tar.gz\n' "$SHA1" >"$TMP/demo-1.0.tar.gz.sha1"
printf '%s  ./demo-1.0.tar.gz\n' "$(printf 'x' | shasum -a 1 | awk '{print $1}')" >"$TMP/demo-bad.sha1"
for v in good bad; do
  sums="file://$TMP/demo-1.0.tar.gz.sha1"; [[ "$v" == "bad" ]] && sums="file://$TMP/demo-bad.sha1"
  jq -n --arg url "file://$TMP/demo-{version}.tar.gz" --arg sums "$sums" --arg sha "$GOOD" \
    '{name: "demo", url: $url, checksumFile: $sums, checksumAlgo: "sha1", versions: {"1.0": $sha}}' >"$TMP/sources-sha1-$v.json"
done
expect_ok "matching official SHA-1 checksum file is accepted" env BUILD_ROOT="$TMP/build" \
  "$S/fetch-source.sh" "$TMP/sources-sha1-good.json" 1.0 "$TMP/x-sha1"
expect_fail "mismatching official SHA-1 checksum file is rejected" env BUILD_ROOT="$TMP/build" \
  "$S/fetch-source.sh" "$TMP/sources-sha1-bad.json" 1.0 "$TMP/x-sha1-bad"

# --- 3. verify-relocatable (macOS only) -------------------------------------------------
if [[ "$(uname -s)" == "Darwin" ]]; then
  mkdir -p "$TMP/reloc/good/bin" "$TMP/reloc/bad/bin" "$TMP/reloc/lib"
  printf 'int helper(void) { return 7; }\n' >"$TMP/reloc/helper.c"
  printf 'int helper(void);\nint main(void) { return helper() == 7 ? 0 : 1; }\n' >"$TMP/reloc/main.c"
  printf 'int main(void) { return 0; }\n' >"$TMP/reloc/plain.c"
  clang -mmacosx-version-min=14.0 -dynamiclib -o "$TMP/reloc/lib/libhelper.dylib" "$TMP/reloc/helper.c"
  clang -mmacosx-version-min=14.0 -o "$TMP/reloc/bad/bin/app" "$TMP/reloc/main.c" -L"$TMP/reloc/lib" -lhelper
  clang -mmacosx-version-min=14.0 -o "$TMP/reloc/good/bin/app" "$TMP/reloc/plain.c"
  clang -mmacosx-version-min=15.0 -o "$TMP/reloc/newer" "$TMP/reloc/plain.c"
  mkdir -p "$TMP/reloc/toonew/bin" && mv "$TMP/reloc/newer" "$TMP/reloc/toonew/bin/app"

  # --bundled-libs (prebuilt packages that ship their own dylibs): a dylib inside
  # the package loaded through @loader_path passes; one outside the package doesn't.
  mkdir -p "$TMP/reloc/bundled/bin" "$TMP/reloc/bundled/lib" "$TMP/reloc/escape/bin"
  clang -mmacosx-version-min=14.0 -dynamiclib -install_name @loader_path/../lib/libhelper.dylib \
    -o "$TMP/reloc/bundled/lib/libhelper.dylib" "$TMP/reloc/helper.c"
  clang -mmacosx-version-min=14.0 -o "$TMP/reloc/bundled/bin/app" "$TMP/reloc/main.c" -L"$TMP/reloc/bundled/lib" -lhelper
  "$TMP/reloc/bundled/bin/app" || bad "bundled test program does not run"
  clang -mmacosx-version-min=14.0 -o "$TMP/reloc/escape/bin/app" "$TMP/reloc/main.c" -L"$TMP/reloc/lib" -lhelper
  install_name_tool -change "$TMP/reloc/lib/libhelper.dylib" @loader_path/../../lib/libhelper.dylib "$TMP/reloc/escape/bin/app" 2>/dev/null
  codesign --force --sign - "$TMP/reloc/escape/bin/app" 2>/dev/null
  expect_ok "dylib bundled inside the package passes with --bundled-libs" \
    "$S/verify-relocatable.sh" --bundled-libs "$TMP/reloc/bundled"
  expect_fail "bundled dylib is rejected without --bundled-libs" "$S/verify-relocatable.sh" "$TMP/reloc/bundled"
  expect_fail "@loader_path reference leaving the package is rejected" \
    "$S/verify-relocatable.sh" --bundled-libs "$TMP/reloc/escape"
  expect_fail "binary linked to a non-system dylib is rejected" "$S/verify-relocatable.sh" "$TMP/reloc/bad"
  expect_fail "binary requiring macOS 15 is rejected" "$S/verify-relocatable.sh" "$TMP/reloc/toonew"
  expect_ok "system-only binary passes" "$S/verify-relocatable.sh" "$TMP/reloc/good"

  # An ELF-style $ORIGIN rpath (MongoDB's official build): ignored only under the hardened
  # runtime with library validation and without @rpath/ references.
  # shellcheck disable=SC2016  # literal $ORIGIN
  ORIGIN_RPATH='$ORIGIN/../lib'
  mkdir -p "$TMP/reloc/origin/bin" "$TMP/reloc/origin-plain/bin" "$TMP/reloc/origin-rpath/bin" "$TMP/reloc/origin-rpath/lib"
  clang -mmacosx-version-min=14.0 -o "$TMP/reloc/origin/bin/app" "$TMP/reloc/plain.c" -Wl,-rpath,"$ORIGIN_RPATH"
  cp "$TMP/reloc/origin/bin/app" "$TMP/reloc/origin-plain/bin/app"
  codesign --force --sign - -o runtime "$TMP/reloc/origin/bin/app" 2>/dev/null
  codesign --force --sign - "$TMP/reloc/origin-plain/bin/app" 2>/dev/null
  clang -mmacosx-version-min=14.0 -dynamiclib -install_name @rpath/libhelper.dylib \
    -o "$TMP/reloc/origin-rpath/lib/libhelper.dylib" "$TMP/reloc/helper.c"
  clang -mmacosx-version-min=14.0 -o "$TMP/reloc/origin-rpath/bin/app" "$TMP/reloc/main.c" \
    -L"$TMP/reloc/origin-rpath/lib" -lhelper -Wl,-rpath,"$ORIGIN_RPATH"
  rm "$TMP/reloc/origin-rpath/lib/libhelper.dylib"
  codesign --force --sign - -o runtime "$TMP/reloc/origin-rpath/bin/app" 2>/dev/null
  expect_ok "inert \$ORIGIN rpath passes under the hardened runtime" "$S/verify-relocatable.sh" "$TMP/reloc/origin"
  expect_fail "\$ORIGIN rpath is rejected without the hardened runtime" "$S/verify-relocatable.sh" "$TMP/reloc/origin-plain"
  expect_fail "\$ORIGIN rpath is rejected with an @rpath/ reference" "$S/verify-relocatable.sh" "$TMP/reloc/origin-rpath"
else
  echo "SKIP  verify-relocatable tests (not macOS)"
fi

# --- 4. security data (scripts/advisories.py, ADR-017) ----------------------------------
A="$TMP/adv"
mkdir -p "$A/in/nvd" "$A/in/eol" "$A/cfg"
python3 - "$A" <<'PY'
import json, sys
a = sys.argv[1]
def pkg(name, channel, version):
    return {"name": name, "channel": channel, "version": version, "arch": "arm64",
            "url": "https://example.invalid/%s-%s.tar.xz" % (name, version), "sha256": "a" * 64, "size": 1,
            "minMacOS": "14.0", "meta": {}}
json.dump({"schemaVersion": 1, "generatedAt": "2026-12-01T00:00:00Z", "packages": [
    pkg("php", "8.1", "8.1.34"), pkg("php", "8.3", "8.3.10"), pkg("php", "8.4", "8.4.20"), pkg("php", "8.4", "8.4.20_1"),
    pkg("mysql", "8.0", "8.0.46"), pkg("mysql", "8.4", "8.4.13.1")]}, open(a + "/manifest.json", "w"))
def cve(id, configs, status="Analyzed", text="A  crafted\nrequest‮ reads memory.", metrics=None):
    return {"cve": {"id": id, "vulnStatus": status, "published": "2026-11-20T10:15:40.400",
                    "descriptions": [{"lang": "en", "value": text}],
                    "metrics": {"cvssMetricV31": [{"type": "Primary", "cvssData": {"baseScore": 7.5, "baseSeverity": "HIGH"}}]}
                               if metrics is None else metrics,
                    "references": [{"url": "https://github.com/php/php-src/security/advisories/GHSA-3237-qqm7-mfv7"}],
                    "configurations": configs}}
def m(criteria, **k):
    return dict({"vulnerable": True, "criteria": criteria}, **k)
php = "cpe:2.3:a:php:php:*:*:*:*:*:*:*:*"
two = [{"nodes": [{"operator": "OR", "cpeMatch": [
    m(php, versionStartIncluding="8.3.0", versionEndExcluding="8.3.12"),
    m(php, versionStartIncluding="8.4.0", versionEndExcluding="8.4.21"),
    m(php, versionStartIncluding="5.0.0", versionEndExcluding="5.6.40")]}]}]
windows = [{"operator": "AND", "nodes": [
    {"operator": "OR", "cpeMatch": [m(php, versionStartIncluding="8.4.0", versionEndExcluding="8.4.21")]},
    {"operator": "OR", "cpeMatch": [{"vulnerable": False, "criteria": "cpe:2.3:o:microsoft:windows:-:*:*:*:*:*:*:*"}]}]}]
old = [{"nodes": [{"cpeMatch": [m(php, versionStartIncluding="5.0.0", versionEndExcluding="5.6.40")]}]}]
rc = [{"nodes": [{"cpeMatch": [m("cpe:2.3:a:php:php:8.4.20:rc1:*:*:*:*:*:*")]}]}]
json.dump({"vulnerabilities": [cve("CVE-2099-0001", two), cve("CVE-2099-0002", windows), cve("CVE-2099-0003", two, status="Rejected"),
                               cve("CVE-2099-0004", old), cve("CVE-2099-0007", rc)]}, open(a + "/in/nvd/php_php_8.4.20.json", "w"))
json.dump({"vulnerabilities": [cve("CVE-2099-0001", two)]}, open(a + "/in/nvd/php_php_8.3.10.json", "w"))
json.dump({"vulnerabilities": [cve("CVE-2099-0005", [{"nodes": [{"cpeMatch": [m(php, versionEndExcluding="8.2.0")]}]}],
                                   metrics={"cvssMetricV40": [{"type": "Secondary", "cvssData": {"baseScore": 9.3, "baseSeverity": "CRITICAL"}}]})]},
          open(a + "/in/nvd/php_php_8.1.34.json", "w"))
my = "cpe:2.3:a:oracle:mysql_server:*:*:*:*:*:*:*:*"
json.dump({"vulnerabilities": [cve("CVE-2099-0006", [{"nodes": [{"cpeMatch": [m(my, versionStartIncluding="8.4.0", versionEndIncluding="8.4.13")]}]}],
                                   metrics={})]}, open(a + "/in/nvd/oracle_mysql_server_8.4.13.json", "w"))
# NVD's "up to 8.4.0" while MySQL 8.0 still had support (it got its own fix): left out for 8.0.46.
json.dump({"vulnerabilities": [cve("CVE-2099-0008", [{"nodes": [{"cpeMatch": [m(my, versionEndIncluding="8.4.0")]}]}])]},
          open(a + "/in/nvd/oracle_mysql_server_8.0.46.json", "w"))
json.dump({"result": {"releases": [{"name": "8.4", "eolFrom": "2032-04-30"}, {"name": "8.0", "eolFrom": "2027-01-01"}]}},
          open(a + "/in/eol/mysql.json", "w"))
json.dump({"result": {"releases": [{"name": "8.4", "eolFrom": "2028-12-31"}, {"name": "8.3", "eolFrom": "2027-12-31"},
                                   {"name": "8.1", "eolFrom": "2025-12-31"}, {"name": "7.4", "eolFrom": "2022-11-28"},
                                   {"name": "9.0", "eolFrom": None}]}}, open(a + "/in/eol/php.json", "w"))
json.dump({"products": {"php": {"cpe": ["php:php"], "endoflife": "php"},
                        "mysql": {"cpe": ["oracle:mysql_server"], "endoflife": "mysql", "versionParts": 3},
                        "redis": {"cpe": ["redis:redis"]}}}, open(a + "/cfg/sources.json", "w"))
json.dump({"ignore": [], "advisories": [{"id": "BUROX-2099-1", "package": "php", "severity": "medium",
          "summary": "Added by hand.", "affected": [{"introduced": "8.4.0", "fixed": "8.4.20_1"}]}]}, open(a + "/cfg/overrides.json", "w"))
PY
ADV=(python3 "$S/advisories.py")
BUILD=("${ADV[@]}" build --manifest "$A/manifest.json" --sources "$A/cfg/sources.json" --overrides "$A/cfg/overrides.json"
       --from-dir "$A/in" --now 2026-12-02T00:00:00Z)
expect_ok "advisories: build from canned NVD and endoflife.date answers" "${BUILD[@]}" --out "$A/security.json"
jq -e '
  [.advisories[] | .id] == ["CVE-2099-0006", "BUROX-2099-1", "CVE-2099-0001", "CVE-2099-0005"]
  and (.advisories[] | select(.id == "CVE-2099-0001") | .affected == [{"introduced": "8.3.0", "fixed": "8.3.12"}, {"introduced": "8.4.0", "fixed": "8.4.21"}]
       and .severity == "high" and .score == 7.5 and .aliases == ["GHSA-3237-qqm7-mfv7"] and .published == "2026-11-20T10:15:40Z"
       and .summary == "A crafted request reads memory." and .url == "https://nvd.nist.gov/vuln/detail/CVE-2099-0001")
  and (.advisories[] | select(.id == "CVE-2099-0005") | .affected == [{"introduced": "0", "fixed": "8.2.0"}] and .severity == "critical")
  and (.advisories[] | select(.id == "CVE-2099-0006") | .affected == [{"introduced": "8.4.0", "lastAffected": "8.4.13"}] and .severity == "unknown")
  and ([.endOfLife[] | "\(.package) \(.line)"] == ["mysql 8.0", "mysql 8.4", "php 8.1", "php 8.3", "php 8.4"])
  and .updatedAt == "2026-12-02T00:00:00Z"
  and .sources == ["endoflife.date", "manual", "nvd"]' "$A/security.json" >/dev/null || { cat "$A/security.json" >&2; bad "advisories: content"; }
ok "advisories: ranges kept only for published versions; Windows-only, rejected, preview-only and other-line CVEs left out"

jq '.ignore = [{"id": "CVE-2099-0005", "reason": "Not in Burox builds (test)."}]' "$A/cfg/overrides.json" >"$A/cfg/overrides-ignore.json"
expect_ok "advisories: build with an ignored CVE" "${ADV[@]}" build --manifest "$A/manifest.json" --sources "$A/cfg/sources.json" \
  --overrides "$A/cfg/overrides-ignore.json" --from-dir "$A/in" --out "$A/ignored.json"
jq -e '[.advisories[] | .id] | index("CVE-2099-0005") == null' "$A/ignored.json" >/dev/null || bad "advisories: ignore"
ok "advisories: an ignored CVE stays out"

cp "$A/manifest.json" "$A/signed.json"
expect_ok "advisories: embed into the manifest" "${ADV[@]}" embed --manifest "$A/signed.json" --security "$A/security.json"
jq -e '.schemaVersion == 1 and (.packages | length == 6) and (.security.advisories | length == 4)' "$A/signed.json" >/dev/null || bad "advisories: embedded"
expect_ok "advisories: sign the manifest with its security part" \
  env MANIFEST_PUBLIC_KEYS_DIR="$TMP/keys" MANIFEST_SIGNING_KEY="$(cat "$TMP/primary.key.pem")" "$S/sign-manifest.sh" "$A/signed.json"
expect_ok "advisories: the signature verifies" env MANIFEST_PUBLIC_KEYS_DIR="$TMP/keys" "$S/verify-manifest.sh" "$A/signed.json"
sed 's/"critical"/"low"     /' "$A/signed.json" >"$A/lowered.json"
cmp -s "$A/signed.json" "$A/lowered.json" && bad "advisories: tamper fixture unchanged"
cp "$A/signed.json.sig" "$A/lowered.json.sig"
expect_fail "advisories: a lowered severity breaks the signature" env MANIFEST_PUBLIC_KEYS_DIR="$TMP/keys" "$S/verify-manifest.sh" "$A/lowered.json"
expect_ok "advisories: check accepts the signed manifest's security part" "${ADV[@]}" check "$A/signed.json"

for broken in '.advisories[0].url = "http://example.invalid/"' '.advisories[0].id = "../x"' '.advisories[0].summary = "a\u0007b"' \
              '.advisories[0].affected = []' '.advisories[0].affected[0].introduced = "8.4; rm"' '.advisories[0].severity = "moderate"' \
              '.advisories[0].score = 11' '.advisories += [.advisories[0]]' '.endOfLife[0].date = "2025-12-31"' '.updatedAt = "today"'; do
  jq "$broken" "$A/security.json" >"$A/broken.json"
  cp "$A/manifest.json" "$A/broken-manifest.json"
  expect_fail "advisories: embed refuses $broken" "${ADV[@]}" embed --manifest "$A/broken-manifest.json" --security "$A/broken.json"
done
jq '.ignore = [{"id": "CVE-2099-0005"}]' "$A/cfg/overrides.json" >"$A/cfg/overrides-bad.json"
expect_fail "advisories: an ignore without a reason is refused" "${ADV[@]}" check "$A/cfg/overrides-bad.json"
expect_ok "advisories: the repository's configuration is valid" "${ADV[@]}" check

# A source that can't be reached keeps the published security part; without one nothing is written.
cp -R "$A/in" "$A/down"
printf '{not json' >"$A/down/nvd/php_php_8.4.20.json"
DOWN=("${ADV[@]}" build --manifest "$A/manifest.json" --sources "$A/cfg/sources.json" --overrides "$A/cfg/overrides.json" --from-dir "$A/down")
expect_ok "advisories: an outage falls back to the published security part" "${DOWN[@]}" --previous "$A/signed.json" --out "$A/kept.json"
jq -e --slurpfile prev "$A/security.json" '. == $prev[0]' "$A/kept.json" >/dev/null || bad "advisories: previous kept"
ok "advisories: previous security part kept unchanged"
expect_ok "advisories: an outage without a previous part writes nothing" "${DOWN[@]}" --out "$A/none.json"
[[ ! -e "$A/none.json" ]] || bad "advisories: wrote data during an outage"
ok "advisories: nothing written during an outage"

# The version rules are the app's (Burox AdvisoryMatcher): the same examples as its tests.
expect_ok "advisories: version ranges match the app's rules" python3 - "$S/advisories.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("advisories", sys.argv[1])
adv = importlib.util.module_from_spec(spec)
spec.loader.exec_module(adv)
c = adv.contains
r = {"introduced": "8.4.0", "fixed": "8.4.29"}
assert c(r, "8.4.0") and c(r, "8.4.28") and not c(r, "8.4.29") and not c(r, "8.3.37") and not c(r, "8.5.0")
assert c(r, "8.4.28_1") and not c(r, "8.4.29_1")
assert not c({"introduced": "1.30.0", "fixed": "1.30.9"}, "1.30.10") and c({"introduced": "1.30.0", "fixed": "1.30.10"}, "1.30.9")
b = {"introduced": "8.4.0", "fixed": "8.4.28_1"}
assert c(b, "8.4.28") and not c(b, "8.4.28_1") and not c(b, "8.4.28_2")
l = {"introduced": "8.4.0", "lastAffected": "8.4.13"}
assert c(l, "8.4.13") and c(l, "8.4.13.1") and c(l, "8.4.13_1") and not c(l, "8.4.14") and not c(l, "8.4.14.1")
assert not c({"introduced": "8.4.0", "fixed": "8.4.13"}, "8.4.13.1")
s = {"introduced": "17.12", "lastAffected": "17.12"}
assert c(s, "17.12") and not c(s, "17.13") and not c(s, "17.11")
u = {"introduced": "8.1.0"}
assert c(u, "8.1.34") and c(u, "8.6.0") and not c(u, "8.0.30")
z = {"introduced": "0", "fixed": "8.1.29"}
assert c(z, "7.4.33") and not c(z, "8.2.0")
assert adv.belongs("17.4", "17") and not adv.belongs("170.1", "17") and adv.belongs("1.30.8", "stable")
assert adv.belongs("8.3.8", "8.3") and not adv.belongs("8.30.1", "8.3")
assert adv.upstream("8.4.28_12") == "8.4.28" and adv.upstream("2026.11.2") == "2026.11.2"
PY

echo "selftest: $PASS checks passed"
