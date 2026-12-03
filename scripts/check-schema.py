#!/usr/bin/env python3
"""Validate the folder GitHub Pages publishes (pages workflow, ADR-018).

    check-schema.py SITE_DIR

1. SITE_DIR holds only .html and .json files: no hidden files, no links
   (whatever is in it is published).
2. Every .json file in it is strict JSON (no duplicate keys, no NaN).
3. schema/burox.schema.json is a valid draft 2020-12 schema whose $id is the
   address Burox writes into every .burox.json ("$schema").
4. Every schema/examples/*.burox.json is valid and names that address.
5. The edge cases below that Burox reads are accepted, and the hostile or
   mistyped files are refused at the expected place, so the schema can't
   quietly become permissive.

Needs the jsonschema package (scripts/schema-requirements.txt). The schema's
source of truth is the Burox app repository (its scripts/sync-schema.sh).
"""
import json
import os
import sys

from jsonschema import Draft202012Validator
from jsonschema.exceptions import SchemaError

SCHEMA_URL = "https://burakpotuk.github.io/burox-packages/schema/burox.schema.json"
DRAFT = "https://json-schema.org/draft/2020-12/schema"
SCHEMA_PATH = os.path.join("schema", "burox.schema.json")
EXAMPLES_DIR = os.path.join("schema", "examples")
ALLOWED_SUFFIXES = (".html", ".json")

# Files Burox reads: the schema must not flag them.
ACCEPTED = [
    ("only the version", {"version": 1}),
    ("project folder itself as document root", {"version": 1, "public": ""}),
    ("nested document root", {"version": 1, "public": "frontend/web"}),
    ("php.ini values in other spellings", {"version": 1, "php_ini": {
        "memory_limit": "512m", "display_errors": "true", "opcache.enable": "0", "max_input_time": "-1",
        "error_reporting": "(E_ALL & ~E_DEPRECATED) | 8", "date.timezone": "America/Argentina/Buenos_Aires"}}),
    ("PostgreSQL major version", {"version": 1, "databases": [{"engine": "postgresql", "version": "18", "name": "shop"}]}),
    ("deep alias", {"version": 1, "aliases": ["a.b-c.d0"]}),
    ("highest port", {"version": 1, "framework": "proxy", "proxy_port": 65535}),
    ("policy with one rule", {"version": 1, "policy": {"min_burox": "2026.12.1"}}),
    ("Bun line with a two-digit minor", {"version": 1, "bun": "1.10"}),
]

