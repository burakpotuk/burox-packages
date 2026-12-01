#!/usr/bin/env python3
"""Security data for the signed manifest (Burox ADR-092, this repo's ADR-017).

The manifest gets a "security" part: published vulnerabilities (CVE) of the
packages Burox ships and the end of upstream security support per version line.
It is signed together with the packages, so the app needs no other endpoint and
trusts nothing unsigned.

    advisories.py build --manifest out/manifest.json --out out/security.json
                        [--previous PUBLISHED_MANIFEST] [--from-dir DIR]
    advisories.py embed --manifest out/manifest.json --security out/security.json
    advisories.py check [advisories/sources.json] [advisories/overrides.json]

build
    For every version of a package listed in advisories/sources.json that the
    manifest offers, asks the NVD CVE API (CPE match) which CVEs affect it and
    endoflife.date when each version line's support ends. Only the product's
    CPE name and a version number are sent; nothing about anyone's Mac.
    Ranges are kept only when they contain a version Burox has published.
    advisories/overrides.json can ignore a CVE (with a reason) or add one by
    hand (a vendor advisory NVD hasn't analysed yet).
    If a source can't be reached, the security part of --previous (the
    published manifest, verified by the caller) is reused unchanged, so a
    network problem never removes warnings. Without it nothing is written.
    NVD_API_KEY (optional) raises NVD's rate limit.
    --from-dir reads canned answers instead of the network (self-tests):
    DIR/nvd/<vendor>_<product>_<version>.json and DIR/eol/<slug>.json.

embed
    Checks the security part with the same rules as the app and puts it into
    the manifest (before signing). Any invalid entry fails the run.

check
    Validates the configuration files (lint).
"""
import argparse
import datetime
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

NVD_API = "https://services.nvd.nist.gov/rest/json/cves/2.0"
EOL_API = "https://endoflife.date/api/v1/products/%s/"
USER_AGENT = "burox-packages-advisories"

ID_RE = re.compile(r"^[A-Z][A-Z0-9]{1,15}-[0-9A-Za-z][0-9A-Za-z._:-]{0,63}$")
NAME_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,63}$")
VERSION_RE = re.compile(r"^[0-9A-Za-z][0-9A-Za-z._+-]{0,63}$")
SOURCE_RE = re.compile(r"^[a-z0-9][a-z0-9._-]{0,31}$")
CPE_RE = re.compile(r"^[a-z0-9_.-]+:[a-z0-9_.+-]+$")
GHSA_RE = re.compile(r"GHSA-[0-9a-z]{4}-[0-9a-z]{4}-[0-9a-z]{4}")
REVISION_RE = re.compile(r"_[0-9]+$")
SEVERITIES = ("unknown", "low", "medium", "high", "critical")
MAX_ADVISORIES, MAX_EOL, MAX_RANGES, MAX_ALIASES, MAX_SUMMARY, MAX_URL = 5000, 1000, 32, 10, 2000, 500
SUMMARY_LIMIT = 1000


class FetchError(Exception):
    pass


def fail(msg):
    print("error: " + msg, file=sys.stderr)
    sys.exit(1)


def warn(msg):
    prefix = "::warning::" if os.environ.get("GITHUB_ACTIONS") == "true" else "warning: "
    print(prefix + msg, file=sys.stderr)


def iso(dt):
    return dt.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


# --- versions (the same rules as the app's AdvisoryMatcher) --------------------------------

def pieces(version):
    return [p for p in re.split(r"[._+-]", version) if p != ""]


def is_newer(lhs, rhs):
    """PackageVersion.isNewer: natural order, numbers before words, longer wins a tie."""
    left, right = pieces(lhs), pieces(rhs)
    for a, b in zip(left, right):
        if a == b:
            continue
        an, bn = a.isdigit(), b.isdigit()
        if an and bn:
            if int(a) != int(b):
                return int(a) > int(b)
            continue
        if an != bn:
            return an
        return a > b
    return len(left) > len(right)


def upstream(version):
    return REVISION_RE.sub("", version)


