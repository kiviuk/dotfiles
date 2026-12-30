#!/bin/sh
# Toggle the Audio hub window: close it if it is open, otherwise open it.

pidfile="${XDG_RUNTIME_DIR:-/tmp}/audio-hub.pid"

if [ -f "$pidfile" ]; then
    pid=$(cat "$pidfile" 2>/dev/null)
    case "$pid" in
        ''|*[!0-9]*) pid="" ;;
    esac
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null
        exit 0
    fi
fi

exec python3 "$HOME/.config/waybar/audio-hub.py"
