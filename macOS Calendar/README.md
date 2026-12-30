# macOS Calendar — Rainmeter port

Port of **macOS Calendar 1.1** by Jack Faith, package ID
`com.jaxparrow07.macoswidgets.calendar`, from the supplied calendar-1.1.plasmoid.
Shipped QML establishes the layout and behavior. REA 6.7.0 verified the archive
inventory and identity. The Clock-II/weather project supplies the existing
wallpaper-glass renderer and Rainmeter integration approach.

## Install and variants

Requires Rainmeter 4.5+ and built-in Windows PowerShell 5.1. Copy **macOS Calendar**
into Rainmeter's Skins folder, refresh all, then load one of these files:

| Variant | Appearance |
| --- | --- |
| macOS Calendar.ini | 200×200 glass month grid |
| macOS Calendar - Wide.ini | 400×200 glass, events on left, month on right |
| macOS Calendar - Solid.ini | Solid dark month grid |
| macOS Calendar - Solid Light.ini | Solid light month grid |
| macOS Calendar - Wide Solid.ini | Wide solid dark |
| macOS Calendar - Wide Solid Light.ini | Wide solid light |

The glass palette is monochrome white, with dimmed weekends and a white today
disc whose number is transparent, matching TodayBadge.qml. Solid mode uses the
original red today accent and white numeral. Windows Segoe UI substitutes for
the Apple font; no Apple font files are redistributed.

## Controls

- Scroll over the month grid to change months. The context menu also offers
  Previous month / Next month / Go to today.
- Click the uppercase month heading to return to today. Hover it to see the year.
- Scroll over the left agenda to browse events. Context menu agenda scrolling
  is also available. The original has no day-selection action; this port likewise
  shows the current/upcoming agenda rather than filtering it by clicked day.
- Glass refreshes on load, after dragging, on background hover, and every minute
  when wallpaper changes are detected. Right-click → Refresh glass also checks it.
- At midnight, today and the month reset to the current local date, as upstream does.

## Settings

Right-click → Edit calendar settings opens `@Resources/Variables.inc`. Save and
refresh the skin after changes.

| Setting | Default / behavior |
| --- | --- |
| Width, Height | 200, 200; month grid size. Wide agenda appears when width ≥ 2×height. |
| WideWidth | 400; used by the named Wide variants. |
| Scale | 1; uniform scaling, e.g. 1.5. |
| FirstDayOfWeek | 0 Sunday, 1 Monday. |
| EventLookaheadDays | 7, 14, 30 (default), or 60. |
| CornerRadius, Roundness | 100, 7.5, matching the source. |
| RefractThickness, RefractIOR, RefractScale | 35, 1.7, 65. |
| ChromaStrength, TintAlpha, SpecStrength, BlurRadius | .30, .10, .70, 6. |
| FontFace | Segoe UI. The glass badge artwork uses Segoe UI. |

Keep design height ≥160 and grid width ≥160. Glass uses the unchanged C# pipeline
from Clock-II: cover-fit wallpaper crop, dual-Kawase blur, Snell refraction,
chromatic dispersion, specular highlights and an alpha mask. It samples wallpaper,
not application windows. As in the weather skin, non-Fill wallpaper modes,
spanning/animated wallpapers and mixed-DPI displays can misalign the crop.
Generated textures are cached locally with up to 64 retained files.

## Local events

KDE's PIM and holiday plugins are Linux/Plasma components. They cannot run in
Rainmeter. This port replaces that boundary with an **explicit local CSV file**;
it does not connect an account or read Outlook/Google calendars automatically.
The calendar works without any events configured; the wide view then shows
"No upcoming events".

Right-click → Edit local events opens `@Resources/Events.csv`. Its columns are:

```csv
Title,Start,End,AllDay,Type,Color
"Meeting","2026-10-23T10:30:00","2026-10-23T11:30:00",false,Event,#4B9EFF
"Day off","2026-10-24","2026-10-25",true,Holiday,#FF6B6B
```

Use ISO dates/times. Times without an offset use your Windows local timezone;
UTC (`Z`) or explicit offsets are converted to it. All-day End dates are
exclusive. End defaults to one day for all-day events, or one hour for timed
events. Type accepts Event, Todo, Journal or Holiday and supplies the original
fallback pill colors; Color optionally supplies a #RRGGBB override. This is a
flat event list: recurring events must be expanded into separate rows.

Events refresh every minute or via Refresh events. Today includes ongoing
multi-day events; future items are grouped by the configured week start and
lookahead. All-day items sort first within each date. Multi-day duplicates are
removed using title and start, matching upstream. Bad rows are skipped with a
status message; a source read failure retains the last good cache. BMP Unicode
titles use Rainmeter character references; emoji outside that range become ?.
Events.example.csv contains examples but is not loaded automatically.

## Fidelity and source

The six-row 7-column month geometry, Sunday/Monday alignment, today highlight,
weekend opacity, wide-mode threshold, agenda sections, card colors and lookahead
follow main.qml, EventCard.qml, TodayBadge.qml and MacOSColors.qml. Qt's shader
and canvas are replaced by the prior C# renderer and generated alpha PNG badges.
Solid variants also use the C# renderer for the same squircle silhouette and
edge highlights; a native rounded fill is shown while it initializes.
Navigation is available through scrolling/context
actions; the original exposes only its current-month layout.

No native Plasma runtime was available for side-by-side screenshot comparison.
The included @Resources/Upstream QML/config/shaders preserve the behavior source;
the workspace evidence and tests record static and live Rainmeter validation.
GPL-3.0 upstream; adaptation GPL-3.0-or-later. See LICENSE.txt and THIRD-PARTY.md.
