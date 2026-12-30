#!/usr/bin/env python3
"""
Work-timer with pause / resume, daily reset and a persistent work-journal.

Commands:
    {prog_name} work [tag]    # Start / stop work (alias: toggle-work)
    {prog_name} break [tag]   # Pause / resume work (alias: toggle-break)
    {prog_name} status        # Show current timer status
    {prog_name} report [all]  # Show daily report (or all) (alias: rep)
    {prog_name} export        # Export log to CSV (alias: csv)
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import sys
import tempfile
from dataclasses import dataclass, field, asdict
from datetime import datetime, timedelta, time
from enum import Enum
from pathlib import Path
from typing import Optional
from zoneinfo import ZoneInfo


# ───────────────────────── Configuration ─────────────────────────────────────
DEFAULT_STATE_FILE = Path.home() / ".work_timer.json"
STATE_FILE = Path(
    os.environ.get("WORK_TIMER_STATE_FILE", DEFAULT_STATE_FILE)
).expanduser()

DEFAULT_CSV_FILE = Path.home() / "work_log.csv"
CSV_FILE = Path(os.environ.get("WORK_TIMER_CSV_FILE", DEFAULT_CSV_FILE)).expanduser()

TARGET_DAILY_WORK_HOURS = 8
TARGET_SECS = TARGET_DAILY_WORK_HOURS * 3600  # single source of truth


# --- ANSI color codes
class Colors:
    """A class to hold ANSI color codes, with a check for TTY."""

    # Check if we are in a TTY and if the terminal supports color.
    # The NO_COLOR standard is also respected.
    is_a_tty = sys.stdout.isatty() and os.environ.get("TERM") != "dumb"
    no_color = "NO_COLOR" in os.environ

    if is_a_tty and not no_color:
        # For Windows, we might need to enable ANSI support
        if os.name == "nt":
            os.system("")

        # Standard colors
        RED = "\033[91m"
        GREEN = "\033[92m"
        YELLOW = "\033[93m"
        BLUE = "\033[94m"
        CYAN = "\033[96m"
        MAGENTA = "\033[35m"
        LIGHT_BLACK = "\033[90m"  # Gray
        LIGHT_RED = "\033[91m"
        LIGHT_GREEN = "\033[92m"
        LIGHT_YELLOW = "\033[93m"
        LIGHT_BLUE = "\033[94m"
        LIGHT_MAGENTA = "\033[95m"
        LIGHT_CYAN = "\033[96m"
        LIGHT_WHITE = "\033[97m"
        # Styles
        BOLD = "\033[1m"
        RESET = "\033[0m"
    else:
        # If not a TTY or NO_COLOR is set, all codes are empty strings
        MAGENTA = RED = GREEN = YELLOW = BLUE = CYAN = BOLD = RESET = ""
        LIGHT_BLACK = LIGHT_RED = LIGHT_GREEN = LIGHT_YELLOW = LIGHT_BLUE = (
            LIGHT_MAGENTA
        ) = LIGHT_CYAN = LIGHT_WHITE = ""


# ──────────────────────── Small utility helpers ──────────────────────────────
try:
    LOCAL_TZ = datetime.now().astimezone().tzinfo
except Exception:
    print("⚠️  Falling back to UTC timezone.", file=sys.stderr)
    LOCAL_TZ = ZoneInfo("UTC")


def now() -> datetime:
    return datetime.now(tz=LOCAL_TZ)


def parse_dt(iso_str: str) -> datetime:
    """Parse an ISO string into an *aware* datetime; add LOCAL_TZ if missing."""
    dt = datetime.fromisoformat(iso_str)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=LOCAL_TZ)
    return dt


def today_str() -> str:
    return now().date().isoformat()


def hms(seconds: float) -> tuple[int, int, int]:
    """Convert seconds into a tuple of (hours, minutes, seconds)."""
    seconds = int(seconds)
    h, rem = divmod(seconds, 3600)
    m, s = divmod(rem, 60)
    return h, m, s


def get_active_session_start_for_date(
    cur: Optional["CurrentSession"], kind: "Kind", date_s: str
) -> Optional[datetime]:
    """Return cur.start if `cur` matches `kind` and its date equals `date_s`."""
    if cur and cur.kind is kind and cur.start.date().isoformat() == date_s:
        return cur.start
    return None


# ───────────────────────────── Data models ───────────────────────────────────
class Kind(str, Enum):
    WORK = "work"
    BREAK = "break"


@dataclass
class LogEntry:
    kind: Kind
    start: str
    end: str
    tag: Optional[str]

    def __post_init__(self):
        if isinstance(self.kind, str):
            self.kind = Kind(self.kind)

    def _parse_aware_datetime(self, iso_str: str) -> datetime:
        return parse_dt(iso_str)

    @property
    def start_datetime(self) -> datetime:
        return self._parse_aware_datetime(self.start)

    @property
    def end_datetime(self) -> datetime:
        return self._parse_aware_datetime(self.end)

    @property
    def duration(self) -> timedelta:
        return self.end_datetime - self.start_datetime

    def to_dict(self) -> dict:
        return asdict(self)


@dataclass
class CurrentSession:
    kind: Kind
    start: datetime
    tag: Optional[str]

    def __post_init__(self):
        if isinstance(self.kind, str):
            self.kind = Kind(self.kind)

    def to_dict(self) -> dict:
        return {
            "kind": self.kind.value,
            "start": self.start.isoformat(timespec="seconds"),
            "tag": self.tag,
        }

    @classmethod
    def from_dict(cls, data: dict) -> "CurrentSession":
        return cls(
            kind=Kind(data["kind"]),
            start=parse_dt(data["start"]),
            tag=data.get("tag"),
        )


@dataclass
class TimerState:
    log: list[LogEntry] = field(default_factory=list)
    current: Optional[CurrentSession] = None
    last_modified_on: str = field(default_factory=today_str)

    # --------------- helpers to reduce duplication ---------------------------
    def close_work_segment(self, *, end_dt: datetime) -> None:
        """Close current WORK segment and clear self.current."""
        if self.current and self.current.kind == Kind.WORK:
            self.append_log(
                kind=Kind.WORK,
                start_dt=self.current.start,
                end_dt=end_dt,
                tag=self.current.tag,
            )
            self.current = None

    # ------------------------------------------------------------------------

    def _roll_over_active_session(self, *, now: datetime) -> None:
        """Split an active session that spans across midnight."""
        if not self.current:
            return
        days_to_roll = (now.date() - self.current.start.date()).days
        for _ in range(days_to_roll):
            day_start = self.current.start
            day_end = datetime.combine(
                day_start.date() + timedelta(days=1), time.min, tzinfo=LOCAL_TZ
            )
            self.append_log(
                kind=self.current.kind,
                start_dt=day_start,
                end_dt=day_end,
                tag=self.current.tag,
            )
            self.current.start = datetime.combine(
                day_start.date() + timedelta(days=1), time.min, tzinfo=LOCAL_TZ
            )

    def to_dict(self) -> dict:
        return {
            "log": [e.to_dict() for e in self.log],
            "current": self.current.to_dict() if self.current else None,
            "last_modified_on": self.last_modified_on,
        }

    @classmethod
    def from_dict(cls, data: dict) -> "TimerState":
        state = cls(
            log=[LogEntry(**e) for e in data.get("log", [])],
            current=CurrentSession.from_dict(data["current"])
            if data.get("current")
            else None,
            last_modified_on=data.get("last_modified_on", today_str()),
        )
        state._roll_over_active_session(now=now())
        state.last_modified_on = today_str()
        return state

    def append_log(
        self, *, kind: Kind, start_dt: datetime, end_dt: datetime, tag: Optional[str]
    ) -> None:
        self.log.append(
            LogEntry(
                kind=kind,
                start=start_dt.isoformat(timespec="seconds"),
                end=end_dt.isoformat(timespec="seconds"),
                tag=tag,
            )
        )


# ───────────────────────────── I/O helpers ───────────────────────────────────
def load_state() -> TimerState:
    if not STATE_FILE.exists():
        return TimerState()
    try:
        with STATE_FILE.open() as f:
            data = json.load(f)
        return TimerState.from_dict(data)
    except json.JSONDecodeError as e:
        print("\n❌ Error: Your work timer data file is corrupted.", file=sys.stderr)
        print(f"   Location: Line {e.lineno}, Column {e.colno}", file=sys.stderr)
        sys.exit(1)
    except (TypeError, KeyError, ValueError) as e:
        print(f"⚠️  Warning: bad data structure. Error: {e}", file=sys.stderr)
        return TimerState()


def save_state(state: TimerState) -> None:
    tmp_fd, tmp_path_str = tempfile.mkstemp(
        dir=str(STATE_FILE.parent), prefix=f"{STATE_FILE.name}."
    )
    tmp_path = Path(tmp_path_str)
    try:
        with os.fdopen(tmp_fd, "w") as tmp_file:
            json.dump(state.to_dict(), tmp_file, indent=2)
            tmp_file.flush()
            os.fsync(tmp_file.fileno())
        os.replace(tmp_path, STATE_FILE)
    finally:
        tmp_path.unlink(missing_ok=True)


class StateContext:
    def __enter__(self) -> TimerState:
        self.state = load_state()
        return self.state

    def __exit__(self, exc_type, exc_value, traceback):
        if exc_type is None:
            save_state(self.state)


# ───────────────────────────── Core logic ────────────────────────────────────
def toggle_work(tag: str | None = None) -> None:
    """Handles starting, stopping, and switching work tasks."""
    with StateContext() as state:
        now_dt = now()
        cur = state.current

        # Guard clause: 'work' command is invalid if you are on a break.
        if cur and cur.kind is Kind.BREAK:
            print("⏸️  You are on a break. Use 'break' to resume or switch tasks.")
            return

        # Case 1: Timer is currently ON (and is a WORK session).
        if cur:
            # First, always stop the current session.
            state.close_work_segment(end_dt=now_dt)

            if tag:  # A new tag means we are task-switching.
                print(f"✅ Work '{cur.tag or 'untagged'}' stopped.")
                state.current = CurrentSession(kind=Kind.WORK, start=now_dt, tag=tag)
                print(f"⏱️  Switched to new work: '{tag}'")
            else:  # No new tag, so this was purely a stop command.
                print("✅ Work stopped.")

        # Case 2: Timer is currently OFF.
        else:
            # Any 'work' command starts a new session.
            state.current = CurrentSession(kind=Kind.WORK, start=now_dt, tag=tag)
            tag_info = f" [{tag}]" if tag else "(untagged)"
            print(f"⏱️  Work started. {tag_info}")


def toggle_pause(tag: str | None = None) -> None:
    with StateContext() as state:
        now_dt = now()
        cur = state.current
        if cur is None:
            print("❌  Cannot start a break – work not running.")
            return

        if cur.kind is Kind.WORK:
            if tag:
                print(
                    "⚠️  Warning: A tag can only be provided when resuming, not pausing. Ignoring tag."
                )
            state.close_work_segment(end_dt=now_dt)
            state.current = CurrentSession(kind=Kind.BREAK, start=now_dt, tag=None)
            print("⏸️  Work paused.")
        else:  # Resuming from a break
            state.append_log(
                kind=Kind.BREAK, start_dt=cur.start, end_dt=now_dt, tag=None
            )
            resumed_tag = (
                tag
                if tag is not None
                else next(
                    (e.tag for e in reversed(state.log) if e.kind is Kind.WORK), None
                )
            )
            state.current = CurrentSession(
                kind=Kind.WORK, start=now_dt, tag=resumed_tag
            )
            print(
                f"▶️  Work resumed. ({'Tag: ' + resumed_tag if resumed_tag else 'No tag'})"
            )


def status() -> None:
    """Prints the current status of the timer without a full report."""
    state = load_state()
    cur = state.current
    if cur is None:
        print("🛑 Timer is stopped.")
        return

    duration = (now() - cur.start).total_seconds()
    tag_info = f" [{cur.tag}]" if cur.tag else ""
    if cur.kind == Kind.WORK:
        print(f"⏱️  Work is running for {_format_seconds(duration)}{tag_info}")
    else:  # On a break
        print(f"⏸️  Paused for {_format_seconds(duration)}{tag_info}")


# ───────────────────────────── Reporting ─────────────────────────────────────


# Data object to hold calculated report values.
@dataclass
class DailyReportData:
    """Holds all calculated data needed for printing a daily report."""

    date_s: str
    is_today: bool
    work_logs: list[LogEntry]
    total_work_sec: float
    total_break_sec: float
    begin_dt: Optional[datetime]
    running_work_start: Optional[datetime]
    running_work_tag: Optional[str]
    running_break_start: Optional[datetime]
    remaining_sec: float
    projected_end_str: str


def _get_logs_for_date(state: TimerState, date_s: str, kind: Kind) -> list[LogEntry]:
    return [
        e
        for e in state.log
        if e.kind == kind and e.start_datetime.date().isoformat() == date_s
    ]


def _format_seconds(seconds: float) -> str:
    sign = "-" if seconds < 0 else ""
    h, m, s = hms(abs(seconds))
    return f"{sign}{h}:{m:02d}:{s:02d}"


def _calculate_report_data(
    state: TimerState, date_s: str, *, now_dt: datetime
) -> DailyReportData:
    """Calculates all metrics for a given day's report."""
    work_logs = _get_logs_for_date(state, date_s, Kind.WORK)
    break_logs = _get_logs_for_date(state, date_s, Kind.BREAK)
    work_logs.sort(key=lambda x: x.start_datetime)

    cur = state.current
    running_work_start = get_active_session_start_for_date(cur, Kind.WORK, date_s)
    running_break_start = get_active_session_start_for_date(cur, Kind.BREAK, date_s)

    all_starts = [e.start_datetime for e in work_logs]
    if running_work_start:
        all_starts.append(running_work_start)
    begin_dt = min(all_starts) if all_starts else None

    total_work_sec = sum(e.duration.total_seconds() for e in work_logs)
    if running_work_start:
        total_work_sec += (now_dt - running_work_start).total_seconds()

    total_break_sec = sum(e.duration.total_seconds() for e in break_logs)
    if running_break_start:
        total_break_sec += (now_dt - running_break_start).total_seconds()

    projected_end_str = (
        (begin_dt + timedelta(seconds=TARGET_SECS + total_break_sec)).strftime("%H:%M")
        if begin_dt
        else "--:--"
    )

    return DailyReportData(
        date_s=date_s,
        is_today=(date_s == today_str()),
        work_logs=work_logs,
        total_work_sec=total_work_sec,
        total_break_sec=total_break_sec,
        begin_dt=begin_dt,
        running_work_start=running_work_start,
        running_work_tag=cur.tag if cur and running_work_start else None,
        running_break_start=running_break_start,
        remaining_sec=TARGET_SECS - total_work_sec,
        projected_end_str=projected_end_str,
    )