def has_revision(version):
    return REVISION_RE.search(version) is not None


def is_older(version, bound):
    return is_newer(bound, version if has_revision(bound) else upstream(version))


def is_after(version, last):
    value = version if has_revision(last) else upstream(version)
    lp, vp = pieces(last), pieces(value)
    compared = ".".join(vp[:len(lp)]) if len(vp) > len(lp) else value
    return is_newer(compared, last)


def contains(rng, version):
    introduced = rng.get("introduced", "0")
    if introduced != "0" and is_older(version, introduced):
        return False
    if rng.get("fixed"):
        return is_older(version, rng["fixed"])
    if rng.get("lastAffected"):
        return not is_after(version, rng["lastAffected"])
    return True


def belongs(version, line):
    if not line[:1].isdigit():
        return True
    return version == line or any(version.startswith(line + sep) for sep in "._-")


# --- validation (the same rules as the app's PackageSecurityCheck) --------------------------

def is_text(value):
    if not isinstance(value, str) or not value.strip() or len(value) > MAX_SUMMARY:
        return False
    for ch in value:
        code = ord(ch)
        if code < 0x20 or 0x7F <= code <= 0x9F or 0x202A <= code <= 0x202E or 0x2066 <= code <= 0x2069:
            return False
    return True


def advisory_problems(adv):
    problems = []
    if not isinstance(adv, dict):
        return ["not an object"]
    if not ID_RE.match(str(adv.get("id", ""))):
        problems.append("id")
    if not NAME_RE.match(str(adv.get("package", ""))):
        problems.append("package")
    aliases = adv.get("aliases", [])
    if not isinstance(aliases, list) or len(aliases) > MAX_ALIASES or not all(isinstance(a, str) and ID_RE.match(a) for a in aliases):
        problems.append("aliases")
    if adv.get("severity", "unknown") not in SEVERITIES:
        problems.append("severity")
    score = adv.get("score")
    if score is not None and (not isinstance(score, (int, float)) or isinstance(score, bool) or not 0 <= score <= 10):
        problems.append("score")
    if not is_text(adv.get("summary")):
        problems.append("summary")
    url = adv.get("url")
    if url is not None:
        parsed = urllib.parse.urlparse(url) if isinstance(url, str) else None
        if not parsed or parsed.scheme != "https" or not parsed.netloc or len(url) > MAX_URL:
            problems.append("url")
    published = adv.get("published")
    if published is not None and not (isinstance(published, str) and re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$", published)):
        problems.append("published")
    ranges = adv.get("affected")
    if not isinstance(ranges, list) or not 1 <= len(ranges) <= MAX_RANGES:
        problems.append("affected")
    else:
        for rng in ranges:
            if not isinstance(rng, dict) or ("fixed" in rng and "lastAffected" in rng) \
                    or not all(isinstance(b, str) and VERSION_RE.match(b)
                               for b in [rng.get("introduced", "0")] + [rng[k] for k in ("fixed", "lastAffected") if k in rng]):
                problems.append("affected range %r" % (rng,))
    return problems


def eol_problems(entry):
    if not isinstance(entry, dict) or not NAME_RE.match(str(entry.get("package", ""))) \
            or not VERSION_RE.match(str(entry.get("line", ""))) \
            or not re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$", str(entry.get("date", ""))):
        return ["end of life entry %r" % (entry,)]
    return []


def security_problems(sec):
    if not isinstance(sec, dict):
        return ["security part is not an object"]
    problems = []
    if not re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$", str(sec.get("updatedAt", ""))):
        problems.append("updatedAt")
    sources = sec.get("sources", [])
    if not isinstance(sources, list) or len(sources) > 10 or not all(isinstance(s, str) and SOURCE_RE.match(s) for s in sources):
        problems.append("sources")
    advisories = sec.get("advisories")
    if not isinstance(advisories, list) or len(advisories) > MAX_ADVISORIES:
        problems.append("advisories")
        advisories = []
    seen = set()
    for adv in advisories:
        for problem in advisory_problems(adv):
            problems.append("%s: %s" % (adv.get("id", "?") if isinstance(adv, dict) else "?", problem))
        key = (adv.get("package"), adv.get("id")) if isinstance(adv, dict) else None
        if key in seen:
            problems.append("%s %s: listed twice" % key)
        seen.add(key)
    eol = sec.get("endOfLife", [])
    if not isinstance(eol, list) or len(eol) > MAX_EOL:
        problems.append("endOfLife")
        eol = []
    for entry in eol:
        problems += eol_problems(entry)
    return problems


def check_sources(cfg):
    problems = []
    products = cfg.get("products") if isinstance(cfg, dict) else None
    if not isinstance(products, dict) or not products:
        return ["sources: needs a non-empty products object"]
    for name, spec in products.items():
        if not NAME_RE.match(name):
            problems.append("sources: bad package name %r" % name)
        if not isinstance(spec, dict) or not isinstance(spec.get("cpe"), list) or not spec["cpe"] \
                or not all(isinstance(c, str) and CPE_RE.match(c) for c in spec["cpe"]):
            problems.append("sources: %s needs cpe [\"vendor:product\"]" % name)
            continue
        slug = spec.get("endoflife")
        if slug is not None and not (isinstance(slug, str) and re.match(r"^[a-z0-9][a-z0-9.-]{0,63}$", slug)):
            problems.append("sources: %s: bad endoflife slug" % name)
        parts = spec.get("versionParts")
        if parts is not None and not (isinstance(parts, int) and 1 <= parts <= 6):
            problems.append("sources: %s: versionParts must be 1-6" % name)
    return problems


def check_overrides(cfg):
    if not isinstance(cfg, dict):
        return ["overrides: not an object"]
    problems = []
    for item in cfg.get("ignore", []):
        if not isinstance(item, dict) or not ID_RE.match(str(item.get("id", ""))) or not is_text(item.get("reason")) \
                or ("package" in item and not NAME_RE.match(str(item["package"]))):
            problems.append("overrides: ignore entry %r needs id, reason (and an optional package)" % (item,))
    for adv in cfg.get("advisories", []):
        for problem in advisory_problems(adv):
            problems.append("overrides: %s: %s" % (adv.get("id", "?") if isinstance(adv, dict) else "?", problem))
    unknown = set(cfg) - {"ignore", "advisories", "comment"}
    if unknown:
        problems.append("overrides: unknown keys %s" % sorted(unknown))
    return problems


# --- sources -------------------------------------------------------------------------------

class Fetcher:
    def __init__(self, from_dir=None):
        self.from_dir = from_dir
        self.key = os.environ.get("NVD_API_KEY", "")
        # NVD: 5 requests per 30 s without a key, 50 with one.
        self.pause = 0.8 if self.key else 6.5
        self.last = 0.0

    def get_json(self, url, headers=None):
        for attempt in range(5):
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "application/json", **(headers or {})})
            try:
                with urllib.request.urlopen(req, timeout=90) as resp:
                    return json.loads(resp.read())
            except urllib.error.HTTPError as err:
                if err.code in (403, 429, 500, 502, 503, 504) and attempt < 4:
                    time.sleep(10 * (attempt + 1))
                    continue
                raise FetchError("%s: HTTP %d" % (url, err.code))
            except (urllib.error.URLError, TimeoutError, OSError, ValueError) as err:
                if attempt < 4:
                    time.sleep(5 * (attempt + 1))
                    continue
                raise FetchError("%s: %s" % (url, err))
        raise FetchError(url)

    def nvd(self, vendor, product, version):
        """Every CVE whose configuration matches this exact version (NVD's own range logic)."""
        if self.from_dir:
            path = os.path.join(self.from_dir, "nvd", "%s_%s_%s.json" % (vendor, product, version))
            if not os.path.exists(path):
                return []
            try:
                with open(path) as fh:
                    return [v["cve"] for v in json.load(fh).get("vulnerabilities", [])]
            except ValueError as err:  # a broken answer stands for an outage in the self-tests
                raise FetchError("%s: %s" % (path, err))
        cves, start = [], 0
        while True:
            wait = self.last + self.pause - time.monotonic()
            if wait > 0:
                time.sleep(wait)
            query = urllib.parse.urlencode({
                "virtualMatchString": "cpe:2.3:a:%s:%s:%s" % (vendor, product, version),
                "resultsPerPage": 2000, "startIndex": start,
            })
            data = self.get_json(NVD_API + "?" + query, {"apiKey": self.key} if self.key else None)
            self.last = time.monotonic()
            cves += [v["cve"] for v in data.get("vulnerabilities", [])]
            start += data.get("resultsPerPage", 0)
            if start >= data.get("totalResults", 0) or not data.get("resultsPerPage"):
                return cves

    def endoflife(self, slug):
        if self.from_dir:
            path = os.path.join(self.from_dir, "eol", "%s.json" % slug)
            if not os.path.exists(path):
                return []
            with open(path) as fh:
                data = json.load(fh)
        else:
            data = self.get_json(EOL_API % urllib.parse.quote(slug))
        return data.get("result", {}).get("releases", [])


