#!/bin/sh
# Waybar custom/bt-batt module: battery level of a connected Bluetooth device.
# Shows the first connected device that reports Battery1.Percentage.
# Prints empty text when no connected device reports a battery level.

set -u

main() {
    pct=""
    name=""

    paths=$(busctl --system tree org.bluez 2>/dev/null \
        | grep -o '/org/bluez/hci0/dev_[0-9A-Za-z_]*' | sort -u)

    for path in $paths; do
        connected=$(busctl --system get-property org.bluez "$path" \
            org.bluez.Device1 Connected 2>/dev/null | awk '{print $2}')
        [ "$connected" = "true" ] || continue

        icon=$(busctl --system get-property org.bluez "$path" \
            org.bluez.Device1 Icon 2>/dev/null | sed 's/^s "//; s/"$//')
        case "$icon" in
            input-keyboard|input-mouse|input-gaming) continue ;;
        esac

        value=$(busctl --system get-property org.bluez "$path" \
            org.bluez.Battery1 Percentage 2>/dev/null | awk '{print $2}')
        [ -n "$value" ] || continue

        pct=$value
        name=$(busctl --system get-property org.bluez "$path" \
            org.bluez.Device1 Alias 2>/dev/null | sed 's/^s "//; s/"$//' \
            | tr -d '"\\')
        break
    done

    if [ -z "$pct" ]; then
        printf '{"text":""}\n'
        return
    fi

    class="normal"
    if [ "$pct" -le 10 ]; then
        class="critical"
    elif [ "$pct" -le 20 ]; then
        class="warning"
    fi

    if [ "$pct" -le 20 ]; then
        text="󰋋 ${pct}%"
    else
        text="󰋋"
    fi

    json_name=$(printf '%s' "$name" | sed 's/\\/\\\\/g; s/"/\\"/g')
    printf '{"text":"%s","tooltip":"%s 🔋%s%%","class":"%s"}\n' \
        "$text" "$json_name" "$pct" "$class"
}

main
