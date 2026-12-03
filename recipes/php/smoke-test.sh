#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked PHP package: smoke-test.sh <package-root>
#  - php -v, php -m against the expected built-in extension list
#  - every shared extension loads (-d extension= / -d zend_extension=)
#  - OPcache and Xdebug really active ("with Zend OPcache", "with Xdebug")
#  - phpize/php-config report the unpacked location (relocatable)
#  - php-fpm -t, then FPM on a unix socket answers a FastCGI request
#  - SPX (Burox ADR-127): its web UI only for 127.0.0.1/::1 with the key, a
#    profile lands in spx.data_dir; license and complete source in the package
#  - mini tests: openssl, pdo_sqlite, mbstring, intl (tr_TR), gd (PNG), curl to
#    https://example.com with an explicit CA bundle, zip, sodium, xsl, gmp
#  - pgsql + pdo_pgsql (static libpq): against a real PostgreSQL server from
#    $BUROX_SMOKE_POSTGRES (an unpacked postgresql package) or this repository's
#    signed manifest; without either, only the libpq client side is checked

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
PHP="$PKG/bin/php"
FPM="$PKG/sbin/php-fpm"
EXT="$PKG/lib/php/extensions"
[[ -x "$PHP" && -x "$FPM" ]] || smoke_fail "missing bin/php or sbin/php-fpm"

BRANCH="$(jq -r .meta.branch "$PKG/PACKAGE.json")"
VERSION="$(jq -r .upstreamVersion "$PKG/PACKAGE.json")"
php() { clean_env "$PHP" -n -d "extension_dir=$EXT" "$@"; }

T="$(mktemp -d /tmp/bxs-php.XXXXXX)"
PG_PID=""
cleanup() {
  [[ -f "$T/fpm.pid" ]] && kill -QUIT "$(cat "$T/fpm.pid")" 2>/dev/null || true
  [[ -f "$T/spx-fpm.pid" ]] && kill -QUIT "$(cat "$T/spx-fpm.pid")" 2>/dev/null || true
  if [[ -n "$PG_PID" ]]; then kill -INT "$PG_PID" 2>/dev/null || true; wait "$PG_PID" 2>/dev/null || true; fi
  sleep 0.3
  rm -rf "$T"
}
trap cleanup EXIT

V="$(php -v)"
assert_contains "$V" "PHP $VERSION" "php -v reports $VERSION"

# --- built-in extensions ---------------------------------------------------------------
EXPECTED_BUILTIN=(bcmath bz2 calendar ctype curl date dom exif fileinfo filter ftp gd gettext gmp hash
                  iconv intl json libxml mbstring mysqli mysqlnd openssl pcntl pcre pdo pdo_mysql
                  pdo_pgsql pdo_sqlite pgsql phar posix random readline reflection session simplexml soap sockets
                  sodium spl sqlite3 standard tokenizer xml xmlreader xmlwriter xsl zip zlib)
MODS="$(php -m | tr '[:upper:]' '[:lower:]')"
for m in "${EXPECTED_BUILTIN[@]}"; do
  # random became a separate extension in 8.2
  if [[ "$m" == "random" ]] && ! printf '%s\n8.2\n' "$BRANCH" | sort -V | head -n1 | grep -qx 8.2; then continue; fi
  grep -qx "$m" <<<"$MODS" || smoke_fail "built-in extension missing: $m"
done
smoke_ok "${#EXPECTED_BUILTIN[@]} built-in extensions present"

