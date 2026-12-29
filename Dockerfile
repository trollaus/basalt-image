# Basalt engine (github.com/jesdga95/basalt, MIT) + its Python server, for LLM
# inference on NVIDIA Blackwell GPUs (sm_120).
#
# The image is published by this repo's CI (.github/workflows/basalt-image.yml) and
# pulled by the consuming side - e.g. an ansible container role - which pins
# the reference. The two ARGs below are the single source of truth for what is in the image;
# Renovate moves both (README, "Updating").
#
# The image is a repackaging of the upstream release artifact, not custom code: the engine
# binary and the Python server are the release's prebuilt linux-x64 tarball, verified against
# the hard-coded SHA-256, and the venv is the tarball's own pinned Python environment
# (pyproject.toml + uv.lock, installed with uv, upstream's own install path). Upstream
# publishes no container image - its own Dockerfile compiles the engine from source
# with the CUDA toolchain, which is why this repackages the tarball instead.
#
# The ~60 GB model packs (eg. Mistral 5 Nano MXFP4) are NOT in the image: the role downloads
# them into the host's data dataset and mounts it read-only at /models. The image is the
# pinned tarball plus its runtime deps only.
#
# The host needs a CUDA-13 driver and an NVIDIA Blackwell GPU (sm_120; the GB10 Arm build is
# a different tarball, this image is x86-64). The cards reach the container through the
# nvidia container runtime; the role's compose reservation selects which cards, and the
# rendered config names them by their in-container number (the first reserved card is device
# 0).
#
# Mounts (from the role's docker-compose):
#   /config    the role's config directory, read-only; the entrypoint serves
#              /config/basalt_config.json (version 2, rendered by the role)
#   /models    the .basalt model packs, read-only; the config names the pack
#              by its mount path
#   /data      HOME: the server's per-model folder under ~/.cache/basalt
#              (its engine log and, when conversation-cache-disk-mib is on,
#              that tier)
#
# The tree under /opt/basalt is the release archive's: a binary finds its
# install root as the directory above bin/, reads the expert profiles from
# data/profiles, execs the python of .venv for `basalt serve` (--python
# defaults to .venv/bin/python in the source tree), and looks for the
# basalt-vision sidecar beside itself, so it stays one flat tree at one
# fixed path (the venv's own scripts name it absolutely).

FROM nvidia/cuda:13.4.3-runtime-ubuntu24.04
# The upstream release tag, also the image's tag.
ARG BASALT_VERSION=v0.12.0
# The SHA-256 of that release's basalt-${BASALT_VERSION}-linux-x64.tar.gz.
ARG BASALT_SHA256=c8366c300cf896b3bf5221b9a15a52dae27735c1429af51ae7b4712e5f948244

ENV HOME=/data \
    PYTHONUNBUFFERED=1 \
    PATH=/opt/basalt/bin:$PATH

# python3 + uv: `basalt serve` execs the venv's python for its server; the
# venv comes from the tarball's pinned pyproject.toml + uv.lock.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl python3 python3-venv \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/basalt

# Pinned fetch: the release tag, verified against the hard-coded SHA-256, so
# a moved tag or replaced release asset cannot change what is installed.
# The archive's top folder (basalt-${BASALT_VERSION}-linux-x64) is dropped,
# and the tree's entry points are checked so a renamed asset fails the build.
RUN curl -fsSL -o /tmp/basalt.tar.gz \
        "https://github.com/jesdga95/basalt/releases/download/${BASALT_VERSION}/basalt-${BASALT_VERSION}-linux-x64.tar.gz" \
    && echo "${BASALT_SHA256}  /tmp/basalt.tar.gz" | sha256sum -c - \
    && tar xzf /tmp/basalt.tar.gz -C /opt/basalt --strip-components=1 \
    && rm /tmp/basalt.tar.gz \
    && test -x /opt/basalt/bin/basalt -a -f /opt/basalt/pyproject.toml -a -f /opt/basalt/uv.lock

# The tarball's own pinned environment, so the tree is one verified
# artifact: a version bump moves both the engine and the pins together.
# uv sync writes .venv in this tree (upstream's own install path, so
# `basalt serve`'s default interpreter lands where the binary looks);
# --locked fails on a stale lock; the import check verifies the venv.
RUN python3 -m venv /opt/basalt/.venv \
    && /opt/basalt/.venv/bin/pip install --no-cache-dir uv \
    && cd /opt/basalt && .venv/bin/uv sync --locked --inexact \
    && /opt/basalt/.venv/bin/python -c "import numpy, jinja2, yaml, tqdm, PIL, pypdf, psutil, regex"

# The served port is server.port in the config (default 8080); nginx reaches
# it on the nginx-basalt network.
EXPOSE 8080

# Serve the mounted config, bound to 0.0.0.0 so it is reachable from the
# nginx network. Arguments after the image name follow the entrypoint. When
# basalt.api_key is set, the role passes --api-key-file /config/api_key (the
# key file is written 0600 by the role's tasks), which keeps the key out of
# the process list; a CLI --api-key would leave it in `docker ps`, and the
# key itself can only be given on the command line, never in the config
# file.
ENTRYPOINT ["basalt", "serve", "--config", "/config/basalt_config.json", "--host", "0.0.0.0"]
