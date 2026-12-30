#!/usr/bin/env bash
# Open Yazi in a tmux popup rooted at the target pane's working directory.

set -euo pipefail

TARGET_PANE="${1:?target pane id required}"
TARGET_CLIENT="${2:?target client name required}"
TMUX_BIN=/usr/bin/tmux
YAZI_BIN=/usr/bin/yazi
START_DIR=$("$TMUX_BIN" display-message -p -t "$TARGET_PANE" '#{pane_current_path}')

"$TMUX_BIN" display-popup -E -w 76% -h 76% -t "$TARGET_PANE" -c "$TARGET_CLIENT" \
  -d "$START_DIR" \
  -b rounded \
  -S "fg=#0FC5ED,bg=#042235" \
  -T " Yazi " \
  -s "bg=#042235,fg=#CBE0F0" \
  "$YAZI_BIN"
