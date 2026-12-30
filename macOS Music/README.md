# macOS Music — Rainmeter recreation

Recreation of Jack Faith's **macOS Music 1.4** plasmoid,
`com.jaxparrow07.macoswidgets.music`. REA verified the supplied package inventory
and digest; its shipped QML establishes the four layouts and LRCLIB workflow.
The user's earlier Rainmeter music skin supplies the initial layout/art/SMTC
bridge code. This revision repairs and extends that port rather than discarding
the existing work. Clock-II's glass pipeline is retained and tinted from album art.

## Install / layouts

Requires Rainmeter 4.5+, Windows 10 1809+ or Windows 11, and built-in Windows
PowerShell 5.1/.NET Framework. No API key, browser extension, SDK or extra Rainmeter
plugin is needed. Copy **macOS Music** into Skins, refresh all and load:

| File | Size / appearance |
| --- | --- |
| macOS Music.ini | 200×200 square, full-bleed album art |
| macOS Music - Wide.ini | 320×120 horizontal player |
| macOS Music - Bar.ini | 420×64 compact strip |
| macOS Music - Tall.ini | 220×400 portrait player, recommended for lyrics |

One variant is active in a root config at a time. Right-click for glass, solid
dark/light, lyrics, retry, settings, refresh glass and play/pause. Album colors
can override solid colors, as they do in the original plasmoid. Edit a variant's
CardW/CardH and Layout variables for custom dimensions; refresh afterward.

## YouTube playback

The Linux source uses MPRIS. This port uses Windows **System Media Transport
Controls** (SMTC): the same metadata/control interface used by Windows' media
flyout. Your YouTube browser was identified as **Helium**, so the installed
`@Resources/Settings.inc` uses `PreferredPlayer=Helium`.

Play a music video in Helium. The skin should show its title, channel/artist,
cover, duration and progress. It works while paused too. Previous/next/play/pause
and seek are routed to that selected session and respect its supported controls.
YouTube may disable previous/next outside a playlist; clicking an unavailable
control then does nothing. Clicking the progress bar seeks only when the player
reports seeking support. Long video titles are clipped to the available area.

If using a different browser/player, change PreferredPlayer to its Windows app-id
substring (e.g. Chrome, Edge or Spotify), or leave it blank to follow Windows'
current playing session automatically. A preferred player that is not available
shows Not Playing; it will not silently control a different app. Players must
publish an SMTC session. This cannot add lyrics to non-music/spoken videos.

The bridge uses the session's LastUpdatedTime and playback rate to extrapolate
the position. It reanchors after seeking, track changes, and fresh snapshots,
and holds position while paused. No recording or audio upload is performed.

## Lyrics

Click the **Lyrics** button in Wide/Tall, or right-click → Toggle lyrics in any
layout. Click it again to return. Lyrics are requested only while that view is
open. The worker sends title, artist, album and duration to **LRCLIB**:
https://lrclib.net/docs. If that fails or has no match, it searches **Genius**
using artist/title and reads a matching public lyric page. No app tokens,
cookies, MusicBee plugins or LRCGET installation are required. Responses and
artwork remain cached locally. Set `GeniusFallback=0` to disable that fallback.

The service:

- tries exact metadata, then ranked search with title/artist and duration checks;
- understands YouTube titles such as `Artist - Song (Official Video)`;
- parses LRC with whole seconds, 1/2/3-digit fractions, multiple timestamp tags,
  signed offsets, empty instrumental intervals and sorted timing;
- highlights the active line using playback position plus LyricsOffsetMs;
- lets you click a timed line to seek to it, if the player supports seeking;
- shows plain lyrics as manually scrollable text, without inventing timestamps;
- reports instrumental/no match/network error separately and retries transient
  errors with backoff (5 seconds up to 5 minutes);
- rejects a completed response for a previous track, and schedules the new one;
- caches LRCLIB matches for 7 days, Genius text for 1 day, and not-found results
  for 6 hours. Retry lyrics bypasses that cache.

