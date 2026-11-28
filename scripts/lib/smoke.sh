#!/usr/bin/env bash
# shellcheck shell=bash
# Helpers for recipes/*/smoke-test.sh. Source this file.

smoke_fail() { printf 'SMOKE FAIL: %s\n' "$*" >&2; exit 1; }
smoke_ok()   { printf 'smoke ok: %s\n' "$*" >&2; }

# A free TCP port on 127.0.0.1.
free_port() {
  python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'
}

# wait_for_tcp <port> [tries]  (0.2 s apart)
wait_for_tcp() {
  local port="$1" tries="${2:-75}" i
  for ((i = 0; i < tries; i++)); do
    if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then return 0; fi
    sleep 0.2
  done
  return 1
}

# Self-signed certificate for localhost: make_cert <cert.pem> <key.pem>
make_cert() {
  openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj '/CN=localhost' \
    -keyout "$2" -out "$1" >/dev/null 2>&1 || smoke_fail "could not create test certificate"
}

# assert_contains <haystack> <needle> <what>
assert_contains() {
  case "$1" in
    *"$2"*) smoke_ok "$3" ;;
    *) printf '%s\n' "$1" >&2; smoke_fail "$3: expected to find '$2'" ;;
  esac
}

# Run a binary with an empty environment (no Homebrew paths, no DYLD_*), so the
# test proves the package works on a clean Mac.
clean_env() { env -i HOME="${HOME:-/tmp}" PATH=/usr/bin:/bin:/usr/sbin:/sbin "$@"; }

# smoke_php_setup: sets PHP, a PHP binary to run PHP packages (phars, Adminer,
# phpMyAdmin) with: $BUROX_SMOKE_PHP if set, otherwise this repository's own
# published php package (channel $BUROX_SMOKE_PHP_CHANNEL, default 8.4), checked
# against the Ed25519-signed manifest exactly like the app does. A download goes to
# SMOKE_PHP_DIR (/tmp/bxs-php.*); smoke_php_cleanup removes only that folder.
PHP=""
SMOKE_PHP_DIR=""
smoke_php_setup() {
  if [[ -n "${BUROX_SMOKE_PHP:-}" ]]; then PHP="$BUROX_SMOKE_PHP"; return; fi
  local repo="${GITHUB_REPOSITORY:-burakpotuk/burox-packages}" channel="${BUROX_SMOKE_PHP_CHANNEL:-8.4}"
  local root base entry url sha
  SMOKE_PHP_DIR="$(mktemp -d /tmp/bxs-php.XXXXXX)"
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
  base="https://github.com/$repo/releases/download/manifest"
  curl -fsSL --retry 3 -o "$SMOKE_PHP_DIR/manifest.json" "$base/manifest.json" || smoke_fail "manifest download"
  curl -fsSL --retry 3 -o "$SMOKE_PHP_DIR/manifest.json.sig" "$base/manifest.json.sig" || smoke_fail "manifest signature download"
  "$root/scripts/verify-manifest.sh" "$SMOKE_PHP_DIR/manifest.json" >/dev/null 2>&1 || smoke_fail "manifest signature does not verify"
  entry="$(jq -c --arg c "$channel" '[.packages[] | select(.name == "php" and .channel == $c)] | last' "$SMOKE_PHP_DIR/manifest.json")"
  [[ "$entry" != "null" ]] || smoke_fail "no php $channel package in the manifest"
  url="$(jq -r .url <<<"$entry")"
  sha="$(jq -r .sha256 <<<"$entry")"
  curl -fsSL --retry 3 -o "$SMOKE_PHP_DIR/php.tar.xz" "$url" || smoke_fail "php download"
  [[ "$(shasum -a 256 "$SMOKE_PHP_DIR/php.tar.xz" | awk '{print $1}')" == "$sha" ]] || smoke_fail "php archive SHA-256 mismatch"
  mkdir -p "$SMOKE_PHP_DIR/php"
  tar -xf "$SMOKE_PHP_DIR/php.tar.xz" -C "$SMOKE_PHP_DIR/php"
  PHP="$SMOKE_PHP_DIR/php/bin/php"
  [[ -x "$PHP" ]] || smoke_fail "php package has no bin/php"
}

smoke_php_cleanup() {
  case "$SMOKE_PHP_DIR" in
    /tmp/bxs-php.?*) rm -rf "$SMOKE_PHP_DIR" ;;
  esac
}
