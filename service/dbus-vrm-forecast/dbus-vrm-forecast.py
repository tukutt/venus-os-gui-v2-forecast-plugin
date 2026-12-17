#!/usr/bin/env python3
"""Publish the VRM solar forecast on the GX D-Bus for the VrmSolarForecast plugin.

The GUI often runs in a browser, where CORS only lets pages served by
vrm.victronenergy.com call the VRM API. This service makes the calls from the GX
instead; the plugin reads the result like any other value (D-Bus, or MQTT in a
browser), and the VRM token never leaves the GX.

Service com.victronenergy.solarforecast, /DeviceInstance 0 (so that gui-v2 finds
it at mqtt/solarforecast/0). Data paths hold JSON strings:
  /Forecast    [[ts_ms, Wh], ...]                  hourly, yesterday .. +7 days
  /Actual      [[ts_ms, Wh], ...]                  hourly, since two days ago
  /Irradiance  [[ts_ms, min, max, sum, n], ...]    W/m2, 15-minute slots
  /LastUpdate  epoch seconds of the last successful fetch
  /Status      "" when all is well, else the last error
"""

import json
import logging
import os
import sys
import threading
import time
import urllib.error
import urllib.request

VERSION = "1.0"
SERVICE_NAME = "com.victronenergy.solarforecast"
API = "https://vrmapi.victronenergy.com/v2/installations"
VELIB = "/opt/victronenergy/dbus-systemcalc-py/ext/velib_python"
CONFIG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "config.json")

HOUR = 3600
DAY = 24 * HOUR
SLOT = 900  # every UTC offset is a multiple of 15 minutes
RETRY = 60


def is_number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and v == v


def points(series):
    """The valid [timestamp, value] pairs of a VRM series (VRM sends false for "none")."""
    if not isinstance(series, list):
        return []
    return [p for p in series
            if isinstance(p, list) and len(p) >= 2 and is_number(p[0]) and is_number(p[1])]


def parse_forecast(records):
    return [[int(ts), round(wh, 1)] for ts, wh, *_ in points(records.get("solar_yield_forecast"))]


def parse_actual(records):
    """Solar yield = PV to consumption + battery + grid. VRM gives kWh here, not Wh."""
    total = {}
    for key in ("Pc", "Pb", "Pg"):
        for ts, kwh, *_ in points(records.get(key)):
            total[int(ts)] = total.get(int(ts), 0) + kwh * 1000
    return [[ts, round(total[ts], 1)] for ts in sorted(total)]


def parse_irradiance(records):
    """Group the raw points (timestamps in seconds, every 1-5 min) in 15-minute slots."""
    data = records.get("data")
    if not isinstance(data, dict):  # VRM sends [] when there is no data
        return []
    # 536 is the idDataAttribute of msI (solar irradiance).
    series = data.get("536") or next((v for v in data.values() if isinstance(v, list)), [])
    slots = {}
    for ts, v, *_ in points(series):
        start = int(ts) // SLOT * SLOT
        s = slots.setdefault(start, [v, v, 0, 0])
        s[0] = min(s[0], v)
        s[1] = max(s[1], v)
        s[2] += v
        s[3] += 1
    return [[start * 1000, s[0], s[1], round(s[2], 1), s[3]] for start, s in sorted(slots.items())]


class Vrm:
    def __init__(self, token, installation_id, meteo_instance):
        self.token = token
        self.site = installation_id
        self.meteo_instance = meteo_instance

    def _get(self, path):
        request = urllib.request.Request(
            "%s/%s/%s" % (API, self.site, path),
            headers={"X-Authorization": "Token " + self.token, "Accept": "application/json"})
        with urllib.request.urlopen(request, timeout=30) as response:
            records = json.load(response).get("records")
        return records if isinstance(records, dict) else {}

    # The displayed days depend on the viewer's time zone, so each range is wide
    # enough for all of them; the plugin ignores what falls outside.
    @staticmethod
    def _now():
        now = int(time.time())
        return now, now - now % HOUR

    def forecast(self):
        _, hour = self._now()
        return parse_forecast(self._get("stats?type=forecast&interval=hours&start=%d&end=%d"
                                        % (hour - 25 * HOUR, hour + 7 * DAY)))

    def actual(self):
        now, hour = self._now()
        return parse_actual(self._get("stats?type=kwh&interval=hours&start=%d&end=%d"
                                      % (hour - 50 * HOUR, now)))

    def irradiance(self):
        now, hour = self._now()
        try:
            return parse_irradiance(self._get(
                "widgets/Graph?attributeCodes%%5B%%5D=msI&instance=%d&start=%d&end=%d"
                % (self.meteo_instance, hour - 50 * HOUR, now)))
        except urllib.error.HTTPError as e:
            if e.code in (400, 404):  # no such sensor: the overlay is optional
                return []
            raise


def describe(error):
    if isinstance(error, urllib.error.HTTPError):
        return "HTTP %d" % error.code
    if isinstance(error, urllib.error.URLError):
        return str(error.reason)
    return str(error) or type(error).__name__


def poll(tasks, publish, stop):
    """Run each (name, path, interval, fetch) when due. Old data stays when a fetch fails."""
    due = {task[0]: 0 for task in tasks}
    errors = {}
    while not stop.is_set():
        for name, path, interval, fetch in tasks:
            if time.monotonic() < due[name]:
                continue
            values = {}
            try:
                values[path] = json.dumps(fetch(), separators=(",", ":"))
                values["/LastUpdate"] = int(time.time())
                if errors.pop(name, None):
                    logging.info("%s: recovered", name)
                due[name] = time.monotonic() + interval
            except Exception as e:  # keep polling whatever VRM answers
                message = describe(e)
                if errors.get(name) != message:
                    logging.warning("%s: %s", name, message)
                errors[name] = message
                due[name] = time.monotonic() + RETRY
            values["/Status"] = "; ".join("%s: %s" % item for item in errors.items())
            publish(values)
        stop.wait(5)


def main():
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    sys.path.insert(1, VELIB)
    import dbus.mainloop.glib
    from gi.repository import GLib
    from vedbus import VeDbusService

    with open(CONFIG) as f:
        config = json.load(f)
    token = str(config.get("token") or "")
    site = str(config.get("installation_id") or "")

    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    service = VeDbusService(SERVICE_NAME, register=False)
    service.add_mandatory_paths(
        processname=os.path.basename(__file__), processversion=VERSION, connection="VRM API",
        deviceinstance=0, productid=0xFFFF, productname="VRM solar forecast",
        firmwareversion=VERSION, hardwareversion=None, connected=1)
    for path in ("/Forecast", "/Actual", "/Irradiance", "/LastUpdate"):
        service.add_path(path, None)
    service.add_path("/Status", "")
    service.register()

    def apply(values):
        with service as s:
            for path, value in values.items():
                s[path] = value
        return False

    if token and site.isdigit():
        vrm = Vrm(token, site, int(config.get("meteo_instance") or 0))
        tasks = [("forecast", "/Forecast", 30 * 60, vrm.forecast),
                 ("actual", "/Actual", 5 * 60, vrm.actual),
                 ("irradiance", "/Irradiance", 5 * 60, vrm.irradiance)]
        # The thread only does HTTP; D-Bus is touched from the main loop alone.
        threading.Thread(target=poll, daemon=True, args=(
            tasks, lambda values: GLib.idle_add(apply, values), threading.Event())).start()
    else:
        logging.error("token or installation_id missing in %s", CONFIG)
        service["/Status"] = "credentials"

    logging.info("%s started", SERVICE_NAME)
    GLib.MainLoop().run()


if __name__ == "__main__":
    main()