Scroll over a lyric line to browse. Synced lyrics return to the active line
after about two seconds; plain lyrics stay where you scroll. Five bounded lines
are shown at a time. Synced text uses an opacity distinction for the active line.

LRCLIB is a community service, so availability and exact matching vary by song.
If an upload's metadata is unusual, open Lyrics and player settings and set:

```ini
LyricsArtistOverride=Artist name
LyricsTitleOverride=Song name
```

Save, then choose **Retry lyrics**. Clear these after that track, or they will
continue to override subsequent lookups. Values are read from a local file,
not interpolated into shell commands.

For a local LRC/plain-text file, put it in `@Resources/Lyrics` and set:

```ini
LocalLyricsFile=Lyrics\my-song.lrc
```

An absolute path also works. Save and choose Retry lyrics. A local file takes
priority over LRCLIB. Blank LocalLyricsFile restores online lookup. Local text
is interpreted as UTF-8, or a BOM-marked encoding recognized by .NET.

LRCGET (https://github.com/tranxuanthang/lrcget) and LRCLIBee both use LRCLIB;
they do not add another database. An LRC downloaded with LRCGET can be selected
with LocalLyricsFile. Beenius is a MusicBee plugin; this port instead implements
its own public Genius search/page fallback and does not reuse its embedded app
credential. Genius fallback is plain text only, so scroll it manually. Public
page markup can change or access may be limited; failures remain retryable.

Other settings: LyricsEnabled=0 disables requests; LyricsOffsetMs defaults to
200; LyricsInactiveOpacity is a percentage (default 40). Windows/Rainmeter's
BMP Unicode limit is handled with character references, fixing the earlier
mojibake issue; unsupported emoji are replaced with ?. Each layout sets its own
lyric font size to fit its card.

## Rendering and platform differences

Glass uses wallpaper cropping, blur, refraction, chromatic dispersion and
specular highlights from the prior Clock-II pipeline. The square skin uses
the supplied album artwork with the original dark gradient. Other layouts
use rounded thumbnails and album-derived background colors. Wallpaper refreshes
after movement, on the periodic render check, or via Refresh glass. As before,
the crop assumes cover-fit wallpaper on the primary monitor; mixed-DPI,
spanning and animated wallpapers can differ.

Rainmeter substitutes Windows fonts, clipped titles, immediate artwork swaps
and five lyric slots for Qt's marquee, 3D flip, blurred scrolling and animated
transitions. Transport and seeking are wired to the Windows session. Tests did
not alter your live playback to exercise play/pause or seek commands.

The original package's AudioSpectrum.qml is not instantiated by its layouts;
this port likewise does not add a decorative or microphone-based spectrum.

## Troubleshooting

- **Not Playing:** select the correct PreferredPlayer and start media in it.
- **No matching lyrics:** use a song/music video with identifiable metadata;
  try overrides or a local LRC. A spoken video normally has no song lyrics.
- **Loading/error:** choose Retry lyrics after connectivity recovers.
- **Out of sync:** adjust LyricsOffsetMs; positive values advance highlighting.
- **No artwork on first load:** wait for the next session snapshot. The included
  transparent fallback prevents the missing-image errors in the earlier skin.

Do not start Rainmeter.exe with a skin .ini as its application settings file.
Load skins through Manage Rainmeter or !ActivateConfig. The earlier duplicate
music instance was stopped; the normal Rainmeter instance owns the rebuilt skin.

## License / validation

Upstream metadata declares GPL-3.0; adaptation GPL-3.0-or-later. See LICENSE.txt
and THIRD-PARTY.md. Apple fonts and user caches are excluded. Original QML/GLSL
and SVG source is retained under @Resources/Upstream. Workspace evidence and
tests cover package identity, lyric matching/parser/service states, lyric-view
logic, rendering and Windows media metadata. LRCLIB lyric contents retain their
respective rights and are not included in the distribution ZIP.
