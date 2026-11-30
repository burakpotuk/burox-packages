#!/usr/bin/env python3
"""Offline test of make-manifest.py pinning (Burox security audit F-13), run by lint.yml.

Builds a local package directory, then checks which changes are signed and which are refused."""
import hashlib
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
MAKE = os.path.join(HERE, "make-manifest.py")


def package(directory, name, version, payload):
    archive = "%s-%s-macos-arm64.tar.xz" % (name, version)
    with open(os.path.join(directory, archive), "wb") as fh:
        fh.write(payload)
    sidecar = {"name": name, "channel": "stable", "version": version, "arch": "arm64", "file": archive,
               "sha256": hashlib.sha256(payload).hexdigest(), "size": len(payload), "minMacOS": "14.0"}
    with open(os.path.join(directory, archive.replace(".tar.xz", ".package.json")), "w") as fh:
        json.dump(sidecar, fh)
    return {k: sidecar[k] for k in ("name", "channel", "version", "arch", "sha256", "size")}


def run(directory, out, *extra):
    result = subprocess.run([sys.executable, MAKE, "--local-dir", directory, "--out", out, *extra],
                            capture_output=True, text=True)
    return result.returncode, result.stderr


def write(path, obj):
    with open(path, "w") as fh:
        json.dump(obj, fh)
    return path


def main():
    failures = []

    def expect(label, ok, detail=""):
        print(("ok   " if ok else "FAIL ") + label)
        if not ok:
            failures.append(label + ": " + detail)

    with tempfile.TemporaryDirectory() as tmp:
        pkgs = os.path.join(tmp, "pkgs")
        os.mkdir(pkgs)
        nginx = package(pkgs, "nginx", "1.30.8", b"nginx archive")
        first = os.path.join(tmp, "first.json")
        code, err = run(pkgs, first)
        expect("first manifest (no previous) is built with a warning", code == 0 and "not pinned" in err, err)

        code, err = run(pkgs, os.path.join(tmp, "same.json"), "--previous", first)
        expect("unchanged packages pass", code == 0, err)

        # Someone replaces the nginx archive and its sidecar on GitHub.
        package(pkgs, "nginx", "1.30.8", b"evil archive")
        code, err = run(pkgs, os.path.join(tmp, "x.json"), "--previous", first)
        expect("a replaced archive is refused", code != 0 and "changed on GitHub since it was signed" in err, err)

        # The same change, published by this run (a forced rebuild), is signed.
        rebuilt = package(pkgs, "nginx", "1.30.8", b"rebuilt archive")
        fresh = write(os.path.join(tmp, "nginx.hash.json"), rebuilt)
        code, err = run(pkgs, os.path.join(tmp, "y.json"), "--previous", first, "--fresh", fresh)
        expect("a package this run published again is signed", code == 0, err)

        # A new package nobody built in this run.
        package(pkgs, "nginx", "1.30.8", b"nginx archive")
        package(pkgs, "redis", "8.12.0", b"redis archive")
        code, err = run(pkgs, os.path.join(tmp, "z.json"), "--previous", first)
        expect("an unknown new package is refused", code != 0 and "neither signed before nor published" in err, err)

        redis = json.load(open(os.path.join(pkgs, "redis-8.12.0-macos-arm64.package.json")))
        record = write(os.path.join(tmp, "redis.hash.json"),
                       {k: redis[k] for k in ("name", "channel", "version", "arch", "sha256", "size")})
        code, err = run(pkgs, os.path.join(tmp, "w.json"), "--previous", first, "--fresh", record)
        expect("a new package this run published is signed", code == 0, err)

        wrong = dict(json.load(open(record)), sha256="0" * 64)
        code, err = run(pkgs, os.path.join(tmp, "v.json"), "--previous", first, "--fresh",
                        write(os.path.join(tmp, "wrong.hash.json"), wrong))
        expect("a package that differs from what this run published is refused",
               code != 0 and "differs from what this run published" in err, err)

        code, err = run(pkgs, os.path.join(tmp, "u.json"), "--fresh", record)
        expect("--fresh without --previous is refused", code != 0, err)

        # Signed packages carry their team into the manifest; a malformed team is refused.
        sidecar_path = os.path.join(pkgs, "redis-8.12.0-macos-arm64.package.json")
        sidecar = json.load(open(sidecar_path))
        write(sidecar_path, dict(sidecar, signedBy="ABCDE12345"))
        out = os.path.join(tmp, "signed.json")
        code, err = run(pkgs, out, "--previous", first, "--fresh", record)
        signed = [p.get("signedBy") for p in json.load(open(out))["packages"] if p["name"] == "redis"] if code == 0 else []
        expect("signedBy reaches the manifest", signed == ["ABCDE12345"], err)
        write(sidecar_path, dict(sidecar, signedBy="not a team"))
        code, err = run(pkgs, os.path.join(tmp, "t.json"), "--previous", first, "--fresh", record)
        expect("a malformed signedBy is refused", code != 0 and "signedBy" in err, err)
        del nginx

    if failures:
        print("\n".join(failures), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