def nvd_ranges(cve, vendor, product):
    """The CVE's affected ranges for vendor:product, as {introduced, fixed | lastAffected}."""
    ranges = []
    for config in cve.get("configurations", []):
        nodes = config.get("nodes", [])
        if config.get("operator") == "AND":
            platforms = [m for n in nodes for m in n.get("cpeMatch", []) if not m.get("vulnerable")]
            # Only on another operating system (Windows, Linux): not Burox's.
            if platforms and all(m.get("criteria", "").startswith("cpe:2.3:o:") and m["criteria"].split(":")[3] != "apple"
                                 for m in platforms):
                continue
        for node in nodes:
            if node.get("negate"):
                continue
            for match in node.get("cpeMatch", []):
                parts = match.get("criteria", "").split(":")
                if not match.get("vulnerable") or len(parts) < 7 or parts[2] != "a" or parts[3:5] != [vendor, product]:
                    continue
                version, update = parts[5], parts[6]
                if update not in ("*", "-"):
                    continue  # a preview build (rc1, beta)
                if version not in ("*", "-"):
                    rng = {"introduced": version, "lastAffected": version}
                elif version == "-":
                    continue
                else:
                    start = match.get("versionStartIncluding") or match.get("versionStartExcluding")
                    rng = {"introduced": start or "0"}
                    if match.get("versionEndExcluding"):
                        rng["fixed"] = match["versionEndExcluding"]
                    elif match.get("versionEndIncluding"):
                        rng["lastAffected"] = match["versionEndIncluding"]
                    elif not start:
                        continue  # "every version": too vague to warn about
                if all(VERSION_RE.match(v) for v in rng.values()) and rng not in ranges:
                    ranges.append(rng)
    return ranges


