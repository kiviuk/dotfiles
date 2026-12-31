#!/bin/sh
# Paste the Wayland primary selection into one tmux pane.
# Middle-click paste uses the primary selection, as in other Linux apps.
pane=$1
text=$(wl-paste --primary --no-newline 2>/dev/null) || exit 0
[ -n "$text" ] || exit 0
printf '%s' "$text" | tmux load-buffer -b wl-primary -
exec tmux paste-buffer -p -d -b wl-primary -t "$pane"
