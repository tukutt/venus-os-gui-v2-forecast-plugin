# VrmSolarForecast

A [Venus OS GUIv2](https://github.com/victronenergy/gui-v2) plugin showing the
solar production forecast on a Victron GX device (Cerbo / Ekrano).

All its data comes from **Victron VRM** (cloud, public HTTP API): the solar
forecast, the actual production and — when present — the **solar irradiance**
logged by a **Victron SolarSense 750** (meteorological sensor), overlaid on the
same chart.

The VRM API is called by a small service running on the GX, not by the plugin, so
the page works the same on the GX display, in a browser on the local network
(`http://venus.local`) and in the VRM Remote Console.

The repo also holds a second, independent plugin: the
[EnergyDashboard](#energydashboard-plugin).

> [!IMPORTANT]
> These plugins need a **beta version of Venus OS** (v3.90 beta). Tested on
> **v3.90-beta19** (gui-v2 v1.4.6). See [Requirements](#requirements).

## Screenshots

Today — forecast (green) + actual production (amber) bars, with the SolarSense
750 irradiance overlaid: a blue min–max whisker per hour plus the average curve,
read on the secondary W/m² axis (right):

![Irradiance overlay](images/vrmsolarforecast_irradiance.png)

Today, before sunrise — forecast only, nothing produced yet (French UI):

![Today view](images/vrmsolarforecast_today.png)

Yesterday — actual hourly production:

![Yesterday view](images/vrmsolarforecast_yesterday.png)

## Where the page appears

- **Main navigation bar** — a sun icon, inserted before *Notifications* by
  default (`NAVIGATION_LOCATION` in `.env`). Needs gui-v2 **v1.4.6** or newer;
  an older GUI simply ignores this entry.
- **Settings → Integrations → UI Plugins → VrmSolarForecast** (always).
- Optionally **Settings → Devices → \<your PV inverter\> → Solar Forecast**
  (see [PV inverter device-list entry](#pv-inverter-device-list-entry)).

Both plugins are written against the stable `Victron.GuiPlugins` API
(`PluginPage`, `PluginLabel`, `PluginPalette`): they never import
`Victron.VenusOS`, so recent GUIs accept them, and their colours follow
light/dark mode and custom branding. They also adapt to the portrait layout
(Remote Console on a phone).

## EnergyDashboard plugin

A second plugin in this repo, [`EnergyDashboard/`](EnergyDashboard/), adds a live
energy dashboard (its own navigation-bar icon, right after *Overview* by
default — `DASHBOARD_NAVIGATION_LOCATION` — and an entry in Settings →
Integrations → UI plugins):

![Energy dashboard](images/energydashboard.png)

*(rendered with sample values)*

- **Animated flow diagram**: Solar, Grid, Battery and Car around the House;
  dots travel in the direction of the power flow, faster with more power.
  The animation stops when nothing flows.
- **Battery** tile: SoC bar, charge/discharge power, voltage, temperature,
  time to go.
- **Vehicles** tile: every EV reporting a state of charge (`ev` service: SoC
  with charge-limit marker, range, at home / away) and every EV charger
  (`evcharger`: status, mode, power, session energy).
- **Sunlight** tile: every meteo sensor such as the SolarSense 750
  (irradiance, cell temperature, estimated yield today).

Everything is read live from the GX (`system` service + devices found with
`PluginDeviceModel`) — no VRM token needed, no hardcoded device instance.
House consumption = AC consumption minus EV charging power.

## Requirements

- A **beta version of Venus OS**, tested on **v3.90-beta19** (gui-v2 v1.4.6).
  To get it, on the GX: **Settings → General → Firmware → Online updates**, set
  **Update feed** to **Beta release**, then **Check for updates**.
- What matters is the gui-v2 version it contains: **v1.4.1 or newer** for the
  `Victron.GuiPlugins` API, **v1.4.6 or newer** for the navigation-bar icons
  (v3.90-beta15 has v1.4.5: the pages work, without the icons). Check yours with
  `ssh root@<cerbo-host> 'opkg list-installed | grep gui-v2'`.
- The plugin compiler: either on the GX (`/opt/victronenergy/gui-v2/gui-v2-plugin-compiler.py`;
  since Venus OS v3.90-beta15 install it with
  `opkg update && opkg install gui-v2-plugin-compiler`), or locally — see
  `LOCAL_PLUGIN_COMPILER` below.
- Root SSH access to the Cerbo GX.

## Repo layout

```
.
├── .env.example                              # deploy config template (copy to .env)
├── images/                                   # screenshots used in this README
├── EnergyDashboard/                          # second plugin: live energy dashboard
│   ├── EnergyDashboard_Page.qml              # entry point (navigation + settings)
│   ├── EnergyData.qml                        # live values (system, EVs, chargers, meteo)
│   ├── EnergyFlow.qml, FlowNode.qml, FlowEdge.qml   # animated flow diagram
│   ├── *Tile.qml, DashTile.qml, InfoRow.qml, SocBar.qml  # detail tiles
│   └── icon_*.svg, EnergyDashboard_{en,fr}.ts
├── VrmSolarForecast/                         # plugin sources (flat — compiler is non-recursive)
│   ├── VrmSolarForecast_Page.qml             # navigation + settings page (PluginPage)
│   ├── VrmSolarForecast_DevicePage.qml       # optional device sub-page (PluginDevicePage)
│   ├── ForecastPanel.qml                     # main UI (tabs + chart + totals)
│   ├── icon_solar_forecast.svg               # navigation-bar icon (single colour)
│   ├── VrmSolarForecast_en.ts                # English translation catalog
│   └── VrmSolarForecast_fr.ts                # French translation catalog
├── service/dbus-vrm-forecast/                # data service running on the GX
│   ├── dbus-vrm-forecast.py                  # VRM API → com.victronenergy.solarforecast
│   ├── install.sh, uninstall.sh              # run on the GX by the deploy scripts
│   └── service/                              # daemontools run scripts
└── scripts/
    ├── deploy.sh                             # compile + scp + data service + symlink + restart GUI
    ├── fetch-compiler.sh                     # download gui-v2 tools/ for local compilation
    └── undeploy.sh                           # remove symlink, stop the service (optionally purge)
```

## First-time setup

```bash
cp .env.example .env
$EDITOR .env              # fill in the values below
```

Required keys in `.env` (the two `VRM_` keys only matter for VrmSolarForecast):

| Key | Where to find it |
|---|---|
| `CERBO_HOST` / `CERBO_USER` | hostname/IP of your GX device, root by default |
| `VRM_TOKEN` | VRM portal → top-right avatar → **Preferences → Integrations → Access tokens → Add new token** (copy immediately; only shown once) |
| `VRM_INSTALLATION_ID` | integer in your VRM portal URL: `…/installation/<id>/…` |

`MIN_REQUIRED_VERSION` is also required; keep the value from `.env.example`.

Optional:

| Key | Effect |
|---|---|
| `PLUGINS` | Plugins deployed when `deploy.sh` gets no name (default: `"VrmSolarForecast EnergyDashboard"`). |
| `NAVIGATION_LOCATION` | Position of VrmSolarForecast in the navigation bar (`BeforeNotifications` by default), or `none` to skip it. |
| `DASHBOARD_NAVIGATION_LOCATION` | Same for EnergyDashboard (`BeforeLevels` by default). |
| `METEO_INSTANCE` | Device instance of the SolarSense 750 (default `40`), see [below](#solarsense-750-irradiance-overlay). |
| `LOCAL_PLUGIN_COMPILER` | Path to a local `gui-v2-plugin-compiler.py` — run `./scripts/fetch-compiler.sh [gui-v2 tag]` to download it into `tools/gui-v2/` (gitignored). Needs Qt 6 `rcc`/`lupdate`/`lrelease` (Arch: `qt6-tools`). Empty → compile on the GX. |
| `QT6_TOOLS_PATH` | Directories of the Qt 6 tools, prepended to `PATH` for the local compiler. Default `/usr/lib/qt6/bin:/usr/lib/qt6` (Arch). |
| `PV_INVERTER_PRODUCT_ID` | If set, the forecast page also shows up under Settings → Devices → \<inverter\>. See next section. |
| `CERBO_SSH_OPTS` | Extra `ssh`/`scp` flags (custom port, identity, …) |

Set up key-based SSH if you haven't already:

```bash
ssh-copy-id root@<cerbo-host>
```

### PV inverter device-list entry

If you want the page to also appear under
**Settings → Devices → \<your PV inverter\> → Solar Forecast**, set
`PV_INVERTER_PRODUCT_ID` in `.env` to the **hex** productId of your inverter.

Discover it on the device:

```bash
# list your PV inverters
ssh root@<cerbo-host> 'dbus -y | grep pvinverter'

# read the ProductId of the chosen one
ssh root@<cerbo-host> 'dbus -y com.victronenergy.pvinverter.<service> /ProductId GetValue'
```

Convert the decimal value to hex and put it in `.env`:

```bash
printf '0x%X\n' 41282      # → 0xA142
```

```dotenv
PV_INVERTER_PRODUCT_ID=0xA142
```

Leave it empty to skip the device-list registration.

## Deploy

```bash
./scripts/deploy.sh
```

Then tap the plugin icons in the navigation bar, or open
**Settings → Integrations → UI Plugins**.

Useful flags:

- `./scripts/deploy.sh EnergyDashboard` — deploy only one plugin (default: every plugin in `PLUGINS`).
- `./scripts/deploy.sh --no-restart` — push files and compile without bouncing the GUI.
- `./scripts/deploy.sh --dry-run` — print every remote command without running it.

If a freshly redeployed plugin looks stale in a browser (local GUI or VRM Remote
Console), force a hard refresh (Ctrl+Shift+R) — the browser caches the plugin chunks aggressively.

## Disable / remove

```bash
./scripts/undeploy.sh           # remove symlink, stop the data service, GUI restarts
./scripts/undeploy.sh --purge   # also delete /data/apps/available/<plugin> and the service (with its token)
./scripts/undeploy.sh EnergyDashboard   # only one plugin
```

## How it works under the hood

The deploy script follows the
[official plugin guide](https://github.com/victronenergy/gui-v2/blob/main/.github/gui-plugins.md):

1. Stage all `.qml`, `.ts` and `.svg` files into a temp folder.
2. Run `gui-v2-plugin-compiler.py --settings … --navigation … [--devicelist …]`
   — on the GX after `scp`-ing the sources to `/data/apps/available/<plugin>/`,
   or locally when `LOCAL_PLUGIN_COMPILER` is set — to build a JSON manifest
   containing a base64-encoded `.rcc` bundle (translations compiled in via
   `lrelease`).
3. Put the manifest in `/data/apps/available/<plugin>/gui-v2/`.
4. For VrmSolarForecast, install the data service (next section).
5. Symlink `available → enabled` to activate.
6. Restart `start-gui` so the new manifest is picked up.

The compiler is **non-recursive**, so every QML / TS / SVG file used by a
plugin must sit directly in that plugin's folder — no subfolders.

### Data service

In a browser, CORS only lets pages served by `vrm.victronenergy.com` call the VRM
API, so a plugin calling it directly shows nothing on `http://venus.local`.
[`dbus-vrm-forecast`](service/dbus-vrm-forecast/dbus-vrm-forecast.py) makes the
calls from the GX and publishes `com.victronenergy.solarforecast`, which the
plugin reads with `PluginDataItem` (D-Bus on the GX display, MQTT in a browser).

- Installed in `/data/etc/dbus-vrm-forecast`, and linked into `/service` at each
  boot by a line in `/data/rc.local`, so it survives firmware updates.
- The VRM token is only in its `config.json` (mode 600): it is not in the plugin,
  nor sent to browsers.
- The forecast is refreshed every 30 minutes, the rest every 5 minutes. When a
  call fails, the last data stays on screen with the error under the chart.

```bash
ssh root@<cerbo-host> 'svstat /service/dbus-vrm-forecast; cat /var/log/dbus-vrm-forecast/current'
ssh root@<cerbo-host> 'dbus -y com.victronenergy.solarforecast /Status GetValue'   # empty = OK
```

### VRM API endpoints used

| Purpose | Endpoint | Notes |
|---|---|---|
| 7-day forecast | `GET /v2/installations/{id}/stats?type=forecast&interval=hours` | reads `records.solar_yield_forecast` (values in **Wh**) |
| Actual production (yesterday + today) | `GET /v2/installations/{id}/stats?type=kwh&interval=hours` | reads `records.Pc` + `Pb` + `Pg` (PV→consumption / battery / grid). Values are in **kWh** — the service converts them to Wh to stay homogeneous with the forecast. |
| Irradiance (SolarSense 750) | `GET /v2/installations/{id}/widgets/Graph?attributeCodes[]=msI&instance=<n>` | raw logged points (1–5 min cadence, **timestamps in seconds**) for `msI` (Solar Irradiance, W/m²). The service groups them in 15-minute slots, and the panel shows per-hour **min / max / average**. |

### SolarSense 750 irradiance overlay

If a **Victron SolarSense 750** (a meteorological / irradiance sensor) is present
on the installation, the panel overlays its irradiance on the energy chart for
past days and today: a min–max whisker plus an average curve, on a secondary
W/m² axis.

Set the sensor's device instance in `METEO_INSTANCE` in `.env` (default `40`,
matching the reference install). Discover yours with:

```bash
ssh root@<cerbo-host> 'dbus -y | grep meteo'
ssh root@<cerbo-host> 'dbus -y com.victronenergy.meteo.<service> /DeviceInstance GetValue'
```

The overlay is **optional and self-disabling**: if there is no SolarSense (or the
instance differs), the irradiance request simply returns nothing, the overlay and
its right-hand axis stay hidden, and the forecast/production view is unaffected.

## Roadmap

- [x] V0 — plugin structure, placeholder UI, deploy pipeline.
- [x] V1 — wire VRM solar forecast API (token + installation id from `.env`).
- [x] V2 — 7-day tabbed view, hourly bar chart, today's actuals overlay.
- [x] V3 — Yesterday tab with real production, FR/EN translations,
       optional PV-inverter device-list entry.
- [x] V4 — port to the `Victron.GuiPlugins` API and add a main
       navigation-bar entry (gui-v2 v1.4.6 `--navigation`).
- [x] V5 — fetch the VRM data from a service on the GX, so the page also works
       in a browser on the local network.

## Credits

- Plugin framework: [Victron GUI-v2](https://github.com/victronenergy/gui-v2).
- Structure inspired by [@jhehenri/BmsDashboard](https://github.com/jhehenri/BmsDashboard).
