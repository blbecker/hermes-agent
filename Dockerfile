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

# Install kubectl
ARG KUBECTL_VERSION=v1.36
ARG GOOGLE_WORKSPACE_CLI_VERSION=v0.22.5

# Install system dependencies for Rust, GitHub CLI, and audio analysis Python packages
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
    && rm -rf /var/lib/apt/lists/*

# PATH for volume-backed CLIs (CR packages.npm / packages.pip, uv tools, ~/.local/bin).
# /etc/profile assigns PATH unconditionally, which discards this image's ENV PATH, and
# Hermes replays the login-shell env for every agent command -- so the dirs are restored
# from a profile.d hook instead of ENV. See the script for the full rationale.
COPY profile.d/ /etc/profile.d/
RUN chmod 0644 /etc/profile.d/*.sh \
    && sh -c '. /etc/profile.d/00-hermes-pvc-path.sh && echo "profile.d PATH hook ok: $PATH"'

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

# Install Agentmail
# --prefix /usr/local is explicit: in 1.x node is a symlink into the pm store, so
# npm's global prefix would otherwise resolve to that store's bin dir, which is
# not on PATH for the agent -- the CLI would install and then be invisible.
RUN npm install -g --prefix /usr/local agentmail-cli@latest \
    && command -v agentmail \
    && test -x /usr/local/bin/agentmail

# Google Workspace Python deps are already in the 1.x base: the image builds its
# venv with `pm.build_env --all-extras`, and pyproject's [google] extra pins
# google-api-python-client / google-auth / -oauthlib / -httplib2 (the closure the
# google-workspace skill needs). Nothing to install here -- the 0.x image added
# them by hand because that base did not ship the extra.
# Assert it at build time so a future base bump that drops the extra fails here
# instead of in the agent at runtime.
RUN /opt/hermes/.venv/bin/python -c 'import googleapiclient, google.auth, google_auth_oauthlib, google_auth_httplib2, httplib2; print("google workspace deps present in the base venv")'

