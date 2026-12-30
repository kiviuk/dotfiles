#!/bin/sh
# Waybar custom/kb-batt module: battery level of connected keyboards.
# Reads HID batteries from /sys/class/power_supply and BlueZ keyboards.
# Prints empty text when no keyboard battery is found.

set -u

main() {
    count=0
    lowest=""
    tooltip=""
    class="normal"

    add_keyboard() {
        pct=$1
        name=$2
        case "$pct" in
            ''|*[!0-9]*) return ;;
        esac

        count=$((count + 1))
        if [ -z "$lowest" ] || [ "$pct" -lt "$lowest" ]; then
            lowest=$pct
        fi
        if [ "$pct" -le 10 ]; then
            class="critical"
        elif [ "$pct" -le 20 ]; then
            [ "$class" = "critical" ] || class="warning"
        fi

        json_name=$(printf '%s' "$name" | sed 's/\\/\\\\/g; s/"/\\"/g')
        line="${json_name} 🔋${pct}%"
        if [ -n "$tooltip" ]; then
            tooltip="${tooltip}\\n${line}"
        else
            tooltip="$line"
        fi
    }

    for dir in /sys/class/power_supply/hid-*; do
        [ -d "$dir" ] || continue

        model=$(cat "$dir/model_name" 2>/dev/null || true)
        case "$model" in
            *[Kk]eyboard*) ;;
            *) continue ;;
        esac

        value=$(cat "$dir/capacity" 2>/dev/null || true)
        [ -n "$value" ] || continue

        add_keyboard "$value" "$model"
    done

    paths=$(busctl --system tree org.bluez 2>/dev/null \
        | grep -o '/org/bluez/hci0/dev_[0-9A-Za-z_]*' | sort -u)

    for path in $paths; do
        connected=$(busctl --system get-property org.bluez "$path" \
            org.bluez.Device1 Connected 2>/dev/null | awk '{print $2}')
        [ "$connected" = "true" ] || continue

        icon=$(busctl --system get-property org.bluez "$path" \
            org.bluez.Device1 Icon 2>/dev/null | sed 's/^s "//; s/"$//')
        [ "$icon" = "input-keyboard" ] || continue

        value=$(busctl --system get-property org.bluez "$path" \
            org.bluez.Battery1 Percentage 2>/dev/null | awk '{print $2}')
        [ -n "$value" ] || continue

        name=$(busctl --system get-property org.bluez "$path" \
            org.bluez.Device1 Alias 2>/dev/null | sed 's/^s "//; s/"$//' \
            | tr -d '"\\')

        add_keyboard "$value" "$name"
    done

    if [ "$count" -eq 0 ]; then
        printf '{"text":""}\n'
        return
    fi

    if [ "$lowest" -le 20 ]; then
        text="󰌌 ${lowest}%"
    else
        text="󰌌"
    fi

    printf '{"text":"%s","tooltip":"%s","class":"%s"}\n' \
        "$text" "$tooltip" "$class"
}

main