# (what, document, the path the schema must report, "/"-joined like databases/0/name)
REFUSED = [
    ("not an object", [1, 2], ""),
    ("no version", {"domain": "shop"}, ""),
    ("version 2", {"version": 2}, "version"),
    ("version as a string", {"version": "1"}, "version"),
    ("unknown key", {"version": 1, "postInstall": "rm -rf ~"}, ""),
    ("$schema not a string", {"version": 1, "$schema": 42}, "$schema"),
    ("domain with ;", {"version": 1, "domain": "a;b"}, "domain"),
    ("domain with upper case", {"version": 1, "domain": "Shop"}, "domain"),
    ("domain with the TLD", {"version": 1, "domain": "shop.test"}, "domain"),
    ("domain starting with -", {"version": 1, "domain": "-shop"}, "domain"),
    ("reserved domain", {"version": 1, "domain": "burox"}, "domain"),
    ("alias with an empty label", {"version": 1, "aliases": ["a..b"]}, "aliases/0"),
    ("alias label ending with -", {"version": 1, "aliases": ["api-.shop"]}, "aliases/0"),
    ("reserved alias", {"version": 1, "aliases": ["mail.burox"]}, "aliases/0"),
    ("21 aliases", {"version": 1, "aliases": ["a%d" % i for i in range(21)]}, "aliases"),
    ("unknown server", {"version": 1, "server": "caddy"}, "server"),
    ("PHP without minor", {"version": 1, "php": "8"}, "php"),
    ("PHP with patch", {"version": 1, "php": "8.3.1"}, "php"),
    ("document root outside", {"version": 1, "public": "../../etc"}, "public"),
    ("absolute document root", {"version": 1, "public": "/etc"}, "public"),
    ("document root with trailing /", {"version": 1, "public": "public/"}, "public"),
    ("hidden document root", {"version": 1, "public": ".git"}, "public"),
    ("unknown framework", {"version": 1, "framework": "rails"}, "framework"),
    ("privileged port", {"version": 1, "proxy_port": 80}, "proxy_port"),
    ("port out of range", {"version": 1, "proxy_port": 70000}, "proxy_port"),
    ("port as a string", {"version": 1, "proxy_port": "5173"}, "proxy_port"),
    ("php.ini key outside the PHP screen", {"version": 1, "php_ini": {"disable_functions": ""}}, "php_ini"),
    ("php.ini size with a fraction", {"version": 1, "php_ini": {"memory_limit": "1.5G"}}, "php_ini/memory_limit"),
    ("php.ini line injection", {"version": 1, "php_ini": {"memory_limit": "1G\nauto_prepend_file=/tmp/x"}},
     "php_ini/memory_limit"),
    ("no -1 for upload size", {"version": 1, "php_ini": {"upload_max_filesize": "-1"}}, "php_ini/upload_max_filesize"),
    ("no -1 for execution time", {"version": 1, "php_ini": {"max_execution_time": "-1"}}, "php_ini/max_execution_time"),
    ("php.ini switch", {"version": 1, "php_ini": {"display_errors": "maybe"}}, "php_ini/display_errors"),
    ("error_reporting call", {"version": 1, "php_ini": {"error_reporting": "E_ALL; system()"}}, "php_ini/error_reporting"),
    ("php.ini value not a string", {"version": 1, "php_ini": {"max_input_vars": 5000}}, "php_ini/max_input_vars"),
    ("time zone path", {"version": 1, "php_ini": {"date.timezone": "../etc/passwd"}}, "php_ini/date.timezone"),
    ("extension with a command", {"version": 1, "extensions": ["intl; curl evil"]}, "extensions/0"),
    ("extra database key", {"version": 1, "databases": [{"engine": "mariadb", "version": "11.4", "name": "x", "sql": "DROP"}]},
     "databases/0"),
    ("database without a name", {"version": 1, "databases": [{"engine": "mariadb", "version": "11.4"}]}, "databases/0"),
    ("unknown database engine", {"version": 1, "databases": [{"engine": "mongodb", "version": "7.0", "name": "x"}]},
     "databases/0/engine"),
    ("PostgreSQL with a minor", {"version": 1, "databases": [{"engine": "postgresql", "version": "17.2", "name": "x"}]},
     "databases/0/version"),
    ("MariaDB without a minor", {"version": 1, "databases": [{"engine": "mariadb", "version": "11", "name": "x"}]},
     "databases/0/version"),
    ("database name with upper case", {"version": 1, "databases": [{"engine": "mysql", "version": "8.4", "name": "Shop"}]},
     "databases/0/name"),
    ("system database", {"version": 1, "databases": [{"engine": "mysql", "version": "8.4", "name": "mysql"}]},
     "databases/0/name"),
    ("PostgreSQL system name", {"version": 1, "databases": [{"engine": "postgresql", "version": "18", "name": "pg_shadow"}]},
     "databases/0/name"),
    ("11 databases", {"version": 1, "databases": [{"engine": "mariadb", "version": "11.4", "name": "d%d" % i}
                                                  for i in range(11)]}, "databases"),
    ("unknown service", {"version": 1, "services": ["cassandra"]}, "services/0"),
    ("repeated service", {"version": 1, "services": ["redis", "redis"]}, "services"),
    ("Xdebug as a string", {"version": 1, "xdebug": "yes"}, "xdebug"),
    ("Node.js with v", {"version": 1, "node": "v24"}, "node"),
    ("Node.js with a minor", {"version": 1, "node": "24.1"}, "node"),
    ("Node.js as a number", {"version": 1, "node": 24}, "node"),
    ("Bun with a patch", {"version": 1, "bun": "1.3.14"}, "bun"),
    ("Bun with v", {"version": 1, "bun": "v1.3"}, "bun"),
    ("Bun major only", {"version": 1, "bun": "1"}, "bun"),
    ("Bun as a number", {"version": 1, "bun": 1.3}, "bun"),
    ("empty policy", {"version": 1, "policy": {}}, "policy"),
    ("unknown policy rule", {"version": 1, "policy": {"max_php": "8.4"}}, "policy"),
    ("empty allowed_php", {"version": 1, "policy": {"allowed_php": []}}, "policy/allowed_php"),
    ("pre-release min_burox", {"version": 1, "policy": {"min_burox": "1.2-beta"}}, "policy/min_burox"),
    ("Node.js code name in policy", {"version": 1, "policy": {"allowed_node": ["lts"]}}, "policy/allowed_node/0"),
]

failures = []


def fail(message):
    failures.append(message)
    if os.environ.get("GITHUB_ACTIONS") == "true":
        print("::error::" + message, file=sys.stderr)
    else:
        print("FAIL  " + message, file=sys.stderr)


def ok(message, since=None):
    """PASS, unless a check failed since `since` (the number of failures before the check)."""
    if since is None or len(failures) == since:
        print("PASS  " + message)


