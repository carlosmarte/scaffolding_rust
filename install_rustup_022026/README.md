# install_rustup_022026

Install Rust via rustup using custom (corporate/mirror) endpoints, with support for proxies, private registries, and custom CA bundles.

## Quick start

```bash
# Required — point to your internal mirrors
export RUSTUP_INIT_SCRIPT="https://internal.corp/rustup/rustup-init.sh"
export RUSTUP_DIST_SERVER="https://internal.corp/rustup/dist"
export RUSTUP_UPDATE_ROOT="https://internal.corp/rustup/update"

source setup-rust.sh
```

## Environment variables

### Required

| Variable | Description |
|---|---|
| `RUSTUP_INIT_SCRIPT` | URL to the `rustup-init.sh` script |
| `RUSTUP_DIST_SERVER` | Mirror for Rust toolchain downloads (used by `rustup`) |
| `RUSTUP_UPDATE_ROOT` | Mirror for rustup self-update binaries |

### Proxy (optional)

Applied to both rustup (via environment) and cargo (via `config.toml`).

| Variable | Description |
|---|---|
| `HTTP_PROXY` | HTTP proxy URL (e.g. `http://proxy.corp:8080`) |
| `HTTPS_PROXY` | HTTPS proxy URL |
| `NO_PROXY` | Comma-separated list of hosts/domains to bypass |
| `CARGO_HTTP_PROXY` | Override proxy for cargo only. Falls back to `HTTPS_PROXY`, then `HTTP_PROXY` |

### Private Cargo registry (optional)

| Variable | Description |
|---|---|
| `RUST_REGISTRY_NAME` | Registry name used in `Cargo.toml` (e.g. `my-corp`) |
| `RUST_REGISTRY_INDEX` | Index URL — sparse recommended (e.g. `sparse+https://cargo.corp.dev/index/`) |
| `RUST_REGISTRY_TOKEN` | Auth token. Written to `~/.cargo/credentials.toml` (mode `600`), not `config.toml` |

### CA bundle (optional)

| Variable | Description |
|---|---|
| `RUST_CARGO_CA_BUNDLE` | Absolute path to a PEM CA bundle file (sets `[http].cainfo` in cargo config) |

## Usage

The script **must be sourced** so that PATH and environment changes persist in your current shell:

```bash
source setup-rust.sh
```

Running it directly (`./setup-rust.sh` or `bash setup-rust.sh`) will print an error and exit.

### Full example

```bash
# Mirrors
export RUSTUP_INIT_SCRIPT="https://internal.corp/rustup/rustup-init.sh"
export RUSTUP_DIST_SERVER="https://internal.corp/rustup/dist"
export RUSTUP_UPDATE_ROOT="https://internal.corp/rustup/update"

# Proxy
export HTTP_PROXY="http://proxy.corp:8080"
export HTTPS_PROXY="http://proxy.corp:8080"
export NO_PROXY="localhost,127.0.0.1,.corp.internal"

# Private registry
export RUST_REGISTRY_NAME="corp-crates"
export RUST_REGISTRY_INDEX="sparse+https://cargo.corp.internal/index/"
export RUST_REGISTRY_TOKEN="Bearer eyJhbGciOi..."

# CA bundle
export RUST_CARGO_CA_BUNDLE="/etc/ssl/certs/corp-root-ca.pem"

source setup-rust.sh
```

After sourcing, use the private registry in any `Cargo.toml`:

```toml
[dependencies]
my-internal-lib = { version = "0.3", registry = "corp-crates" }
```

## What the script does

1. **Validates** that the three required variables are set.
2. **Exports proxy variables** in both upper and lowercase forms for maximum compatibility (`HTTP_PROXY` / `http_proxy`).
3. **Downloads and runs `rustup-init`** (via curl or wget). Skips this step if `rustup` is already on PATH.
4. **Sources `~/.cargo/env`** so `rustup`, `cargo`, and `rustc` are available in the current shell.
5. **Writes `~/.cargo/config.toml`** with a managed block containing:
   - `[http].proxy` — cargo's HTTP proxy
   - `[http].cainfo` — path to the CA bundle
   - `[registries.<name>].index` — private registry index URL
6. **Writes `~/.cargo/credentials.toml`** (mode `600`) with the registry auth token, kept separate from `config.toml`.
7. **Prints a summary** of installed tool paths and versions.

## Idempotency

The script uses fenced markers (`# --- setup-rust managed start/end ---`) in both `config.toml` and `credentials.toml`. Re-sourcing the script replaces the previous managed block — it will not create duplicate entries.

Anything you add outside the managed block is left untouched.

## Requirements

- Bash 4+
- `curl` or `wget`
- Internet access (or network access to your internal mirrors)
