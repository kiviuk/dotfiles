"""Running tmux session picker provider."""

from __future__ import annotations

import datetime
import json
import os
import re
import subprocess
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

TMUX_BIN = "/usr/bin/tmux"
HYPRCTL_BIN = "/usr/bin/hyprctl"
GHOSTTY_BIN = "/usr/bin/ghostty"
NOTIFY_BIN = "/usr/bin/notify-send"

PLACEHOLDER = "Search tmux sessions"
EMPTY_TEXT = "No matching tmux sessions"
TITLE = "Tmux sessions"
WIDTH = 960
HEIGHT = 620

GENERIC_TITLES = {"", "arch", "window", "zsh", "bash", "sh", "fish", "tmux"}
PI_COMMANDS = {"pi", "pi-bolt"}
ANSI_ESCAPE = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
PROMPT_TIMESTAMP = re.compile(r"^\[\d{2}:\d{2}:\d{2}\] \[.*\] ")
BORDER_LINE = re.compile(r"^[─━═│┃=_~ -]{3,}$")
IMAGE_MARKER = re.compile(r"\[Image:\s*[^\]]+\]")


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
        value = "~" + value[len(home) :]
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
    joined = IMAGE_MARKER.sub(" ", " ".join(texts))
    if not joined.strip():
        return role, ""
    text = clean_text(joined, 800)
    text = text.replace("`", "").replace("**", "")
    text = clean_text(text, 800)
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
    max_read = 32 * 1024 * 1024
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


def capture_pane_preview(session_name, max_lines=4):
    result = run_command(
        [TMUX_BIN, "capture-pane", "-p", "-t", f"={session_name}:", "-S", "-20"],
        timeout=2,
    )
    if result is None or result.returncode != 0:
        return ""
    lines = []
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
        lines.append(clean_text(line, 200))
        if len(lines) >= max_lines:
            break
    return "\n".join(reversed(lines))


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


def _window_lines(panes):
    windows = {}
    for pane in panes:
        window = windows.setdefault(
            pane["window_index"],
            {
                "index": pane["window_index"],
                "name": clean_text(pane["window_name"]),
                "active": False,
                "panes": [],
            },
        )
        if pane["window_active"]:
            window["active"] = True
        window["panes"].append(pane)

    lines = []
    for index in sorted(windows):
        window = windows[index]
        pane = next(
            (entry for entry in window["panes"] if entry["pane_active"]),
            window["panes"][0],
        )
        command = clean_text(pane["command"]) or "shell"
        path = compact_path(pane["path"])
        text = f"{index}  {command}"
        if path:
            text += f" {path}"
        name = window["name"]
        if name and name.casefold() not in {
            command.casefold(),
            path.casefold(),
            "window",
            "tmux",
        }:
            text += f"  [{name}]"
        notes = []
        if window["active"]:
            notes.append("active")
        if len(window["panes"]) > 1:
            notes.append(f"{len(window['panes'])} panes")
        if notes:
            text += f"  ({', '.join(notes)})"
        lines.append(text)
    return lines


def build_items(
    sessions,
    panes_by_session,
    *,
    sort_key="recent",
    pi_loader=last_session_summary,
    capture_loader=capture_pane_preview,
    now=None,
):
    now = now or datetime.datetime.now()
    prompt_cache = {}
    entries = []

    for session in sessions:
        name = session["name"]
        panes = panes_by_session.get(name, [])
        active_pane = next(
            (pane for pane in panes if pane["window_active"] and pane["pane_active"]),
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

        pi_summary = ""
        if active_pane and command in PI_COMMANDS:
            candidates = [active_pane] + [
                pane
                for pane in panes
                if pane is not active_pane and clean_text(pane["command"]) in PI_COMMANDS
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
        preview = ""
        if not pi_summary and not title and command not in PI_COMMANDS:
            preview = capture_loader(name)

        windows_count = session["windows"] or len({p["window_index"] for p in panes})
        window_lines = _window_lines(panes)

        recent_ts = max(
            session["created"],
            session["activity"],
            session["last_attached"],
        )
        timestamp = session["created"] if sort_key == "created" else recent_ts
        date_text = display_date(timestamp, now)
        attached = session["attached"] > 0
        status = "attached" if attached else "detached"
        meta = f"{date_text}   {windows_count:>2}w   {status:<8}   {context}"

        details = []
        if pi_summary:
            details.append({"label": "Summary", "text": pi_summary})
        elif title:
            details.append({"label": "Summary", "text": title})
        if preview and not pi_summary:
            details.append({"label": "Last output", "text": preview})
        if window_lines:
            details.append({"label": "Windows", "text": "\n".join(window_lines)})
        created_text = display_date(session["created"], now)
        activity_text = display_date(session["activity"], now)
        attached_text = (
            display_date(session["last_attached"], now)
            if session["last_attached"]
            else "never"
        )
        details.append(
            {
                "label": "Timing",
                "text": (
                    f"Created {created_text}  ·  Last active {activity_text}"
                    f"  ·  Last attached {attached_text}"
                ),
            }
        )

        search_parts = [name, meta, context]
        search_parts.extend(
            f"{detail['label']} {detail['text']}" for detail in details
        )
        for pane in panes:
            search_parts.extend(
                [
                    str(pane.get("window_name") or ""),
                    str(pane.get("command") or ""),
                    str(pane.get("path") or ""),
                    str(pane.get("title") or ""),
                ]
            )
        entries.append(
            {
                "id": name,
                "title": name,
                "meta": meta,
                "search_text": "\n".join(search_parts),
                "details": details,
                "actions": [],
                "default_action": (lambda name=name: activate_session(name)),
                "icon": None,
                "_timestamp": timestamp,
                "_created": session["created"],
            }
        )

    if sort_key == "created":
        entries.sort(key=lambda row: (-row["_created"], natural_key(row["title"])))
    elif sort_key == "name":
        entries.sort(key=lambda row: natural_key(row["title"]))
    else:
        entries.sort(key=lambda row: (-row["_timestamp"], natural_key(row["title"])))
    return entries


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
    workspace = active_workspace()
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


def activate_session(session_name):
    if not session_exists(session_name):
        notify(f"Session {session_name} no longer exists.")
        return
    select_session(session_name)


def _parallel_previews(session_names):
    previews = {}
    if not session_names:
        return previews
    with ThreadPoolExecutor(max_workers=8) as executor:
        futures = {
            executor.submit(capture_pane_preview, name): name
            for name in session_names
        }
        for future in as_completed(futures):
            name = futures[future]
            try:
                previews[name] = future.result()
            except Exception:
                previews[name] = ""
    return previews


def load_items(options=None) -> list[dict]:
    sort_key = (options or {}).get("sort") or "recent"
    sessions = list_tmux_sessions()
    if not sessions:
        return []
    previews = _parallel_previews([session["name"] for session in sessions])
    return build_items(
        sessions,
        list_tmux_panes(),
        sort_key=sort_key,
        capture_loader=lambda name: previews.get(name, ""),
    )
