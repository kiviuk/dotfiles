#!/usr/bin/env bash
# Pick Helium tabs, Hyprland windows, or applications with fzf in a tmux popup.
# Linux/Hyprland port of ~/.config/tmux/aerospace-picker.sh.
#
# Usage (from Hyprland):
#   hyprland-picker.sh --helium-tabs   (Alt+;)
#   hyprland-picker.sh --windows       (Alt+')
#   hyprland-picker.sh --apps          (Alt+\)

set -euo pipefail

TMUX_BIN=/usr/bin/tmux
FZF_BIN=/usr/bin/fzf
JQ_BIN=/usr/bin/jq
HYPRCTL=/usr/bin/hyprctl
CURL_BIN=/usr/bin/curl
CDP_URL="${HELIUM_CDP_URL:-http://127.0.0.1:9222}"
SCRIPT="$HOME/.config/tmux/hyprland-picker.sh"

usage() {
    echo "Usage: $(basename "$0") [--apps|--helium-tabs|--windows]" >&2
    echo "  --apps         Pick an application, then a window if it has several" >&2
    echo "  --windows      Pick a specific open window" >&2
    echo "  --helium-tabs  Pick an open Helium tab" >&2
}

mode="${1:---windows}"
case "$mode" in
    --apps|--windows|--helium-tabs) ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
esac

# tmux popups inherit the tmux server environment, which keeps the Hyprland
# signature from when the server started. After a Hyprland restart that
# signature is stale and every hyprctl call inside the popup fails. Resolve
# the live instance from the runtime socket when the current one is invalid.
ensure_hypr_instance() {
    local runtime_dir socket
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && "$HYPRCTL" version >/dev/null 2>&1; then
        return 0
    fi
    runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    socket="$(ls -dt "$runtime_dir"/hypr/*/.socket.sock 2>/dev/null | head -n 1 || true)"
    [[ -n "$socket" ]] || return 0
    export HYPRLAND_INSTANCE_SIGNATURE="$(basename "$(dirname "$socket")")"
}
ensure_hypr_instance

FZF_STYLE=(
    --height=100%
    --reverse
    --no-sort
    --delimiter=$'\t'
    --ansi
    --tabstop=1
    --info=inline-right
    --highlight-line
    --pointer='▌'
    --border=sharp
    --border-label-pos=0
    --preview-window=down,35%,wrap,border-sharp
    --preview-label='Preview'
    --preview-label-pos=0
    --color='bg:#011423,fg:#CBE0F0,fg+:#EAF6FF,bg+:#15334B,hl:#0FC5ED,hl+:#24EAF7,info:#7FAAC2,prompt:#0FC5ED,pointer:#24EAF7,marker:#A277FF,spinner:#7FAAC2,header:#A277FF,border:#214969,preview-border:#214969,preview-bg:#011423,label:#0FC5ED,gutter:#011423'
)

clients_json() {
    "$HYPRCTL" clients -j
}

# This Hyprland builds its Lua config. hyprctl dispatch takes a Lua dispatcher
# expression, so "hyprctl dispatch focuswindow address:..." does not work.
focus_address() {
    "$HYPRCTL" dispatch "hl.dsp.focus({ window = \"address:$1\" })" >/dev/null || true
}

pick_window_rows() {
    local rows="$1" prompt="$2" label="$3" sel
    [[ -n "$rows" ]] || return 1
    sel="$(printf '%s\n' "$rows" | "$FZF_BIN" "${FZF_STYLE[@]}" \
        --with-nth=1,2 \
        --nth=1,2 \
        --prompt="$prompt" \
        --border-label="$label" \
        --header='Enter: focus window  |  Esc: cancel' \
        --preview='printf "Application: %s\nWindow: %s\n" {1} {2}')" || return 1
    awk -F '\t' '{ print $NF }' <<<"$sel"
}