def _print_daily_report(data: DailyReportData, *, now_dt: datetime) -> None:
    """Prints the formatted daily report from a DailyReportData object."""
    begin_str = data.begin_dt.strftime("%H:%M") if data.begin_dt else "--:--"

    w_h, w_m, _ = hms(data.total_work_sec)
    b_h, b_m, _ = hms(data.total_break_sec)

    heading = data.date_s if data.is_today else f"{data.date_s} 📅"
    print(f"\n=== {heading} ===")
    print(
        f"🟢  Begin: {begin_str} → Regular end: {data.projected_end_str} (Target: {TARGET_DAILY_WORK_HOURS}h)"
    )
    print(f"🕒  Worked: {w_h}h {w_m}m | Breaks: {b_h}h {b_m}m")

    if data.work_logs or data.running_work_start:
        print("📜  Work sessions:     (Session) → (Cumulative)")
        cumulative = 0.0
        for i, s in enumerate(data.work_logs, 1):
            dur = s.duration.total_seconds()
            cumulative += dur
            print(
                f" {i:>2}. {s.start_datetime.strftime('%H:%M:%S')}–{s.end_datetime.strftime('%H:%M:%S')} "
                f"({_format_seconds(dur)}) → ({_format_seconds(cumulative)})"
                f"{' [' + s.tag + ']' if s.tag else ''}"
            )
        if data.running_work_start:
            dur = (now_dt - data.running_work_start).total_seconds()
            cumulative += dur
            i = len(data.work_logs) + 1
            print(
                f" {i:>2}. {data.running_work_start.strftime('%H:%M:%S')} – ⏳     "
                f"({_format_seconds(dur)}) → ({_format_seconds(cumulative)})"
                f"{' [' + data.running_work_tag + ']' if data.running_work_tag else ''}"
            )
    else:
        print("📜  No work sessions recorded.")

    if data.remaining_sec <= 0:
        print(f"🎉  Overtime: {_format_seconds(-data.remaining_sec)} – target met!")
    elif data.is_today:
        if data.running_break_start:
            print("⏸️  Timer is currently paused.")
        else:
            print(f"⏳  Time left: {_format_seconds(data.remaining_sec)}")


