#!/bin/sh
# Waybar mpv media controls and mpv actions over the IPC socket.

set -u

SOCKET="/tmp/mpv-socket"
NBSP=$(printf '\302\240')
ICON_MUSIC="󰝚"
ICON_REWIND="󰑟"
ICON_PLAY="󰐊"
ICON_PAUSE="󰏤"
ICON_FORWARD="󰈑"
ICON_FORWARD_LONG="󰈑󰈑"
ICON_VOL_HIGH="󰕾"
ICON_VOL_MED="󰖀"
ICON_VOL_LOW="󰕿"
ICON_VOL_MUTE="󰝟"

get_property() {
    [ -S "$SOCKET" ] || return 0
    printf '{"command":["get_property","%s"]}\n' "$1" |
        timeout 0.5 socat - "$SOCKET" 2>/dev/null |
        jq -r 'if .error == "success" and .data != null then .data else empty end' 2>/dev/null
}

send_command() {
    [ -S "$SOCKET" ] || exit 0
    printf '%s\n' "$1" | timeout 0.5 socat -u - "$SOCKET" 2>/dev/null || true
}

is_int() {
    case "${1:-}" in
        ''|'-'|*[!0-9-]*|*--*|*[0-9]-*|-*[!0-9]*) return 1 ;;
    esac
    return 0
}

cmd_now_playing() {
    title=$(get_property "media-title")
    [ -n "$title" ] || {
        printf '{"text":""}\n'
        return
    }
    jq -c -n --arg text "$ICON_MUSIC" --arg tooltip "$title" \
        '{text: $text, tooltip: $tooltip}'
}

cmd_time() {
    pos=$(get_property "time-pos")
    dur=$(get_property "duration")
    case "$pos" in ''|*[!0-9.]*|*.*.*) printf '{"text":""}\n'; return ;; esac
    case "$dur" in ''|*[!0-9.]*|*.*.*) printf '{"text":""}\n'; return ;; esac

    text=$(LC_ALL=C awk -v p="$pos" -v d="$dur" '
        BEGIN {
            pi = int(p)
            di = int(d)
            if (di <= 0) exit 1
            if (di >= 3600) {
                printf "%d:%02d:%02d / %d:%02d:%02d",
                    int(pi / 3600), int((pi % 3600) / 60), pi % 60,
                    int(di / 3600), int((di % 3600) / 60), di % 60
            } else {
                printf "%02d:%02d / %02d:%02d",
                    int(pi / 60), pi % 60,
                    int(di / 60), di % 60
            }
        }
    ') || {
        printf '{"text":""}\n'
        return
    }
    jq -c -n --arg text "$text" '{text: $text}'
}

cmd_volume_widget() {
    vol=$(get_property "volume")
    [ -n "$vol" ] || {
        printf '{"text":""}\n'
        return
    }

    pct=$(LC_ALL=C awk -v v="$vol" 'BEGIN { p = int(v + 0.5); if (p < 0) p = 0; print p }')
    clamped=$pct
    [ "$clamped" -gt 100 ] && clamped=100
    filled=$(( (clamped * 8 + 50) / 100 ))

    if [ "$pct" -le 0 ]; then
        icon=$ICON_VOL_MUTE
    elif [ "$pct" -le 33 ]; then
        icon=$ICON_VOL_LOW
    elif [ "$pct" -le 66 ]; then
        icon=$ICON_VOL_MED
    else
        icon=$ICON_VOL_HIGH
    fi

    bar=""
    i=0
    while [ "$i" -lt 8 ]; do
        if [ "$i" -lt "$filled" ]; then
            bar="${bar}█"
        else
            bar="${bar}░"
        fi
        i=$((i + 1))
    done

    case "${#pct}" in
        1) pct_pad="${NBSP}${NBSP}${pct}" ;;
        2) pct_pad="${NBSP}${pct}" ;;
        *) pct_pad="$pct" ;;
    esac

    text="${pct_pad}% ${icon} ${bar}"
    tooltip=$(printf 'mpv volume: %s%%\rScroll up/down: ±5 (F10/F11)' "$pct")
    jq -c -n --arg text "$text" --arg tooltip "$tooltip" \
        '{text: $text, tooltip: $tooltip}'
}

cmd_button() {
    [ -S "$SOCKET" ] || {
        printf '{"text":""}\n'
        return
    }

    case "${1:-}" in
        rewind)
            text=$ICON_REWIND
            tooltip="Seek back 2 min (F7)"
            ;;
        forward)
            text=$ICON_FORWARD
            tooltip="Seek forward 2 min (F9)"
            ;;
        forward-long)
            text=$ICON_FORWARD_LONG
            tooltip="Seek forward 4 min (F12)"
            ;;
        toggle)
            paused=$(get_property "pause")
            [ -n "$paused" ] || {
                printf '{"text":""}\n'
                return
            }
            if [ "$paused" = "true" ]; then
                text=$ICON_PLAY
                tooltip="Play (F8)"
            else
                text=$ICON_PAUSE
                tooltip="Pause (F8)"
            fi
            ;;
        *)
            printf '{"text":""}\n'
            return
            ;;
    esac

    jq -c -n --arg text "$text" --arg tooltip "$tooltip" \
        '{text: $text, tooltip: $tooltip}'
}

cmd_toggle() {
    send_command '{"command":["cycle","pause"]}'
}

cmd_seek() {
    is_int "${1:-}" || exit 1
    send_command "$(printf '{"command":["seek",%s]}' "$1")"
}

cmd_volume_add() {
    is_int "${1:-}" || exit 1
    send_command "$(printf '{"command":["add","volume",%s]}' "$1")"
}

cmd_next() {
    send_command '{"command":["playlist-next"]}'
}

cmd_prev() {
    send_command '{"command":["playlist-prev"]}'
}

main() {
    case "${1:-}" in
        now-playing) cmd_now_playing ;;
        time) cmd_time ;;
        volume-widget) cmd_volume_widget ;;
        button) cmd_button "${2:-}" ;;
        toggle) cmd_toggle ;;
        seek) cmd_seek "${2:-}" ;;
        volume-add) cmd_volume_add "${2:-}" ;;
        next) cmd_next ;;
        prev) cmd_prev ;;
        *)
            printf 'usage: %s COMMAND\n' "$0" >&2
            exit 2
            ;;
    esac
}

main "$@"
