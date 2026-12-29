#!/usr/bin/env bash
# Portable private AI launcher (Linux / macOS).
# Redirects every writable location to the USB root, starts a local model
# server (ollama by default, or llama.cpp), and runs aichat.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

# ---- user configuration (environment wins over the file) --------------------
load_env_defaults "$ROOT/config/portable.env"

PORT="${PORTABLE_AI_PORT:-8765}"
CTX="${PORTABLE_AI_CTX:-8192}"
MODEL_NAME="${PORTABLE_AI_MODEL_NAME:-local-model}"
API_KEY="${PORTABLE_AI_API_KEY:-local}"
DEBUG="${PORTABLE_AI_DEBUG:-0}"
EPHEMERAL="${PORTABLE_AI_EPHEMERAL:-0}"
JAIL="${PORTABLE_AI_JAIL:-0}"
LLAMA_ARGS="${PORTABLE_AI_LLAMA_ARGS:-}"
BACKEND="${PORTABLE_AI_BACKEND:-}"
OLLAMA_MODEL="${PORTABLE_AI_OLLAMA_MODEL:-qwen4:35b-a3b-q4_K_M}"

case "$CTX" in
    ''|*[!0-9]*) die "PORTABLE_AI_CTX must be a number (got '$CTX')" ;;
esac

# ---- optional: prove offline with a network namespace (Linux only) ---------
if [ "$JAIL" = 1 ] && [ -z "${PORTABLE_AI_JAILED:-}" ] \
   && command -v unshare >/dev/null 2>&1 && command -v ip >/dev/null 2>&1; then
    if unshare -rn true 2>/dev/null; then
        export PORTABLE_AI_JAILED=1
        exec unshare -rn -- sh -c 'ip link set lo up 2>/dev/null || true; exec "$1" "$@"' sh "$0" "$@"
    else
        warn "network jail unavailable (unprivileged user namespaces blocked) — continuing without it"
    fi
fi

PLATFORM="${PORTABLE_AI_PLATFORM:-$(detect_platform)}"
BIN="$ROOT/bin/$PLATFORM"
[ -x "$BIN/aichat" ] || die "aichat not found at $BIN/aichat — run scripts/setup.sh first"

# ---- state dirs + hermetic environment --------------------------------------
STATE="$ROOT/state"
mkdir -p "$STATE/aichat" "$STATE/tmp" "$STATE/home" \
         "$STATE/xdg/config" "$STATE/xdg/data" "$STATE/xdg/cache" "$STATE/xdg/state"

export HOME="$STATE/home"
export XDG_CONFIG_HOME="$STATE/xdg/config"
export XDG_DATA_HOME="$STATE/xdg/data"
export XDG_CACHE_HOME="$STATE/xdg/cache"
export XDG_STATE_HOME="$STATE/xdg/state"
export TMPDIR="$STATE/tmp"
export TMP="$STATE/tmp"
export TEMP="$STATE/tmp"
export HISTFILE=/dev/null
export AICHAT_CONFIG_DIR="$STATE/aichat"
export AICHAT_ROLES_DIR="$ROOT/skills"
: "${AICHAT_SAVE_SESSION:=false}"   # reflect.sh sets true to keep a session record
export AICHAT_SAVE_SESSION
export AICHAT_SAVE_SHELL_HISTORY=false
export AICHAT_LOG_LEVEL=off

# ---- pick backend ------------------------------------------------------------
if [ -z "$BACKEND" ]; then
    if find_ollama_bin "$BIN" >/dev/null 2>&1; then BACKEND=ollama; else BACKEND=llama; fi
fi

# ---- decide: local model or private endpoint --------------------------------
API_BASE="${PORTABLE_AI_API_BASE:-}"
USE_LOCAL=0

if [ -n "$API_BASE" ]; then
    : # private endpoint mode — no local model server
elif [ "$BACKEND" = ollama ]; then
    OLLAMA_STORE="$ROOT/models/ollama"
    mkdir -p "$OLLAMA_STORE" "$STATE/ollama"
    export OLLAMA_HOST="127.0.0.1:$PORT"
    export OLLAMA_MODELS="$OLLAMA_STORE"
    export OLLAMA_NO_CLOUD=1      # no ollama.com cloud / recommendations
    export OLLAMA_NOHISTORY=1     # no readline history file
    export OLLAMA_REMOTES=none    # no remote model hosts allowed
    export OLLAMA_CONTEXT_LENGTH="$CTX"
    export OLLAMA_KV_CACHE_DIR="$STATE/ollama/kv"
    [ "$DEBUG" = 1 ] && export OLLAMA_DEBUG=1
    MODEL_NAME="$OLLAMA_MODEL"
    API_BASE="http://127.0.0.1:$PORT/v1"
    USE_LOCAL=1
