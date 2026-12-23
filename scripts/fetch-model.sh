#!/usr/bin/env bash
# Download a model:
#   - ollama tag (contains ':')  -> models/ollama/  (ollama backend)
#   - GGUF preset name           -> models/*.gguf   (llama backend)
#   - GGUF URL                   -> models/*.gguf
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

PRESETS_FILE="$ROOT/config/models.txt"
OLLAMA_PRESETS_FILE="$ROOT/config/ollama-models.txt"
DEST="$ROOT/models"
mkdir -p "$DEST"

usage() {
    cat <<'EOF'
Usage:
  scripts/fetch-model.sh --list
  scripts/fetch-model.sh <ollama-tag>     e.g. qwen4:35b-a3b-q4_K_M   (ollama backend)
  scripts/fetch-model.sh <gguf-preset>    e.g. qwen3.5-4b             (llama backend)
  scripts/fetch-model.sh <GGUF URL>

Presets live in config/models.txt (GGUF) and config/ollama-models.txt (ollama).
EOF
}

resolve() { # resolve <gguf-preset> -> prints url
    local want="$1" name url size note
    while IFS='|' read -r name url size note; do
        case "$name" in ''|'#'*) continue ;; esac
        if [ "$name" = "$want" ]; then
            printf '%s\n' "$url"
            return 0
        fi
    done < "$PRESETS_FILE"
    return 1
}

ollama_tag_known() {
    local want="$1" tag size note
    while IFS='|' read -r tag size note; do
        case "$tag" in ''|'#'*) continue ;; esac
        [ "$tag" = "$want" ] && return 0
    done < "$OLLAMA_PRESETS_FILE"
    return 1
}

list_presets() {
    local name url size note
    printf 'GGUF presets (backend=llama):\n'
    while IFS='|' read -r name url size note; do
        case "$name" in ''|'#'*) continue ;; esac
        printf '  %-16s %-8s %s\n' "$name" "$size" "$note"
    done < "$PRESETS_FILE"
    printf '\nOllama tags (backend=ollama):\n'
    while IFS='|' read -r name size note; do
        case "$name" in ''|'#'*) continue ;; esac
        printf '  %-22s %-8s %s\n' "$name" "$size" "$note"
    done < "$OLLAMA_PRESETS_FILE"
}

pull_ollama() {
    local tag="$1"
    local platform ollama port state
    platform="${PORTABLE_AI_PLATFORM:-$(detect_platform)}"
    ollama="$(find_ollama_bin "$ROOT/bin/$platform")" || die "ollama not found — run scripts/setup.sh first"
    port="$(env_file_get "$ROOT/config/portable.env" PORTABLE_AI_PORT 8765)"
    state="$ROOT/state"
    mkdir -p "$ROOT/models/ollama" "$state/home" "$state/tmp"

    export HOME="$state/home"
    export OLLAMA_MODELS="$ROOT/models/ollama"
    export OLLAMA_HOST="127.0.0.1:$port"
    export OLLAMA_NO_CLOUD=1
    export OLLAMA_NOHISTORY=1
    export OLLAMA_REMOTES=none

    local pid="" started=0 ready=0
    if ! curl -fsS "http://127.0.0.1:$port/api/tags" >/dev/null 2>&1; then
        info "starting temporary ollama server on 127.0.0.1:$port ..."
        "$ollama" serve >/dev/null 2>&1 &
        pid=$!
        started=1
        for _ in $(seq 1 120); do
            if curl -fsS "http://127.0.0.1:$port/api/tags" >/dev/null 2>&1; then ready=1; break; fi
            kill -0 "$pid" 2>/dev/null || die "ollama server exited before becoming ready"
            sleep 0.5
        done
        [ "$ready" = 1 ] || die "ollama server did not become ready"
    fi

    local rc=0
    info "pulling ollama model: $tag"
    "$ollama" pull "$tag" || rc=$?

    if [ "$started" = 1 ] && [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    [ "$rc" = 0 ] || die "ollama pull failed: $tag"
    info "ollama model ready: $tag"
}

[ $# -ge 1 ] || { usage; exit 1; }
case "$1" in
    -h|--help) usage; exit 0 ;;
    -l|--list) list_presets; exit 0 ;;
esac

case "$1" in
    http://*|https://*) url="$1" ;;
    *)
        if ollama_tag_known "$1"; then
            pull_ollama "$1"
            exit 0
        fi
        url="$(resolve "$1")" || die "unknown preset '$1' (try --list)"
        ;;
esac

file="$(basename "${url%%\?*}")"
[ -n "$file" ] || die "could not derive a filename from: $url"
out="$DEST/$file"

if [ -s "$out" ]; then
    info "already have $out"
    exit 0
fi

info "downloading $file"
info "  from $url"
if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --retry-delay 3 -C - -o "$out.part" "$url"
else
    die "need curl to download models"
fi
mv "$out.part" "$out"

size="$(du -h "$out" 2>/dev/null | cut -f1 || echo '?')"
info "saved $out ($size)"
