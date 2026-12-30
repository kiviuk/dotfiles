#!/usr/bin/env bash
set -u

threshold=700
pid=$(pgrep -x hex | head -1 || true)
if [ -z "$pid" ]; then
    exit 0
fi

count=$(ls -l "/proc/$pid/fd" 2>/dev/null | grep -c '/dev/shm/.*deleted' || true)
if [ "$count" -ge "$threshold" ]; then
    echo "hex has $count leaked keymap descriptors; restarting hex.service"
    systemctl --user restart hex.service
fi