# --- shared extensions ---------------------------------------------------------------
SHARED="$(jq -r '.meta.sharedExtensions[]' "$PKG/PACKAGE.json")"
for so in "$EXT"/*.so; do
  name="$(basename "$so" .so)"
  grep -qx "$name" <<<"$SHARED" || smoke_fail "$name.so not listed in PACKAGE.json sharedExtensions"
  case "$name" in
    opcache|xdebug) directive="zend_extension" ;;
    *) directive="extension" ;;
  esac
  # Load prerequisites first (redis/memcached need igbinary's symbols).
  pre=()
  for req in $(jq -r --arg n "$name" '.meta.sharedExtensionRequires[$n] // [] | .[]' "$PKG/PACKAGE.json"); do
    pre+=(-d "extension=$EXT/$req.so")
  done
  out="$(php ${pre[@]+"${pre[@]}"} -d "$directive=$so" -m 2>&1)"
  if grep -qiE 'warning|unable to load|failed loading|cannot load' <<<"$out"; then
    printf '%s\n' "$out" >&2
    smoke_fail "$name.so does not load"
  fi
  smoke_ok "shared $name loads"
done

# OPcache: zend_extension up to 8.4, built in since 8.5.
if [[ -f "$EXT/opcache.so" ]]; then
  OV="$(php -d "zend_extension=$EXT/opcache.so" -d opcache.enable_cli=1 -v)"
else
  OV="$(php -d opcache.enable_cli=1 -v)"
fi
assert_contains "$OV" "with Zend OPcache" "OPcache active"
if [[ -f "$EXT/xdebug.so" ]]; then
  XV="$(php -d "zend_extension=$EXT/xdebug.so" -v)"
  assert_contains "$XV" "with Xdebug" "Xdebug active"
fi

# --- phpize / php-config are relocatable ---------------------------------------------------
assert_contains "$(clean_env "$PKG/bin/php-config" --extension-dir)" "$PKG/lib/php/extensions" "php-config --extension-dir"
assert_contains "$(clean_env "$PKG/bin/php-config" --include-dir)" "$PKG/include/php" "php-config --include-dir"
[[ -f "$PKG/include/php/main/php.h" ]] || smoke_fail "headers missing"
[[ -f "$PKG/lib/php/build/phpize.m4" ]] || smoke_fail "phpize build files missing"
smoke_ok "phpize support files present"

# --- mini functional tests ----------------------------------------------------------------
R="$(php -r 'echo strlen(openssl_random_pseudo_bytes(32)), "|", OPENSSL_VERSION_TEXT;')"
assert_contains "$R" "32|OpenSSL" "openssl_random_pseudo_bytes"
R="$(php -r '$d = new PDO("sqlite::memory:"); $d->exec("create table t(x)"); $d->exec("insert into t values (42)"); echo $d->query("select x from t")->fetchColumn();')"
assert_contains "$R" "42" "pdo_sqlite"
# mb_ereg_* is deprecated in 8.6 (oniguruma is unmaintained) but still built.
R="$(php -d error_reporting=0 -r 'echo mb_strtoupper("çğış"), "|", mb_ereg_replace("ğ+", "g", "dağğ");')"
assert_contains "$R" "ÇĞIŞ|dag" "mbstring + oniguruma"
R="$(php -r '$x = new DOMDocument(); $x->loadXML("<a><b>ok</b></a>"); echo $x->getElementsByTagName("b")->item(0)->textContent;')"
assert_contains "$R" "ok" "dom/libxml"
R="$(php -r '$f = new NumberFormatter("tr_TR", NumberFormatter::DECIMAL); echo $f->format(1234567.891), "|", INTL_ICU_VERSION;')"
assert_contains "$R" "1.234.567,891|" "intl NumberFormatter tr_TR"
R="$(php -r '$i = imagecreatetruecolor(8, 8); imagefilledrectangle($i, 0, 0, 7, 7, imagecolorallocate($i, 200, 160, 90)); ob_start(); imagepng($i); $p = ob_get_clean(); $g = gd_info(); echo bin2hex(substr($p, 1, 3)), "|", (int)$g["FreeType Support"], (int)$g["JPEG Support"], (int)$g["PNG Support"], (int)$g["WebP Support"];')"
assert_contains "$R" "504e47|1111" "gd PNG + freetype/jpeg/png/webp"
# Mozilla CA bundle, as Burox itself uses (PLAN §3.4). macOS' /etc/ssl/cert.pem
# is incomplete (e.g. lacks the SSL.com 2022 roots that example.com chains to).
curl -fsSL --retry 3 -o "$T/cacert.pem" https://curl.se/ca/cacert.pem || smoke_fail "could not fetch Mozilla CA bundle"
R="$(php -r '$c = curl_init("https://example.com/"); curl_setopt_array($c, [CURLOPT_RETURNTRANSFER => true, CURLOPT_CAINFO => $argv[1], CURLOPT_TIMEOUT => 20]); $b = curl_exec($c); echo curl_getinfo($c, CURLINFO_RESPONSE_CODE), "|", curl_version()["ssl_version"], "|", strlen((string)$b) > 0 ? "body" : curl_error($c);' "$T/cacert.pem")"
assert_contains "$R" "200|OpenSSL" "curl https://example.com with CA bundle"
R="$(php -r '$z = new ZipArchive(); $f = sys_get_temp_dir() . "/burox-smoke-" . getmypid() . ".zip"; $z->open($f, ZipArchive::CREATE); $z->addFromString("a.txt", "zip-ok"); $z->close(); $z->open($f); echo $z->getFromName("a.txt"); unlink($f);')"
assert_contains "$R" "zip-ok" "zip"
R="$(php -r '$k = sodium_crypto_secretbox_keygen(); $n = random_bytes(SODIUM_CRYPTO_SECRETBOX_NONCEBYTES); echo sodium_crypto_secretbox_open(sodium_crypto_secretbox("sodium-ok", $n, $k), $n, $k);')"
assert_contains "$R" "sodium-ok" "sodium"
R="$(php -r '$x = new XSLTProcessor(); $x->importStylesheet(simplexml_load_string("<xsl:stylesheet version=\"1.0\" xmlns:xsl=\"http://www.w3.org/1999/XSL/Transform\"><xsl:output method=\"text\"/><xsl:template match=\"/\">xsl-<xsl:value-of select=\"/a\"/></xsl:template></xsl:stylesheet>")); echo $x->transformToXml(simplexml_load_string("<a>ok</a>"));')"
assert_contains "$R" "xsl-ok" "xsl"
R="$(php -r 'echo gmp_strval(gmp_pow(2, 100));')"
assert_contains "$R" "1267650600228229401496703205376" "gmp"
R="$(php -d extension="$EXT/apcu.so" -d apc.enable_cli=1 -r 'apcu_store("k", "apcu-ok"); echo apcu_fetch("k");')"
assert_contains "$R" "apcu-ok" "apcu store/fetch"
R="$(php -d extension="$EXT/igbinary.so" -d extension="$EXT/redis.so" -r 'echo igbinary_unserialize(igbinary_serialize(["igb" => "ok"]))["igb"], "|", defined("Redis::SERIALIZER_IGBINARY") ? "redis-igbinary" : "no", "|", defined("Redis::COMPRESSION_ZSTD") ? "redis-zstd" : "no";')"
assert_contains "$R" "ok|redis-igbinary|redis-zstd" "igbinary + redis (igbinary, zstd)"
R="$(php -d extension="$EXT/igbinary.so" -d extension="$EXT/memcached.so" -r 'echo Memcached::HAVE_IGBINARY ? "mc-igbinary" : "no", "|", Memcached::HAVE_JSON ? "mc-json" : "no";')"
assert_contains "$R" "mc-igbinary|mc-json" "memcached (igbinary, json)"

# fetch_package <name> <dir>: the newest <name> package of this repository's
# signed manifest (signature and SHA-256 checked like the app does), unpacked into
# <dir>. Returns 1 when the manifest has no such package yet.
fetch_package() {
  local name="$1" dir="$2" repo="${GITHUB_REPOSITORY:-burakpotuk/burox-packages}" base entry url sha
  base="https://github.com/$repo/releases/download/manifest"
  mkdir -p "$dir"
  curl -fsSL --retry 3 -o "$dir/manifest.json" "$base/manifest.json" || smoke_fail "manifest download"
  curl -fsSL --retry 3 -o "$dir/manifest.json.sig" "$base/manifest.json.sig" || smoke_fail "manifest signature download"
  "$HERE/../../scripts/verify-manifest.sh" "$dir/manifest.json" >/dev/null 2>&1 || smoke_fail "manifest signature does not verify"
  entry="$(jq -c --arg n "$name" '[.packages[] | select(.name == $n)] | last' "$dir/manifest.json")"
  [[ "$entry" != "null" ]] || return 1
  url="$(jq -r .url <<<"$entry")"
  sha="$(jq -r .sha256 <<<"$entry")"
  curl -fsSL --retry 3 -o "$dir/package.tar.xz" "$url" || smoke_fail "$name download"
  [[ "$(shasum -a 256 "$dir/package.tar.xz" | awk '{print $1}')" == "$sha" ]] || smoke_fail "$name archive SHA-256 mismatch"
  tar -xf "$dir/package.tar.xz" -C "$dir"
  rm -f "$dir/package.tar.xz"
}

# --- PostgreSQL: pgsql + pdo_pgsql with the static libpq --------------------------------
LIBPQ_VERSION="$(jq -r '[.dependencies[] | select(.name | startswith("libpq"))][0].version' "$PKG/PACKAGE.json")"
# "PostgreSQL(libpq) Version" before 8.0, "PostgreSQL (libpq) Version" after.
R="$(php --ri pgsql | grep -E 'PostgreSQL ?\(libpq\) Version')"
assert_contains "$R" "=> $LIBPQ_VERSION" "pgsql uses the static libpq $LIBPQ_VERSION"
R="$(php -r 'echo implode(",", PDO::getAvailableDrivers());')"
assert_contains "$R" "pgsql" "PDO driver pgsql"
R="$(php -r 'try { new PDO("pgsql:host=/tmp/bxs-no-such-dir;port=1;dbname=x", "u", "p"); echo "connected?"; } catch (PDOException $e) { echo $e->getMessage(); }')"
assert_contains "$R" "/tmp/bxs-no-such-dir/.s.PGSQL.1" "libpq reports a missing socket"

PGPKG="${BUROX_SMOKE_POSTGRES:-}"
if [[ -z "$PGPKG" ]] && fetch_package postgresql "$T/pgpkg"; then PGPKG="$T/pgpkg"; fi
if [[ -n "$PGPKG" ]]; then
  PGB="$PGPKG/bin"
  PGPORT="$(free_port)"
  ( umask 077; printf 'Sm0kePgPassw0rd\n' >"$T/pgpw" )
  clean_env "$PGB/initdb" -D "$T/pgdata" --encoding=UTF8 --locale=C --auth=scram-sha-256 --username=postgres \
    --pwfile="$T/pgpw" --no-instructions >"$T/initdb.log" 2>&1 || { cat "$T/initdb.log" >&2; smoke_fail "initdb"; }
  env -i HOME=/tmp PATH=/usr/bin:/bin "$PGB/postgres" -D "$T/pgdata" -c listen_addresses=127.0.0.1 -c port="$PGPORT" \
    -c unix_socket_directories="$T" >"$T/pg.log" 2>&1 &
  PG_PID=$!
  for _ in $(seq 1 150); do clean_env "$PGB/pg_isready" -q -h "$T" -p "$PGPORT" && break; sleep 0.2; done
  clean_env "$PGB/pg_isready" -q -h "$T" -p "$PGPORT" || { cat "$T/pg.log" >&2; smoke_fail "postgres did not start"; }
  R="$(php -r '
    $tcp = new PDO("pgsql:host=127.0.0.1;port=" . $argv[1] . ";dbname=postgres", "postgres", "Sm0kePgPassw0rd",
                   [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
    $tcp->exec("CREATE TABLE t (id serial PRIMARY KEY, name text)");
    $st = $tcp->prepare("INSERT INTO t (name) VALUES (?) RETURNING id");
    $st->execute(["Ğüşıöç İstanbul"]);
    $id = $st->fetchColumn();
    $c = pg_connect("host=" . $argv[2] . " port=" . $argv[1] . " dbname=postgres user=postgres password=Sm0kePgPassw0rd");
    $r = pg_query_params($c, "SELECT name FROM t WHERE id = $1", [$id]);
    echo pg_fetch_result($r, 0, 0), "|", $tcp->getAttribute(PDO::ATTR_DRIVER_NAME), "|", pg_parameter_status($c, "server_encoding");
  ' "$PGPORT" "$T")"
  assert_contains "$R" "Ğüşıöç İstanbul|pgsql|UTF8" "pdo_pgsql (TCP, SCRAM) and pgsql (socket) against PostgreSQL"
  R="$(php -r 'try { new PDO("pgsql:host=127.0.0.1;port=" . $argv[1] . ";dbname=postgres", "postgres", "wrong"); echo "accepted"; } catch (PDOException $e) { echo $e->getMessage(); }' "$PGPORT")"
  assert_contains "$R" "password authentication failed" "wrong password refused"
  kill -INT "$PG_PID"; wait "$PG_PID" 2>/dev/null || true; PG_PID=""
else
  echo "smoke skip: no postgresql package in the manifest yet; only the libpq client side was checked" >&2
fi

# --- php-fpm ----------------------------------------------------------------------------
mkdir -p "$T/www"
cat >"$T/www/index.php" <<'PHPEOF'
<?php
header('X-Smoke: fpm');
echo 'fpm-ok ', PHP_SAPI, ' ', PHP_VERSION, ' q=', $_GET['q'] ?? '';
PHPEOF
cat >"$T/fpm.conf" <<EOF
[global]
pid = $T/fpm.pid
error_log = $T/fpm.log
daemonize = yes
[smoke]
listen = $T/fpm.sock
listen.mode = 0600
pm = ondemand
pm.max_children = 2
catch_workers_output = yes
EOF
clean_env "$FPM" -n -t -y "$T/fpm.conf" 2>&1 | tee "$T/t.out" >&2
grep -q "test is successful" "$T/t.out" || smoke_fail "php-fpm -t failed"
smoke_ok "php-fpm -t"

clean_env "$FPM" -n -y "$T/fpm.conf"
for _ in $(seq 1 50); do [[ -S "$T/fpm.sock" ]] && break; sleep 0.1; done
[[ -S "$T/fpm.sock" ]] || { cat "$T/fpm.log" >&2; smoke_fail "php-fpm did not create its socket"; }
RESP="$(php "$HERE/fcgi-client.php" "$T/fpm.sock" "$T/www/index.php" "q=camel")"
assert_contains "$RESP" "X-Smoke: fpm" "FPM response header"
assert_contains "$RESP" "fpm-ok fpm-fcgi $VERSION q=camel" "FPM executes PHP over FastCGI"
kill -QUIT "$(cat "$T/fpm.pid")"
for _ in $(seq 1 50); do [[ -f "$T/fpm.pid" ]] || break; sleep 0.1; done
smoke_ok "php-fpm stopped"

# --- SPX: the profiler's web UI and HTTP profiling, as Burox configures them -------------
if [[ -f "$EXT/spx.so" ]]; then
  UI="$PKG/share/php-spx/web-ui"
  [[ -f "$UI/index.html" && -f "$UI/report.html" && -d "$UI/js" ]] || smoke_fail "SPX web UI missing in share/php-spx/web-ui"
  [[ -f "$PKG/share/licenses/spx/LICENSE" ]] || smoke_fail "SPX license missing"
  grep -q "GNU GENERAL PUBLIC LICENSE" "$PKG/share/licenses/spx/LICENSE" || smoke_fail "SPX license is not the GPL text"
  [[ -f "$PKG/share/licenses/spx/THIRD-PARTY-LICENSES.md" ]] || smoke_fail "SPX third-party notice missing"
  SRC_TGZ="$PKG/share/licenses/spx/source/php-spx-source.tar.gz"
  [[ -f "$SRC_TGZ" ]] || smoke_fail "SPX source (GPL Corresponding Source) missing"
  tar -tzf "$SRC_TGZ" | grep -q "^spx/src/php_spx.c$" || smoke_fail "SPX source archive is incomplete"
  smoke_ok "SPX web UI, license and source in the package"

  SPX_KEY="$(printf '0123456789abcdef%.0s' 1 2 3 4)"
  mkdir -p "$T/spx-data"
  cat >"$T/spx-fpm.conf" <<SPXCONF
[global]
pid = $T/spx-fpm.pid
error_log = $T/spx-fpm.log
daemonize = yes
[spx]
listen = $T/spx.sock
listen.mode = 0600
pm = ondemand
pm.max_children = 2
catch_workers_output = yes
SPXCONF
  clean_env "$FPM" -n -y "$T/spx-fpm.conf" -d "extension=$EXT/spx.so" -d spx.http_enabled=1 \
    -d "spx.http_key=$SPX_KEY" -d "spx.http_ip_whitelist=127.0.0.1,::1" -d "spx.http_ui_assets_dir=$UI" \
    -d "spx.data_dir=$T/spx-data"
  for _ in $(seq 1 50); do [[ -S "$T/spx.sock" ]] && break; sleep 0.1; done
  [[ -S "$T/spx.sock" ]] || { cat "$T/spx-fpm.log" >&2; smoke_fail "php-fpm with SPX did not create its socket"; }
  spx_fcgi() { php "$HERE/fcgi-client.php" "$T/spx.sock" "$T/www/index.php" "$@"; }
  R="$(spx_fcgi "SPX_KEY=$SPX_KEY&SPX_UI_URI=/")"
  assert_contains "$R" "SPX Control Panel" "SPX web UI for 127.0.0.1 with the key"
  R="$(spx_fcgi "SPX_KEY=$SPX_KEY&SPX_UI_URI=/" "::1")"
  assert_contains "$R" "SPX Control Panel" "SPX web UI for ::1 with the key"
  R="$(spx_fcgi "SPX_KEY=$SPX_KEY&SPX_UI_URI=/" "192.0.2.7")"
  assert_contains "$R" "fpm-ok" "no SPX web UI for another address, even with the key"
  [[ "$R" != *"SPX Control Panel"* ]] || smoke_fail "SPX answered a non-loopback address"
  R="$(spx_fcgi "SPX_KEY=wrong&SPX_UI_URI=/")"
  assert_contains "$R" "fpm-ok" "no SPX web UI with a wrong key"
  R="$(spx_fcgi "SPX_KEY=$SPX_KEY&SPX_ENABLED=1&q=spx")"
  assert_contains "$R" "fpm-ok fpm-fcgi $VERSION q=spx" "a profiled request still runs the script"
  for _ in $(seq 1 30); do compgen -G "$T/spx-data/spx-full-*.json" >/dev/null && break; sleep 0.1; done
  compgen -G "$T/spx-data/spx-full-*.json" >/dev/null || smoke_fail "SPX wrote no report"
  compgen -G "$T/spx-data/spx-full-*.txt.gz" >/dev/null || smoke_fail "SPX wrote no report data"
  spx_fcgi "SPX_ENABLED=1&q=nokey" >/dev/null
  spx_fcgi "SPX_KEY=$SPX_KEY&SPX_ENABLED=1&q=lan" "192.0.2.7" >/dev/null
  [[ "$(find "$T/spx-data" -name 'spx-full-*.json' | wc -l | tr -d ' ')" == "1" ]] \
    || smoke_fail "SPX profiled without the key or from another address"
  smoke_ok "SPX profiles only with the key, from loopback"
  kill -QUIT "$(cat "$T/spx-fpm.pid")"
  for _ in $(seq 1 50); do [[ -f "$T/spx-fpm.pid" ]] || break; sleep 0.1; done
fi
