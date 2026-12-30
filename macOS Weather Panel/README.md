# macOS Weather Panel — Rainmeter port

Port of Jack Faith's **Weather (Panel) 1.1**, package ID
`com.jaxparrow07.macoswidgets.weatherpanel`, from the supplied
`weather-panel-1.1.plasmoid`. Adapted using its shipped QML and original icons.
The supplied macOS Clock II skin informed the Rainmeter folder structure,
hidden PowerShell worker, resource organization and installation approach.

## Install

Requires Windows, Rainmeter 4.5+, and built-in Windows PowerShell 5.1. No API
key, additional DLL, Python, Node.js, or native decompiler is needed to run it.

1. Copy the **macOS Weather Panel** folder into your Rainmeter `Skins` folder.
2. In Manage Rainmeter, click **Refresh all**.
3. Load `macOS Weather Panel.ini`. Click its icon/temperature to toggle the forecast.
   Alternatively load `macOS Weather Panel - Forecast.ini` for a standalone card,
   or `macOS Weather Panel - Vertical.ini` for a vertical compact readout.
4. Drag the compact readout and forecast to your preferred positions.

The compact readout has a transparent hit area, intended for a panel or desktop.
The forecast opens as a separate movable Rainmeter config and remembers its
position. It stays open until you click the compact readout again or unload it.
Do not load the standalone card and popup together unless you want two cards.

## Location and appearance

Right-click → **Edit location, units and theme** to open `@Resources/Variables.inc`.
Save, then choose **Apply settings** on each loaded weather config.

| Setting | Behavior |
| --- | --- |
| `Location` | City lookup; New York matches upstream's default. No automatic location collection. |
| `Latitude`, `Longitude` | Both blank = geocode city. Set both for exact coordinates, including zero. |
| `TemperatureUnit` | `0` Celsius, `1` Fahrenheit. |
| `Theme` | `0` dark, `1` light. |
| `IconSet` | `mono-light`, `mono-dark`, `default` (original color artwork). Light theme automatically converts mono-light to mono-dark. |
| `Scale` | Uniform scaling, e.g. `1.25` or `1.5`. |
| `PanelHeight`, `PanelWidth` | Horizontal readout size. Vertical layout derives its dimensions from PanelHeight. |
| `ForecastWidth`, `ForecastHeight` | Card size; default 288 × 432. Keep width at least 288 and height at least 360. |
| `RefreshSeconds` | Default 1800 (30 minutes); minimum 60. |
| `FontFace`, `FontLight` | Windows Segoe UI/Segoe UI Light by default. |

Right-click the compact icon/temperature to refresh immediately. The context
menu also offers **Refresh weather**. Click the forecast background to refresh.
Hover over the current icon or background for last update, timezone, data source,
and any network error. If offline, the last successful forecast remains visible,
with a retry message. Retries back off from 5 seconds to 5 minutes.

## Wallpaper glass

The forecast card now uses the supplied Clock-II **wallpaper-based glass renderer**.
Its C# pipeline crops the wallpaper at the card position, applies dual-Kawase
blur, edge refraction, chromatic dispersion, a tint, and specular highlights,
then masks the result to the rounded card. This samples wallpaper, not windows
behind the skin. The compact readout remains transparent.

Glass refreshes on load, after moving the card, on hover, every minute to detect
wallpaper changes, and via right-click → **Refresh glass** on a forecast card.
Rendering runs in a hidden worker and reuses cached textures when inputs match.
The cache retains up to 64 generated textures. Each popup/standalone card uses
its own position and updates only its own image meter.

`Glass=0` restores the solid dark/light card. Glass settings in Variables.inc:
`Roundness=2`, `RefractThickness=35`, `RefractIOR=1.7`, `RefractScale=65`,
`ChromaStrength=0.30`, `TintAlpha=0.10`, `SpecStrength=0.70`, `BlurRadius=6`.
`CornerRadius` controls the mask and all pixel distances follow `Scale`.
`Theme` controls text/icons; choose it for contrast with your wallpaper.

As in Clock-II, wallpaper sampling assumes cover/Fill mode. Other wallpaper fit
modes, spanning wallpapers, mixed-DPI monitors, and animated wallpapers may not
align exactly. The crop uses the monitor containing the center of the card.

## How it works

`Weather.ps1` uses the same Open-Meteo geocoding and forecast APIs as WeatherData.qml.
It fetches current conditions, the next six hourly slots (including upcoming
sunrise/sunset events), and five future days. Temperature bars use the common
minimum/maximum across today and the next five days. Original WMO condition/icon
mappings and JavaScript rounding are preserved.

RunCommand launches the worker hidden; `Weather.lua` loads a small UTF-8 state
file and updates native Rainmeter String, Image, and Shape meters. Concurrent
configs share a mutex and cache, avoiding duplicate service requests. The cache
is keyed by location and units. Changed coordinates or units invalidate it.
The worker validates responses and retains good data on network/parse errors.

The city name or explicit coordinates are sent only to Open-Meteo for weather.
No target program or code from the plasmoid is executed. Cached responses remain
local in `@Resources/Cache`. Open-Meteo attribution: https://open-meteo.com/.
Weather data is provided under CC BY 4.0; see https://open-meteo.com/en/terms.

## Fidelity and platform differences

- Upstream uses Plasma's standard themed popup. This version adapts Clock-II's
  wallpaper glass pipeline for the forecast; `Glass=0` uses solid dark/light cards.
- The original monochrome/color PNGs are reused unchanged. Windows fonts replace
  the bundled Apple fonts; the Apple font files are not redistributed in this port.
- Plasma's popup is a separate, persistent movable Rainmeter config here. The
  default 288 × 432 composition follows main.qml, HourlyForecast.qml and DailyForecast.qml.
- Loading is shown as text; the Qt spinner and interactive city suggestion UI
  are replaced with a settings file and city lookup.
- Forecast times and day labels use the **selected location's timezone**, including
  sunrise/sunset after midnight; this corrects the original's PC-local time assumptions.
- Weather-code support and service availability depend on Open-Meteo. There is
  no native Plasma runtime on this Windows machine, so equivalence is based on
  shipped QML inspection, not a side-by-side Qt runtime comparison.

## License / source

Port code: GPL-3.0-or-later. Upstream metadata declares GPL-3.0. See LICENSE.txt
and THIRD-PARTY.md. Shipped QML/config/metadata is included in `@Resources/Upstream`
to make the behavior source reviewable; REA evidence and fixture tests accompany
the workspace project. No claim is made to ownership of upstream artwork.
