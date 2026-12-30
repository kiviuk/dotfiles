#!/usr/bin/env bash
# Toggle Bluetooth between off and the configured Soundcore Space 2 connection.

set -euo pipefail

POWERED="$(bluetoothctl show | awk '/Powered:/ {print $2; exit}')"

if [[ "$POWERED" == "yes" ]]; then
  bluetoothctl power off
  tmux display-message "Bluetooth off"
else
  bluetoothctl power on
  sleep 1
  bluetoothctl connect 84:9D:4B:ED:5E:AE || true # soundcore space 2
fi
