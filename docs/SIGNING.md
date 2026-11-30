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

## One-time setup on GitHub

1. **Settings › Environments › New environment**, name `manifest-signing`.
2. **Required reviewers**: add yourself. Every manifest signing then waits for
   your approval (Actions › the run › **Review deployments** › Approve).
3. **Deployment branches and tags**: *Selected branches* › `main`.
4. **Environment secrets › Add secret** `MANIFEST_SIGNING_KEY` with the PEM of
   the private key (the same value as the repository secret today).
5. **Settings › Secrets and variables › Actions**: delete the repository-level
   `MANIFEST_SIGNING_KEY`, so only the protected environment has it.

Until step 5, the repository secret still works and the pinning already
applies; the environment adds the human approval and keeps the key away from
every other workflow.
