#!/usr/bin/env bash
# Add a rounded white "Console" border to the quick-terminal session with a
# full-size tmux popup. This script does not change existing config files.
#
# Usage:
#   bash quick-terminal-border.sh enable
#   bash quick-terminal-border.sh disable
#   bash quick-terminal-border.sh open [client]

set -euo pipefail

TMUX_BIN=/usr/bin/tmux
SCRIPT_PATH=/home/mobe/.config/tmux/quick-terminal-border.sh
QUICK_SESSION=quick-terminal
ATTACHED_HOOK="run-shell -b \"bash $SCRIPT_PATH open #{hook_client}\""

quick_clients() {
  "$TMUX_BIN" list-clients -F '#{session_name}|#{client_name}' 2>/dev/null |
    awk -F'|' -v s="$QUICK_SESSION" '$1 == s { print $2 }'
}

open_popup() {
  local client="${1:-}"
  if [[ -z "$client" ]]; then
    client=$(quick_clients | head -n 1)
  fi
  [[ -n "$client" ]] || exit 0

  local info session pane start_dir
  info=$("$TMUX_BIN" list-clients -F '#{client_name}|#{session_name}|#{pane_id}|#{pane_current_path}' 2>/dev/null |
    awk -F'|' -v c="$client" '$1 == c { print; exit }') || true
  [[ -n "$info" ]] || exit 0
  IFS='|' read -r _ session pane start_dir <<< "$info"
  [[ "$session" == "$QUICK_SESSION" ]] || exit 0
  [[ -n "$start_dir" ]] || start_dir="$HOME"

  "$TMUX_BIN" display-popup -E -c "$client" -t "$pane" \
    -d "$start_dir" \
    -w 100% -h 100% \
    -b rounded \
    -S "fg=#FFFFFF,bg=default" \
    -s "bg=default,fg=default" \
    -T " Console " \
    "zsh -l" || true

  "$TMUX_BIN" detach-client -c "$client" 2>/dev/null || true
}

enable_border() {
  "$TMUX_BIN" set-hook -g client-attached "$ATTACHED_HOOK"

  local client
  while IFS= read -r client; do
    [[ -n "$client" ]] || continue
    "$TMUX_BIN" run-shell -b "bash $SCRIPT_PATH open $client"
  done < <(quick_clients)
}

disable_border() {
  "$TMUX_BIN" set-hook -gu client-attached

  local client
  while IFS= read -r client; do
    [[ -n "$client" ]] || continue
    "$TMUX_BIN" display-popup -C -c "$client" 2>/dev/null || true
  done < <(quick_clients)
}

case "${1:-open}" in
  open)
    open_popup "${2:-}"
    ;;
  enable)
    enable_border
    ;;
  disable)
    disable_border
    ;;
  *)
    printf 'Usage: %s enable|disable|open [client]\n' "$0" >&2
    exit 2
    ;;
esac
