#!/usr/bin/env bash
# Save the main client's session for tmux-resurrect.
# Resurrect then restores the main window to that session.
# The Quick Terminal session is restored detached and attaches when opened.
set -euo pipefail

TMUX_BIN=/usr/bin/tmux
QUICK_SESSION=quick-terminal
RESURRECT_DIR="$HOME/.local/share/tmux/resurrect"
MAIN_SESSION_FILE="$RESURRECT_DIR/main-session"
RESURRECT_FILE="${1:?resurrect file required}"

# Use the most recently active attached client outside Quick Terminal.
main_session=$(
    "$TMUX_BIN" list-clients -F '#{client_activity}:#{session_name}' 2>/dev/null |
        awk -F: -v q="$QUICK_SESSION" '$2 != "" && $2 != q' |
        sort -t: -k1,1nr |
        awk -F: 'NR == 1 { print $2 }'
) || true

# Fall back to the recorded session, then to the most active non-quick session.
if [[ -z "$main_session" && -r "$MAIN_SESSION_FILE" ]]; then
    IFS= read -r main_session < "$MAIN_SESSION_FILE"
fi
if [[ -z "$main_session" ]] || ! "$TMUX_BIN" has-session -t "=$main_session" 2>/dev/null; then
    main_session=$(
        "$TMUX_BIN" list-sessions -F '#{session_activity}:#{session_name}' 2>/dev/null |
            awk -F: -v q="$QUICK_SESSION" '$2 != "" && $2 != q' |
            sort -t: -k1,1nr |
            awk -F: 'NR == 1 { print $2 }'
    ) || main_session=
fi

[[ -n "$main_session" ]] || exit 0
printf '%s\n' "$main_session" > "$MAIN_SESSION_FILE"

# Point the single resurrect client state at the main session.
# Quick Terminal does not need it; it attaches to its restored session on demand.
content=$(awk -F'\t' -v OFS='\t' -v s="$main_session" \
    '/^state\t/ { print "state", s, s; next } { print }' "$RESURRECT_FILE")
printf '%s\n' "$content" > "$RESURRECT_FILE"

# Replace the saved command of each pi-bolt pane with a command that reopens
# the session recorded in the pane options by the tmux-session extension.
python3 - "$RESURRECT_FILE" <<'PY'
import os
import shlex
import subprocess
import sys

path = sys.argv[1]
DROP_BOOL = {"-c", "--continue", "-r", "--resume"}
DROP_VALUE = {"--session", "--session-id", "--fork"}


def read_pane_options():
    result = subprocess.run(
        [
            "tmux",
            "list-panes",
            "-a",
            "-F",
            "#{session_name}\t#{window_index}\t#{pane_index}\t#{@pi_session_id}\t#{@pi_session_file}",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    options = {}
    for line in result.stdout.splitlines():
        parts = line.split("\t")
        if len(parts) < 5:
            continue
        session, window, pane, session_id, session_file = parts[:5]
        if session_id or session_file:
            options[(session, window, pane)] = (session_id, session_file)
    return options


def resume_command(command, session_id, session_file):
    try:
        tokens = shlex.split(command)
    except ValueError:
        return None
    if not tokens or tokens[0] != "pi-bolt":
        return None

    kept = []
    index = 0
    while index < len(tokens):
        token = tokens[index]
        if token == "--":
            kept.extend(tokens[index:])
            break
        name = token.split("=", 1)[0]
        if name == "--no-session":
            return None
        if name in DROP_BOOL:
            index += 1
            continue
        if name in DROP_VALUE:
            index += 1 if "=" in token else 2
            continue
        kept.append(token)
        index += 1

    if session_file and os.path.isfile(session_file):
        kept += ["--session", session_file]
    elif session_id:
        kept += ["--session-id", session_id]
    else:
        return None
    return " ".join(shlex.quote(token) for token in kept)


options = read_pane_options()
if options:
    lines = []
    changed = False
    with open(path, "r", encoding="utf-8") as stream:
        for raw in stream:
            line = raw.rstrip("\n")
            fields = line.split("\t")
            if fields[0] == "pane" and len(fields) >= 11:
                option = options.get((fields[1], fields[2], fields[5]))
                if option is not None:
                    command = fields[10][1:] if fields[10].startswith(":") else fields[10]
                    new_command = resume_command(command, *option)
                    if new_command is not None:
                        fields[10] = ":" + new_command
                        line = "\t".join(fields)
                        changed = True
            lines.append(line)
    if changed:
        with open(path, "w", encoding="utf-8") as stream:
            stream.write("\n".join(lines) + "\n")
PY
