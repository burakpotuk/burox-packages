#!/usr/bin/env bash
set -euo pipefail
# MySQL Community Server: Oracle's official macOS arm64 tarball, trimmed and
# repackaged without modifying any binary.
#
# Verification: fetch-source.sh checks the pinned SHA-256 and Oracle's detached
# GPG signature (MySQL Release Engineering, B7B3B788A8D3785C). Here every Mach-O
# that is kept must carry a valid Developer ID signature from Oracle (Team
# VB5E2TV963); package.sh leaves such signatures untouched.
#
# Oracle's programs load their own OpenSSL 3, protobuf, Kerberos and FIDO
# libraries from lib/ (and lib/plugin/) through @loader_path. versions.json
# declares "bundledLibraries", so verify-relocatable accepts those references,
# but only when they resolve inside the package (docs/DECISIONS.md).
ORACLE_TEAM_ID="VB5E2TV963"
S="$SRC_DIR"
[[ -x "$S/bin/mysqld" ]] || { echo "bin/mysqld not found in the archive" >&2; exit 1; }

# Server, client and the tools Burox uses (initialize, dump/restore, admin,
# timezones). Debug builds, Perl wrappers and interactive helpers are left out.
PROGRAMS=(mysqld mysql mysqldump mysqladmin mysqlbinlog mysqlcheck mysqlimport mysqlshow
          mysqlslap mysql_tzinfo_to_sql my_print_defaults perror mysql_config_editor
          innochecksum ibd2sdi)
mkdir -p "$STAGE_DIR/bin" "$STAGE_DIR/lib/plugin" "$STAGE_DIR/share/licenses/mysql"
for p in "${PROGRAMS[@]}"; do
  if [[ -f "$S/bin/$p" ]]; then cp -p "$S/bin/$p" "$STAGE_DIR/bin/$p"; fi
done
# bin/ holds symlinks to the protobuf dylibs that mysqld loads via @loader_path.
for l in "$S"/bin/*.dylib; do
  [[ -e "$l" ]] && cp -P "$l" "$STAGE_DIR/bin/"
done

# Libraries: every dylib (and its version symlinks), ICU data for REGEXP (lib/private).
cp -P "$S"/lib/*.dylib "$STAGE_DIR/lib/"
[[ -d "$S/lib/private" ]] && cp -R "$S/lib/private" "$STAGE_DIR/lib/"

# Plugins and components, without debug builds, examples and MeCab (needs a dictionary).
for f in "$S"/lib/plugin/*; do
  case "$(basename "$f")" in
    debug|ha_example.so|ha_mock.so|rewrite_example.so|mypluglib.so|libpluginmecab.so|*test*) continue ;;
  esac
  cp -RP "$f" "$STAGE_DIR/lib/plugin/"
done

# Error messages, character sets and the SQL scripts mysqld reads at initialize time.
for f in "$S"/share/*; do
  [[ "$(basename "$f")" == "aclocal" ]] && continue
  cp -R "$f" "$STAGE_DIR/share/"
done
cp "$S/LICENSE" "$S/README" "$STAGE_DIR/share/licenses/mysql/"

# Every Mach-O must be Oracle's, untouched.
COUNT=0
while IFS= read -r -d '' f; do
  file -b "$f" | grep -q '^Mach-O' || continue
  codesign --verify --strict "$f"
  info="$(codesign -dv --verbose=2 "$f" 2>&1)"
  if ! grep -q "^TeamIdentifier=$ORACLE_TEAM_ID\$" <<<"$info" \
     || ! grep -q "^Authority=Developer ID Application: Oracle America" <<<"$info"; then
    printf '%s\n' "$info" >&2
    echo "${f#"$STAGE_DIR"/} is not signed by Oracle's Developer ID ($ORACLE_TEAM_ID)" >&2; exit 1
  fi
  COUNT=$((COUNT + 1))
done < <(find "$STAGE_DIR" -type f -print0)
echo "mysql: $COUNT Mach-O files, all with Oracle's Developer ID signature (Team $ORACLE_TEAM_ID)" >&2

cat >"$WORK_DIR/meta.json" <<JSON
{
  "engine": "mysql",
  "upstream": "https://dev.mysql.com/downloads/mysql/",
  "signedBy": "Developer ID Application: Oracle America, Inc. ($ORACLE_TEAM_ID)",
  "usage": "bin/mysqld --defaults-file=<my.cnf> (first start: bin/mysqld --defaults-file=<my.cnf> --initialize-insecure)"
}
JSON
