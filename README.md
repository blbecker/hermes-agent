# Hermes-Agent Custom Derivative

[![Build and Push Docker Image](https://github.com/blbecker/hermes-agent/actions/workflows/build-and-push.yml/badge.svg)](https://github.com/blbecker/hermes-agent/actions/workflows/build-and-push.yml)

Custom derivative of `nousresearch/hermes-agent` with Rust toolchain pre-installed.

## Features
- Based on `nousresearch/hermes-agent:v1.1.1` (1.x: sealed venv at `/opt/hermes/.venv`, s6-overlay supervision)
- Rust toolchain (stable) installed via rustup
- Pre-installed CLIs: `kubectl`, `gh`, `sops`, `yq`, `jq`, `gws`, `helm` (3.x), `uv`/`uvx`, `cargo`/`rustc`
- Diagnostics and archives: `dig`/`host`/`nslookup` (bind9-dnsutils), `ip`/`ss`, `nc`, `lsof`, `file`, `less`, `zip`/`unzip`, `rsync`, `sqlite3`, `shellcheck`, `age`, `pdftotext`
- No pip/npm packages baked in: agent CLIs and Python deps are installed by the HermesAgent CR (`spec.hermes.packages.npm` / `.pip`) onto the data volume
- Maintains upstream user and entrypoint
- Automatic versioning with GitVersion
- CI/CD pipeline with GitHub Actions
- Automatic updates via Renovate (manual review)
- `/etc/profile.d/00-hermes-pvc-path.sh` puts the volume-backed CLI dirs on `PATH` (`$HERMES_HOME/.npm-packages/bin`, `.python-packages/bin`, `.local/bin`, `~/.local/bin`, `/usr/local/cargo/bin`) — `/etc/profile` resets `PATH`, so `ENV` alone never reaches agent shells

## Building Locally

### Build from latest
```bash
export docker_tag="hermes-agent:local-$(git rev-parse --short HEAD)"
docker build . -t "${docker_tag}"
```

### Build from specific base version
```bash
docker build --build-arg BASE_IMAGE_TAG=v1.1.1 .
```

### Test the additions
```bash
docker run --rm "${docker_tag}" cargo --version
docker run --rm "${docker_tag}" /opt/hermes/.venv/bin/python -c 'import googleapiclient, google.auth'
```

## Usage

The container inherits all functionality from the base hermes-agent image (including its entrypoint and s6 supervision) with the extra toolchain available.

Neither npm CLIs nor Python packages are installed here. They belong to the HermesAgent CR (`spec.hermes.packages.npm` / `.pip`), which installs them onto the data volume and puts them on `PATH`/`PYTHONPATH` — so a dependency change is a CR edit, not an image rebuild. The only Python deps that come from the image are upstream's own, e.g. the `[google]` extra the 1.x base bakes for the google-workspace skill.

```bash
# Run and access shell
docker run -it ghcr.io/blbecker/hermes-agent:latest

# Verify Rust installation
docker run --rm ghcr.io/blbecker/hermes-agent:latest cargo --version
```

## CI/CD

Automatically builds and pushes to GitHub Container Registry on:
- Push to main branch
- Manual trigger via workflow_dispatch

Images are tagged with:
- Semantic version (from GitVersion)
- Git SHA
- Major, minor tags for easier referencing

## Development

### Testing Changes
1. Make changes to Dockerfile
2. Build locally: `docker build . -t hermes-agent:test`
3. Test Rust: `docker run --rm hermes-agent:test cargo --version`

### Updating Base Image
Renovate will open PRs when new versions of `nousresearch/hermes-agent` are available. Review and merge manually.

## License
Same as base hermes-agent image.
