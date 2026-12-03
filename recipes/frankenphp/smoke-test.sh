#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked FrankenPHP package: smoke-test.sh <package-root>
# No network. What Burox's Octane sites rely on (Burox ADR-132):
#  - version, embedded PHP (ZTS) and the extensions Laravel needs;
#  - php.ini only from PHPRC (PHP_INI_SCAN_DIR empty): nothing from /etc/frankenphp;
#  - a Caddyfile with "admin off" and "bind 127.0.0.1" adapts to exactly that;
#  - a worker-mode server answers, listens only on 127.0.0.1:<port> (no admin API, no UDP, no IPv6),
#    reloads its workers when a watched file changes, and stops on SIGTERM;
#  - nothing is written into the package folder.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
FP="$PKG/bin/frankenphp"
[[ -x "$FP" ]] || smoke_fail "missing $FP"
EXPECTED_VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"
EXPECTED_PHP="$(jq -r .meta.php "$PKG/PACKAGE.json")"
BEFORE="$(find "$PKG" -print | sort | shasum -a 256)"

T="$(mktemp -d /tmp/bxs-fphp.XXXXXX)"
PID=""
cleanup() {
  if [[ -n "$PID" ]]; then kill -KILL "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; fi
  cd /
  rm -rf "$T"
}
trap cleanup EXIT
mkdir -p "$T/ini" "$T/data" "$T/app/public" "$T/app/app"
# The same clean environment Burox gives the server: only PHPRC's php.ini, Caddy's data in a temporary folder.
FP_ENV=(HOME="$T" PATH=/usr/bin:/bin PHPRC="$T/ini" PHP_INI_SCAN_DIR= XDG_DATA_HOME="$T/data" XDG_CONFIG_HOME="$T/data")
fp() { env -i "${FP_ENV[@]}" "$FP" "$@"; }

# --- version, PHP, extensions ---------------------------------------------------------------
V="$(fp version)"
assert_contains "$V" "FrankenPHP v$EXPECTED_VERSION PHP $EXPECTED_PHP" "frankenphp $EXPECTED_VERSION with PHP $EXPECTED_PHP"
assert_contains "$(fp php-cli -v)" "ZTS" "embedded PHP is thread safe"
MODULES="$(fp php-cli -m | tr '[:upper:]' '[:lower:]')"
for ext in ctype curl dom fileinfo filter mbstring openssl pcntl pdo pdo_mysql pdo_pgsql pdo_sqlite redis \
           session tokenizer xml intl zip bcmath sodium "zend opcache"; do
  grep -qx "$ext" <<<"$MODULES" || smoke_fail "extension $ext missing"
done
smoke_ok "extensions Laravel needs are built in"

# --- php.ini only from PHPRC ------------------------------------------------------------------
printf 'memory_limit = 321M\n' >"$T/ini/php.ini"
[[ "$(fp php-cli -r 'echo ini_get("memory_limit");')" == "321M" ]] || smoke_fail "PHPRC's php.ini not read"
INI="$(fp php-cli --ini)"
assert_contains "$INI" "Loaded Configuration File:         \"$T/ini/php.ini\"" "php.ini from PHPRC"
assert_contains "$INI" "Additional .ini files parsed:      (none)" "no scan directory with PHP_INI_SCAN_DIR empty"

# --- Caddyfile: admin off, loopback only ------------------------------------------------------------
PORT="$(free_port)"
cat >"$T/app/public/frankenphp-worker.php" <<'PHP'
<?php
$boot = bin2hex(random_bytes(4));
while (frankenphp_handle_request(function () use ($boot) {
    header('Content-Type: text/plain');
    echo 'boot=', $boot, ' php=', PHP_VERSION, ' memory=', ini_get('memory_limit'), ' host=', $_SERVER['HTTP_HOST'] ?? '', "\n";
})) {
}
PHP
printf '<?php // 1\n' >"$T/app/app/Watched.php"
printf 'static file\n' >"$T/app/public/robots.txt"
cat >"$T/Caddyfile" <<CADDY
{
	admin off
	auto_https off
	persist_config off
	skip_install_trust
	grace_period 5s
	frankenphp {
		worker {
			file "$T/app/public/frankenphp-worker.php"
			num 2
			watch "$T/app/app/**/*.php"
		}
	}
}

