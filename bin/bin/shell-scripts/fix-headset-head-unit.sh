#!/usr/bin/env bash
#
# fix-headset-head-unit.sh
#
# Problem:
#   The Soundcore Space 2 connects with A2DP, but PipeWire does not list the
#   headset-head-unit profile, so the headset microphone is unavailable.
#   BlueZ can leave the HFP profile half-connected: the RFCOMM link exists
#   and BlueZ reports the profile as connected, but PipeWire never finishes
#   the HFP Service Level Connection and never marks HFP as ready.
#
# Fix:
#   Disconnect the HFP profile, then connect it again. This closes the stale
#   RFCOMM link and starts a fresh HFP handshake. PipeWire then lists
#   headset-head-unit (mSBC) and headset-head-unit-cvsd again.
#
# Usage:
#   fix-headset-head-unit.sh [device-name-or-address]
#   Default device: soundcore Space 2
#
# Notes:
#   The script does not change the active audio profile. With
#   bluetooth.autoswitch-to-headset-profile = false, select
#   "Headset Head Unit" in the audio menu to use the headset microphone.

set -euo pipefail

HFP_REMOTE_UUID="0000111e-0000-1000-8000-00805f9b34fb"
DEVICE_QUERY="${1:-soundcore Space 2}"

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

for cmd in bluetoothctl busctl pactl; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done

DEVICES=$(bluetoothctl devices) || die "Cannot list Bluetooth devices."

# Accept a Bluetooth address as the argument, or find the paired device by name.
if [[ "$DEVICE_QUERY" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]]; then
    DEVICE_LINE=$(awk -v mac="${DEVICE_QUERY^^}" 'toupper($2) == mac { print; exit }' <<<"$DEVICES")
else
    DEVICE_LINE=$(awk -v name="$DEVICE_QUERY" 'index($0, name) { print; exit }' <<<"$DEVICES")
fi

[[ -n "$DEVICE_LINE" ]] || die "Bluetooth device not found: $DEVICE_QUERY"

MAC=$(awk '{print $2}' <<<"$DEVICE_LINE")
MAC=${MAC^^}
DEVICE_NAME=$(cut -d' ' -f3- <<<"$DEVICE_LINE")

BLUETOOTH_INFO=$(bluetoothctl info "$MAC") || die "Cannot read Bluetooth information for $DEVICE_NAME ($MAC)."
grep -Fq 'Connected: yes' <<<"$BLUETOOTH_INFO" || die "$DEVICE_NAME ($MAC) is not connected."

CARD_NAME="bluez_card.${MAC//:/_}"
CARDS_SHORT=$(pactl list cards short) || die "Cannot list PipeWire cards."
grep -Fq "$CARD_NAME" <<<"$CARDS_SHORT" || die "PipeWire card not found for $DEVICE_NAME ($MAC)."

BLUEZ_TREE=$(busctl --system tree org.bluez) || die "Cannot read BlueZ object tree."
DEVICE_PATH=$(awk -v suffix="/dev_${MAC//:/_}" '
    index($0, "/org/bluez/hci") && index($0, suffix) {
        for (i = 1; i <= NF; i++) {
            if ($i ~ /^\/org\/bluez\/hci[0-9]+\/dev_/) {
                print $i
                exit
            }
        }
    }
' <<<"$BLUEZ_TREE")
[[ -n "$DEVICE_PATH" ]] || die "BlueZ object not found for $DEVICE_NAME ($MAC)."

printf 'Reconnecting HFP profile for %s (%s)...\n' "$DEVICE_NAME" "$MAC"

# DisconnectProfile can fail when the profile is already disconnected.
if ! busctl --system call org.bluez "$DEVICE_PATH" org.bluez.Device1 \
    DisconnectProfile s "$HFP_REMOTE_UUID" >/dev/null 2>&1; then
    printf 'HFP profile was not connected. Continuing with a fresh connect.\n'
fi

if ! busctl --system call org.bluez "$DEVICE_PATH" org.bluez.Device1 \
    ConnectProfile s "$HFP_REMOTE_UUID" >/dev/null 2>&1; then
    die "ConnectProfile failed. Check: journalctl -u bluetooth -n 30"
fi

# Wait up to 10 seconds for PipeWire to expose the HFP profile.
for _ in {1..40}; do
    if pactl list cards | awk -v card="Name: $CARD_NAME" '
        index($0, card) { in_card = 1 }
        in_card && /Active Profile:/ { in_card = 0 }
        in_card && /headset-head-unit/ { found = 1 }
        END { exit !found }
    '; then
        printf 'Fixed: headset-head-unit profile is available for %s.\n' "$DEVICE_NAME"
        printf 'Active profile was not changed. Select "Headset Head Unit" in the audio menu to use the microphone.\n'
        exit 0
    fi
    sleep 0.25
done

die "headset-head-unit profile did not appear. Check: journalctl -u bluetooth -n 30"
