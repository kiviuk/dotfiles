"""Desktop application picker provider."""

from __future__ import annotations

import os
import sys
from pathlib import Path

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GioUnix

PLACEHOLDER = "Search applications"
EMPTY_TEXT = "No matching applications"
TITLE = "Applications"
WIDTH = 760
HEIGHT = 520

CACHE_PATH = Path.home() / ".cache" / "picker-applications"
WOFI_CACHE_PATH = Path.home() / ".cache" / "wofi-drun"


def read_counts() -> dict[str, int]:
    """Read launch counts, seeding from Wofi's cache on first use."""
    path = CACHE_PATH if CACHE_PATH.exists() else WOFI_CACHE_PATH
    counts: dict[str, int] = {}
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return counts
    for line in lines:
        parts = line.split(None, 1)
        if len(parts) != 2:
            continue
        count_text, entry = parts
        try:
            count = int(count_text)
        except ValueError:
            continue
        entry = entry.strip()
        if entry:
            counts[entry] = count
    return counts


def write_counts(counts: dict[str, int]) -> None:
    try:
        CACHE_PATH.parent.mkdir(parents=True, exist_ok=True)
        lines = [
            f"{count} {path}"
            for path, count in sorted(
                counts.items(), key=lambda pair: (-pair[1], pair[0].casefold())
            )
        ]
        CACHE_PATH.write_text("\n".join(lines) + ("\n" if lines else ""), encoding="utf-8")
    except OSError:
        pass


def record_launch(info) -> None:
    path = info.get_filename() or ""
    if not path:
        return
    counts = read_counts()
    counts[path] = counts.get(path, 0) + 1
    write_counts(counts)


def _safe_call(callback, default=None):
    try:
        value = callback()
    except Exception:
        return default
    return default if value is None else value


def visible_applications() -> list:
    data_home = Path(
        os.environ.get("XDG_DATA_HOME", str(Path.home() / ".local" / "share"))
    )
    local_apps = (data_home / "applications").resolve()
    by_id: dict[str, object] = {}
    for info in Gio.AppInfo.get_all():
        if not isinstance(info, GioUnix.DesktopAppInfo):
            continue
        if info.get_is_hidden() or not info.should_show():
            continue
        app_id = info.get_id() or ""
        if not app_id:
            continue
        previous = by_id.get(app_id)
        if previous is not None:
            previous_file = Path(previous.get_filename() or "").resolve()
            current_file = Path(info.get_filename() or "").resolve()
            if previous_file.parent == local_apps and current_file.parent != local_apps:
                continue
            if not current_file.parent == local_apps:
                continue
        by_id[app_id] = info
    return list(by_id.values())


def _launch_app(info):
    record_launch(info)
    try:
        launched = info.launch([], None)
    except Exception:
        raise
    if not launched:
        print(f"picker: failed to launch {info.get_display_name()}", file=sys.stderr)


def _launch_action(info, action_id):
    record_launch(info)
    try:
        launched = info.launch_action(action_id, None)
    except Exception:
        raise
    if not launched:
        print(
            f"picker: failed to run action {action_id} for {info.get_display_name()}",
            file=sys.stderr,
        )


def build_item(info, count: int = 0) -> dict:
    display_name = _safe_call(info.get_display_name, "") or _safe_call(info.get_name, "")
    display_name = str(display_name).strip()
    generic_name = str(_safe_call(info.get_generic_name, "") or "").strip()
    description = str(_safe_call(info.get_description, "") or "").strip()
    commandline = str(_safe_call(info.get_commandline, "") or "").strip()
    keywords = " ".join(
        str(value) for value in (_safe_call(info.get_keywords, []) or [])
    ).strip()
    categories = str(_safe_call(info.get_categories, "") or "").replace(";", " ").strip()
    app_id = str(_safe_call(info.get_id, "") or "").strip()

    actions = []
    for action_id in _safe_call(info.list_actions, []) or []:
        action_name = str(_safe_call(lambda: info.get_action_name(action_id), "") or action_id)
        action_label = action_name.replace("_", "").strip() or str(action_id)
        actions.append(
            {
                "label": action_label,
                "callback": (lambda info=info, action_id=action_id: _launch_action(info, action_id)),
            }
        )

    search_text = " ".join(
        part
        for part in (
            display_name,
            generic_name,
            description,
            commandline,
            keywords,
            categories,
            app_id,
            " ".join(action["label"] for action in actions),
        )
        if part
    )
    return {
        "id": app_id or display_name,
        "title": display_name or app_id,
        "meta": "",
        "search_text": search_text,
        "details": [],
        "actions": actions,
        "default_action": lambda info=info: _launch_app(info),
        "icon": None,
        "_count": count,
    }


def load_items(options=None) -> list[dict]:
    counts = read_counts()
    items = []
    for info in visible_applications():
        count = counts.get(info.get_filename() or "", 0)
        items.append(build_item(info, count))
    items.sort(key=lambda item: (-item.get("_count", 0), item["title"].casefold()))
    return items
