#!/usr/bin/env bash
# Download aichat + llama.cpp binaries into bin/<platform>/ (no install, no sudo).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck disable=SC1091
. "$ROOT/versions.env"

usage() {
    cat <<'EOF'
Usage: scripts/setup.sh [options]

  --platform <tag>   Install for one platform:
                     linux-x64 | linux-arm64 | macos-arm64 | macos-x64 |
                     windows-x64 | windows-arm64
  --all-platforms    Install binaries for every supported platform
  --model <name>     Also fetch a model preset (see scripts/fetch-model.sh --list)
  --force            Re-download even if binaries already exist
  -h, --help         Show this help

Downloads go to bin/<platform>/ — nothing is installed on the host.
EOF
}

platform=""
all=0
force=0
model=""
while [ $# -gt 0 ]; do
    case "$1" in
        --platform)
            [ $# -ge 2 ] || die "--platform needs a value"
            platform="$2"; shift 2 ;;
        --all-platforms) all=1; shift ;;
        --force) force=1; shift ;;
        --model)
            [ $# -ge 2 ] || die "--model needs a value"
            model="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

fetch() { # fetch <url> <output-file>
    local url="$1" out="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 3 --retry-delay 2 -o "$out" "$url"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "$out" "$url"
    else
        die "need curl or wget to download"
    fi
}

extract_zip() { # extract_zip <zip> <destdir>
    local z="$1" d="$2"
    if command -v unzip >/dev/null 2>&1; then
        unzip -q -o "$z" -d "$d"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -m zipfile -e "$z" "$d"
    else
        die "need unzip or python3 to extract zip files"
    fi
}

install_platform() {
    local p="$1"
    local dest="$ROOT/bin/$p"
    local target lasset tmpd found srcdir

    target="$(aichat_target "$p")" || die "unknown platform: $p"
    mkdir -p "$dest"

    # ---- aichat -----------------------------------------------------------
    if [ "$force" = 0 ] && { [ -x "$dest/aichat" ] || [ -f "$dest/aichat.exe" ]; }; then
        info "aichat: already present for $p"
    else
        tmpd="$(mktemp -d)"
        local tarball
        case "$p" in
            windows-*) tarball="aichat-${AICHAT_VERSION}-${target}.zip" ;;
            *) tarball="aichat-${AICHAT_VERSION}-${target}.tar.gz" ;;
        esac
        info "downloading aichat ${AICHAT_VERSION} for $p ..."
        fetch "https://github.com/sigoden/aichat/releases/download/${AICHAT_VERSION}/${tarball}" "$tmpd/$tarball"
        case "$tarball" in
            *.zip) extract_zip "$tmpd/$tarball" "$tmpd/x" ;;
            *) mkdir -p "$tmpd/x"; tar -xzf "$tmpd/$tarball" -C "$tmpd/x" ;;
        esac
        found="$(find "$tmpd/x" -maxdepth 3 -type f \( -name aichat -o -name aichat.exe \) | head -n 1)"
        [ -n "$found" ] || die "aichat binary not found inside $tarball"
        cp "$found" "$dest/"
        chmod +x "$dest/$(basename "$found")" 2>/dev/null || true
        rm -rf "$tmpd"
    fi

    # ---- llama.cpp --------------------------------------------------------
    if ! lasset="$(llama_asset "$p")"; then
        warn "llama.cpp has no prebuilt for $p — skipped (aichat + a private endpoint still works)"
        return 0
    fi
    if [ "$force" = 0 ] && { [ -x "$dest/llama-server" ] || [ -f "$dest/llama-server.exe" ]; }; then
        info "llama.cpp: already present for $p"
    else
        tmpd="$(mktemp -d)"
        info "downloading $lasset ..."
        fetch "https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_CPP_TAG}/${lasset}" "$tmpd/$lasset"
        case "$lasset" in
            *.zip) extract_zip "$tmpd/$lasset" "$tmpd/x" ;;
            *) mkdir -p "$tmpd/x"; tar -xzf "$tmpd/$lasset" -C "$tmpd/x" ;;
        esac
        found="$(find "$tmpd/x" -maxdepth 4 -type f \( -name llama-server -o -name llama-server.exe \) | head -n 1)"
        [ -n "$found" ] || die "llama-server not found inside $lasset"
        srcdir="$(dirname "$found")"
        cp -a "$srcdir"/. "$dest"/
        chmod +x "$dest"/llama-* 2>/dev/null || true
        chmod +x "$dest/aichat" 2>/dev/null || true
        rm -rf "$tmpd"
    fi
    info "installed: $dest"
}

if [ "$all" = 1 ]; then
    platforms="linux-x64 linux-arm64 macos-arm64 windows-x64 windows-arm64"
else
    [ -n "$platform" ] || platform="$(detect_platform)"
    platforms="$platform"
fi

for p in $platforms; do
    install_platform "$p"
done

if [ -n "$model" ]; then
    "$SCRIPT_DIR/fetch-model.sh" "$model"
fi

printf '\nNext steps:\n'
printf '  ./scripts/fetch-model.sh --list     # pick a model preset\n'
printf '  ./scripts/fetch-model.sh qwen3.5-4b # or download the default (2.7 GB)\n'
printf '  ./scripts/start.sh                  # chat, fully offline\n'
printf '  ./scripts/doctor.sh                 # check the setup\n'
