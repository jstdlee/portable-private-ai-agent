#!/usr/bin/env bash
# Smoke test: render the real config template against a mock OpenAI server and
# verify (1) aichat answers and (2) nothing is written to the config dir.
#
#   ./tests/smoke.sh            # config + no-write check (needs bin/<platform>/aichat)
#   SMOKE_FULL=1 ./tests/smoke.sh   # also run the full stack (start.sh + model)
#   SMOKE_OLLAMA_MODEL=qwen3:0.6b SMOKE_FULL=1 ./tests/smoke.sh   # … with a specific ollama tag
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=../scripts/lib/common.sh
. "$ROOT/scripts/lib/common.sh"

platform="${PORTABLE_AI_PLATFORM:-$(detect_platform)}"
aichat="$ROOT/bin/$platform/aichat"
[ -x "$aichat" ] || die "aichat not found: $aichat — run scripts/setup.sh first"

port="${SMOKE_PORT:-18765}"
work="$(mktemp -d)"
mock_pid=""
cleanup() {
    [ -n "$mock_pid" ] && kill "$mock_pid" 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT

python3 "$SCRIPT_DIR/mock_openai.py" "$port" &
mock_pid=$!
sleep 0.5

sed -e "s|@API_BASE@|$(sed_escape "http://127.0.0.1:$port/v1")|g" \
    -e "s|@API_KEY@|local|g" \
    -e "s|@MODEL_NAME@|local-model|g" \
    -e "s|@CTX@|8192|g" \
    "$ROOT/config/aichat.yaml" > "$work/config.yaml"

export AICHAT_CONFIG_DIR="$work"
export AICHAT_SAVE_SESSION=false
export AICHAT_SAVE_SHELL_HISTORY=false
export AICHAT_LOG_LEVEL=off

reply="$("$aichat" "ping")"
[ "$reply" = "PONG" ] || die "unexpected reply: '$reply'"

extra="$(find "$work" -mindepth 1 ! -name config.yaml | head -n 1)"
[ -z "$extra" ] || die "aichat wrote something it shouldn't: $extra"

info "smoke OK: aichat answered '$reply' and wrote no extra files"

if [ "${SMOKE_FULL:-0}" = 1 ]; then
    info "full-stack smoke (scripts/start.sh, whatever backend is configured) ..."
    if [ -n "${SMOKE_OLLAMA_MODEL:-}" ]; then
        export PORTABLE_AI_OLLAMA_MODEL="$SMOKE_OLLAMA_MODEL"
    fi
    out="$(cd "$ROOT" && ./scripts/start.sh "Reply with one word.")"
    [ -n "$out" ] || die "full-stack run produced no reply"
    info "full-stack smoke OK"
fi
