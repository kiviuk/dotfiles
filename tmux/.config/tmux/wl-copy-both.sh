#!/bin/sh
# Copy stdin to the Wayland clipboard and the primary selection.
# Ctrl+V reads the clipboard. Middle click reads the primary selection.
data=$(cat)
printf '%s' "$data" | wl-copy
printf '%s' "$data" | wl-copy --primary