def report(show_all: bool = False) -> None:
    state = load_state()
    now_dt = now()
    if show_all:
        all_dates = sorted({e.start_datetime.date().isoformat() for e in state.log})
        if today_str() not in all_dates:
            all_dates.append(today_str())
        for d in all_dates:
            report_data = _calculate_report_data(state, d, now_dt=now_dt)
            _print_daily_report(report_data, now_dt=now_dt)
    else:
        report_data = _calculate_report_data(state, today_str(), now_dt=now_dt)
        _print_daily_report(report_data, now_dt=now_dt)


# ───────────────────────────── CSV export ────────────────────────────────────
# Current Session Not Included: The CSV export ignores active work sessions.
def export_csv() -> None:
    state = load_state()
    csv_path = CSV_FILE
    sorted_log = sorted(state.log, key=lambda e: e.start_datetime)
    if not sorted_log:
        print("No log entries to export.")
        return

    rows = []
    cumulative = 0.0
    cur_date = sorted_log[0].start_datetime.date().isoformat()
    for e in sorted_log:
        date_s = e.start_datetime.date().isoformat()
        if date_s != cur_date:
            cumulative = 0.0
            cur_date = date_s
        dur_sec = e.duration.total_seconds()
        row = {
            "date": date_s,
            "kind": e.kind.value,
            "start": e.start,
            "end": e.end,
            "tag": e.tag,
            "duration": _format_seconds(dur_sec),
        }
        if e.kind == Kind.WORK:
            cumulative += dur_sec
            row["cumulative_work"] = _format_seconds(cumulative)
            row["is_overtime"] = cumulative > TARGET_SECS
        else:
            row["cumulative_work"] = ""
            row["is_overtime"] = False
        rows.append(row)

    with CSV_FILE.open("w", newline="") as f:
        fieldnames = [
            "date",
            "kind",
            "start",
            "end",
            "tag",
            "duration",
            "cumulative_work",
            "is_overtime",
        ]
        csv.DictWriter(f, fieldnames=fieldnames).writeheader()
        csv.DictWriter(f, fieldnames=fieldnames).writerows(rows)

    print(f"📁 Exported work log to {csv_path}")


