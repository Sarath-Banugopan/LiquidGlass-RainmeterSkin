# macOS Clock II — Rainmeter port

An analog clock on a liquid-glass card, ported from the KDE Plasma plasmoid
`com.jaxparrow07.macoswidgets.clock-analog-2` ("macOS Clock II" by Jack Faith,
GPL-3.0). The original is a Qt/QML applet whose glass is a GLSL shader; this
port reproduces that pipeline without Qt.

## Variants

| File | Look |
| --- | --- |
| `macOS Clock II.ini` | Glass card rendered from your wallpaper |
| `macOS Clock II - Solid.ini` | Opaque `#1A1B1E` card (plasmoid's Solid dark) |
| `macOS Clock II - Solid Light.ini` | Opaque white card (plasmoid's Solid light) |

Right-click the skin to switch style, refresh the glass, or unload.

## How the glass works

Rainmeter has no shader support, so the glass is a PNG rendered outside the
event loop by `@Resources\Scripts\Glass.ps1`, which compiles
`GlassGen.cs` at runtime (`Add-Type`, no external tools) and writes
`@Resources\Images\glass.png`. The C# code is a direct port of
`components/shaders/liquidglass.frag` plus the crop and dual-Kawase passes:

1. crop the wallpaper at the skin's exact screen position (cover fit),
2. dual-Kawase blur — 5-tap down / 9-tap up, level count from `BlurRadius`,
3. squircle SDF silhouette (`CornerRadius` + `Roundness`),
4. Snell-on-a-dome refraction inside a `RefractThickness` edge band,
   with per-channel offsets for chromatic dispersion,
5. black tint at `TintAlpha`, directional edge lip + free-following corner
   specular resting at the bottom-left, and a 1px feathered alpha mask.

Like the plasmoid, the card samples the **wallpaper**, not the windows behind
it — the original captures `Plasmoid.containment.wallpaperGraphicsObject`, so
both show the desktop image even with a window underneath.

### When it re-renders

- on skin load (`OnRefreshAction`),
- when the mouse enters the card (after you drag it, hover once),
- from the right-click menu (after changing wallpaper).

The script only re-renders when the hash changes, so hovering is cheap.

Each distinct render is written to `@Resources\Images\glass-<hash>.png`, where
the hash covers the wallpaper path + timestamp, the skin position, the size and
every glass setting. Re-running with nothing changed costs ~0.3 s and touches
nothing; a change produces a new file name, which is also what makes Rainmeter
reload the texture (it caches images by name). The script then points the card
meter at that file.

`@Resources\Images\glass.png` is a static fallback (55% black squircle) shown
until the first render finishes.

## Settings

`@Resources\Variables.inc`:

| Variable | Default | Meaning |
| --- | --- | --- |
| `ClockSize` | 200 | Card size in px; artwork is authored at 200 |
| `FaceInset` | 16 | 8% inset of the clock disc |
| `CornerRadius` | 100 | Plasmoid default; `100` + `Roundness=2` is a circle |
| `Roundness` | 7.5 | Superellipse exponent: 2 = rounded rect, 5.5 ≈ iOS squircle |
| `RefractThickness` | 35 | Edge band width for refraction (px) |
| `RefractIOR` | 1.7 | Index of refraction |
| `RefractScale` | 65 | Refraction displacement scale (px) |
| `ChromaStrength` | 0.30 | Chromatic dispersion |
| `TintAlpha` | 0.10 | Black tint over the backdrop |
| `SpecStrength` | 0.70 | Edge/corner specular |
| `BlurRadius` | 6 | 0 = no blur, 2/4/8/16/32/64 pick Kawase level counts |

After editing, right-click → *Refresh glass* (or refresh the skin).

## Fidelity notes

- **Hand motion.** Hour and minute hands move continuously, exactly as in the
  plasmoid. The second hand ticks once per second: Rainmeter's `Time` measure
  has no sub-second value, so the shader's 16 ms frame loop can't be mirrored.
- **Corner radius.** The original's SDF takes a fast path that returns NaN
  whenever one axis lies inside the corner box and the other outside; at
  `radius = size/2` it collapses to a square. This port uses the standard
  rounded-rect SDF in those regions, so every radius renders correctly.
- **Scale/DPI.** The crop assumes 100% display scaling and the primary monitor.
  On a secondary monitor or a scaled display, the sampled region can drift.
- Verifying assets: `@Resources\Scripts\make-assets.ps1` regenerates the tick
  ring, hands, discs and hinge from the same geometry as `main.qml`.

## License

The original plasmoid is GPL-3.0; this port carries the same licence.
