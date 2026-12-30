#!/usr/bin/env python3
"""Update WetterOnline weather data and the WetterRadar snapshot for Waybar."""

import base64
import fcntl
import html
import json
import os
import re
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

URL = "https://www.wetteronline.de/wetterradar/duesseldorf?wry=51.22,6.78&wrn=D%C3%BCsseldorf&wrg=10400"
WEATHER_URL = "https://www.wetteronline.de/aktuelles-wetter?gid=10400&lat=51.217&locationname=D%C3%BCsseldorf&lon=6.783"
HELIUM = "/opt/helium-browser-bin/helium"
CHROMEDRIVER = "/opt/helium-browser-bin/chromedriver"
CACHE_DIR = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "waybar-weather")
OUTPUT = os.environ.get("WEATHER_SNAPSHOT_OUTPUT") or os.path.join(CACHE_DIR, "radar.png")
RADAR_TIME = os.path.join(CACHE_DIR, "radar_time.txt")
WO_CACHE = os.path.join(CACHE_DIR, "wetteronline.txt")
FETCH_STAMP = os.path.join(CACHE_DIR, "fetched")
LOCK_FILE = os.path.join(CACHE_DIR, "lock")
CACHE_TTL = 300
WAYBAR_SIGNAL = "RTMIN+8"
PROFILE_DIR = os.environ.get("WEATHER_SNAPSHOT_PROFILE") or os.path.join(CACHE_DIR, "helium-profile")
ELEMENT_KEY = "element-6066-11e4-a52e-4f735466cecf"
WINDOW_SIZE = "920,1080"
CONSENT_TIMEOUT = 45
RADAR_RENDER_WAIT = 5


