#!/usr/bin/env bash
# Download aichat + (ollama or llama.cpp) binaries into bin/<platform>/.
# No install, no sudo, nothing outside this directory.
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
  --backend <name>   ollama (default) | llama | both
  --model <name>     Also fetch a model (preset or ollama tag; see fetch-model.sh --list)
  --force            Re-download even if binaries already exist
  -h, --help         Show this help

Downloads go to bin/<platform>/ — nothing is installed on the host.
EOF
}

platform=""
all=0
force=0
model=""
backend=""
while [ $# -gt 0 ]; do
    case "$1" in
        --platform)
            [ $# -ge 2 ] || die "--platform needs a value"
            platform="$2"; shift 2 ;;
        --all-platforms) all=1; shift ;;
        --backend)
            [ $# -ge 2 ] || die "--backend needs a value"
            backend="$2"; shift 2 ;;
        --force) force=1; shift ;;
        --model)
            [ $# -ge 2 ] || die "--model needs a value"
            model="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

if [ -z "$backend" ]; then
    backend="${PORTABLE_AI_BACKEND:-}"
fi
if [ -z "$backend" ]; then
    backend="$(env_file_get "$ROOT/config/portable.env" PORTABLE_AI_BACKEND ollama)"
fi
case "$backend" in
    ollama|llama|both) ;;
    *) die "unknown backend: $backend (use ollama | llama | both)" ;;
esac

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

extract_tar_zst() { # extract_tar_zst <archive.tar.zst> <destdir>
    local z="$1" d="$2"
    if tar --zstd -xf "$z" -C "$d" 2>/dev/null; then
        return 0
    fi
    if command -v zstd >/dev/null 2>&1; then
        zstd -dc "$z" | tar -xf - -C "$d"
        return 0
    fi
    die "need zstd (or a tar with --zstd support) to extract $z"
}

install_aichat() {
    local p="$1"
    local dest="$ROOT/bin/$p" target tarball tmpd found
    target="$(aichat_target "$p")" || die "unknown platform: $p"
    mkdir -p "$dest"

    if [ "$force" = 0 ] && { [ -x "$dest/aichat" ] || [ -f "$dest/aichat.exe" ]; }; then
        info "aichat: already present for $p"
        return 0
    fi

    tmpd="$(mktemp -d)"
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
}

install_llama() {
    local p="$1"
    local dest="$ROOT/bin/$p" lasset tmpd found srcdir
    mkdir -p "$dest"

    if ! lasset="$(llama_asset "$p")"; then
        warn "llama.cpp has no prebuilt for $p — skipped (aichat + a private endpoint still works)"
        return 0
    fi
    if [ "$force" = 0 ] && { [ -x "$dest/llama-server" ] || [ -f "$dest/llama-server.exe" ]; }; then
        info "llama.cpp: already present for $p"
        return 0
    fi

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
}

install_ollama() {
    local p="$1"
    local dest="$ROOT/bin/$p" asset tmpd found rel
    mkdir -p "$dest"

    if ! asset="$(ollama_asset "$p")"; then
        warn "ollama has no prebuilt for $p — skipped"
        return 0
    fi
    if [ "$force" = 0 ] && find_ollama_bin "$dest" >/dev/null 2>&1; then
        info "ollama: already present for $p"
        return 0
    fi

    tmpd="$(mktemp -d)"
    info "downloading ollama ${OLLAMA_VERSION} for $p (about 1.7 GB) ..."
    fetch "https://github.com/ollama/ollama/releases/download/${OLLAMA_VERSION}/${asset}" "$tmpd/$asset"
    mkdir -p "$tmpd/x"
    case "$asset" in
        *.zst) extract_tar_zst "$tmpd/$asset" "$tmpd/x" ;;
        *.tgz) tar -xzf "$tmpd/$asset" -C "$tmpd/x" ;;
        *.zip) extract_zip "$tmpd/$asset" "$tmpd/x" ;;
    esac

    found="$(find "$tmpd/x" -maxdepth 4 -type f \( -name ollama -o -name ollama.exe \) | head -n 1)"
    [ -n "$found" ] || die "ollama binary not found inside $asset"

    rm -rf "$dest/ollama-dist"
    mkdir -p "$dest/ollama-dist"
    cp -a "$tmpd/x"/. "$dest/ollama-dist"/

    # Convenience symlink: bin/<platform>/ollama -> ollama-dist/<relative path>
    case "$p" in
        windows-*) : ;;
        *)
            rel="${found#"$tmpd/x/"}"
            ln -sfn "ollama-dist/$rel" "$dest/ollama"
            chmod +x "$dest/ollama-dist/$rel" 2>/dev/null || true
            ;;
    esac

    rm -rf "$tmpd"
    info "installed: $dest (ollama ${OLLAMA_VERSION})"
}

if [ "$all" = 1 ]; then
    platforms="linux-x64 linux-arm64 macos-arm64 windows-x64 windows-arm64"
else
    [ -n "$platform" ] || platform="$(detect_platform)"
    platforms="$platform"
fi

for p in $platforms; do
    install_aichat "$p"
    case "$backend" in
        ollama) install_ollama "$p" ;;
        llama)  install_llama "$p" ;;
        both)   install_ollama "$p"; install_llama "$p" ;;
    esac
done

if [ -n "$model" ]; then
    "$SCRIPT_DIR/fetch-model.sh" "$model"
fi

printf '\nNext steps:\n'
if [ "$backend" = llama ]; then
    printf '  ./scripts/fetch-model.sh qwen3.5-4b        # GGUF preset (2.7 GB)\n'
else
    printf '  ./scripts/fetch-model.sh qwen4:35b-a3b-q4_K_M   # 37 GB ollama model\n'
    printf '  ./scripts/fetch-model.sh qwen3:0.6b             # 0.5 GB smoke-test model\n'
fi
printf '  ./scripts/start.sh\n'
printf '  ./scripts/doctor.sh\n'
