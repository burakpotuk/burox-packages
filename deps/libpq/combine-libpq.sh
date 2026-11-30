#!/usr/bin/env bash
set -euo pipefail
# Pre-link a configured and built PostgreSQL tree's libpq into one relocatable
# object whose only global symbols are libpq's API (exports.txt).
#
#   combine-libpq.sh [--programs] <postgresql-source-root> <out.o>
#
# --programs: for linking PostgreSQL's own programs, which also link the frontend
# libpgcommon/libpgport/libpgfeutils. API symbols those libraries define as well
# (up to PostgreSQL 15: pg_char_to_encoding, pg_utf_mblen, ...) stay local here,
# so each side keeps its own copy, as with libpq.dylib.
#
# Why: libpq.a needs the "shlib" variants of libpgcommon/libpgport (e.g. plain
# pg_char_to_encoding), while PostgreSQL's own programs link the frontend variants
# (pg_char_to_encoding_private, ...). Linking both archives into one program gives
# duplicate symbols. Inside this object the helpers are local, exactly like
# inside libpq.dylib, so it links next to anything (programs, server modules,
# PHP) without clashes. OpenSSL and libSystem stay undefined: the program links
# them.
#
# Like the linker does for libpq.dylib, only the archive members libpq actually
# needs are taken (the others reference palloc() and friends, which do not exist
# outside the server and the frontend utilities).
# Kept identical in deps/libpq and deps/libpq-legacy (recipes/php/build.sh checks it).

PROGRAMS=0
if [[ "${1:-}" == "--programs" ]]; then PROGRAMS=1; shift; fi
SRC="$(cd "${1:?usage: combine-libpq.sh [--programs] <postgresql-source-root> <out.o>}" && pwd -P)"
OUT="${2:?usage: combine-libpq.sh [--programs] <postgresql-source-root> <out.o>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for a in interfaces/libpq/libpq.a common/libpgcommon_shlib.a port/libpgport_shlib.a; do
  d="$TMP/$(basename "$a" .a)"
  mkdir -p "$d"
  (cd "$d" && ar x "$SRC/src/$a")
done

# symbol -> archive member, for libpgcommon_shlib and libpgport_shlib
nm -g -A "$TMP"/libpgcommon_shlib/*.o "$TMP"/libpgport_shlib/*.o 2>/dev/null \
  | awk 'NF >= 2 && $(NF-1) ~ /^[TDSBC]$/ {sub(/:$/, "", $1); print $NF, $1}' | LC_ALL=C sort -u >"$TMP/providers"

find "$TMP/libpq" -name '*.o' | LC_ALL=C sort >"$TMP/selected"
while :; do
  # shellcheck disable=SC2046
  nm -g -A $(cat "$TMP/selected") 2>/dev/null >"$TMP/nm"
  awk 'NF >= 2 && $(NF-1) == "U" {print $NF}' "$TMP/nm" | LC_ALL=C sort -u >"$TMP/undefined"
  awk 'NF >= 2 && $(NF-1) ~ /^[TDSBC]$/ {print $NF}' "$TMP/nm" | LC_ALL=C sort -u >"$TMP/defined"
  LC_ALL=C comm -23 "$TMP/undefined" "$TMP/defined" >"$TMP/missing"
  LC_ALL=C join "$TMP/missing" "$TMP/providers" | awk '{print $2}' | LC_ALL=C sort -u \
    | LC_ALL=C comm -23 - "$TMP/selected" >"$TMP/new"
  [[ -s "$TMP/new" ]] || break
  LC_ALL=C sort -u "$TMP/selected" "$TMP/new" -o "$TMP/selected"
done

# "PQconnectdb   1" -> "_PQconnectdb" (Mach-O symbol names), only symbols that exist.
awk '/^[A-Za-z_]/ {print "_" $1}' "$SRC/src/interfaces/libpq/exports.txt" | LC_ALL=C sort -u \
  | LC_ALL=C comm -12 - "$TMP/defined" >"$TMP/exports"
if [[ "$PROGRAMS" == "1" ]]; then
  for a in common/libpgcommon.a port/libpgport.a fe_utils/libpgfeutils.a; do
    [[ -f "$SRC/src/$a" ]] || { echo "combine-libpq: build src/$a first" >&2; exit 1; }
  done
  nm -g "$SRC/src/common/libpgcommon.a" "$SRC/src/port/libpgport.a" "$SRC/src/fe_utils/libpgfeutils.a" 2>/dev/null \
    | awk 'NF >= 2 && $(NF-1) ~ /^[TDSBC]$/ {print $NF}' | LC_ALL=C sort -u >"$TMP/frontend"
  LC_ALL=C comm -23 "$TMP/exports" "$TMP/frontend" >"$TMP/exports.programs"
  mv "$TMP/exports.programs" "$TMP/exports"
fi
[[ -s "$TMP/exports" ]] || { echo "combine-libpq: no exported symbols found" >&2; exit 1; }
# shellcheck disable=SC2046
ld -r -arch arm64 -exported_symbols_list "$TMP/exports" -o "$OUT" $(cat "$TMP/selected")

# libpq must not call exit() (upstream's libpq-refs-stamp check, done here on the
# code libpq really contains; OpenSSL is linked later and not part of it).
if nm -u "$OUT" | grep -E '^_(exit|_exit|abort_exit)$'; then
  echo "combine-libpq: libpq calls exit()" >&2
  exit 1
fi
echo "combine-libpq: $(wc -l <"$TMP/selected" | tr -d ' ') objects, $(wc -l <"$TMP/exports" | tr -d ' ') exported symbols -> $OUT" >&2