http://:$PORT {
	bind 127.0.0.1
	route {
		root * "$T/app/public"
		php_server {
			index frankenphp-worker.php
			try_files {path} frankenphp-worker.php
		}
	}
}
CADDY
ADAPTED="$(fp adapt --config "$T/Caddyfile" --adapter caddyfile 2>/dev/null)"
[[ "$(jq -c .admin <<<"$ADAPTED")" == '{"disabled":true,"config":{"persist":false}}' ]] || smoke_fail "admin API not disabled: $(jq -c .admin <<<"$ADAPTED")"
[[ "$(jq -c '[.apps.http.servers[].listen[]]' <<<"$ADAPTED")" == "[\"127.0.0.1:$PORT\"]" ]] || smoke_fail "listeners: $(jq -c '[.apps.http.servers[].listen[]]' <<<"$ADAPTED")"
smoke_ok "Caddyfile adapts to admin off and 127.0.0.1:$PORT only"

# --- worker-mode server ---------------------------------------------------------------------------
cd "$T"
# Not through fp(): $! must be frankenphp itself (env execs it), not a subshell.
env -i "${FP_ENV[@]}" "$FP" run --config "$T/Caddyfile" --adapter caddyfile >"$T/frankenphp.log" 2>&1 &
PID=$!
if ! wait_for_tcp "$PORT"; then cat "$T/frankenphp.log" >&2; smoke_fail "frankenphp did not start"; fi
R=""
for _ in $(seq 1 50); do
  R="$(curl -fsS -H 'Host: proje.test' "http://127.0.0.1:$PORT/any/path" 2>/dev/null || true)"
  [[ "$R" == boot=* ]] && break
  sleep 0.2
done
assert_contains "$R" "php=$EXPECTED_PHP memory=321M host=proje.test" "worker answers with PHPRC's settings and the forwarded host"
assert_contains "$(curl -fsS "http://127.0.0.1:$PORT/robots.txt")" "static file" "static files"
FIRST_BOOT="$(sed -E 's/^boot=([0-9a-f]+).*/\1/' <<<"$R")"

LISTEN="$(lsof -nP -a -p "$PID" -iTCP -sTCP:LISTEN -Fn | sed -n 's/^n//p' | sort -u)"
[[ "$LISTEN" == "127.0.0.1:$PORT" ]] || { printf '%s\n' "$LISTEN" >&2; smoke_fail "expected a listener only on 127.0.0.1:$PORT"; }
[[ -z "$(lsof -nP -a -p "$PID" -iUDP 2>/dev/null)" ]] || smoke_fail "frankenphp has a UDP socket"
smoke_ok "listens only on 127.0.0.1:$PORT (no admin API, no IPv6, no UDP)"
[[ -z "$(pgrep -P "$PID" || true)" ]] || smoke_fail "frankenphp started child processes"
smoke_ok "one process (PHP runs in threads)"

printf '<?php // 2\n' >"$T/app/app/Watched.php"
NEW_BOOT="$FIRST_BOOT"
for _ in $(seq 1 50); do
  R="$(curl -fsS "http://127.0.0.1:$PORT/" 2>/dev/null || true)"
  NEW_BOOT="$(sed -E 's/^boot=([0-9a-f]+).*/\1/' <<<"$R")"
  [[ -n "$NEW_BOOT" && "$NEW_BOOT" != "$FIRST_BOOT" ]] && break
  sleep 0.2
done
[[ -n "$NEW_BOOT" && "$NEW_BOOT" != "$FIRST_BOOT" ]] || { cat "$T/frankenphp.log" >&2; smoke_fail "workers not restarted after a watched file changed"; }
smoke_ok "a watched file change restarts the workers"

kill -TERM "$PID"
for _ in $(seq 1 50); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.2
done
if kill -0 "$PID" 2>/dev/null; then smoke_fail "frankenphp did not stop on SIGTERM"; fi
wait "$PID" || smoke_fail "frankenphp exited with an error after SIGTERM"
PID=""
smoke_ok "stops cleanly on SIGTERM"

[[ "$(find "$PKG" -print | sort | shasum -a 256)" == "$BEFORE" ]] || smoke_fail "the package folder changed"
smoke_ok "nothing written into the package folder"