def nvd_severity(cve):
    metrics = cve.get("metrics", {})
    for key in ("cvssMetricV40", "cvssMetricV31", "cvssMetricV30", "cvssMetricV2"):
        entries = metrics.get(key) or []
        if not entries:
            continue
        entry = next((e for e in entries if e.get("type") == "Primary"), entries[0])
        data = entry.get("cvssData", {})
        word = (data.get("baseSeverity") or entry.get("baseSeverity") or "").lower()
        score = data.get("baseScore")
        severity = {"none": "low"}.get(word, word)
        return (severity if severity in SEVERITIES else "unknown"), (score if isinstance(score, (int, float)) else None)
    return "unknown", None


def clean_summary(text):
    text = "".join(" " if ch in "\t\n\r" else ch for ch in text
                   if ch in "\t\n\r" or not (ord(ch) < 0x20 or 0x7F <= ord(ch) <= 0x9F
                                                or 0x202A <= ord(ch) <= 0x202E or 0x2066 <= ord(ch) <= 0x2069))
    text = " ".join(text.split())
    if len(text) > SUMMARY_LIMIT:
        text = text[:SUMMARY_LIMIT - 1].rsplit(" ", 1)[0] + "…"
    return text


def nvd_advisory(cve, package, ranges):
    severity, score = nvd_severity(cve)
    summary = next((d.get("value", "") for d in cve.get("descriptions", []) if d.get("lang") == "en"), "")
    aliases = []
    for ref in cve.get("references", []):
        for ghsa in GHSA_RE.findall(ref.get("url", "")):
            if ghsa not in aliases:
                aliases.append(ghsa)
    adv = {"id": cve["id"], "package": package, "aliases": aliases[:MAX_ALIASES], "severity": severity,
           "summary": clean_summary(summary) or "No description published.",
           "url": "https://nvd.nist.gov/vuln/detail/" + cve["id"], "affected": ranges[:MAX_RANGES]}
    if score is not None:
        adv["score"] = score
    published = cve.get("published", "")
    if re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}", published):
        adv["published"] = published[:19] + "Z"
    return adv


