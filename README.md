# trollaus/basalt-image

The Docker image consumed by a `basalt` ansible container role - the role
pulls a digest-pinned reference of this image and never builds on the host.
The image is a repackaging of the upstream
[jesdga95/basalt](https://github.com/jesdga95/basalt) release artifact - no
custom code: the engine binary and its Python server are the release's
prebuilt `linux-x64` tarball (SHA-256-verified), and the Python venv is the
tarball's own pinned environment (`pyproject.toml` + `uv.lock`, installed
with uv — upstream's own install path). The two `ARG` pins in `Dockerfile`
(`BASALT_VERSION`, `BASALT_SHA256`) are the single source of truth for what is
in the image.

Upstream publishes no container image - its own Dockerfile compiles the
engine from source with the CUDA toolchain, so this repo repackages the
release tarball instead (a thin wrapper: the tarball plus a pinned `nvidia/cuda`
runtime base and the venv's Python). The only org-specific content is the pin
set above and this pipeline.

The **~60 GB model packs** (e.g. the Mistral 5 Nano MXFP4 pack) are **not** in
the image: the role downloads them into the host's data dataset and mounts it
read-only at `/models`. A 60 GB image would be wrong - the pack stays a data
mount, re-downloadable from its pinned URL.

## Pipeline

```
new jesdga95/basalt release
  -> Renovate opens a PR that moves BASALT_VERSION and BASALT_SHA256
  -> the PR build (.github/workflows/basalt-image.yml) is the gate: the
     tarball's `sha256sum -c`, the entry-point self-check (bin/basalt,
     pyproject.toml and uv.lock in place), the uv sync of the tarball's own
     pinned environment, and `basalt --version` naming the pinned release
  -> merge: CI publishes ghcr.io/trollaus/basalt-image:<BASALT_VERSION>
     (e.g. v0.12.0), :sha-<upstream commit> and :latest, and prints the
     pinned image line
  -> the consuming role's Renovate proposes the new version tag -> deploy
     --tags basalt
```

The build is self-verifying on every run: a moved tag or a replaced release
asset changes nothing, because the tarball is verified against the hard-coded
SHA-256.

## Updating

Renovate does the whole bump (`renovate.json`, `customManagers`). Its
`github-release-attachments` datasource looks up which asset of the current
release has the pinned SHA-256, then downloads the asset of the same name from
the new release and hashes it. Two things follow:

- `BASALT_VERSION` is the Git tag, with its `v`: the lookup needs it.
- If upstream renames the linux-x64 tarball, Renovate finds no new SHA-256. Set
  both pins by hand in that case; the release page lists each asset's digest.

Merge the PR when its build passes. A manual run of the workflow on master
(workflow_dispatch) rebuilds and re-publishes the same tags, which gives them a
new digest.

## Cost model

The workflow runs on `pull_request` and `push` **paths-filtered** to this
pipeline's own files (`Dockerfile`, the workflow, `renovate.json`), so it
never runs on unrelated changes. The org's CI billing is
paid-plan minutes:

- **Renovate:** no schedule cap (the default daily check) on purpose:
  `jesdga95/basalt` is a per-release pipeline (each bump is a release
  tagged with a new prebuilt tarball), and per-release builds are
  acceptable - the release cadence is a few to a dozen a month (12 in the
  last ~4 weeks, incl. v0.5.6 -> v0.5.7 in one day). Each bump PR
  triggers one build (the paths filter means no build on anything else);
  if the cadence ever multiplies (daily-ship style), add a weekly schedule
  cap like `trollaus/abyss-image` has, and batch the bumps.
- **CI builds:** one `docker build` + `push` per merged bump PR and per merge
  to master - roughly one ~15-30 min build per release (the CUDA runtime base
  plus the ~170 MB tarball), so on the order of a few hundred billed
  minutes a month at the current release cadence.

## Pulling the image

The role pulls `ghcr.io/trollaus/basalt-image:<BASALT_VERSION>@sha256:<digest>`
(see the role's README, "Image"). This repo is
public, so the ghcr package is public by default and the host pulls it
anonymously - no registry login needed. If the owner ever makes the
package private, the host pulls it with a registry login (e.g. a
`docker_registry_logins` entry in the parent repo's secret vars, rendered
into the host's docker config).
