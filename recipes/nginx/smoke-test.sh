#!/usr/bin/env bash
set -euo pipefail
# Smoke test for an unpacked nginx package: smoke-test.sh <package-root>
# config test, start on 127.0.0.1, HTTP 200, HTTPS + HTTP/2, stub_status,
# sub_filter, auth_request, realip, PCRE2, fastcgi_pass over a unix socket,
# HTTP/3 (QUIC) on UDP 127.0.0.1 only, then a clean stop.

# shellcheck source=../../scripts/lib/smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/smoke.sh"
FCGI_ECHO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib" && pwd)/fcgi_echo.py"
H3_PROBE_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/h3-probe.swift"

PKG="$(cd "${1:?usage: smoke-test.sh <package-root>}" && pwd)"
NGINX="$PKG/sbin/nginx"
[[ -x "$NGINX" ]] || smoke_fail "missing $NGINX"

T="$(mktemp -d /tmp/bxs-nginx.XXXXXX)"
FCGI_PID=""
cleanup() {
  if [[ -f "$T/logs/nginx.pid" ]]; then
    kill -TERM "$(cat "$T/logs/nginx.pid")" 2>/dev/null || true
    sleep 0.5
  fi
  [[ -n "$FCGI_PID" ]] && kill "$FCGI_PID" 2>/dev/null || true
  rm -rf "$T"
}
trap cleanup EXIT

# A port free on both TCP and UDP of 127.0.0.1: HTTPS and HTTP/3 share the number, as in Burox (ADR-023).
free_tcp_udp_port() {
  python3 -c '
import socket
for _ in range(50):
    t = socket.socket(); t.bind(("127.0.0.1", 0)); port = t.getsockname()[1]
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        u.bind(("127.0.0.1", port))
    except OSError:
        t.close(); continue
    u.close(); t.close(); print(port); break
else:
    raise SystemExit("no free TCP+UDP port")
'
}

# A CA and a leaf for 127.0.0.1 (IP SAN, serverAuth): the HTTP/3 client trusts only this CA.
make_h3_cert() {
  local d="$1"
  if ! {
    openssl ecparam -name prime256v1 -genkey -noout -out "$d/ca.key" &&
      openssl req -x509 -new -key "$d/ca.key" -sha256 -days 2 -subj '/CN=burox smoke CA' -out "$d/ca.pem" &&
      openssl ecparam -name prime256v1 -genkey -noout -out "$d/key.pem" &&
      openssl req -new -key "$d/key.pem" -subj '/CN=127.0.0.1' -out "$d/leaf.csr" &&
      printf 'subjectAltName=IP:127.0.0.1\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' >"$d/leaf.ext" &&
      openssl x509 -req -in "$d/leaf.csr" -CA "$d/ca.pem" -CAkey "$d/ca.key" -set_serial 2 -days 2 -sha256 \
        -extfile "$d/leaf.ext" -out "$d/cert.pem"
  } >/dev/null 2>&1; then
    smoke_fail "could not create the HTTP/3 test certificates"
  fi
}

HTTP_PORT="$(free_port)"
HTTPS_PORT="$(free_tcp_udp_port)"
mkdir -p "$T/conf" "$T/logs" "$T/temp" "$T/html/protected" "$T/html/denied"
cp "$PKG/etc-default/mime.types" "$PKG/etc-default/fastcgi_params" "$T/conf/"
echo "<?php // handled by the FastCGI echo backend" >"$T/html/test.php"
python3 "$FCGI_ECHO" "$T/fcgi.sock" &
FCGI_PID=$!
disown "$FCGI_PID" 2>/dev/null || true
make_h3_cert "$T/conf"
echo "burox-smoke-index" >"$T/html/index.html"
echo "burox-smoke-protected" >"$T/html/protected/index.html"
echo "should-not-see" >"$T/html/denied/index.html"

# Two workers, like Burox's front nginx: QUIC needs `reuseport` then (macOS has no eBPF routing).
# An open QUIC connection keeps a gracefully stopping worker alive until it idles out (seen on CI):
# worker_shutdown_timeout closes what is left after 5 s.
cat >"$T/conf/nginx.conf" <<EOF
worker_processes 2;
worker_shutdown_timeout 5s;
pid logs/nginx.pid;
error_log logs/error.log info;
events { worker_connections 64; }
http {
    include mime.types;
    access_log logs/access.log;
    client_body_temp_path temp/client_body;
    proxy_temp_path temp/proxy;
    fastcgi_temp_path temp/fastcgi;
    uwsgi_temp_path temp/uwsgi;
    scgi_temp_path temp/scgi;
    set_real_ip_from 127.0.0.1;
    real_ip_header X-Forwarded-For;

    server {
        listen 127.0.0.1:${HTTP_PORT};
        root html;
        location = /status { stub_status; }
        location = /sub {
            default_type text/html;
            sub_filter 'REPLACE-ME' 'replaced-ok';
            return 200 "<p>REPLACE-ME</p>";
        }
        location = /ip { default_type text/plain; return 200 "\$remote_addr"; }
        location /protected/ { auth_request /auth-yes; }
        location /denied/ { auth_request /auth-no; }
        location = /auth-yes { internal; return 204; }
        location = /auth-no { internal; return 403; }
        location ~ ^/re/(?<word>[a-z]+)\$ { default_type text/plain; return 200 "pcre:\$word"; }
        location ~ \.php\$ {
            include fastcgi_params;
            fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
            fastcgi_pass unix:$T/fcgi.sock;
        }
    }
    server {
        listen 127.0.0.1:${HTTPS_PORT} ssl;
        listen 127.0.0.1:${HTTPS_PORT} quic reuseport;
        http2 on;
        http3 on;
        ssl_certificate cert.pem;
        ssl_certificate_key key.pem;
        location = /h3 { default_type text/plain; return 200 "h3-ok \$server_protocol"; }
        location / { default_type text/plain; return 200 "tls-ok"; }
    }
}
EOF

