#!/bin/sh
# Toggle the Hex window from the Waybar custom/hex module.

set -u

hex=/home/mobe/.local/bin/hex

status=$("$hex" status --json 2>/dev/null) || {
    exec "$hex" app
}

open=$(printf '%s' "$status" | jq -r '.window.open // false' 2>/dev/null)

if [ "$open" = "true" ]; then
    "$hex" window hide >/dev/null 2>&1
else
    "$hex" window show >/dev/null 2>&1
fi
