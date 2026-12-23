#!/usr/bin/env bash
# Download a GGUF model into models/ (preset name from config/models.txt, or a URL).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

PRESETS_FILE="$ROOT/config/models.txt"
DEST="$ROOT/models"
mkdir -p "$DEST"

usage() {
    cat <<'EOF'
Usage:
  scripts/fetch-model.sh --list
  scripts/fetch-model.sh <preset>            e.g. qwen3.5-4b
  scripts/fetch-model.sh <GGUF URL>

Presets live in config/models.txt. Downloads land in models/.
EOF
}

resolve() { # resolve <preset> -> prints url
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

list_presets() {
    local name url size note
    while IFS='|' read -r name url size note; do
        case "$name" in ''|'#'*) continue ;; esac
        printf '  %-14s %-8s %s\n' "$name" "$size" "$note"
    done < "$PRESETS_FILE"
}

[ $# -ge 1 ] || { usage; exit 1; }
case "$1" in
    -h|--help) usage; exit 0 ;;
    -l|--list) list_presets; exit 0 ;;
esac

case "$1" in
    http://*|https://*) url="$1" ;;
    *) url="$(resolve "$1")" || die "unknown preset '$1' (try --list)" ;;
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
