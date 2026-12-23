#!/usr/bin/env bash
# Check that the portable setup is complete and ready to run.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

load_env_defaults "$ROOT/config/portable.env"

platform="${PORTABLE_AI_PLATFORM:-$(detect_platform)}"
bin="$ROOT/bin/$platform"
rc=0

backend="${PORTABLE_AI_BACKEND:-}"
if [ -z "$backend" ]; then
    if find_ollama_bin "$bin" >/dev/null 2>&1; then backend=ollama; else backend=llama; fi
fi

printf 'root      : %s\n' "$ROOT"
printf 'platform  : %s\n' "$platform"
printf 'backend   : %s\n' "$backend"

if [ -x "$bin/aichat" ]; then
    printf 'aichat    : %s\n' "$("$bin/aichat" --version 2>/dev/null | head -n 1)"
else
    printf 'aichat    : MISSING — run scripts/setup.sh\n'
    rc=1
fi

if [ "$backend" = ollama ]; then
    if obin="$(find_ollama_bin "$bin")"; then
        v="$("$obin" --version 2>&1 | sed -n 's/.*client version is //p' | head -n 1 || true)"
        printf 'ollama    : %s (%s)\n' "${v:-present}" "$obin"
    else
        printf 'ollama    : MISSING — run scripts/setup.sh\n'
        rc=1
    fi
    if [ -d "$ROOT/models/ollama" ] && [ -n "$(ls -A "$ROOT/models/ollama" 2>/dev/null)" ]; then
        printf 'ollama store: %s\n' "$(du -sh "$ROOT/models/ollama" 2>/dev/null | cut -f1 || echo '?')"
    else
        printf 'ollama store: empty — run scripts/fetch-model.sh %s\n' "${PORTABLE_AI_OLLAMA_MODEL:-qwen4:35b-a3b-q4_K_M}"
    fi
else
    if [ -x "$bin/llama-server" ]; then
        v="$("$bin/llama-server" --version 2>&1 | head -n 1 || true)"
        printf 'llama-srv : %s\n' "${v:-present}"
    else
        printf 'llama-srv : MISSING — run scripts/setup.sh --backend llama\n'
    fi
    found_model=0
    for f in "$ROOT"/models/*.gguf; do
        [ -f "$f" ] || continue
        found_model=1
        printf 'model     : %s (%s)\n' "$(basename "$f")" "$(du -h "$f" 2>/dev/null | cut -f1 || echo '?')"
    done
    [ "$found_model" = 1 ] || printf 'model     : none — run scripts/fetch-model.sh --list\n'
fi

if [ -n "${PORTABLE_AI_API_BASE:-}" ]; then
    printf 'endpoint  : %s\n' "$PORTABLE_AI_API_BASE"
fi
printf 'port      : %s\n' "${PORTABLE_AI_PORT:-8765}"
printf 'state     : %s\n' "$ROOT/state"

exit "$rc"