else
    MODEL_PATH="${PORTABLE_AI_MODEL:-}"
    for f in "$ROOT"/models/*.gguf; do
        if [ -z "$MODEL_PATH" ] && [ -f "$f" ]; then MODEL_PATH="$f"; break; fi
    done
    [ -n "$MODEL_PATH" ] || die "no model in models/*.gguf and PORTABLE_AI_API_BASE is empty — run scripts/fetch-model.sh"
    [ -f "$MODEL_PATH" ] || die "model file not found: $MODEL_PATH"
    USE_LOCAL=2
    API_BASE="http://127.0.0.1:$PORT/v1"
fi

# ---- render aichat config (template -> state/aichat/config.yaml) -------------
esc_api="$(sed_escape "$API_BASE")"
esc_key="$(sed_escape "$API_KEY")"
esc_model="$(sed_escape "$MODEL_NAME")"
sed -e "s|@API_BASE@|$esc_api|g" \
    -e "s|@API_KEY@|$esc_key|g" \
    -e "s|@MODEL_NAME@|$esc_model|g" \
    -e "s|@CTX@|$CTX|g" \
    "$ROOT/config/aichat.yaml" > "$STATE/aichat/config.yaml"
chmod 600 "$STATE/aichat/config.yaml" 2>/dev/null || true

# ---- cleanup ----------------------------------------------------------------
SERVER_PID=""
cleanup() {
    local rc=$?
    if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
    if [ -d "$STATE/tmp" ]; then
        find "$STATE/tmp" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
    fi
    if [ "$EPHEMERAL" = 1 ]; then
        rm -rf "$STATE/aichat" "$STATE/xdg" "$STATE/home" 2>/dev/null || true
    fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ---- optional: start the local model server ---------------------------------
if [ "$USE_LOCAL" != 0 ]; then
    LOG_TARGET=/dev/null
    [ "$DEBUG" = 1 ] && LOG_TARGET="$STATE/server.log"

    if [ "$BACKEND" = ollama ]; then
        OLLAMA_BIN="$(find_ollama_bin "$BIN")" || die "ollama not found in $BIN — run scripts/setup.sh"
        "$OLLAMA_BIN" serve >"$LOG_TARGET" 2>&1 &
        SERVER_PID=$!

        info "starting ollama on 127.0.0.1:$PORT (model: $OLLAMA_MODEL) ..."
        ready=0
        for _ in $(seq 1 240); do
            if ! kill -0 "$SERVER_PID" 2>/dev/null; then
                [ "$DEBUG" = 1 ] && tail -n 30 "$STATE/server.log" >&2 || true
                die "ollama exited before becoming ready"
            fi
            if command -v curl >/dev/null 2>&1 \
               && curl -fsS "http://127.0.0.1:$PORT/api/tags" >/dev/null 2>&1; then
                ready=1; break
            fi
            sleep 0.5
        done
        [ "$ready" = 1 ] || die "ollama did not become ready within 120 s"

        tags="$(curl -fsS "http://127.0.0.1:$PORT/api/tags" 2>/dev/null || true)"
        case "$tags" in
            *"\"$OLLAMA_MODEL\""*) ;;
            *) die "ollama model '$OLLAMA_MODEL' is not in the store — run ./scripts/fetch-model.sh '$OLLAMA_MODEL'" ;;
        esac
    else
        [ -x "$BIN/llama-server" ] || die "llama-server not found at $BIN/llama-server — run scripts/setup.sh --backend llama"

        # shellcheck disable=SC2086
        "$BIN/llama-server" -m "$MODEL_PATH" \
            --alias "$MODEL_NAME" \
            --host 127.0.0.1 --port "$PORT" \
            --ctx-size "$CTX" \
            --no-webui $LLAMA_ARGS \
            >"$LOG_TARGET" 2>&1 &
        SERVER_PID=$!

        info "starting llama-server on 127.0.0.1:$PORT (model: $(basename "$MODEL_PATH")) ..."
        ready=0
        for _ in $(seq 1 240); do
            if ! kill -0 "$SERVER_PID" 2>/dev/null; then
                [ "$DEBUG" = 1 ] && tail -n 30 "$STATE/server.log" >&2 || true
                die "llama-server exited before becoming ready"
            fi
            if command -v curl >/dev/null 2>&1; then
                if curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then ready=1; break; fi
            else
                if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then ready=1; break; fi
            fi
            sleep 0.5
        done
        [ "$ready" = 1 ] || die "llama-server did not become ready within 120 s"
    fi
fi

if [ "$USE_LOCAL" = 1 ]; then
    printf '\n  portable-ai  |  ollama  |  127.0.0.1:%s  |  model %s\n' "$PORT" "$OLLAMA_MODEL"
elif [ "$USE_LOCAL" = 2 ]; then
    printf '\n  portable-ai  |  llama.cpp  |  127.0.0.1:%s  |  ctx %s\n' "$PORT" "$CTX"
else
    printf '\n  portable-ai  |  private endpoint  |  %s\n' "$API_BASE"
fi
printf '  state: %s  (no sessions, no logs)\n\n' "$STATE"

# ---- run aichat (extra arguments are passed through) ------------------------
set +e
"$BIN/aichat" "$@"
rc=$?
set -e
exit "$rc"
