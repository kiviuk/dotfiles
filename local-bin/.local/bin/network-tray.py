#!/usr/bin/python3
"""StatusNotifierItem tray icon for NetworkManager with an IP address tooltip.

Replaces the nm-applet tray item in Waybar.  nm-applet exports only Title="Network"
and no ToolTip, so Waybar shows no network details for it.
"""

import os
import re
import signal
import subprocess
import sys

import gi

gi.require_version("Gio", "2.0")
gi.require_version("GLib", "2.0")
from gi.repository import Gio, GLib

BUS_NAME = "org.mobe.NetworkTray"
OBJECT_PATH = "/StatusNotifierItem"
IFACE = "org.kde.StatusNotifierItem"

XML = f"""
<node>
  <interface name='{IFACE}'>
    <method name='ContextMenu'>
      <arg type='i' direction='in'/><arg type='i' direction='in'/>
    </method>
    <method name='Activate'>
      <arg type='i' direction='in'/><arg type='i' direction='in'/>
    </method>
    <method name='SecondaryActivate'>
      <arg type='i' direction='in'/><arg type='i' direction='in'/>
    </method>
    <method name='Scroll'>
      <arg type='i' direction='in'/><arg type='s' direction='in'/>
    </method>
    <signal name='NewTitle'/>
    <signal name='NewIcon'/>
    <signal name='NewToolTip'/>
    <property name='Category' type='s' access='read'/>
    <property name='Id' type='s' access='read'/>
    <property name='Title' type='s' access='read'/>
    <property name='Status' type='s' access='read'/>
    <property name='IconName' type='s' access='read'/>
    <property name='ToolTip' type='(sa(iiay)ss)' access='read'/>
    <property name='ItemIsMenu' type='b' access='read'/>
  </interface>
</node>
"""

state = {"icon": "nm-device-wired-secure", "desc": "Offline"}


def run(cmd):
    try:
        return subprocess.run(
            cmd, capture_output=True, text=True, timeout=2, check=False
        ).stdout
    except Exception:
        return ""


def iface_addr(iface):
    out = run(["ip", "-o", "-4", "addr", "show", "dev", iface, "scope", "global"])
    m = re.search(r"\binet\s+(\S+)", out)
    return m.group(1) if m else ""


def read_network():
    iface = ""
    ip_cidr = ""
    gateway = ""

    # Primary interface from the main routing table.
    out = run(["ip", "-4", "route", "show", "default"])
    first = out.splitlines()[0] if out.splitlines() else ""
    m = re.search(r"\bvia\s+(\S+)\s+dev\s+(\S+)", first)
    if m:
        gateway, iface = m.group(1), m.group(2)
    else:
        m = re.search(r"\bdev\s+(\S+)", first)
        if m:
            iface = m.group(1)

    if iface:
        ip_cidr = iface_addr(iface)

    if not iface:
        out = run(["ip", "-4", "route", "get", "1.1.1.1"])
        m = re.search(r"\bdev\s+(\S+)", out)
        if m:
            iface = m.group(1)
            ip_cidr = iface_addr(iface)
        m = re.search(r"\bvia\s+(\S+)", out)
        if m:
            gateway = m.group(1)

    if not iface:
        return "nm-device-wired", "Offline"

    wireless = os.path.exists(f"/sys/class/net/{iface}/wireless") or os.path.exists(
        f"/sys/class/net/{iface}/phy80211"
    )
    icon = "nm-device-wireless" if wireless else "nm-device-wired-secure"

    lines = [f"{iface}: {ip_cidr}" if ip_cidr else iface]
    if gateway:
        lines.append(f"Gateway: {gateway}")

    # Add other interfaces that have an IPv4 address (for example VPN or Wi-Fi).
    out = run(["ip", "-o", "-4", "addr", "show", "scope", "global"])
    for line in out.splitlines():
        m = re.match(r"\d+:\s+(\S+)\s+inet\s+(\S+)", line)
        if not m:
            continue
        name, cidr = m.group(1), m.group(2)
        if name == "lo" or name == iface:
            continue
        lines.append(f"{name}: {cidr}")

    return icon, "\n".join(lines)


def emit(signal_name):
    try:
        conn.emit_signal(None, OBJECT_PATH, IFACE, signal_name, None)
    except Exception:
        pass


def refresh(*_args):
    icon, desc = read_network()
    changed_icon = icon != state["icon"]
    changed_tip = desc != state["desc"]
    state["icon"] = icon
    state["desc"] = desc
    if changed_tip:
        emit("NewToolTip")
    if changed_icon:
        emit("NewIcon")
    return True


def toggle_editor():
    pids = []
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        try:
            with open(f"/proc/{entry}/cmdline", "rb") as f:
                argv0 = f.read().split(b"\0", 1)[0]
        except OSError:
            continue
        if os.path.basename(argv0.decode("utf-8", "ignore")) == "nm-connection-editor":
            pids.append(int(entry))

    if pids:
        for pid in pids:
            try:
                os.kill(pid, signal.SIGTERM)
            except OSError:
                pass
        return

    try:
        subprocess.Popen(
            ["env", "GTK_THEME=NMConnectionEditor", "/usr/bin/nm-connection-editor"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except Exception:
        pass


def on_method_call(_conn, _sender, _path, _iface, method, _params, invocation):
    if method in ("Activate", "SecondaryActivate", "ContextMenu"):
        toggle_editor()
    invocation.return_value(None)


def on_get_property(_conn, _sender, _path, _iface, name, *_rest):
    if name == "Category":
        return GLib.Variant("s", "SystemServices")
    if name == "Id":
        return GLib.Variant("s", "network-info")
    if name == "Title":
        return GLib.Variant("s", "Network")
    if name == "Status":
        return GLib.Variant("s", "Active")
    if name == "IconName":
        return GLib.Variant("s", state["icon"])
    if name == "ToolTip":
        return GLib.Variant(
            "(sa(iiay)ss)", ("", [], "Network", state["desc"])
        )
    if name == "ItemIsMenu":
        return GLib.Variant("b", False)
    return None


def register_with_watcher():
    try:
        conn.call_sync(
            "org.kde.StatusNotifierWatcher",
            "/StatusNotifierWatcher",
            "org.kde.StatusNotifierWatcher",
            "RegisterStatusNotifierItem",
            GLib.Variant("(s)", (BUS_NAME,)),
            None,
            Gio.DBusCallFlags.NONE,
            2000,
            None,
        )
    except Exception:
        pass


def on_watcher_appeared(_conn, _name, _owner):
    register_with_watcher()


def main():
    global conn
    conn = Gio.bus_get_sync(Gio.BusType.SESSION, None)

    reply = conn.call_sync(
        "org.freedesktop.DBus",
        "/org/freedesktop/DBus",
        "org.freedesktop.DBus",
        "RequestName",
        GLib.Variant("(su)", (BUS_NAME, 4)),
        GLib.VariantType.new("(u)"),
        Gio.DBusCallFlags.NONE,
        -1,
        None,
    ).unpack()[0]
    if reply != 1:
        return 0

    node = Gio.DBusNodeInfo.new_for_xml(XML)
    conn.register_object(
        OBJECT_PATH,
        node.interfaces[0],
        on_method_call,
        on_get_property,
        None,
    )

    refresh()
    Gio.bus_watch_name_on_connection(
        conn,
        "org.kde.StatusNotifierWatcher",
        Gio.BusNameWatcherFlags.NONE,
        on_watcher_appeared,
        None,
    )
    register_with_watcher()
    GLib.timeout_add_seconds(2, refresh)
    GLib.MainLoop().run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