class WebDriver:
    def __init__(self, port):
        self.base = "http://127.0.0.1:{}".format(port)
        self.session_id = None

    def call(self, method, path, data=None, timeout=60):
        body = json.dumps(data).encode() if data is not None else None
        request = urllib.request.Request(
            self.base + path,
            data=body,
            method=method,
            headers={"Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                payload = json.loads(response.read().decode())
        except urllib.error.HTTPError as error:
            detail = error.read().decode(errors="replace")
            raise RuntimeError("WebDriver {} {} failed: {}".format(method, path, detail)) from error
        return payload.get("value")

    def wait_ready(self, timeout=15):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                self.call("GET", "/status", timeout=5)
                return
            except Exception:
                time.sleep(0.2)
        raise RuntimeError("chromedriver did not start")

    def create_session(self):
        value = self.call(
            "POST",
            "/session",
            {
                "capabilities": {
                    "alwaysMatch": {
                        "browserName": "chrome",
                        "goog:chromeOptions": {
                            "binary": HELIUM,
                            "args": [
                                "--headless=new",
                                "--no-sandbox",
                                "--disable-gpu",
                                "--hide-scrollbars",
                                "--disable-extensions",
                                "--window-size=" + WINDOW_SIZE,
                                "--user-data-dir=" + PROFILE_DIR,
                            ],
                        },
                    }
                }
            },
        )
        self.session_id = value["sessionId"]

    def navigate(self, url):
        self.call("POST", "/session/{}/url".format(self.session_id), {"url": url})

    def execute(self, script):
        return self.call(
            "POST",
            "/session/{}/execute/sync".format(self.session_id),
            {"script": script, "args": []},
        )

    def find_elements(self, using, value):
        return self.call(
            "POST",
            "/session/{}/elements".format(self.session_id),
            {"using": using, "value": value},
        ) or []

    def element_id(self, element):
        return element[ELEMENT_KEY]

    def switch_frame(self, frame_id):
        self.call("POST", "/session/{}/frame".format(self.session_id), {"id": frame_id})

    def accept_consent(self):
        frames = self.find_elements("css selector", "iframe")
        for index, frame in enumerate(frames):
            try:
                src = self.call(
                    "GET",
                    "/session/{}/element/{}/attribute/src".format(
                        self.session_id, self.element_id(frame)
                    ),
                ) or ""
            except Exception:
                continue
            if "cmp.wetteronline.de" not in src and "privacy-mgmt.com" not in src:
                continue
            try:
                self.switch_frame(index)
                for label in ("Akzeptieren", "Alle akzeptieren", "Accept all"):
                    buttons = self.find_elements(
                        "xpath",
                        "//*[self::button or self::a][contains(normalize-space(.), '{}')]".format(label),
                    )
                    if buttons:
                        self.call(
                            "POST",
                            "/session/{}/element/{}/click".format(
                                self.session_id, self.element_id(buttons[0])
                            ),
                            {},
                        )
                        return True
            except Exception:
                pass
            finally:
                try:
                    self.switch_frame(None)
                except Exception:
                    pass
        return False

    def take_screenshot(self):
        value = self.call("GET", "/session/{}/screenshot".format(self.session_id), timeout=60)
        return base64.b64decode(value)

    def take_element_screenshot(self, element_id):
        value = self.call(
            "GET",
            "/session/{}/element/{}/screenshot".format(self.session_id, element_id),
            timeout=60,
        )
        return base64.b64decode(value)

    def quit(self):
        if self.session_id:
            try:
                self.call("DELETE", "/session/{}".format(self.session_id), timeout=15)
            except Exception:
                pass
            self.session_id = None


def free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def page_state(driver):
    raw = driver.execute(
        "return JSON.stringify({"
        "cmp: !!document.querySelector('[id^=sp_message_container]'),"
        "radar: !!document.querySelector('iframe[src*=\"radar.wo-cloud.com\"]')"
        "});"
    )
    return json.loads(raw)


def radar_picture_time(driver, frame):
    frame_id = driver.element_id(frame)
    frames = driver.find_elements("css selector", "iframe")
    index = next(
        (i for i, item in enumerate(frames) if driver.element_id(item) == frame_id),
        None,
    )
    if index is None:
        return ""
    raw = ""
    try:
        driver.switch_frame(index)
        raw = driver.execute(
            "var el = document.querySelector('span.main');"
            "return el ? el.textContent.trim() : '';"
        ) or ""
    except Exception:
        pass
    finally:
        try:
            driver.switch_frame(None)
        except Exception:
            pass
    match = re.search(r"\b([01]?\d|2[0-3]):[0-5]\d\b", raw)
    return match.group(0) if match else ""


def navigate_with_retry(driver, url, attempts=12, delay=5):
    network_errors = (
        "ERR_INTERNET_DISCONNECTED",
        "ERR_NAME_NOT_RESOLVED",
        "ERR_NETWORK_CHANGED",
    )
    for attempt in range(attempts):
        try:
            driver.navigate(url)
            return
        except RuntimeError as error:
            if not any(marker in str(error) for marker in network_errors):
                raise
            if attempt + 1 == attempts:
                raise
            time.sleep(delay)


def capture():
    os.makedirs(CACHE_DIR, exist_ok=True)
    os.makedirs(PROFILE_DIR, exist_ok=True)

    port = free_port()
    chromedriver = subprocess.Popen(
        [CHROMEDRIVER, "--port={}".format(port), "--log-level=WARNING"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    driver = WebDriver(port)
    try:
        driver.wait_ready()
        driver.create_session()
        navigate_with_retry(driver, URL)

        deadline = time.monotonic() + CONSENT_TIMEOUT
        last_consent_click = 0.0
        calm_since = None
        radar_ready = False
        while time.monotonic() < deadline:
            try:
                state = page_state(driver)
            except Exception:
                calm_since = None
                time.sleep(0.5)
                continue

            if state.get("cmp"):
                calm_since = None
                if time.monotonic() - last_consent_click > 3:
                    if driver.accept_consent():
                        last_consent_click = time.monotonic()
                        time.sleep(1.5)
                time.sleep(0.5)
                continue

            if state.get("radar"):
                if calm_since is None:
                    calm_since = time.monotonic()
                elif time.monotonic() - calm_since >= 3:
                    radar_ready = True
                    break
            else:
                calm_since = None
            time.sleep(0.5)

        if not radar_ready:
            raise RuntimeError("WetterRadar did not load in time")

        time.sleep(RADAR_RENDER_WAIT)
        radar_frames = driver.find_elements("css selector", 'iframe[src*="radar.wo-cloud.com"]')
        picture_time = ""
        if radar_frames:
            picture_time = radar_picture_time(driver, radar_frames[0])
            image = driver.take_element_screenshot(driver.element_id(radar_frames[0]))
        else:
            image = driver.take_screenshot()
        temp_path = OUTPUT + ".tmp"
        with open(temp_path, "wb") as handle:
            handle.write(image)
        os.replace(temp_path, OUTPUT)
        time_path = RADAR_TIME + ".tmp"
        with open(time_path, "w", encoding="utf-8") as handle:
            handle.write(picture_time)
        os.replace(time_path, RADAR_TIME)
        print(OUTPUT)
    finally:
        driver.quit()
        chromedriver.terminate()
        try:
            chromedriver.wait(timeout=5)
        except subprocess.TimeoutExpired:
            chromedriver.kill()
            chromedriver.wait()


def read_text(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError:
        return ""


def write_text(path, text):
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


def read_fetch_stamp():
    raw = read_text(FETCH_STAMP).strip()
    return int(raw) if raw.isdigit() else 0


DAYS = {
    "Mo": "Mon", "Di": "Tue", "Mi": "Wed", "Do": "Thu",
    "Fr": "Fri", "Sa": "Sat", "So": "Sun",
}
MONTHS = {
    1: "Jan", 2: "Feb", 3: "Mar", 4: "Apr", 5: "May", 6: "Jun",
    7: "Jul", 8: "Aug", 9: "Sep", 10: "Oct", 11: "Nov", 12: "Dec",
}
CONDITIONS = {
    "bedeckt": "Overcast",
    "bewölkt": "Cloudy",
    "wolkig": "Partly cloudy",
    "heiter": "Fair",
    "sonnig": "Sunny",
    "klar": "Clear",
    "neblig": "Foggy",
    "nebel": "Fog",
    "leichter regen": "Light rain",
    "sprühregen": "Drizzle",
    "regen": "Rain",
    "mäßiger regen": "Moderate rain",
    "starker regen": "Heavy rain",
    "schauer": "Showers",
    "regenschauer": "Rain showers",
    "gewitter": "Thunderstorm",
    "schnee": "Snow",
    "schneefall": "Snowfall",
    "leichter schneefall": "Light snow",
    "schneeschauer": "Snow showers",
    "schneeregen": "Sleet",
    "hagel": "Hail",
    "graupel": "Graupel",
    "gefrierender regen": "Freezing rain",
}


def cell_text(fragment):
    fragment = re.sub(r"<sup>\s*2\s*</sup>", "²", fragment, flags=re.I)
    fragment = re.sub(r"<[^>]+>", "", fragment)
    return " ".join(html.unescape(fragment).split())


def parse_tables(page):
    tables = []
    for table in re.findall(r'<table[^>]*class="hourly"[^>]*>(.*?)</table>', page, re.S):
        rows = []
        for tr in re.findall(r"<tr[^>]*>(.*?)</tr>", table, re.S):
            cells = [cell_text(c) for c in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", tr, re.S)]
            if cells:
                rows.append(cells)
        if rows:
            tables.append(rows)
    return tables


def find_rows(tables, header_word):
    for rows in tables:
        if rows and any(header_word in cell for cell in rows[0]):
            return [row for row in rows if re.match(r"^[A-Za-zÄÖÜäöü]{2},\s", row[0])]
    return []


def find_row(tables, header_word):
    rows = find_rows(tables, header_word)
    return rows[0] if rows else None


def row_time(raw):
    match = re.search(r"(\d{1,2}):(\d{2})", raw)
    return "{:02d}:{}".format(int(match.group(1)), match.group(2)) if match else ""


def format_time(raw):
    match = re.match(r"^(\w{2}),\s*(\d{1,2})\.(\d{1,2})\.\s*(\d{1,2}):(\d{2})", raw)
    if not match:
        return raw
    day, day_num, month, hour, minute = match.groups()
    return "{} {} {} {:02d}:{}".format(
        DAYS.get(day, day), int(day_num), MONTHS.get(int(month), month), int(hour), minute
    )


def translate_condition(text):
    text = text.strip()
    return CONDITIONS.get(text.lower(), text[:1].upper() + text[1:])


def parse_weather_html(page):
    tables = parse_tables(page)

    station_match = re.search(r"<h2[^>]*>\s*Aktuelles Wetter:\s*(.*?)</h2>", page, re.S)
    station = cell_text(station_match.group(1)) if station_match else ""
    station = re.sub(r"\s*\(\d+\s*m\)\s*$", "", station)

    temp_row = find_row(tables, "Temperatur")
    humidity_row = find_row(tables, "Relative Feuchte")
    precip_rows = find_rows(tables, "Niederschlagsmenge")
    wind_row = find_row(tables, "Stärke")
    cloud_row = find_row(tables, "Bedeckungsgrad")
    pressure_row = find_row(tables, "Luftdruck")
    snow_row = find_row(tables, "Schneehöhe")

    observed = format_time(temp_row[0]) if temp_row else ""
    if observed:
        observed = "last report " + observed

    lines = []
    if station or observed:
        lines.append(" · ".join(part for part in (station, observed) if part))

    if temp_row and len(temp_row) >= 3:
        temp_match = re.search(r"(-?\d+(?:[.,]\d+)?)\s*°", temp_row[1])
        temp = "{}°C".format(temp_match.group(1)) if temp_match else temp_row[1]
        lines.append("{} · {}".format(translate_condition(temp_row[2]), temp))

    if wind_row and len(wind_row) >= 4:
        speed = wind_row[1]
        gust = wind_row[3]
        sector = wind_row[5] if len(wind_row) >= 6 else ""
        wind_line = "Wind {} km/h".format(speed)
        if sector:
            wind_line += " " + sector
        if gust and gust != "-":
            wind_line += " · gusts {} km/h".format(gust)
        lines.append(wind_line)

    if humidity_row and len(humidity_row) >= 3:
        lines.append("Humidity {} · Visibility {}".format(humidity_row[1], humidity_row[2]))

    extras = []
    if pressure_row and len(pressure_row) >= 2:
        extras.append("Pressure {} hPa".format(pressure_row[1]))
    if cloud_row and len(cloud_row) >= 2:
        cloud = re.search(r"(\d+)\s*\((\d+)\s*m\)", cloud_row[1])
        if cloud:
            extras.append("Clouds {}/8 (base {} m)".format(cloud.group(1), cloud.group(2)))
    if extras:
        lines.append(" · ".join(extras))

    latest_time = row_time(temp_row[0]) if temp_row else ""
    measured = None
    for row in precip_rows:
        if len(row) >= 2:
            amount = re.sub(r"\bStd\.", "h", row[1]).replace("Min", "min")
            if amount and amount != "keine Meldung":
                measured = (row, amount)
                break
    if measured:
        row, amount = measured
        rain_time = row_time(row[0])
        suffix = "" if rain_time == latest_time else " (last measurement)"
        match = re.match(r"^(.*?)\s+in\s+(.+)$", amount)
        if match:
            lines.append("Rain {} in the {} before {}{}".format(
                match.group(1), match.group(2), rain_time, suffix
            ))
        else:
            lines.append("Rain {} ({}){}".format(amount, rain_time, suffix))
    else:
        lines.append("Rain: no report")

    if snow_row and len(snow_row) >= 2:
        lines.append("Snow {} cm".format(snow_row[1]))

    if not lines:
        return ""
    return "\n".join(lines)


def fetch_weather_text():
    try:
        request = urllib.request.Request(WEATHER_URL, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(request, timeout=12) as response:
            page = response.read()
    except Exception:
        return ""
    try:
        parsed = parse_weather_html(page.decode("utf-8", errors="replace"))
    except Exception:
        return ""
    if not parsed:
        return ""
    return parsed.rstrip("\r\n")


def radar_meta():
    png = os.path.join(CACHE_DIR, "radar.png")
    if not os.path.isfile(png):
        return ""
    try:
        loaded = time.strftime("%H:%M", time.localtime(os.path.getmtime(png)))
    except OSError:
        loaded = ""
    picture = read_text(RADAR_TIME).rstrip("\r\n")
    if not re.fullmatch(r"[0-2][0-9]:[0-5][0-9]", picture):
        picture = ""
    if picture and loaded:
        return "Radar image {} · loaded {}".format(picture, loaded)
    if loaded:
        return "Radar loaded {}".format(loaded)
    return ""


def weather_icon(condition):
    condition = condition.lower()
    if "thunder" in condition:
        return "⛈️"
    if any(word in condition for word in ("snow", "sleet")):
        return "🌨️"
    if any(word in condition for word in ("rain", "shower", "hail", "drizzle", "regen", "sprüh")):
        return "🌧️"
    if any(word in condition for word in ("fog", "mist", "haze")):
        return "🌫️"
    if any(word in condition for word in ("sunny", "clear")):
        return "☀️"
    if any(word in condition for word in ("partly", "fair")):
        return "⛅"
    if any(word in condition for word in ("cloud", "overcast")):
        return "☁️"
    return "🌤️"


def build_weather_state(force_fetch=False):
    os.makedirs(CACHE_DIR, exist_ok=True)
    with open(LOCK_FILE, "a", encoding="utf-8") as lock_handle:
        fcntl.flock(lock_handle, fcntl.LOCK_EX)
        now_epoch = int(time.time())
        wo = read_text(WO_CACHE)
        fetched = read_fetch_stamp()
        fresh = bool(wo) and fetched > 0 and (now_epoch - fetched) < CACHE_TTL
        if force_fetch or not fresh:
            new_wo = fetch_weather_text()
            if new_wo:
                wo = new_wo
                try:
                    write_text(WO_CACHE, wo)
                    write_text(FETCH_STAMP, str(now_epoch))
                except OSError:
                    pass
        if not wo:
            cached = read_text(WO_CACHE)
            if cached:
                wo = cached
            else:
                return {"text": "--", "tooltip": "Weather unavailable"}

    radar = radar_meta()
    wo_lines = wo.splitlines()
    condition_line = wo_lines[1] if len(wo_lines) > 1 else ""
    condition = condition_line.split(" · ", 1)[0]
    temp = condition_line.rsplit(" · ", 1)[-1]
    icon = weather_icon(condition)
    text = "{} {}".format(icon, temp)

    detail_lines = []
    for index, line in enumerate(wo_lines, start=1):
        if index == 2:
            line = "{} {}".format(icon, line)
        if line.startswith("Snow ") and radar:
            line = "{} · {}".format(line, radar)
        detail_lines.append(line)
    details = "\r".join(["── WetterOnline ──"] + detail_lines)

    last_update = "Last update: unknown"
    stamp = read_fetch_stamp()
    if stamp > 0:
        try:
            last_update = "Last update: {}".format(time.strftime("%H:%M", time.localtime(stamp)))
        except (OSError, ValueError):
            pass

    return {"text": text, "tooltip": last_update, "details": details}


def notify_waybar():
    try:
        subprocess.run(
            ["pkill", "-{}".format(WAYBAR_SIGNAL), "-x", "waybar"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
    except Exception:
        pass


def main():
    if "--json" in sys.argv[1:]:
        try:
            state = build_weather_state()
        except Exception:
            state = {"text": "--", "tooltip": "Weather unavailable"}
        print(json.dumps(state, ensure_ascii=False, separators=(",", ":")))
        return 0

    rc = 0
    try:
        capture()
    except Exception as error:
        print("weather-snapshot: {}".format(error), file=sys.stderr)
        rc = 1
    try:
        build_weather_state(force_fetch=True)
    except Exception as error:
        print("weather-snapshot: {}".format(error), file=sys.stderr)
        rc = 1
    notify_waybar()
    return rc


if __name__ == "__main__":
    sys.exit(main())