V="$(clean_env "$NGINX" -V 2>&1)"
printf '%s\n' "$V" >&2
for m in http_ssl_module http_v2_module http_v3_module http_realip_module http_sub_module \
         http_auth_request_module http_stub_status_module pcre-jit; do
  assert_contains "$V" "--with-$m" "compiled with $m"
done
assert_contains "$V" "built with OpenSSL 3." "OpenSSL 3 statically linked"

clean_env "$NGINX" -p "$T/" -c conf/nginx.conf -e logs/error.log -t 2>&1 \
  | grep -q "test is successful" || smoke_fail "nginx -t failed"
smoke_ok "nginx -t"

clean_env "$NGINX" -p "$T/" -c conf/nginx.conf -e logs/error.log
wait_for_tcp "$HTTP_PORT" || { cat "$T/logs/error.log" >&2; smoke_fail "nginx did not start"; }
wait_for_tcp "$HTTPS_PORT" || smoke_fail "nginx TLS listener did not start"

BASE="http://127.0.0.1:$HTTP_PORT"
assert_contains "$(curl -fsS "$BASE/")" "burox-smoke-index" "HTTP 200 static file"
assert_contains "$(curl -fsS "$BASE/status")" "Active connections" "stub_status"
assert_contains "$(curl -fsS "$BASE/sub")" "replaced-ok" "sub_filter"
assert_contains "$(curl -fsS -H 'X-Forwarded-For: 10.1.2.3' "$BASE/ip")" "10.1.2.3" "realip"
assert_contains "$(curl -fsS "$BASE/protected/")" "burox-smoke-protected" "auth_request allow"
CODE="$(curl -s -o /dev/null -w '%{http_code}' "$BASE/denied/")"
[[ "$CODE" == "403" ]] || smoke_fail "auth_request deny: expected 403, got $CODE"
smoke_ok "auth_request deny"
assert_contains "$(curl -fsS "$BASE/re/camel")" "pcre:camel" "PCRE2 regex location"
F="$(curl -fsS "$BASE/test.php?x=1")"
assert_contains "$F" "fcgi-ok" "fastcgi_pass over unix socket"
assert_contains "$F" "SCRIPT_FILENAME=$T/html/test.php" "SCRIPT_FILENAME param"

TLS="$(curl -fsS -k --http2 -w ' proto=%{http_version}' "https://127.0.0.1:$HTTPS_PORT/")"
assert_contains "$TLS" "tls-ok" "HTTPS"
assert_contains "$TLS" "proto=2" "HTTP/2 over TLS"

# HTTP/3: the UDP socket is on 127.0.0.1 only (never *: or another address), and a real HTTP/3 request works.
# lsof may exit 1 on CI when it can't read other users' processes; its output still counts.
UDP="$(lsof -nP -iUDP:"$HTTPS_PORT" -Fn 2>/dev/null | sed -n 's/^n//p' | sort -u || true)"
[[ -n "$UDP" ]] || smoke_fail "no UDP socket on port $HTTPS_PORT (QUIC listener missing)"
while IFS= read -r name; do
  [[ "$name" == "127.0.0.1:$HTTPS_PORT" ]] || smoke_fail "QUIC listener on $name (only 127.0.0.1:$HTTPS_PORT allowed)"
done <<<"$UDP"
smoke_ok "QUIC listener only on UDP 127.0.0.1:$HTTPS_PORT"
command -v swiftc >/dev/null || smoke_fail "swiftc is needed for the HTTP/3 client (Xcode or the Command Line Tools)"
swiftc -O -module-cache-path "$T/swift-module-cache" -o "$T/h3-probe" "$H3_PROBE_SRC" >/dev/null 2>&1 \
  || smoke_fail "could not compile the HTTP/3 client"
H3="$(perl -e 'alarm 45; exec @ARGV' "$T/h3-probe" "https://127.0.0.1:$HTTPS_PORT/h3" "$T/conf/ca.pem" "h3-ok HTTP/3.0" 2>&1)" \
  || { printf '%s\n' "$H3" >&2; tail -n 20 "$T/logs/error.log" >&2; smoke_fail "HTTP/3 request"; }
assert_contains "$H3" "protocol=h3" "HTTP/3 over QUIC (URLSession)"

clean_env "$NGINX" -p "$T/" -c conf/nginx.conf -e logs/error.log -s quit
# worker_shutdown_timeout (5 s) bounds a worker that still holds a QUIC connection.
for _ in $(seq 1 100); do
  [[ -f "$T/logs/nginx.pid" ]] || break
  sleep 0.2
done
if [[ -f "$T/logs/nginx.pid" ]]; then
  MASTER="$(cat "$T/logs/nginx.pid")"
  ps -o pid,ppid,stat,etime,command -p "$MASTER" >&2 || true
  pgrep -l -P "$MASTER" >&2 || true
  lsof -nP -iUDP:"$HTTPS_PORT" >&2 2>/dev/null || true
  tail -n 40 "$T/logs/error.log" >&2
  smoke_fail "nginx did not stop"
fi
smoke_ok "graceful stop"