def shipped_versions(manifest):
    versions = {}
    for entry in manifest.get("packages", []):
        versions.setdefault(entry["name"], set()).add(entry["version"])
    return versions


def line_of(version, lines):
    """The longest end-of-life line (endoflife.date release name) the version belongs to."""
    matches = [line for line in lines if belongs(version, line)]
    return max(matches, key=len) if matches else None


def likely_fixed(version, rng, published, eol_dates):
    """NVD often writes "every version up to 8.4.0" when the vendor fixed each supported line separately (MySQL
    8.0.38 for a CVE "fixed after 8.4.0"). A version is taken as fixed by such a range when the range ends on another
    line and the version's own line still had support when the CVE was published: that line got its own fix."""
    bound = rng.get("fixed") or rng.get("lastAffected")
    line = line_of(version, eol_dates)
    if not bound or not line or belongs(bound, line) or not published:
        return False
    return eol_dates[line] > published[:10]


def collect(manifest, sources, overrides, fetcher, now):
    shipped = shipped_versions(manifest)
    advisories, eol, used = {}, [], set()
    for package, spec in sorted(sources["products"].items()):
        versions = shipped.get(package)
        if not versions:
            continue
        eol_dates = {}
        if spec.get("endoflife"):
            for release in fetcher.endoflife(spec["endoflife"]):
                line, date = str(release.get("name", "")), release.get("eolFrom")
                if not VERSION_RE.match(line) or not isinstance(date, str) or not re.match(r"^\d{4}-\d{2}-\d{2}$", date):
                    continue
                if any(belongs(v, line) for v in versions):
                    used.add("endoflife.date")
                    eol_dates[line] = date
                    eol.append({"package": package, "line": line, "date": date + "T00:00:00Z"})
        queries = set()
        for version in versions:
            plain = upstream(version)
            if spec.get("versionParts"):
                plain = ".".join(pieces(plain)[:spec["versionParts"]])
            queries.add(plain)
        for cpe in spec["cpe"]:
            vendor, product = cpe.split(":")
            for query in sorted(queries):
                for cve in fetcher.nvd(vendor, product, query):
                    if cve.get("vulnStatus") == "Rejected" or not ID_RE.match(cve.get("id", "")):
                        continue
                    published = cve.get("published", "")
                    ranges = [r for r in nvd_ranges(cve, vendor, product)
                              if any(contains(r, v) and not likely_fixed(v, r, published, eol_dates) for v in versions)]
                    if not ranges:
                        continue
                    used.add("nvd")
                    key = (package, cve["id"])
                    if key in advisories:
                        for rng in ranges:
                            if rng not in advisories[key]["affected"] and len(advisories[key]["affected"]) < MAX_RANGES:
                                advisories[key]["affected"].append(rng)
                    else:
                        advisories[key] = nvd_advisory(cve, package, ranges)
    for item in overrides.get("ignore", []):
        for key in [k for k in advisories if k[1] == item["id"] and item.get("package", k[0]) == k[0]]:
            del advisories[key]
    for adv in overrides.get("advisories", []):
        advisories[(adv["package"], adv["id"])] = adv
        used.add("manual")
    for key, adv in list(advisories.items()):
        problems = advisory_problems(adv)
        if problems:
            warn("%s %s left out: %s" % (key[0], key[1], ", ".join(problems)))
            del advisories[key]
    ordered = sorted(advisories.values(), key=lambda a: (a["package"], a["id"]))[:MAX_ADVISORIES]
    return {
        "updatedAt": iso(now),
        "sources": sorted(used),
        "advisories": ordered,
        "endOfLife": sorted(eol, key=lambda e: (e["package"], e["line"]))[:MAX_EOL],
    }


