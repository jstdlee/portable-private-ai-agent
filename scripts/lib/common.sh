#!/usr/bin/env bash
# Shared helpers for portable-private-ai-agent scripts.
# Source this file; do not execute it directly.

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*"; }
warn() { printf 'warn: %s\n' "$*" >&2; }

# Print the platform tag used for bin/<platform>/ directories.
detect_platform() {
    local os arch
    case "$(uname -s)" in
        Linux) os=linux ;;
        Darwin) os=macos ;;
        MINGW*|MSYS*|CYGWIN*) os=windows ;;
        *) die "unsupported OS: $(uname -s)" ;;
    esac
    case "$(uname -m)" in
        x86_64|amd64) arch=x64 ;;
        arm64|aarch64) arch=arm64 ;;
        *) die "unsupported architecture: $(uname -m)" ;;
    esac
    printf '%s-%s\n' "$os" "$arch"
}

# aichat release target triple for a platform tag.
aichat_target() {
    case "$1" in
        linux-x64) echo x86_64-unknown-linux-musl ;;
        linux-arm64) echo aarch64-unknown-linux-musl ;;
        macos-arm64) echo aarch64-apple-darwin ;;
        macos-x64) echo x86_64-apple-darwin ;;
        windows-x64) echo x86_64-pc-windows-msvc ;;
        windows-arm64) echo aarch64-pc-windows-msvc ;;
        *) return 1 ;;
    esac
}

# llama.cpp release asset name for a platform tag (needs LLAMA_CPP_TAG).
# macOS x64 has no official prebuilt.
llama_asset() {
    case "$1" in
        linux-x64) echo "llama-${LLAMA_CPP_TAG}-bin-ubuntu-x64.tar.gz" ;;
        linux-arm64) echo "llama-${LLAMA_CPP_TAG}-bin-ubuntu-arm64.tar.gz" ;;
        macos-arm64) echo "llama-${LLAMA_CPP_TAG}-bin-macos-arm64.tar.gz" ;;
        windows-x64) echo "llama-${LLAMA_CPP_TAG}-bin-win-cpu-x64.zip" ;;
        windows-arm64) echo "llama-${LLAMA_CPP_TAG}-bin-win-cpu-arm64.zip" ;;
        *) return 1 ;;
    esac
}

# Escape a value so it is safe inside a sed s|...|...| replacement.
sed_escape() {
    printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'
}

# load_env_defaults <file>
# Export KEY=VALUE pairs from a simple env file, without overriding variables
# already present in the environment (so `PORTABLE_AI_EPHEMERAL=1 ./start.sh`
# works). Bash 3.2 compatible.
load_env_defaults() {
    local file="$1" line k v
    [ -f "$file" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; esac
        case "$line" in *=*) ;; *) continue ;; esac
        k="$(printf '%s' "${line%%=*}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        v="$(printf '%s' "${line#*=}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        [ -n "$k" ] || continue
        if [ -z "$(printenv "$k" 2>/dev/null || true)" ]; then
            export "$k=$v"
        fi
    done < "$file"
}
