#!/usr/bin/env bash
# Web search a tmux copy-mode selection or the word under the mouse in Helium.

set -euo pipefail

TMUX_BIN=/usr/bin/tmux

TARGET_PANE="${1:?target pane id required}"
MOUSE_WORD="${2:-}"
query=""

if [[ "$("$TMUX_BIN" display-message -p -t "$TARGET_PANE" '#{selection_present}' 2>/dev/null || true)" == "1" ]]; then
  if "$TMUX_BIN" send-keys -t "$TARGET_PANE" -X copy-selection-and-cancel 2>/dev/null; then
    query="$("$TMUX_BIN" show-buffer 2>/dev/null || true)"
  fi
fi

if [[ -z "${query//[[:space:]]/}" ]]; then
  query="$MOUSE_WORD"
fi

query="$(printf '%s' "$query" | tr '\n' ' ' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//; s/[[:space:]]+/ /g')"
[[ -n "$query" ]] || exit 0

encoded="$(printf '%s' "$query" | jq -sRr @uri)"
url="https://www.google.com/search?q=$encoded"

if command -v helium-browser >/dev/null 2>&1; then
  helium-browser "$url" >/dev/null 2>&1
else
  xdg-open "$url" >/dev/null 2>&1
fi
