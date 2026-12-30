#!/usr/bin/env bash
# Replace the current Ghostty window with a fresh Ghostty window attached
# to the same tmux session. This clears Ghostty's per-surface mouse state.
set -euo pipefail

die() {
  printf 'replace-ghostty: %s\n' "$*" >&2
  exit 1
}

for cmd in tmux ghostty hyprctl python3; do
  command -v "$cmd" >/dev/null 2>&1 || die "missing command: $cmd"
done

# 1. Find the active Ghostty window.
active=$(hyprctl activewindow -j 2>/dev/null) || die "cannot read the active window from Hyprland"
read -r old_addr old_pid old_class <<< "$(printf '%s' "$active" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print(d.get("address", ""), d.get("pid", ""), d.get("class", ""))
')"
[[ -n "$old_addr" && -n "$old_pid" && "${old_class,,}" == *ghostty* ]] \
  || die "the active window is not Ghostty; call this from the Ghostty window you want to replace"

# 2. Find the tmux session and window of this pane, or of the active Ghostty window.
session=""
window_pane=""
if [[ -n "${TMUX_PANE:-}" ]]; then
  session=$(tmux display-message -p -t "$TMUX_PANE" '#{session_name}' 2>/dev/null || true)
  window_pane=$(tmux display-message -p -t "$TMUX_PANE" '#{window_index}.#{pane_index}' 2>/dev/null || true)
fi
if [[ -z "$session" ]]; then
  while IFS=$'\t' read -r cpid cname; do
    [[ -n "${cpid:-}" && "$cname" != "quick-terminal" ]] || continue
    p="$cpid"
    while [[ -n "$p" && "$p" != "0" && "$p" != "1" ]]; do
      if [[ "$p" == "$old_pid" ]]; then
        session="$cname"
        break
      fi
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d '[:space:]') || p=""
    done
    [[ -n "$session" ]] && break
  done < <(tmux list-clients -F $'#{client_pid}\t#{session_name}' 2>/dev/null || true)
fi
[[ -n "$session" ]] || die "cannot find the tmux session; run this inside the tmux session to keep"
[[ "$session" != "quick-terminal" ]] || die "do not run this from Quick Terminal"

# 3. Find the tmux client that belongs to this Ghostty window.
before_names=()
old_client=""
old_client_window=""
fallback_name=""
fallback_window=""
fallback_count=0
while IFS=$'\t' read -r cname cpid sname widx; do
  [[ -n "${cname:-}" && "$sname" == "$session" ]] || continue
  before_names+=("$cname")
  fallback_name="$cname"
  fallback_window="$widx"
  fallback_count=$((fallback_count + 1))

  p="$cpid"
  while [[ -n "$p" && "$p" != "0" && "$p" != "1" ]]; do
    if [[ -z "$old_client" && "$p" == "$old_pid" ]]; then
      old_client="$cname"
      old_client_window="$widx"
    fi
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d '[:space:]') || p=""
  done
done < <(tmux list-clients -F $'#{client_name}\t#{client_pid}\t#{session_name}\t#{window_index}' 2>/dev/null || true)
if [[ -z "$old_client" && "$fallback_count" -eq 1 ]]; then
  old_client="$fallback_name"
  old_client_window="$fallback_window"
fi
[[ -n "$old_client" ]] || die "cannot identify the old tmux client for session $session"

attach_target="=$session"
if [[ -n "$window_pane" ]]; then
  attach_target="=$session:$window_pane"
elif [[ -n "$old_client_window" ]]; then
  attach_target="=$session:$old_client_window"
fi

# 4. Record existing Ghostty windows before launch.
ghostty_before=$(hyprctl clients -j 2>/dev/null | python3 -c '
import json, sys
for c in json.load(sys.stdin):
    text = ((c.get("class") or "") + " " + (c.get("initialClass") or "")).lower()
    if "ghostty" in text:
        print(c.get("address", ""))
' || true)

# 5. Open a fresh Ghostty window attached to the same tmux session.
nohup env -u TMUX -u TMUX_PANE ghostty -e tmux attach -t "$attach_target" \
  </dev/null >/dev/null 2>&1 &
launched_pid=$!

new_addr=""
new_pid=""
for _ in {1..100}; do
  info=$(hyprctl clients -j 2>/dev/null | python3 -c '
import json, sys
before = set(sys.argv[1].split())
for c in json.load(sys.stdin):
    if c.get("address") in before:
        continue
    text = ((c.get("class") or "") + " " + (c.get("initialClass") or "")).lower()
    if "ghostty" in text:
        print(c.get("address", ""), c.get("pid", ""))
        break
' "$ghostty_before" || true)
  if [[ -n "$info" ]]; then
    read -r new_addr new_pid <<< "$info"
    break
  fi
  sleep 0.1
done

if [[ -z "$new_addr" ]]; then
  kill "$launched_pid" 2>/dev/null || true
  die "new Ghostty window did not appear"
fi

# Ghostty starts the command after the new window gets focus.
hyprctl dispatch "hl.dsp.focus({ window = \"address:${new_addr}\" })" >/dev/null 2>&1 || true

new_client=""
for _ in {1..120}; do
  while IFS=$'\t' read -r cname cpid sname; do
    [[ "$sname" == "$session" ]] || continue
    is_old=0
    for old_name in "${before_names[@]}"; do
      if [[ "$cname" == "$old_name" ]]; then
        is_old=1
        break
      fi
    done
    if [[ "$is_old" -eq 0 ]]; then
      new_client="$cname"
      break
    fi
  done < <(tmux list-clients -F $'#{client_name}\t#{client_pid}\t#{session_name}' 2>/dev/null || true)
  [[ -n "$new_client" ]] && break
  sleep 0.1
done

if [[ -z "$new_client" ]]; then
  hyprctl dispatch "hl.dsp.window.close({ window = \"address:${new_addr}\" })" >/dev/null 2>&1 || true
  kill "$new_pid" "$launched_pid" 2>/dev/null || true
  die "new tmux client did not attach to session $session"
fi

# 6. Detach the old client. Its Ghostty window closes when the command exits.
tmux detach-client -t "$old_client" 2>/dev/null || true

exists=1
for _ in {1..20}; do
  exists=$(hyprctl clients -j 2>/dev/null | python3 -c '
import json, sys
addr = sys.argv[1]
print("1" if any(c.get("address") == addr for c in json.load(sys.stdin)) else "0")
' "$old_addr" 2>/dev/null || true)
  [[ "$exists" == "1" ]] || break
  sleep 0.1
done
if [[ "$exists" == "1" ]]; then
  printf 'replace-ghostty: new window is ready, but the old window is still open. Close it manually.\n' >&2
fi

printf 'replace-ghostty: tmux %s now has a fresh Ghostty client (%s).\n' "${attach_target#=}" "$new_client"
