#!/usr/bin/python3
"""Wofi picker for running tmux sessions.

The picker lists sessions newest first, includes timestamps and a short
summary, then focuses an existing Ghostty window for the chosen session or
opens a new Ghostty window attached to it.
"""

import argparse
import datetime
import json
import os
import re
import subprocess
import sys
from pathlib import Path

WOFI_BIN = "/usr/bin/wofi"
TMUX_BIN = "/usr/bin/tmux"
HYPRCTL_BIN = "/usr/bin/hyprctl"
GHOSTTY_BIN = "/usr/bin/ghostty"
NOTIFY_BIN = "/usr/bin/notify-send"
WOFI_WIDTH = "1120"
WOFI_HEIGHT = "620"
MAX_ROW_CHARS = 114
INTERNAL_MONITOR = "eDP-1"

GENERIC_TITLES = {"", "arch", "window", "zsh", "bash", "sh", "fish", "tmux"}
PI_COMMANDS = {"pi", "pi-bolt"}
ANSI_ESCAPE = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
PROMPT_TIMESTAMP = re.compile(r"^\[\d{2}:\d{2}:\d{2}\] \[.*\] ")
BORDER_LINE = re.compile(r"^[─━═│┃=_~ -]{3,}$")


def run_command(command, *, input_text=None, timeout=5):
    try:
        return subprocess.run(
            command,
            input=input_text,
            text=True,
            capture_output=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None


def command_output(command, timeout=5):
    result = run_command(command, timeout=timeout)
    if result is None or result.returncode != 0:
        return ""
    return result.stdout


def clean_text(value, limit=None):
    text = ANSI_ESCAPE.sub("", str(value or ""))
    text = re.sub(r"[\x00-\x1f\x7f]", " ", text)
    text = re.sub(r"\s+", " ", text).strip()
    if limit is not None and len(text) > limit:
        text = text[: max(0, limit - 1)].rstrip() + "…"
    return text


def as_int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def natural_key(value):
    return tuple(
        (1, int(part)) if part.isdigit() else (0, part.casefold())
        for part in re.split(r"(\d+)", str(value))
    )


def list_tmux_sessions():
    fmt = "\t".join(
        (
            "#{session_name}",
            "#{session_created}",
            "#{session_activity}",
            "#{session_last_attached}",
            "#{session_attached}",
            "#{session_windows}",
        )
    )
    sessions = []
    for line in command_output([TMUX_BIN, "list-sessions", "-F", fmt]).splitlines():
        fields = line.split("\t")
        if len(fields) < 6:
            continue
        name, created, activity, last_attached, attached, windows = fields[:6]
        sessions.append(
            {
                "name": name,
                "created": as_int(created),
                "activity": as_int(activity),
                "last_attached": as_int(last_attached),
                "attached": as_int(attached),
                "windows": as_int(windows),
            }
        )
    return sessions


def list_tmux_panes():
    fmt = "\t".join(
        (
            "#{session_name}",
            "#{window_index}",
            "#{window_name}",
            "#{window_active}",
            "#{pane_index}",
            "#{pane_active}",
            "#{pane_current_command}",
            "#{pane_current_path}",
            "#{pane_title}",
            "#{@pi_session_file}",
        )
    )
    panes = {}
    for line in command_output([TMUX_BIN, "list-panes", "-a", "-F", fmt]).splitlines():
        fields = line.split("\t")
        if len(fields) < 10:
            fields += [""] * (10 - len(fields))
        (
            session,
            window_index,
            window_name,
            window_active,
            pane_index,
            pane_active,
            current_command,
            current_path,
            pane_title,
            pi_session_file,
        ) = fields[:10]
        panes.setdefault(session, []).append(
            {
                "window_index": as_int(window_index),
                "window_name": window_name,
                "window_active": window_active == "1",
                "pane_index": as_int(pane_index),
                "pane_active": pane_active == "1",
                "command": current_command,
                "path": current_path,
                "title": pane_title,
                "pi_session_file": pi_session_file,
            }
        )
    return panes


def compact_path(path, limit=28):
    home = str(Path.home())
    value = str(path or "")
    if value == home:
        value = "~"
    elif value.startswith(home + os.sep):
        value = "~" + value[len(home):]
    if len(value) > limit:
        parts = value.split("/")
        value = "…/" + "/".join(parts[-2:])
        if len(value) > limit:
            value = clean_text(value, limit)
    return value


def message_from_record(raw_line):
    try:
        record = json.loads(raw_line)
    except (json.JSONDecodeError, UnicodeDecodeError):
        return "", ""
    if record.get("type") != "message":
        return "", ""
    message = record.get("message", {})
    if not isinstance(message, dict):
        return "", ""
    role = message.get("role")
    if role not in ("user", "assistant"):
        return "", ""
    content = message.get("content", "")
    texts = []
    if isinstance(content, str):
        texts.append(content)
    elif isinstance(content, list):
        for block in content:
            if isinstance(block, dict) and isinstance(block.get("text"), str):
                texts.append(block["text"])
    if not texts:
        return role, ""
    text = clean_text(" ".join(texts), 400)
    text = text.replace("`", "").replace("**", "")
    return role, text


def last_session_summary(path):
    if not path:
        return ""
    try:
        session_file = Path(path).expanduser()
        size = session_file.stat().st_size
    except OSError:
        return ""

    chunk_size = 256 * 1024
    max_read = 4 * 1024 * 1024
    position = size
    read_total = 0
    carry = b""
    last_user = ""
    try:
        with session_file.open("rb") as stream:
            while position > 0 and read_total < max_read:
                read_size = min(chunk_size, position, max_read - read_total)
                position -= read_size
                stream.seek(position)
                data = stream.read(read_size) + carry
                read_total += read_size
                lines = data.split(b"\n")
                if position > 0:
                    carry = lines[0]
                    lines = lines[1:]
                else:
                    carry = b""
                for raw_line in reversed(lines):
                    if not raw_line.strip():
                        continue
                    role, text = message_from_record(raw_line)
                    if not text:
                        continue
                    if role == "assistant":
                        return text
                    if role == "user" and not last_user:
                        last_user = text
    except OSError:
        return ""
    return last_user



def capture_pane_hint(session_name):
    result = run_command(
        [TMUX_BIN, "capture-pane", "-p", "-t", f"={session_name}:"],
        timeout=2,
    )
    if result is None or result.returncode != 0:
        return ""
    for raw_line in reversed(result.stdout.splitlines()):
        line = clean_text(raw_line)
        if not line:
            continue
        if line in {"$", "%", ">", "#", "❯", "λ", "~"}:
            continue
        if BORDER_LINE.fullmatch(line):
            continue
        if PROMPT_TIMESTAMP.match(line):
            continue
        if "DeepSeek:" in line:
            continue
        return clean_text(line, 180)
    return ""


def meaningful_title(title):
    value = clean_text(title)
    lowered = value.casefold()
    if not value or lowered in GENERIC_TITLES:
        return ""
    if lowered.startswith("pi-bolt -") or lowered.startswith("root@"):
        return ""
    return value


def display_date(timestamp, now):
    if timestamp <= 0:
        return "unknown"
    value = datetime.datetime.fromtimestamp(timestamp)
    if value.year == now.year:
        return value.strftime("%m-%d %H:%M")
    return value.strftime("%Y-%m-%d %H:%M")


def build_rows(
    sessions,
    panes_by_session,
    *,
    sort_key="recent",
    pi_loader=last_session_summary,
    capture_loader=capture_pane_hint,
    now=None,
):
    now = now or datetime.datetime.now()
    entries = []
    prompt_cache = {}

    for session in sessions:
        name = session["name"]
        panes = panes_by_session.get(name, [])
        active_pane = next(
            (
                pane
                for pane in panes
                if pane["window_active"] and pane["pane_active"]
            ),
            None,
        )
        if active_pane is None:
            active_pane = next(
                (pane for pane in panes if pane["pane_active"]),
                panes[0] if panes else None,
            )

        command = clean_text(active_pane["command"]) if active_pane else ""
        command = command or "shell"
        path = compact_path(active_pane["path"]) if active_pane else ""
        context = f"{command} {path}".strip()

        windows = {}
        for pane in panes:
            window = windows.get(pane["window_index"])
            if window is None or (pane["pane_active"] and not window["active"]):
                windows[pane["window_index"]] = {
                    "active": pane["pane_active"],
                    "command": clean_text(pane["command"]) or "shell",
                    "path": compact_path(pane["path"]),
                }

        pi_summary = ""
        if active_pane and command in PI_COMMANDS:
            candidates = [active_pane] + [
                pane
                for pane in panes
                if pane is not active_pane and pane["command"] in PI_COMMANDS
            ]
            for pane in candidates:
                pi_file = pane.get("pi_session_file") or ""
                if not pi_file:
                    continue
                if pi_file not in prompt_cache:
                    prompt_cache[pi_file] = pi_loader(pi_file)
                if prompt_cache[pi_file]:
                    pi_summary = prompt_cache[pi_file]
                    break

        title = meaningful_title(active_pane.get("title")) if active_pane else ""

        description = ""
        if pi_summary:
            description = pi_summary
        elif title:
            description = title
        elif command not in PI_COMMANDS:
            description = capture_loader(name)

        if not description:
            other_contexts = []
            for window in windows.values():
                window_context = f"{window['command']} {window['path']}".strip()
                if (
                    window_context
                    and window_context != context
                    and window_context not in other_contexts
                ):
                    other_contexts.append(window_context)
            if other_contexts:
                description = "also: " + " · ".join(other_contexts[:3])
            elif len(windows) > 1:
                description = f"{len(windows)} windows"

        summary = context
        if description:
            summary = f"{context} · {description}".strip(" ·")

        recent_ts = max(
            session["created"],
            session["activity"],
            session["last_attached"],
        )
        if sort_key == "created":
            timestamp = session["created"]
        else:
            timestamp = recent_ts

        entries.append(
            {
                "name": name,
                "attached": session["attached"] > 0,
                "windows": session["windows"] or len(windows),
                "timestamp": timestamp,
                "created": session["created"],
                "date": display_date(timestamp, now),
                "summary": clean_text(summary),
            }
        )

    if sort_key == "created":
        entries.sort(key=lambda row: (-row["created"], natural_key(row["name"])))
    elif sort_key == "name":
        entries.sort(key=lambda row: natural_key(row["name"]))
    else:
        entries.sort(key=lambda row: (-row["timestamp"], natural_key(row["name"])))

    name_width = max((len(row["name"]) for row in entries), default=2)
    name_width = max(name_width, 2)
    date_width = max((len(row["date"]) for row in entries), default=11)

    for row in entries:
        marker = "●" if row["attached"] else "○"
        status = "attached" if row["attached"] else "detached"
        prefix = (
            f"{marker} {row['name']:<{name_width}}  "
            f"{row['date']:<{date_width}}  "
            f"{row['windows']:>2}w  {status:<8}  "
        )
        budget = max(24, MAX_ROW_CHARS - len(prefix))
        row["line"] = prefix + clean_text(row["summary"], budget)
    return entries


def show_picker(rows, sort_key):
    if not rows:
        return None
    lines = [row["line"] for row in rows]
    line_to_name = {row["line"]: row["name"] for row in rows}
    command = [
        WOFI_BIN,
        "--show",
        "dmenu",
        "--cache-file",
        "/dev/null",
        "--sort-order",
        "default",
        "--matching",
        "multi-contains",
        "--insensitive",
        "--no-custom-entry",
        "--prompt",
        f"Tmux sessions ({sort_key})> ",
        "--width",
        WOFI_WIDTH,
        "--height",
        WOFI_HEIGHT,
    ]
    try:
        result = subprocess.run(
            command,
            input="\n".join(lines) + "\n",
            text=True,
            capture_output=True,
            check=False,
        )
    except OSError:
        return None
    if result.returncode != 0:
        return None
    return line_to_name.get(result.stdout.rstrip("\n"))


def process_parent(pid):
    try:
        for line in Path(f"/proc/{pid}/status").read_text().splitlines():
            if line.startswith("PPid:"):
                return as_int(line.split()[1])
    except (OSError, ValueError, IndexError):
        pass
    return 0


def list_tmux_clients():
    fmt = "\t".join(("#{client_session}", "#{client_pid}", "#{client_tty}"))
    clients = []
    for line in command_output([TMUX_BIN, "list-clients", "-F", fmt]).splitlines():
        fields = line.split("\t")
        if len(fields) < 2:
            continue
        clients.append(
            {
                "session": fields[0],
                "pid": as_int(fields[1]),
                "tty": fields[2] if len(fields) > 2 else "",
            }
        )
    return clients


def list_hypr_clients():
    output = command_output([HYPRCTL_BIN, "clients", "-j"])
    if not output:
        return []
    try:
        clients = json.loads(output)
    except json.JSONDecodeError:
        return []
    return clients if isinstance(clients, list) else []


def active_workspace():
    output = command_output([HYPRCTL_BIN, "activeworkspace", "-j"])
    if not output:
        return {}
    try:
        value = json.loads(output)
    except json.JSONDecodeError:
        return {}
    return value if isinstance(value, dict) else {}


def list_hypr_monitors():
    output = command_output([HYPRCTL_BIN, "monitors", "-j"])
    if not output:
        return []
    try:
        monitors = json.loads(output)
    except json.JSONDecodeError:
        return []
    return monitors if isinstance(monitors, list) else []


def target_workspace(workspace, monitors):
    workspace = workspace if isinstance(workspace, dict) else {}
    monitor_name = str(workspace.get("monitor") or "")
    monitor = next(
        (item for item in monitors if str(item.get("name") or "") == monitor_name),
        None,
    )
    monitor_visible = (
        monitor_name != INTERNAL_MONITOR
        and (monitor is None or bool(monitor.get("dpmsStatus", True)))
        and not bool(monitor and monitor.get("disabled", False))
    )
    if monitor_visible and (workspace.get("name") or workspace.get("id") is not None):
        return workspace

    for candidate in monitors:
        if not candidate.get("dpmsStatus", True) or candidate.get("disabled", False):
            continue
        active = candidate.get("activeWorkspace")
        if isinstance(active, dict) and (active.get("name") or active.get("id") is not None):
            return active
    return {"id": 1, "name": "1"}


def find_ghostty_window(
    session_name,
    tmux_clients,
    hypr_clients,
    *,
    ppid_lookup=process_parent,
    active_workspace_id=None,
):
    ghostty_by_pid = {}
    for client in hypr_clients:
        cls = str(client.get("class") or "").casefold()
        pid = as_int(client.get("pid"))
        if pid and "ghostty" in cls:
            ghostty_by_pid[pid] = client

    candidates = {}
    for client in tmux_clients:
        if client.get("session") != session_name:
            continue
        pid = as_int(client.get("pid"))
        seen = set()
        while pid > 1 and pid not in seen:
            seen.add(pid)
            window = ghostty_by_pid.get(pid)
            if window is not None:
                address = str(window.get("address") or "")
                if address:
                    candidates[address] = window
                break
            pid = as_int(ppid_lookup(pid))

    if not candidates:
        return None

    def rank(window):
        workspace = window.get("workspace") or {}
        workspace_id = workspace.get("id")
        on_active = (
            0
            if active_workspace_id is not None
            and str(workspace_id) == str(active_workspace_id)
            else 1
        )
        focus = as_int(window.get("focusHistoryID"), 9999)
        return (on_active, focus)

    return min(candidates.values(), key=rank)


def lua_string(value):
    text = str(value).replace("\\", "\\\\").replace('"', '\\"')
    return f'"{text}"'


def focus_existing_window(window, workspace_name, *, dispatch=None):
    if dispatch is None:
        dispatch = hypr_dispatch
    address = str(window.get("address") or "")
    if not address:
        return False
    selector = lua_string("address:" + address)
    workspace = lua_string(workspace_name)
    dispatch(
        "hl.dsp.window.move({ workspace = "
        f"{workspace}, follow = false, window = {selector} }})"
    )
    dispatch(f"hl.dsp.focus({{ window = {selector} }})")
    return True


def hypr_dispatch(expression):
    result = run_command([HYPRCTL_BIN, "dispatch", expression], timeout=3)
    return result is not None and result.returncode == 0


def launch_ghostty(session_name, *, popen=None):
    if popen is None:
        popen = subprocess.Popen
    env = os.environ.copy()
    env.pop("TMUX", None)
    env.pop("TMUX_PANE", None)
    command = [
        GHOSTTY_BIN,
        "-e",
        TMUX_BIN,
        "attach-session",
        "-t",
        f"={session_name}",
    ]
    popen(
        command,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        close_fds=True,
        env=env,
    )
    return command


def session_exists(session_name):
    result = run_command(
        [TMUX_BIN, "has-session", "-t", f"={session_name}"],
        timeout=3,
    )
    return result is not None and result.returncode == 0


def notify(message):
    run_command(
        [NOTIFY_BIN, "-a", "Tmux sessions", "Tmux sessions", message],
        timeout=2,
    )


def select_session(session_name):
    hypr_clients = list_hypr_clients()
    tmux_clients = list_tmux_clients()
    workspace = target_workspace(active_workspace(), list_hypr_monitors())
    workspace_id = workspace.get("id")
    workspace_name = workspace.get("name") or str(workspace_id or "1")
    window = find_ghostty_window(
        session_name,
        tmux_clients,
        hypr_clients,
        active_workspace_id=workspace_id,
    )
    if window is not None:
        focus_existing_window(window, workspace_name)
    else:
        launch_ghostty(session_name)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--sort",
        choices=("recent", "created", "name"),
        default="recent",
        help="sort order (default: recent)",
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="print picker rows without opening Wofi",
    )
    args = parser.parse_args(argv)

    sessions = list_tmux_sessions()
    if not sessions:
        if args.list:
            return 0
        notify("No running tmux sessions.")
        return 0

    rows = build_rows(
        sessions,
        list_tmux_panes(),
        sort_key=args.sort,
    )
    if args.list:
        print("\n".join(row["line"] for row in rows))
        return 0

    selected = show_picker(rows, args.sort)
    if not selected:
        return 0
    if not session_exists(selected):
        notify(f"Session {selected} no longer exists.")
        return 1
    select_session(selected)
    return 0


if __name__ == "__main__":
    sys.exit(main())