# ──────────────────────────── CLI (main) ─────────────────────────────────────
class ColorHelpFormatter(argparse.RawTextHelpFormatter):
    """A custom help formatter that colorizes the help output."""

    def _format_heading(self, heading: str) -> str:
        # Colorize section headings like "usage:", "options:", etc.
        return f"{Colors.BOLD}{Colors.YELLOW}{heading.upper()}{Colors.RESET}"

    def _format_action_invocation(self, action: argparse.Action) -> str:
        # Colorize the command/option names themselves (e.g., 'work', '-h')
        text = super()._format_action_invocation(action)
        if action.option_strings:  # This is an option like -h or --help
            return f"{Colors.GREEN}{text}{Colors.RESET}"
        else:  # This is a positional argument/subcommand name
            return f"{Colors.CYAN}{text}{Colors.RESET}"


def print_custom_help(parser: argparse.ArgumentParser) -> None:
    """Prints a custom, colorful, and more descriptive help message."""
    prog_name = Path(sys.argv[0]).name

    print(f"usage: {prog_name} [-h] <command> ...\n")
    print(f"{parser.description}\n")

    print(f"{Colors.BOLD}{Colors.YELLOW}AVAILABLE COMMANDS{Colors.RESET}:")
    commands = [
        ("work, toggle-work [tag]", "Start/stop or switch a work session."),
        ("break, toggle-break [tag]", "Pause or resume the work timer."),
        ("status", "Show the current timer status."),
        (
            "rep, report [today, all]",
            "Show report (today or all reports, default: today).",
        ),
        ("csv, export", "Export all completed log entries to a CSV file."),
        ("-d, --details", "Show detailed help for all commands."),
        ("-h, --help", "Show this help message and exit."),
    ]
    max_len = max(len(cmd) for cmd, desc in commands)
    for cmd, desc in commands:
        print(f"  {Colors.CYAN}{cmd:<{max_len}}{Colors.RESET}   {desc}")

    if parser.epilog:
        print(
            parser.epilog.format(prog_name=prog_name).replace(
                "{{prog_name}}", prog_name
            )
        )

    print(f"\nFor detailed help on a specific command, use: {prog_name} <command> -d\n")


