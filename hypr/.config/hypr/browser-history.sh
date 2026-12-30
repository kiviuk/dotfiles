#!/bin/sh
key="$1"
cls=$(hyprctl activewindow -j 2>/dev/null | jq -r '.class // empty')
printf '%s %s\n' "$cls" "$key" >> /tmp/hypr-mouse-bind.log
[ "$cls" = "helium" ] || exit 0
wtype -M alt -k "$key" -m alt
