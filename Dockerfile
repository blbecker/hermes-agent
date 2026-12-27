# Base is the 1.x line: the Hermes install is a sealed uv venv at /opt/hermes/.venv
# and the pinned toolchain (uv, node, ffmpeg, ...) lives in the pm store under
# /opt/hermes/tools -- neither uv nor the store's bin dirs are on PATH. Python
# packages are added by rebuilding that venv upstream or by the HermesAgent CR's
# packages.pip (volume-backed, PYTHONPATH), never by pip/uv into the image's venv.
ARG BASE_IMAGE_TAG=v1.1.1@sha256:ddd4943cdf27b97202d3d045490bc4413cddfffd7d91ba7b04f06964b977ec6f
FROM nousresearch/hermes-agent:${BASE_IMAGE_TAG}

ARG GITHUB_CLI_VERSION=2.102.0
ARG SOPS_VERSION=3.13.3
ARG YQ_VERSION=v4.54.1
# uv is pinned here rather than taken from the base: 1.x keeps its copy inside the
# pm store for build-time use and deliberately leaves uv/uvx off PATH, but the
# agent shell needs them (`uvx <tool>` / `uv tool install` -> per-tool venvs under
# ~/.local, which is how ansible-style isolated toolchains get run here).
ARG UV_VERSION=0.14.0
# Helm 3, to match the helm-controller that renders this cluster's HelmReleases.
ARG HELM_VERSION=v3.22.2

# Install kubectl
ARG KUBECTL_VERSION=v1.36
ARG GOOGLE_WORKSPACE_CLI_VERSION=v0.22.5

