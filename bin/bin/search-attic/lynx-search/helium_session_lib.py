"""Start and stop the Xvfb Helium automation browser for one call.

Port 9223 belongs to the automation profile. If a browser already answers on
that port, the session is reused and left running. Otherwise the helper starts
Xvfb when needed, starts Helium on the automation profile, waits for the
DevTools endpoint, and stops what it started when the call ends. With
keep_open=True the helper starts Helium on the desktop display and leaves the
browser running after the call. Other ports are not managed.
"""
import fcntl
import json
import os
import shutil
import signal
import socket
import subprocess
import time
import urllib.request

DEFAULT_PORT = 9223
PROFILE_DIR = os.path.expanduser("~/.config/helium-automation")
DISPLAY = ":99"
XVFB_SCREEN = "1920x1080x24"
LOCK_FILE = os.path.join(PROFILE_DIR, ".helium-session.lock")
LOG_FILE = os.path.join(PROFILE_DIR, "helium-auto.log")


def _port_ready(port: int) -> bool:
    try:
        with urllib.request.urlopen(
            f"http://127.0.0.1:{port}/json/version", timeout=1
        ) as resp:
            info = json.loads(resp.read().decode("utf-8"))
        return bool(info.get("webSocketDebuggerUrl"))
    except Exception:
        return False


def _display_ready(display: str) -> bool:
    number = display.lstrip(":").split(".")[0]
    path = f"/tmp/.X11-unix/X{number}"
    if not os.path.exists(path):
        return False
    try:
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(1)
        sock.connect(path)
        sock.close()
        return True
    except OSError:
        return False


def _find_helium() -> str:
    env_bin = os.environ.get("HELIUM_BIN")
    if env_bin and os.access(env_bin, os.X_OK):
        return env_bin
    found = shutil.which("helium")
    if found:
        return found
    for candidate in (
        "/opt/helium-browser-bin/helium",
        "/Applications/Helium.app/Contents/MacOS/Helium",
    ):
        if os.access(candidate, os.X_OK):
            return candidate
    raise RuntimeError("Helium binary not found. Set HELIUM_BIN.")


def _handle_sigterm(signum, _frame):
    raise SystemExit(128 + signum)


class HeliumSession:
    """Context manager that owns only the browser it starts itself.

    With keep_open=True the browser runs on the desktop display and stays
    running after the context exits.
    """

    def __init__(self, keep_open: bool = False):
        self.port = DEFAULT_PORT
        self.keep_open = keep_open
        self.lock_fh = None
        self.proc = None
        self.xvfb = None
        self.started = False
        self._prev_sigterm = None

    def _install_sigterm(self):
        try:
            self._prev_sigterm = signal.getsignal(signal.SIGTERM)
            signal.signal(signal.SIGTERM, _handle_sigterm)
        except (ValueError, OSError):
            self._prev_sigterm = None

    def _restore_sigterm(self):
        if self._prev_sigterm is not None:
            try:
                signal.signal(signal.SIGTERM, self._prev_sigterm)
            except (ValueError, OSError):
                pass
            self._prev_sigterm = None

    def __enter__(self):
        if not os.path.isdir(PROFILE_DIR):
            raise RuntimeError(
                f"Automation profile not found: {PROFILE_DIR}. "
                "Create it and sign in to the sites first."
            )
        self.lock_fh = open(LOCK_FILE, "a+")
        fcntl.flock(self.lock_fh, fcntl.LOCK_EX)
        if _port_ready(self.port):
            return self
        self._install_sigterm()
        try:
            if self.keep_open:
                if not (
                    os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")
                ):
                    raise RuntimeError(
                        "Desktop display not found. "
                        "Run --keep-open from a desktop terminal."
                    )
            elif not _display_ready(DISPLAY):
                self.xvfb = subprocess.Popen(
                    ["Xvfb", DISPLAY, "-screen", "0", XVFB_SCREEN, "-nolisten", "tcp"],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                deadline = time.time() + 5
                while time.time() < deadline and not _display_ready(DISPLAY):
                    if self.xvfb.poll() is not None:
                        break
                    time.sleep(0.1)
                if not _display_ready(DISPLAY):
                    raise RuntimeError(f"Xvfb display {DISPLAY} did not start")
            helium = _find_helium()
            env = os.environ.copy()
            cmd = [
                helium,
                f"--user-data-dir={PROFILE_DIR}",
                f"--remote-debugging-port={self.port}",
            ]
            if not self.keep_open:
                env.pop("WAYLAND_DISPLAY", None)
                env["DISPLAY"] = DISPLAY
                env["XDG_SESSION_TYPE"] = "x11"
                cmd.append("--ozone-platform=x11")
            cmd.extend(
                [
                    "--no-first-run",
                    "--no-default-browser-check",
                    "about:blank",
                ]
            )
            with open(LOG_FILE, "ab") as log:
                self.proc = subprocess.Popen(
                    cmd,
                    env=env,
                    stdin=subprocess.DEVNULL,
                    stdout=log,
                    stderr=log,
                    start_new_session=True,
                )
            deadline = time.time() + 20
            while time.time() < deadline:
                if _port_ready(self.port):
                    self.started = True
                    return self
                if self.proc.poll() is not None:
                    break
                time.sleep(0.15)
            exited = self.proc.poll() is not None
            if exited:
                raise RuntimeError(
                    "Helium exited before the DevTools port opened. "
                    "The automation profile may be open in another window."
                )
            raise RuntimeError(f"Helium did not open DevTools port {self.port}")
        except BaseException:
            self._stop_owned()
            self._release_lock()
            self._restore_sigterm()
            raise

    @staticmethod
    def _pgid_alive(pgid: int) -> bool:
        try:
            os.killpg(pgid, 0)
            return True
        except ProcessLookupError:
            return False
        except OSError:
            return True

    def _stop_owned(self):
        if self.proc is not None:
            pgid = self.proc.pid
            if self.proc.poll() is None:
                try:
                    self.proc.terminate()
                except ProcessLookupError:
                    pass
                try:
                    self.proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    try:
                        os.killpg(pgid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    try:
                        self.proc.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        try:
                            os.killpg(pgid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                        try:
                            self.proc.wait(timeout=2)
                        except Exception:
                            pass
            # Wait briefly for child processes to exit on their own.
            deadline = time.time() + 2
            while time.time() < deadline and self._pgid_alive(pgid):
                time.sleep(0.1)
            if self._pgid_alive(pgid):
                try:
                    os.killpg(pgid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
                deadline = time.time() + 2
                while time.time() < deadline and self._pgid_alive(pgid):
                    time.sleep(0.1)
            if self._pgid_alive(pgid):
                try:
                    os.killpg(pgid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            self.proc = None
        if self.xvfb is not None:
            self._stop_process(self.xvfb)
            self.xvfb = None

    @staticmethod
    def _stop_process(proc):
        if proc.poll() is None:
            try:
                proc.terminate()
            except ProcessLookupError:
                pass
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                try:
                    proc.kill()
                except ProcessLookupError:
                    pass
                try:
                    proc.wait(timeout=2)
                except Exception:
                    pass

    def _release_lock(self):
        if self.lock_fh is not None:
            try:
                fcntl.flock(self.lock_fh, fcntl.LOCK_UN)
            except Exception:
                pass
            try:
                self.lock_fh.close()
            except Exception:
                pass
            self.lock_fh = None

    def __exit__(self, exc_type, exc, tb):
        self._restore_sigterm()
        try:
            if self.started and not self.keep_open:
                self._stop_owned()
        finally:
            self._release_lock()
        return False