def _no_duplicates(pairs):
    keys = [key for key, _ in pairs]
    repeated = sorted({key for key in keys if keys.count(key) > 1})
    if repeated:
        raise ValueError("duplicate key(s): " + ", ".join(repeated))
    return dict(pairs)


def _no_constant(name):
    raise ValueError("not JSON: " + name)


def load_json(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle, object_pairs_hook=_no_duplicates, parse_constant=_no_constant)


def check_site(site):
    """Only .html and .json files, nothing hidden, no links. Returns the JSON files."""
    before = len(failures)
    json_files = []
    for folder, folders, files in os.walk(site):
        for name in sorted(folders + files):
            path = os.path.join(folder, name)
            relative = os.path.relpath(path, site)
            if os.path.islink(path):
                fail("%s is a link; Pages would publish what it points to" % relative)
            elif name.startswith("."):
                fail("%s is hidden; keep site/ to what is published" % relative)
            elif name in files and not name.endswith(ALLOWED_SUFFIXES):
                fail("%s: only .html and .json files belong in site/" % relative)
            elif name.endswith(".json"):
                json_files.append(path)
        folders[:] = [name for name in folders if not os.path.islink(os.path.join(folder, name))]
    if not os.path.isfile(os.path.join(site, "index.html")):
        fail("index.html is missing")
    ok("site/ holds only .html and .json files", before)
    return json_files


def check_json(paths):
    before = len(failures)
    loaded = {}
    for path in sorted(paths):
        try:
            loaded[path] = load_json(path)
        except (ValueError, OSError) as error:
            fail("%s: %s" % (path, error))
    ok("%d JSON files are strict JSON" % len(loaded), before)
    return loaded


def error_paths(validator, document):
    return sorted("/".join(str(part) for part in error.absolute_path) for error in validator.iter_errors(document))


def check_schema(site, loaded):
    path = os.path.join(site, SCHEMA_PATH)
    schema = loaded.get(path)
    if not isinstance(schema, dict):
        fail("%s is missing or not an object" % SCHEMA_PATH)
        return None
    if schema.get("$schema") != DRAFT:
        fail("%s: $schema is %r, not %s" % (SCHEMA_PATH, schema.get("$schema"), DRAFT))
    if schema.get("$id") != SCHEMA_URL:
        fail("%s: $id is %r, not %s" % (SCHEMA_PATH, schema.get("$id"), SCHEMA_URL))
    try:
        Draft202012Validator.check_schema(schema)
    except SchemaError as error:
        fail("%s is not a valid draft 2020-12 schema: %s" % (SCHEMA_PATH, error.message))
        return None
    ok("%s is a valid draft 2020-12 schema with $id %s" % (SCHEMA_PATH, SCHEMA_URL))
    return Draft202012Validator(schema)


def check_examples(site, loaded, validator):
    folder = os.path.join(site, EXAMPLES_DIR)
    examples = sorted(path for path in loaded if os.path.dirname(path) == folder and path.endswith(".burox.json"))
    if not examples:
        fail("no examples in %s" % EXAMPLES_DIR)
    for path in examples:
        document = loaded[path]
        name = os.path.relpath(path, site)
        if not isinstance(document, dict) or document.get("$schema") != SCHEMA_URL:
            fail('%s: its "$schema" must be %s' % (name, SCHEMA_URL))
            continue
        errors = ["%s: %s" % ("/".join(str(p) for p in e.absolute_path) or "(root)", e.message)
                  for e in validator.iter_errors(document)]
        if errors:
            fail("%s is refused: %s" % (name, "; ".join(errors)))
        else:
            ok("%s is valid" % name)


def check_cases(validator):
    before = len(failures)
    for what, document in ACCEPTED:
        errors = error_paths(validator, document)
        if errors:
            fail("accepted case %r is refused at %s" % (what, errors))
    ok("%d edge cases Burox reads are accepted" % len(ACCEPTED), before)
    before = len(failures)
    for what, document, expected in REFUSED:
        errors = error_paths(validator, document)
        if expected not in errors:
            fail("hostile case %r: expected an error at %r, got %s" % (what, expected or "(root)", errors or "none"))
    ok("%d hostile or mistyped files are refused at the expected place" % len(REFUSED), before)


def main():
    if len(sys.argv) != 2 or not os.path.isdir(sys.argv[1]):
        print("usage: check-schema.py SITE_DIR", file=sys.stderr)
        return 2
    site = sys.argv[1]
    loaded = check_json(check_site(site))
    validator = check_schema(site, loaded)
    if validator is not None:
        check_examples(site, loaded, validator)
        check_cases(validator)
    if failures:
        print("%d check(s) failed" % len(failures), file=sys.stderr)
        return 1
    print("all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