def load_json(path, what):
    try:
        with open(path) as fh:
            return json.load(fh)
    except (OSError, ValueError) as err:
        fail("%s %s: %s" % (what, path, err))


def cmd_build(args):
    manifest = load_json(args.manifest, "manifest")
    sources = load_json(args.sources, "sources")
    overrides = load_json(args.overrides, "overrides") if os.path.exists(args.overrides) else {}
    problems = check_sources(sources) + check_overrides(overrides)
    if problems:
        fail("; ".join(problems))
    now = datetime.datetime.fromisoformat(args.now.replace("Z", "+00:00")) if args.now else datetime.datetime.now(datetime.timezone.utc)
    try:
        security = collect(manifest, sources, overrides, Fetcher(args.from_dir), now)
    except FetchError as err:
        warn("security data not refreshed: %s" % err)
        previous = load_json(args.previous, "previous manifest").get("security") if args.previous else None
        if previous is None or security_problems(previous):
            warn("no previous security data to keep; the manifest goes out without it")
            return
        warn("keeping the previous security data from %s" % previous.get("updatedAt"))
        security = previous
    problems = security_problems(security)
    if problems:
        fail("security data invalid: " + "; ".join(problems[:20]))
    with open(args.out, "w") as fh:
        json.dump(security, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    print("security: %d advisories, %d end-of-life lines -> %s" % (
        len(security["advisories"]), len(security["endOfLife"]), args.out), file=sys.stderr)


def cmd_embed(args):
    manifest = load_json(args.manifest, "manifest")
    security = load_json(args.security, "security data")
    problems = security_problems(security)
    if problems:
        fail("security data invalid: " + "; ".join(problems[:20]))
    manifest["security"] = security
    with open(args.manifest, "w") as fh:
        json.dump(manifest, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    print("manifest: security part embedded (%d advisories)" % len(security["advisories"]), file=sys.stderr)


def cmd_check(args):
    problems = []
    for path in args.files:
        data = load_json(path, "file")
        name = os.path.basename(path)
        if name.startswith("sources"):
            problems += check_sources(data)
        elif name.startswith("overrides"):
            problems += check_overrides(data)
        else:
            problems += security_problems(data.get("security", data) if isinstance(data, dict) else data)
    if problems:
        fail("; ".join(problems))
    print("advisories: %d file(s) ok" % len(args.files), file=sys.stderr)


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="command", required=True)
    build = sub.add_parser("build")
    build.add_argument("--manifest", required=True)
    build.add_argument("--out", required=True)
    build.add_argument("--sources", default=os.path.join(root, "advisories", "sources.json"))
    build.add_argument("--overrides", default=os.path.join(root, "advisories", "overrides.json"))
    build.add_argument("--previous")
    build.add_argument("--from-dir")
    build.add_argument("--now", help="ISO 8601 time for updatedAt (tests)")
    embed = sub.add_parser("embed")
    embed.add_argument("--manifest", required=True)
    embed.add_argument("--security", required=True)
    check = sub.add_parser("check")
    check.add_argument("files", nargs="*", default=[os.path.join(root, "advisories", "sources.json"),
                                                   os.path.join(root, "advisories", "overrides.json")])
    args = ap.parse_args()
    {"build": cmd_build, "embed": cmd_embed, "check": cmd_check}[args.command](args)


if __name__ == "__main__":
    main()
