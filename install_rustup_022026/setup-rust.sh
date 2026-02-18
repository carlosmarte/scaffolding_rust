#!/usr/bin/env bash
# setup-rust.sh — Install Rust via rustup with custom endpoints, proxy, registry, and CA support.
# Usage: source setup-rust.sh
#
# Required environment variables:
#   RUSTUP_INIT_SCRIPT   URL to the rustup-init script (e.g. https://internal.corp/rustup/rustup-init.sh)
#   RUSTUP_DIST_SERVER   Mirror for Rust toolchain downloads
#   RUSTUP_UPDATE_ROOT   Mirror for rustup self-update
#
# Proxy (optional — applied to both rustup and cargo):
#   HTTP_PROXY           HTTP proxy URL
#   HTTPS_PROXY          HTTPS proxy URL
#   NO_PROXY             Comma-separated bypass list
#   CARGO_HTTP_PROXY     Override proxy for cargo only (falls back to HTTPS_PROXY / HTTP_PROXY)
#
# Private registry (optional):
#   RUST_REGISTRY_NAME   Registry name (e.g. "my-corp")
#   RUST_REGISTRY_INDEX  Sparse index URL (e.g. sparse+https://cargo.corp.dev/index/)
#   RUST_REGISTRY_TOKEN  Auth token for the registry
#
# CA bundle (optional):
#   RUST_CARGO_CA_BUNDLE Path to a PEM CA bundle file

# --------------------------------------------------------------------------- #
# Guard: must be sourced, not executed
# --------------------------------------------------------------------------- #
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "ERROR: This script must be sourced, not executed."
    echo "  source ${0}"
    exit 1
fi

# --------------------------------------------------------------------------- #
# Helpers
# --------------------------------------------------------------------------- #
_log()  { printf '[setup-rust] %s\n' "$*"; }
_warn() { printf '[setup-rust] WARNING: %s\n' "$*" >&2; }
_die()  { printf '[setup-rust] FATAL: %s\n' "$*" >&2; return 1; }

