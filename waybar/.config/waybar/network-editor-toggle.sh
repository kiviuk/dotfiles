#!/bin/sh
# Toggle the Network Connections editor: close it if open, otherwise open it.

if pids=$(pgrep -f '(^|/)nm-connection-editor($| )'); then
    kill $pids 2>/dev/null
else
    exec env GTK_THEME=NMConnectionEditor /usr/bin/nm-connection-editor
fi