def main() -> None:
    prog_name = Path(sys.argv[0]).name

    parser = argparse.ArgumentParser(
        description="A simple command-line work timer with pause/resume and tagging.",
        epilog=f"""
{Colors.BOLD}{Colors.YELLOW}CONFIGURATION{Colors.RESET}:
  The state and CSV file locations can be configured via environment variables:
  - {Colors.CYAN}WORK_TIMER_STATE_FILE{Colors.RESET} (default: {DEFAULT_STATE_FILE})
  - {Colors.CYAN}WORK_TIMER_CSV_FILE{Colors.RESET}   (default: {DEFAULT_CSV_FILE})

{Colors.BOLD}{Colors.YELLOW}WORKFLOW EXAMPLES{Colors.RESET}:
  {Colors.GREEN}▶️  Start the day:{Colors.RESET}
    $ {prog_name} {Colors.CYAN}work{Colors.RESET} "Project A"        # Providing a tag is optional

  {Colors.GREEN}🔄  Switch tasks directly to 'Project B':{Colors.RESET}
    $ {prog_name} {Colors.CYAN}work{Colors.RESET} "Project B"        # Stops 'A' and starts 'B' in one go

  {Colors.GREEN}⏸️  Take a short break (and resume the same task):{Colors.RESET}
    $ {prog_name} {Colors.CYAN}break{Colors.RESET}
    ...
    $ {prog_name} {Colors.CYAN}break{Colors.RESET}

  {Colors.GREEN}🔄  Take a break and resume with a different task tag:{Colors.RESET}
    $ {prog_name} {Colors.CYAN}break{Colors.RESET}                   # Pauses 'Project B'
    $ {prog_name} {Colors.CYAN}break{Colors.RESET} "Fixing bug #123" # Resumes, now as 'Fixing bug #123'

  {Colors.GREEN}⏹️  Stop for the day:{Colors.RESET}
    $ {prog_name} {Colors.CYAN}work{Colors.RESET}                    # (Only works if a work session is running)

  {Colors.GREEN}📊  See today's summary:{Colors.RESET}
    $ {prog_name} {Colors.CYAN}report{Colors.RESET}

  {Colors.GREEN}📊  See the complete summary:{Colors.RESET}
    $ {prog_name} {Colors.CYAN}report{Colors.RESET} all

  {Colors.GREEN}💾  Export all historical data:{Colors.RESET}
    $ {prog_name} {Colors.CYAN}csv{Colors.RESET}

  {Colors.GREEN}💡  See detailed help for a command:{Colors.RESET}
    $ {prog_name} {Colors.CYAN}work{Colors.RESET} -h
""",
        formatter_class=ColorHelpFormatter,
        add_help=False,
    )

    sub = parser.add_subparsers(title="Available Commands", dest="cmd")

    p_work = sub.add_parser(
        "toggle-work",
        aliases=["work"],
        help="Start/stop or switch a work session. Alias: work.",
        description=f"Start/stop or switch a work session. Alias: {Colors.CYAN}work{Colors.RESET}.",
        formatter_class=ColorHelpFormatter,
    )
    p_work.add_argument("tag", nargs="?", help="A tag for the work session.")

    p_pause = sub.add_parser(
        "toggle-break",
        aliases=["break"],
        help="Pause or resume the work timer. Alias: break.",
        description=f"Pause or resume the work timer. Alias: {Colors.CYAN}break{Colors.RESET}.",
        formatter_class=ColorHelpFormatter,
    )
    p_pause.add_argument("tag", nargs="?", help="An optional new tag when resuming.")

    sub.add_parser(
        "status",
        description=f"Show the current timer status. Alias: {Colors.CYAN}status{Colors.RESET}.",
        help="Show the current timer status.",
        formatter_class=ColorHelpFormatter,
    )

    p_report = sub.add_parser(
        "report",
        aliases=["rep"],
        description=f"Show a daily report. By default, it shows today's report.\nUse 'all' to see all historical reports. Alias: {Colors.CYAN}rep{Colors.RESET}.",
        help="Show a daily report (today or all). Alias: rep.",
        formatter_class=ColorHelpFormatter,
    )

    p_report.add_argument(
        "period",
        nargs="?",
        default="today",
        choices=["today", "all"],
        help="The period to report on.",
    )

    sub.add_parser(
        "export",
        aliases=["csv"],
        description=f"Export all completed log entries to a CSV file. Alias: {Colors.CYAN}csv{Colors.RESET}.",
        help="Export all completed log entries to a CSV file. Alias: csv.",
        formatter_class=ColorHelpFormatter,
    )

    parser.add_argument("-d", "--details", action="store_true", help=argparse.SUPPRESS)

    if len(sys.argv) == 1:
        print_custom_help(parser)
        sys.exit(0)

    if "-h" in sys.argv or "--help" in sys.argv:
        is_subcommand_help = len(sys.argv) > 2 and sys.argv[1] not in ("-h", "--help")
        if not is_subcommand_help:
            print_custom_help(parser)
            sys.exit(0)

    if "-d" in sys.argv or "--details" in sys.argv:
        width = 80
        print(f"\n{Colors.BOLD}{Colors.YELLOW}COMMAND DETAILS:{Colors.RESET}")
        unique_parsers_in_order = list(dict.fromkeys(sub.choices.values()))

        print(f"{Colors.BOLD}{Colors.LIGHT_BLACK}{'=' * width}{Colors.RESET}")
        for p in unique_parsers_in_order:
            p.print_help()
            print(f"{Colors.BOLD}{Colors.LIGHT_BLACK}{'-' * width}{Colors.RESET}")
        sys.exit(0)

    args = parser.parse_args()
    if args.cmd in ("toggle-work", "work"):
        toggle_work(tag=args.tag)
    elif args.cmd in ("toggle-break", "break"):
        toggle_pause(tag=args.tag)
    elif args.cmd == "status":
        status()
    elif args.cmd in ("report", "rep"):
        report(show_all=(args.period == "all"))
    elif args.cmd in ("export", "csv"):
        export_csv()


if __name__ == "__main__":
    main()