# --------------------------------------------------------------------------- #
# Validate required variables
# --------------------------------------------------------------------------- #
_setup_rust_main() {
    local _missing=0
    for _var in RUSTUP_INIT_SCRIPT RUSTUP_DIST_SERVER RUSTUP_UPDATE_ROOT; do
        if [[ -z "${!_var}" ]]; then
            _warn "${_var} is not set."
            _missing=1
        fi
    done
    if (( _missing )); then
        _die "One or more required variables are missing. Aborting."
        return 1
    fi

    # ------------------------------------------------------------------- #
    # 1. Export rustup mirror variables
    # ------------------------------------------------------------------- #
    export RUSTUP_DIST_SERVER
    export RUSTUP_UPDATE_ROOT
    _log "RUSTUP_DIST_SERVER = ${RUSTUP_DIST_SERVER}"
    _log "RUSTUP_UPDATE_ROOT = ${RUSTUP_UPDATE_ROOT}"

    # ------------------------------------------------------------------- #
    # 2. Proxy configuration
    # ------------------------------------------------------------------- #
    if [[ -n "${HTTP_PROXY}" ]]; then
        export http_proxy="${HTTP_PROXY}"
        export HTTP_PROXY
        _log "HTTP_PROXY  = ${HTTP_PROXY}"
    fi
    if [[ -n "${HTTPS_PROXY}" ]]; then
        export https_proxy="${HTTPS_PROXY}"
        export HTTPS_PROXY
        _log "HTTPS_PROXY = ${HTTPS_PROXY}"
    fi
    if [[ -n "${NO_PROXY}" ]]; then
        export no_proxy="${NO_PROXY}"
        export NO_PROXY
        _log "NO_PROXY    = ${NO_PROXY}"
    fi

    # ------------------------------------------------------------------- #
    # 3. Install Rust via rustup
    # ------------------------------------------------------------------- #
    if command -v rustup &>/dev/null; then
        _log "rustup already installed ($(rustup --version 2>/dev/null)). Skipping download."
    else
        _log "Downloading rustup-init from ${RUSTUP_INIT_SCRIPT} ..."
        local _tmpdir
        _tmpdir="$(mktemp -d)" || { _die "Failed to create temp dir."; return 1; }

        if command -v curl &>/dev/null; then
            curl -sSfL "${RUSTUP_INIT_SCRIPT}" -o "${_tmpdir}/rustup-init.sh"
        elif command -v wget &>/dev/null; then
            wget -qO "${_tmpdir}/rustup-init.sh" "${RUSTUP_INIT_SCRIPT}"
        else
            rm -rf "${_tmpdir}"
            _die "Neither curl nor wget found. Cannot download rustup-init."
            return 1
        fi

        if [[ ! -s "${_tmpdir}/rustup-init.sh" ]]; then
            rm -rf "${_tmpdir}"
            _die "Downloaded rustup-init script is empty or missing."
            return 1
        fi

        _log "Running rustup-init (non-interactive, default toolchain stable) ..."
        bash "${_tmpdir}/rustup-init.sh" -y --default-toolchain stable
        local _rc=$?
        rm -rf "${_tmpdir}"

        if (( _rc != 0 )); then
            _die "rustup-init exited with code ${_rc}."
            return 1
        fi
    fi

    # ------------------------------------------------------------------- #
    # 4. Activate cargo/rustup in current shell
    # ------------------------------------------------------------------- #
    local _cargo_env="${CARGO_HOME:-${HOME}/.cargo}/env"
    if [[ -f "${_cargo_env}" ]]; then
        # shellcheck disable=SC1090
        source "${_cargo_env}"
        _log "Sourced ${_cargo_env}"
    else
        _warn "${_cargo_env} not found — PATH may need manual adjustment."
    fi

    # ------------------------------------------------------------------- #
    # 5. Cargo config (proxy, registry, CA bundle)
    # ------------------------------------------------------------------- #
    local _cargo_home="${CARGO_HOME:-${HOME}/.cargo}"
    local _cargo_config="${_cargo_home}/config.toml"
    mkdir -p "${_cargo_home}"

    # Determine the proxy cargo should use
    local _cargo_proxy="${CARGO_HTTP_PROXY:-${HTTPS_PROXY:-${HTTP_PROXY}}}"

    # Only write config if there is something to configure
    if [[ -n "${_cargo_proxy}" || -n "${RUST_REGISTRY_NAME}" || -n "${RUST_CARGO_CA_BUNDLE}" ]]; then
        _log "Writing ${_cargo_config} ..."

        # Preserve any existing config by appending a managed block
        # Remove previous managed block if present
        if [[ -f "${_cargo_config}" ]]; then
            sed -i.bak '/^# --- setup-rust managed start ---$/,/^# --- setup-rust managed end ---$/d' \
                "${_cargo_config}" 2>/dev/null
        fi

        {
            echo ""
            echo "# --- setup-rust managed start ---"

            # -- http section --
            if [[ -n "${_cargo_proxy}" || -n "${RUST_CARGO_CA_BUNDLE}" ]]; then
                echo "[http]"
                [[ -n "${_cargo_proxy}" ]]       && echo "proxy = \"${_cargo_proxy}\""
                [[ -n "${RUST_CARGO_CA_BUNDLE}" ]] && echo "cainfo = \"${RUST_CARGO_CA_BUNDLE}\""
            fi

            # -- private registry --
            if [[ -n "${RUST_REGISTRY_NAME}" && -n "${RUST_REGISTRY_INDEX}" ]]; then
                echo ""
                echo "[registries.${RUST_REGISTRY_NAME}]"
                echo "index = \"${RUST_REGISTRY_INDEX}\""
            fi

            # -- registry token (stored in credentials.toml for security) --
            if [[ -n "${RUST_REGISTRY_NAME}" && -n "${RUST_REGISTRY_TOKEN}" ]]; then
                local _cred_file="${_cargo_home}/credentials.toml"
                _log "Writing registry token to ${_cred_file} ..."
                # Remove previous managed block in credentials
                if [[ -f "${_cred_file}" ]]; then
                    sed -i.bak '/^# --- setup-rust managed start ---$/,/^# --- setup-rust managed end ---$/d' \
                        "${_cred_file}" 2>/dev/null
                fi
                {
                    echo ""
                    echo "# --- setup-rust managed start ---"
                    echo "[registries.${RUST_REGISTRY_NAME}]"
                    echo "token = \"${RUST_REGISTRY_TOKEN}\""
                    echo "# --- setup-rust managed end ---"
                } >> "${_cred_file}"
                chmod 600 "${_cred_file}"
            fi

            echo "# --- setup-rust managed end ---"
        } >> "${_cargo_config}"

        _log "Cargo config written."
    fi

    # ------------------------------------------------------------------- #
    # 6. Summary
    # ------------------------------------------------------------------- #
    _log "--- Rust environment ready ---"
    _log "rustup : $(command -v rustup 2>/dev/null || echo 'not found')"
    _log "cargo  : $(command -v cargo  2>/dev/null || echo 'not found')"
    _log "rustc  : $(command -v rustc  2>/dev/null || echo 'not found')"
    if command -v rustc &>/dev/null; then
        _log "rustc  : $(rustc --version 2>/dev/null)"
    fi
    _log "--------------------------------"
}

# Run and clean up
_setup_rust_main
_rc=$?
unset -f _setup_rust_main _log _warn _die
return ${_rc} 2>/dev/null