run_picker() {
    local selection_file="$1"
    case "$mode" in
    --windows)
        local rows addr
        rows="$(clients_json | "$JQ_BIN" -r '.[] | [(.class // ""), (.title // "(untitled window)"), .address] | @tsv')"
        addr="$(pick_window_rows "$rows" 'Window> ' 'Windows')" || return 0
        [[ -n "$addr" ]] && printf '%s\n' "$addr" >"$selection_file"
        ;;
    --apps)
        local app_rows app_name app_windows count rows addr
        app_rows="$(clients_json | "$JQ_BIN" -r 'sort_by(.class) | group_by(.class)[] | [(.[0].class // ""), (length | tostring)] | @tsv')"
        [[ -n "$app_rows" ]] || return 0
        app_name="$(printf '%s\n' "$app_rows" | "$FZF_BIN" "${FZF_STYLE[@]}" \
            --with-nth=1,2 \
            --nth=1 \
            --prompt='Application> ' \
            --border-label='Applications' \
            --header='Enter: choose application  |  Esc: cancel' \
            --preview='printf "Application: %s\nOpen windows: %s\n" {1} {2}' |
            awk -F '\t' '{ print $1 }')" || return 0
        app_windows="$(clients_json | "$JQ_BIN" -r --arg app "$app_name" '.[] | select((.class // "") == $app) | [.address, (.title // "(untitled window)"), (.class // "")] | @tsv')"
        count="$(printf '%s\n' "$app_windows" | grep -c . || true)"
        if [[ "$count" -eq 1 ]]; then
            addr="$(awk -F '\t' '{ print $1 }' <<<"$app_windows")"
        else
            rows="$(clients_json | "$JQ_BIN" -r --arg app "$app_name" '.[] | select((.class // "") == $app) | [(.class // ""), (.title // "(untitled window)"), .address] | @tsv')"
            addr="$(pick_window_rows "$rows" 'Window> ' "$app_name windows")" || return 0
        fi
        [[ -n "$addr" ]] && printf '%s\n' "$addr" >"$selection_file"
        ;;
    --helium-tabs)
        local tabs sel tab_id
        if ! "$CURL_BIN" -sf --max-time 1 "$CDP_URL/json/version" >/dev/null 2>&1; then
            tmux display-message "Helium remote debugging is not available at $CDP_URL. Restart Helium with --remote-debugging-port=9222."
            return 0
        fi
        tabs="$("$CURL_BIN" -s "$CDP_URL/json/list" | "$JQ_BIN" -r '.[] | select(.type == "page") | [(.title // "(untitled)"), (.url // ""), .id] | @tsv')"
        [[ -n "$tabs" ]] || return 0
        sel="$(printf '%s\n' "$tabs" | "$FZF_BIN" "${FZF_STYLE[@]}" \
            --with-nth=1,2 \
            --nth=1,2 \
            --prompt='Helium Tab> ' \
            --border-label='Helium Tabs' \
            --header='Enter: switch tab  |  Esc: cancel' \
            --preview='printf "Title: %s\nURL: %s\n" {1} {2}')" || return 0
        tab_id="$(awk -F '\t' '{ print $NF }' <<<"$sel")"
        [[ -n "$tab_id" ]] && printf 'helium\t%s\n' "$tab_id" >"$selection_file"
        ;;
    esac
}

if [[ "${2:-}" == "--popup" ]]; then
    run_picker "${3:?selection file argument required}"
    exit 0
fi

for executable in "$TMUX_BIN" "$FZF_BIN" "$JQ_BIN" "$HYPRCTL" "$CURL_BIN"; do
    if [[ ! -x "$executable" ]]; then
        echo "Required command not found: $executable" >&2
        exit 1
    fi
done

# Find the tmux client that belongs to the focused Hyprland window. In tmux
# there can be several attached clients, and the first one is not necessarily
# the window the user is looking at.
find_active_client() {
    local clients active_pid cname cpid pid
    clients="$("$TMUX_BIN" list-clients -F '#{client_name} #{client_pid}' 2>/dev/null || true)"
    active_pid="$("$HYPRCTL" activewindow -j 2>/dev/null | "$JQ_BIN" -r '.pid // empty' || true)"
    if [[ "$active_pid" =~ ^[0-9]+$ ]]; then
        while read -r cname cpid; do
            [[ -n "${cpid:-}" ]] || continue
            pid="$cpid"
            while [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 1 )); do
                if (( pid == active_pid )); then
                    printf '%s %s\n' "$cname" "$cpid"
                    return 0
                fi
                pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d '[:space:]')"
            done
        done <<<"$clients"
    fi
    head -n 1 <<<"$clients"
}

client_info="$(find_active_client || true)"
if [[ -z "$client_info" ]]; then
    echo "No attached tmux client is available for the fzf popup." >&2
    exit 1
fi
client="${client_info%% *}"
client_pid="${client_info##* }"

pane="$("$TMUX_BIN" display-message -p -t "$client" '#{pane_id}')"
start_dir="$("$TMUX_BIN" display-message -p -t "$client" '#{pane_current_path}')"

prev_addr="$("$HYPRCTL" activewindow -j 2>/dev/null | "$JQ_BIN" -r '.address // empty')"

# Focus the Hyprland window that hosts this tmux client so the popup gets keys.
pid="$client_pid"
term_addr=""
while [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 1 )); do
    term_addr="$(clients_json | "$JQ_BIN" -r --argjson p "$pid" '.[] | select(.pid == $p) | .address' | head -n 1)"
    if [[ -n "$term_addr" ]]; then
        break
    fi
    pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d '[:space:]')"
done
[[ -n "$term_addr" ]] && focus_address "$term_addr"

selection_file="$(mktemp "${TMPDIR:-/tmp}/hyprland-picker.XXXXXX")"
trap 'rm -f "$selection_file"' EXIT

"$TMUX_BIN" display-popup -E -B -w 80% -h 70% -c "$client" -t "$pane" -d "$start_dir" \
    -s 'bg=#011423,fg=#CBE0F0' \
    "$SCRIPT" "$mode" --popup "$selection_file" || true

selection="$(cat "$selection_file" 2>/dev/null || true)"
if [[ "$selection" == helium$'\t'* ]]; then
    tab_id="${selection#helium$'\t'}"
    "$CURL_BIN" -s "$CDP_URL/json/activate/$tab_id" >/dev/null || true
    helium_addr="$(clients_json | "$JQ_BIN" -r '[.[] | select((.class // "") | ascii_downcase | contains("helium"))] | .[0].address // empty')"
    if [[ -n "$helium_addr" ]]; then
        focus_address "$helium_addr"
    fi
elif [[ -n "$selection" ]]; then
    focus_address "$selection"
elif [[ -n "$prev_addr" ]]; then
    focus_address "$prev_addr"
fi
