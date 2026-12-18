# Manifest signing: who can put a package in front of Burox users

Burox installs a package only when the signed manifest lists its SHA-256. The
signature therefore has to vouch for archives this repository built, not for
whatever happens to be on GitHub Releases (Burox security audit, finding F-13).

## The pipeline

| Job | Runs | Token | Sees the signing key |
|---|---|---|---|
| `plan` | our scripts | read | no |
| `build` (macOS) | third-party build systems, Homebrew tools, caches | **read only** | no |
| `publish` | our scripts (`publish-release.sh`, `record-hash.sh`) | write | no |
| `manifest` (`publish-manifest.yml`) | our scripts | write | **yes**, in the `manifest-signing` environment |

- The build job can't change releases: a compromised build can't replace
  another package's archive.
- `publish` re-checks the archive against its sidecar, uploads it, and records
  `{name, version, arch, sha256, size}` as a `hash-*` artifact of the run.
- `make-manifest.py --previous <last signed manifest> --fresh <hash records>`
  signs a package only when its hash is unchanged since the last signed
  manifest, or this run published exactly that hash. An archive swapped on
  GitHub by hand, by a leaked token or by another workflow is refused, and the
  manifest isn't published. `scripts/test-manifest-pinning.py` tests this.

## Settings on GitHub (done 2026-12-18, ADR-025)

- **Environment `manifest-signing`** (Settings › Environments): *Deployment
  branches and tags* › *Selected branches* › `main`. No required reviewers:
  every signing (after a build and the daily security data run) goes out on
  its own; the pinning above is what keeps a swapped archive out, and the daily
  run can't add or change a package.
- **`MANIFEST_SIGNING_KEY`** is an environment secret of `manifest-signing`
  only, the primary private key's one copy (it can't be read back). There is
  no repository-level secret: no other workflow or branch can use it.
- **Immutable releases** (Settings › General › Releases): a published package
  release can't change its files or reuse its tag. A new build of the same
  version bumps `revision` in `versions.json`; `publish-release.sh` and
  `plan-builds.sh` refuse to replace a published release. The `manifest`
  release predates the setting and stays updatable: **never delete it**
  (created again, it would be immutable and `publish-manifest` would fail).

## Replacing the signing key

The primary private key exists only in the environment secret; the backup
only in the owner's password manager (README, "İmza anahtarları").

1. Generate the new key in memory and send it straight to the environment
   (`printf '%s\n' "$key" | gh secret set MANIFEST_SIGNING_KEY --env
   manifest-signing`); write only its public half to
   `keys/manifest-public-primary.pem`.
2. Rename the old public key to `keys/manifest-public-retired.pem`, so the next
   run can still verify the previous signed manifest it pins against.
3. Change the primary key built into Burox (`ManifestVerifier.embeddedKeys`)
   and its test fixture's signature.
4. Merge, run `publish-manifest` by hand, then delete
   `keys/manifest-public-retired.pem`.
