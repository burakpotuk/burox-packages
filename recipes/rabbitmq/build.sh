#!/usr/bin/env bash
set -euo pipefail
# RabbitMQ with its own Erlang/OTP, in one package (ADR-019).
#
#   lib/erlang/    Erlang/OTP from source (extras/otp.json): OpenSSL 3 from deps/
#                  linked statically into the crypto NIF, built-in zlib, macOS's
#                  ncurses for the shell, JIT on. Relocatable: bin/erl finds its
#                  root by walking up from its own path to the erts-<vsn> folder,
#                  so the compiled-in prefix below never exists.
#   lib/rabbitmq/  RabbitMQ's "generic-unix-latest-toolchain" release (the one the
#                  official Docker image uses with the same Erlang), unmodified.
#                  The server is lib/rabbitmq/sbin/rabbitmq-server; it runs the
#                  `erl` first in PATH, so the caller puts lib/erlang/bin first.
#
# RabbitMQ has no native code: every Mach-O in the package is Erlang's.
COMPILED_PREFIX="/opt/burox/erlang"
# common.sh exports TARGET_ARCH=arm64; make's built-in %.o rule appends it to the
# compiler command line, where clang takes it for a file name (ADR-012).
unset TARGET_ARCH

OTP_SRC="$EXTRAS_DIR/otp"
[[ -f "$OTP_SRC/OTP_VERSION" ]] || { echo "extras/otp is missing" >&2; exit 1; }
OTP_VERSION="$(tr -d ' \n' <"$OTP_SRC/OTP_VERSION")"
[[ -x "$SRC_DIR/sbin/rabbitmq-server" && -d "$SRC_DIR/plugins" ]] || { echo "unexpected RabbitMQ archive layout" >&2; exit 1; }

# --- Erlang/OTP -------------------------------------------------------------------
# The applications RabbitMQ uses (the official Docker image leaves out the same
# ones); wx, ODBC and Java need libraries that are not on a clean Mac anyway.
OTP_OPTS=(
  --prefix="$COMPILED_PREFIX"
  --with-ssl="$DEPS_PREFIX"
  --disable-dynamic-ssl-lib
  --with-ssl-rpath=no
  --enable-builtin-zlib
  --enable-jit
  --enable-deterministic-build
  --disable-sctp
  --without-javac
  --without-wx --without-odbc --without-jinterface
  --without-common_test --without-debugger --without-dialyzer --without-diameter
  --without-edoc --without-erl_docgen --without-et --without-eunit --without-ftp
  --without-megaco --without-observer --without-reltool --without-snmp --without-ssh
  --without-tftp
)
(
  cd "$OTP_SRC"
  export ERL_TOP="$OTP_SRC"
  if ! ./configure "${OTP_OPTS[@]}"; then
    for log in config.log erts/config.log lib/crypto/config.log; do
      [[ -f "$log" ]] && { echo "---- tail of $log ----" >&2; tail -n 80 "$log" >&2; }
    done
    exit 1
  fi
  # configure only warns about applications it had to skip (lib/<app>/SKIP); these
  # are not optional for RabbitMQ (TLS, password hashing, the metadata store).
  for app in crypto ssl public_key asn1 inets mnesia os_mon sasl; do
    if [[ -f "lib/$app/SKIP" ]]; then echo "configure skipped $app: $(cat "lib/$app/SKIP")" >&2; exit 1; fi
  done
  make -j"$JOBS"
  make install DESTDIR="$WORK_DIR/install"
)

OTP_ROOT="$WORK_DIR/install$COMPILED_PREFIX/lib/erlang"
ERTS_DIR="$(find "$OTP_ROOT" -maxdepth 1 -type d -name 'erts-*' -exec basename {} \; | head -n1)"
[[ -x "$OTP_ROOT/bin/erl" && -x "$OTP_ROOT/$ERTS_DIR/bin/beam.smp" && -x "$OTP_ROOT/$ERTS_DIR/bin/epmd" ]] || {
  echo "unexpected Erlang install layout" >&2; find "$OTP_ROOT" -maxdepth 2 >&2; exit 1; }