# System dependencies: Rust/GitHub CLI build deps, audio analysis, and the
# diagnostics/archive set the agent reaches for constantly -- DNS (bind9-dnsutils),
# listening sockets (iproute2's `ss`), raw port probes (nc), open files (lsof),
# archives (zip/unzip), sqlite3 for state.db-class stores, file/less/rsync/
# shellcheck/age/pdftotext. Kept small on purpose: no editors, no tcpdump/strace
# (the pod only sees its own netns), no ImageMagick/pandoc (the skills use Python).
RUN apt-get update && apt-get install -y \
    curl \
    build-essential \
    pkg-config \
    libssl-dev \
    ffmpeg \
    libsndfile1 \
    libtbb12 \
    tar \
    gzip \
    jq \
    gnupg \
    ca-certificates \
    bind9-dnsutils \
    iproute2 \
    netcat-openbsd \
    lsof \
    file \
    less \
    zip \
    unzip \
    rsync \
    sqlite3 \
    shellcheck \
    age \
    poppler-utils \
    && rm -rf /var/lib/apt/lists/*

# PATH for volume-backed CLIs (CR packages.npm / packages.pip, uv tools, ~/.local/bin).
# /etc/profile assigns PATH unconditionally, which discards this image's ENV PATH, and
# Hermes replays the login-shell env for every agent command -- so the dirs are restored
# from a profile.d hook instead of ENV. See the script for the full rationale.
COPY profile.d/ /etc/profile.d/
RUN chmod 0644 /etc/profile.d/*.sh \
    && sh -c '. /etc/profile.d/00-hermes-pvc-path.sh && echo "profile.d PATH hook ok: $PATH"'

# PYTHONPATH for volume-backed Python packages (CR packages.pip). The PATH hook above
# covers executables but not import paths, and the 1.x base sets ENV PYTHONPATH to just
# the repo + sealed venv site-packages. So packages the CR installs into
# $HERMES_HOME/.python-packages land on disk and are importable by nothing: the gateway
# (and every child it spawns) inherits only the base value. Append rather than replace,
# and expand the inherited value, so an upstream Python or venv-path bump cannot drop
# the sealed venv entry from this list.
ENV PYTHONPATH=${PYTHONPATH}:/opt/data/.python-packages

# Assert the append survived and the venv still resolves through the inherited value.
RUN /opt/hermes/.venv/bin/python -c 'import os, sys, googleapiclient; p = os.environ["PYTHONPATH"]; assert "/opt/data/.python-packages" in p, p; print("PYTHONPATH wired:", p)'

# Install kubectl
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && curl -fsSL https://pkgs.k8s.io/core:/stable:/${KUBECTL_VERSION}/deb/Release.key \
        | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${KUBECTL_VERSION}/deb/ /" \
        > /etc/apt/sources.list.d/kubernetes.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends kubectl \
    && rm -rf /var/lib/apt/lists/* \
    && kubectl version --client

# Install GitHub CLI
RUN curl -L "https://github.com/cli/cli/releases/download/v${GITHUB_CLI_VERSION}/gh_${GITHUB_CLI_VERSION}_linux_amd64.tar.gz" -o /tmp/gh.tar.gz \
    && tar -xzf /tmp/gh.tar.gz -C /tmp \
    && mv /tmp/gh_${GITHUB_CLI_VERSION}_linux_amd64/bin/gh /usr/local/bin/gh \
    && rm -rf /tmp/gh.tar.gz /tmp/gh_${GITHUB_CLI_VERSION}_linux_amd64 \
    && gh --version

# Install Rust toolchain using rustup
ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH

RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable \
    && chmod -R a+w $RUSTUP_HOME $CARGO_HOME \
    && rustup --version \
    && cargo --version \
    && rustc --version

# Install sops for secrets management
RUN curl -L https://github.com/getsops/sops/releases/download/v${SOPS_VERSION}/sops-v${SOPS_VERSION}.linux.amd64 -o /tmp/sops \
    && mv /tmp/sops /usr/local/bin/sops \
    && chmod +x /usr/local/bin/sops \
    && sops --version

# Install yq (mikefarah) for YAML/JSON/XML querying
RUN curl -L "https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_amd64" -o /usr/local/bin/yq \
    && chmod +x /usr/local/bin/yq \
    && yq --version && jq --version

# Install googleworkspace 
RUN curl -L https://github.com/googleworkspace/cli/releases/download/${GOOGLE_WORKSPACE_CLI_VERSION}/google-workspace-cli-x86_64-unknown-linux-gnu.tar.gz -o /tmp/gws.tgz \
    && mkdir -p /tmp/gws \
    && tar xzvf /tmp/gws.tgz -C /tmp/gws \
    && mv /tmp/gws/gws /usr/local/bin/gws \
    && chmod +x /usr/local/bin/gws \
    && gws --version

# Install uv/uvx (standalone build; the base's copy is build-time only and off PATH)
RUN curl -L "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-x86_64-unknown-linux-gnu.tar.gz" -o /tmp/uv.tgz \
    && mkdir -p /tmp/uv \
    && tar xzf /tmp/uv.tgz -C /tmp/uv --strip-components=1 \
    && mv /tmp/uv/uv /tmp/uv/uvx /usr/local/bin/ \
    && chmod +x /usr/local/bin/uv /usr/local/bin/uvx \
    && rm -rf /tmp/uv.tgz /tmp/uv \
    && uv --version && uvx --version

# Install helm 3 (render/read charts locally; Flux's helm-controller is Helm 3)
RUN curl -L "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz" -o /tmp/helm.tgz \
    && mkdir -p /tmp/helm \
    && tar xzf /tmp/helm.tgz -C /tmp/helm --strip-components=1 \
    && mv /tmp/helm/helm /usr/local/bin/helm \
    && chmod +x /usr/local/bin/helm \
    && rm -rf /tmp/helm.tgz /tmp/helm \
    && helm version --short

# Every binary the Dockerfile installs must actually resolve, or the build fails
# here instead of the agent discovering it mid-task.
RUN for b in dig host nslookup ip ss nc lsof file less zip unzip rsync sqlite3 \
             shellcheck age pdftotext uv uvx helm gh kubectl sops yq jq gws cargo; do \
        command -v "$b" >/dev/null || { echo "missing from PATH: $b" >&2; exit 1; }; \
    done \
    && echo "all expected CLIs resolve"

# No pip/npm installs here on purpose. Runtime dependencies belong to the
# HermesAgent CR: spec.hermes.packages.npm and .pip install into the data volume
# ($HERMES_HOME/.npm-packages, .python-packages, served via PATH/PYTHONPATH), so
# they survive image rebuilds and can change without a new image tag. Baking them
# into the image also fights 1.x: the venv is sealed and node lives in the pm
# store, off PATH, so `uv pip install` and a plain `npm install -g` both miss.
# The one thing worth asserting is that the base still ships the google extra,
# since the google-workspace skill's deps are baked upstream, not by the CR.
RUN /opt/hermes/.venv/bin/python -c 'import googleapiclient, google.auth, google_auth_oauthlib, google_auth_httplib2, httplib2; print("google workspace deps present in the base venv")'

