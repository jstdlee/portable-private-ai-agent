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

printf 'root      : %s\n' "$ROOT"
printf 'platform  : %s\n' "$platform"

if [ -x "$bin/aichat" ]; then
    printf 'aichat    : %s\n' "$("$bin/aichat" --version 2>/dev/null | head -n 1)"
else
    printf 'aichat    : MISSING — run scripts/setup.sh\n'
    rc=1
fi

if [ -x "$bin/llama-server" ]; then
    v="$("$bin/llama-server" --version 2>&1 | head -n 1 || true)"
    printf 'llama-srv : %s\n' "${v:-present}"
else
    printf 'llama-srv : MISSING — run scripts/setup.sh (or configure PORTABLE_AI_API_BASE)\n'
fi

found_model=0
for f in "$ROOT"/models/*.gguf; do
    [ -f "$f" ] || continue
    found_model=1
    printf 'model     : %s (%s)\n' "$(basename "$f")" "$(du -h "$f" 2>/dev/null | cut -f1 || echo '?')"
done
if [ "$found_model" = 0 ]; then
    if [ -n "${PORTABLE_AI_API_BASE:-}" ]; then
        printf 'model     : (none — using private endpoint %s)\n' "$PORTABLE_AI_API_BASE"
    else
        printf 'model     : none — run scripts/fetch-model.sh --list\n'
    fi
fi

printf 'port      : %s\n' "${PORTABLE_AI_PORT:-8765}"
printf 'state     : %s\n' "$ROOT/state"

exit "$rc"