CRYPTO_NIF="$(find "$OTP_ROOT/lib" -path '*/crypto-*/priv/lib/crypto.so' | head -n1)"
[[ -n "$CRYPTO_NIF" ]] || { echo "the crypto NIF was not built" >&2; exit 1; }

mkdir -p "$STAGE_DIR/lib"
cp -R "$OTP_ROOT" "$STAGE_DIR/lib/erlang"
ERL_STAGE="$STAGE_DIR/lib/erlang"
# Only what runs: no sources, headers, examples, docs or static libraries (the
# package may not ship .a files; they are for compiling NIFs and C nodes).
find "$ERL_STAGE" -type d \( -name src -o -name include -o -name examples -o -name doc -o -name c_src \) -prune -exec rm -rf {} +
find "$ERL_STAGE" -type f \( -name '*.a' -o -name '*.la' \) -delete
rm -rf "${ERL_STAGE:?}/misc" "${ERL_STAGE:?}/usr" "${ERL_STAGE:?}/man"
# The install keeps a copy of the compiled-in prefix in a few scripts that only
# matter when the tree is not relocated (Install, the 'start' examples).
rm -f "$ERL_STAGE/Install" "$ERL_STAGE/bin/start" "$ERL_STAGE/bin/start_erl" "$ERL_STAGE/$ERTS_DIR/bin/start"
rm -f "$ERL_STAGE/$ERTS_DIR/bin/start_erl.src" "$ERL_STAGE/$ERTS_DIR/bin/start.src"
find "$ERL_STAGE" -type d -empty -delete

# --- RabbitMQ ---------------------------------------------------------------------
mkdir -p "$STAGE_DIR/lib/rabbitmq" "$STAGE_DIR/share/licenses/rabbitmq" "$STAGE_DIR/share/licenses/erlang"
for entry in sbin escript plugins etc; do
  cp -R "$SRC_DIR/$entry" "$STAGE_DIR/lib/rabbitmq/"
done
cp "$SRC_DIR"/LICENSE* "$STAGE_DIR/share/licenses/rabbitmq/"
cp "$OTP_SRC/LICENSE.txt" "$STAGE_DIR/share/licenses/erlang/LICENSE.txt"
if [[ -d "$OTP_SRC/LICENSES" ]]; then
  cp -R "$OTP_SRC/LICENSES" "$STAGE_DIR/share/licenses/erlang/LICENSES"
fi

# Nothing in RabbitMQ may be native code (it would not be built for this Mac).
if find "$STAGE_DIR/lib/rabbitmq" -type f -exec file -b {} + | grep -q '^Mach-O'; then
  echo "the RabbitMQ release unexpectedly contains Mach-O files" >&2; exit 1
fi

OPENSSL_VERSION="$(sed -n 's/^#[[:space:]]*define OPENSSL_FULL_VERSION_STR "\(.*\)"/\1/p' \
                   "$DEPS_PREFIX/include/openssl/opensslv.h")"
cat >"$WORK_DIR/meta.json" <<JSON
{
  "upstream": "https://www.rabbitmq.com/",
  "license": "MPL-2.0 (RabbitMQ), Apache-2.0 (Erlang/OTP)",
  "erlang": "$OTP_VERSION",
  "erts": "${ERTS_DIR#erts-}",
  "openssl": "$OPENSSL_VERSION",
  "usage": "PATH=<pkg>/lib/erlang/bin:/usr/bin:/bin RUNNING_UNDER_SYSTEMD=true RABBITMQ_CONFIG_FILE=<rabbitmq.conf> RABBITMQ_MNESIA_BASE=<data> ERL_EPMD_ADDRESS=127.0.0.1 HOME=<cookie dir> <pkg>/lib/rabbitmq/sbin/rabbitmq-server; stop with SIGTERM; then <pkg>/lib/erlang/bin/epmd -kill (ERL_EPMD_PORT set) stops the epmd it started"
}
JSON
