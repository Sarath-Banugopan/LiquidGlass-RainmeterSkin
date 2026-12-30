#requires -version 5
<#
    Now-playing bridge for the macOS Music Rainmeter skin.

    The plasmoid talks to MPRIS; Windows' equivalent is SMTC
    (GlobalSystemMediaTransportControlsSessionManager). Rainmeter's own
    NowPlaying measure only speaks to iTunes/WMP/Winamp/AIMP/CAD, so this
    script is the bridge: it watches the current SMTC session and publishes
    a Lua table the skin loads, then executes transport/seek commands.

    Modes
      -Watch            stay resident, poll, and rewrite Cache\state.lua
      (default)         write one snapshot and exit
      -Action <name>    playpause | play | pause | next | prev | stop
      -SeekTo <sec>     jump to a position (absolute seconds)
      -Dump             print the snapshot as JSON (handy for testing)

    The resident watcher holds a named mutex, so reloading the skin cannot
    stack up copies, and it exits by itself once the skin window is gone.
#>
[CmdletBinding()]
param(
    [switch]$Watch,
    [int]$IntervalMs = 500,
    [string]$Action = '',
    [double]$SeekTo = -1,
    [string]$CacheDir = '',
    [switch]$Dump
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Runtime.WindowsRuntime

$skinRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
if ([string]::IsNullOrWhiteSpace($CacheDir)) { $CacheDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'Cache' }
if (-not (Test-Path -LiteralPath $CacheDir)) { New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null }
$statePath = Join-Path $CacheDir 'state.lua'

# ---------------------------------------------------------------------------
# WinRT plumbing
# ---------------------------------------------------------------------------

[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime] | Out-Null
[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime] | Out-Null
[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackInfo, Windows.Media.Control, ContentType = WindowsRuntime] | Out-Null
[Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime] | Out-Null

$script:AsTaskMethod = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]

function Await($Operation, [Type]$ResultType) {
    $task = $script:AsTaskMethod.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    if(-not $task.Wait(10000)){throw 'Windows media request timed out'}
    return $task.Result
}

function Get-Manager {
    if ($null -eq $script:Manager) {
        $script:Manager = Await ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) `
            ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
    }
    return $script:Manager
}

# Prefer the session that is actually playing; fall back to the "current" one
# (what the media keys would talk to), then to anything at all.
function Get-Session {
    $mgr = Get-Manager
    if ($null -eq $mgr) { return $null }
    $sessions = @($mgr.GetSessions())
    $current = $mgr.GetCurrentSession()
    $settingsPath=Join-Path (Split-Path $PSScriptRoot -Parent) 'Settings.inc'
    $preferred=''
    if(Test-Path -LiteralPath $settingsPath){foreach($line in [IO.File]::ReadAllLines($settingsPath)){if($line -match '^PreferredPlayer=(.*)$'){$preferred=$matches[1].Trim()}}}
    if($preferred){foreach($s in $sessions){if($s.SourceAppUserModelId.IndexOf($preferred,[StringComparison]::OrdinalIgnoreCase) -ge 0){return $s}};return $null}
    if($current -and $current.GetPlaybackInfo().PlaybackStatus.ToString() -eq 'Playing'){return $current}
    foreach ($s in $sessions) {
        if ($s.GetPlaybackInfo().PlaybackStatus.ToString() -eq 'Playing') { return $s }
    }
    if ($null -ne $current) { return $current }
    if ($sessions.Count -gt 0) { return $sessions[0] }
    return $null
}

function Convert-State($status) {
    switch ($status.ToString()) {
        'Playing' { return 'playing' }
        'Paused'  { return 'paused' }
        'Stopped' { return 'stopped' }
        default   { return 'stopped' }
    }
}

# ---------------------------------------------------------------------------
# cover art
# ---------------------------------------------------------------------------

# WinRT stream access needs a small C# helper; it is compiled once into the
# cache using the C# compiler that ships with .NET Framework.
function Ensure-WinRtStreamDll {
    if ('WinRtStream' -as [type]) { return $true }
    $dll = Join-Path $CacheDir 'WinRtStream.dll'
    $src = Join-Path $PSScriptRoot 'WinRtStream.cs'
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path -LiteralPath $csc)) {
        $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
    }
    if (-not (Test-Path -LiteralPath $csc)) { return $false }

    $needBuild = -not (Test-Path -LiteralPath $dll)
    if (-not $needBuild) {
        $needBuild = (Get-Item -LiteralPath $src).LastWriteTimeUtc -gt (Get-Item -LiteralPath $dll).LastWriteTimeUtc
    }

    if ($needBuild) {
        $sysRuntime = [System.Reflection.Assembly]::Load('System.Runtime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a').Location
        $winmd = Join-Path $env:WINDIR 'System32\WinMetadata'
        $args = @(
            '-nologo', '-target:library', "-out:$dll",
            "-r:$(Join-Path $winmd 'Windows.Storage.winmd')",
            "-r:$(Join-Path $winmd 'Windows.Foundation.winmd')",
            "-r:$sysRuntime",
            '-r:System.Runtime.WindowsRuntime.dll',
            $src
        )
        $out = & $csc @args 2>&1
        if (-not (Test-Path -LiteralPath $dll)) { return $false }
    }

    try { Add-Type -Path $dll; return $true } catch { return $false }
}

function Save-Cover($props, [string]$key) {
    if ($null -eq $props -or $null -eq $props.Thumbnail -or [string]::IsNullOrEmpty($key)) { return '' }
    $path = Join-Path $CacheDir ("cover-$key.png")
    if (Test-Path -LiteralPath $path) { return $path }
    if (-not (Ensure-WinRtStreamDll)) { return '' }

    try {
        $stream = Await ($props.Thumbnail.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
        $raw = Join-Path $CacheDir ("cover-$key.raw")
        $saved = [WinRtStream]::SaveAs($stream, $raw, 6000)
        if ([string]::IsNullOrEmpty($saved)) { return '' }

        $ms = New-Object System.IO.MemoryStream
        $rawBytes = [System.IO.File]::ReadAllBytes($raw)
        Remove-Item -LiteralPath $raw -Force -ErrorAction SilentlyContinue
        $ms.Write($rawBytes, 0, $rawBytes.Length)
        $ms.Position = 0
        $bmp = [System.Drawing.Bitmap]::FromStream($ms)
        try {
            $s = [Math]::Max(512.0 / $bmp.Width, 512.0 / $bmp.Height)
            $sw = 512.0 / $s; $sh = 512.0 / $s
            $sx = ($bmp.Width - $sw) / 2.0; $sy = ($bmp.Height - $sh) / 2.0
            $dst = New-Object System.Drawing.Bitmap 512, 512
            try {
                $g = [System.Drawing.Graphics]::FromImage($dst)
                try {
                    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                    $rect = New-Object System.Drawing.Rectangle 0, 0, 512, 512
                    $g.DrawImage($bmp, $rect, [single]$sx, [single]$sy, [single]$sw, [single]$sh,
                        [System.Drawing.GraphicsUnit]::Pixel)
                } finally { $g.Dispose() }
                $dst.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
            } finally { $dst.Dispose() }
        } finally { $bmp.Dispose(); $ms.Dispose() }
        return $path
    } catch { return '' }
}

# Keep one cover file per track and drop the previous one.
function Trim-Covers([string]$keep) {
    Get-ChildItem -LiteralPath $CacheDir -Filter 'cover-*.png' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -ne $keep } |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------------------
# snapshot
# ---------------------------------------------------------------------------

function New-Snapshot {
    $snap = @{
        hasSession = $false; app = ''; title = ''; artist = ''; album = ''
        state = 'none'; position = 0.0; duration = 0.0
        canNext = $false; canPrev = $false; canPlay = $false; canPause = $false; canSeek = $false
        cover = ''; coverKey = ''; titleKey = ''
        tint = '#000000'; tintBottom = '#101010'
        gradTop = '#1a1b1e'; gradBottom = '#0e0f11'
        primary = '#ffffff'; isDark = $true
    }

    $session = Get-Session
    if ($null -eq $session) { return $snap }

    $snap.hasSession = $true
    $snap.app = $session.SourceAppUserModelId

    $info = $session.GetPlaybackInfo()
    $snap.state = Convert-State $info.PlaybackStatus
    if ($null -ne $info.Controls) {
        $snap.canNext  = [bool]$info.Controls.IsNextEnabled
        $snap.canPrev  = [bool]$info.Controls.IsPreviousEnabled
        $snap.canPlay  = [bool]($info.Controls.IsPlayEnabled -or $info.Controls.IsPauseEnabled)
        $snap.canPause = [bool]($info.Controls.IsPauseEnabled -or $info.Controls.IsPlayEnabled)
        $snap.canSeek  = [bool]$info.Controls.IsPlaybackPositionEnabled
    }

    $props = $null
    try {
        $props = Await ($session.TryGetMediaPropertiesAsync()) `
            ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
    } catch { }

    if ($null -ne $props) {
        $snap.title  = [string]$props.Title
        $snap.artist = [string]$props.Artist
        $snap.album  = [string]$props.AlbumTitle
    }

    $timeline = $session.GetTimelineProperties()
    $snap.position = [double]$timeline.Position.TotalSeconds
    $snap.duration = [double]($timeline.EndTime.TotalSeconds-$timeline.StartTime.TotalSeconds)
    $snap.startTime = [double]$timeline.StartTime.TotalSeconds
    if($snap.state -eq 'playing'){
        $elapsed=([DateTimeOffset]::UtcNow-$timeline.LastUpdatedTime).TotalSeconds
        $rate=if($info.PlaybackRate -and [double]$info.PlaybackRate -gt 0){[double]$info.PlaybackRate}else{1.0}
        if($elapsed -ge 0 -and $elapsed -lt 86400){$snap.position+=$elapsed*$rate}
    }
    $snap.position-=$snap.startTime
    if($snap.duration -gt 0){$snap.position=[Math]::Min($snap.duration,$snap.position)}
    if ($snap.duration -lt 0) { $snap.duration = 0 }
    if ($snap.position -lt 0) { $snap.position = 0 }

    # Track identity: what the art and palette are keyed on.
    $snap.titleKey = ('{0}|{1}|{2}' -f $snap.app, $snap.title, $snap.artist)
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($snap.titleKey))
    $snap.coverKey = -join ($bytes[0..5] | ForEach-Object { $_.ToString('x2') })

    $cover = Save-Cover $props $snap.coverKey
    $snap.cover = $cover
    if ($cover -ne '') {
        if (-not ('ImageTools' -as [type])) {
            Add-Type -Path (Join-Path $PSScriptRoot 'ImageTools.cs') -ReferencedAssemblies 'System.Drawing'
        }
        $parts = ([ImageTools]::Sample($cover)) -split '\|'
        if ($parts.Count -ge 5) {
            $snap.tint = $parts[0]
            # The plasmoid paints solid mode with a top->bottom gradient from the
            # dominant/secondary buckets; derive a darker bottom for the tint.
            $snap.gradTop = $parts[1]
            $snap.gradBottom = $parts[2]
            $snap.tintBottom = $parts[2]
            $snap.primary = $parts[3]
            $snap.isDark = ($parts[4] -eq '1')
        }
    }
    return $snap
}

# ---------------------------------------------------------------------------
# state file (Lua table: the skin's Lua reads it directly)
# ---------------------------------------------------------------------------

function Esc([string]$s) {
    if ($null -eq $s) { return '' }
    $s = $s.Replace('\', '\\').Replace('"', '\"')
    $s = $s -replace "`r", ''
    $s = $s -replace "`n", '\n'
    $s = $s -replace '[\x00-\x1f]', ''
    return $s
}

function ConvertTo-LuaBool($b) { if ($b) { return 'true' } else { return 'false' } }
function ConvertTo-LuaNum($n) {
    return ([double]$n).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
}

$script:Seq = 0

function Write-State($snap) {
    $script:Seq++
    $snap.lyricsKey=('{0}|{1}|{2}|{3}' -f $snap.artist,$snap.title,$snap.album,[Math]::Floor([double]$snap.duration+0.5))
    $snap.at=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $jsonPath=Join-Path $CacheDir 'state.json'
    $jsonTemp=$jsonPath+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    [IO.File]::WriteAllText($jsonTemp,($snap|ConvertTo-Json -Depth 5 -Compress),(New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $jsonTemp -Destination $jsonPath -Force
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('-- generated by NowPlaying.ps1; safe to delete')
    [void]$sb.AppendLine('return {')
    [void]$sb.AppendLine(('  seq = {0},' -f $script:Seq))
    [void]$sb.AppendLine(('  at = {0},' -f ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())))
    [void]$sb.AppendLine(('  hasSession = {0},' -f (ConvertTo-LuaBool $snap.hasSession)))
    [void]$sb.AppendLine(('  app = "{0}",' -f (Esc $snap.app)))
    [void]$sb.AppendLine(('  title = "{0}",' -f (Esc $snap.title)))
    [void]$sb.AppendLine(('  artist = "{0}",' -f (Esc $snap.artist)))
    [void]$sb.AppendLine(('  album = "{0}",' -f (Esc $snap.album)))
    [void]$sb.AppendLine(('  lyricsKey = "{0}",' -f (Esc $snap.lyricsKey)))
    [void]$sb.AppendLine(('  state = "{0}",' -f $snap.state))
    [void]$sb.AppendLine(('  position = {0},' -f (ConvertTo-LuaNum $snap.position)))
    [void]$sb.AppendLine(('  duration = {0},' -f (ConvertTo-LuaNum $snap.duration)))
    [void]$sb.AppendLine(('  canNext = {0}, canPrev = {1}, canPlay = {2}, canPause = {3}, canSeek = {4},' -f `
        (ConvertTo-LuaBool $snap.canNext), (ConvertTo-LuaBool $snap.canPrev), (ConvertTo-LuaBool $snap.canPlay), `
        (ConvertTo-LuaBool $snap.canPause), (ConvertTo-LuaBool $snap.canSeek)))
    [void]$sb.AppendLine(('  cover = "{0}",' -f (Esc $snap.cover)))
    [void]$sb.AppendLine(('  coverKey = "{0}",' -f $snap.coverKey))
    [void]$sb.AppendLine(('  tint = "{0}",' -f $snap.tint))
    [void]$sb.AppendLine(('  tintBottom = "{0}",' -f $snap.tintBottom))
    [void]$sb.AppendLine(('  gradTop = "{0}",' -f $snap.gradTop))
    [void]$sb.AppendLine(('  gradBottom = "{0}",' -f $snap.gradBottom))
    [void]$sb.AppendLine(('  primary = "{0}",' -f $snap.primary))
    [void]$sb.AppendLine(('  isDark = {0},' -f (ConvertTo-LuaBool $snap.isDark)))
    [void]$sb.AppendLine('}')

    $tmp = "$statePath.tmp"
    [System.IO.File]::WriteAllText($tmp, $sb.ToString(), (New-Object System.Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $statePath -Force
}

# ---------------------------------------------------------------------------
# commands
# ---------------------------------------------------------------------------

function Invoke-Action([string]$name) {
    $session = Get-Session
    if ($null -eq $session) { return $false }
    switch ($name.ToLower()) {
        'playpause' { return (Await ($session.TryTogglePlayPauseAsync()) ([bool])) }
        'play'      { return (Await ($session.TryPlayAsync()) ([bool])) }
        'pause'     { return (Await ($session.TryPauseAsync()) ([bool])) }
        'next'      { return (Await ($session.TrySkipNextAsync()) ([bool])) }
        'prev'      { return (Await ($session.TrySkipPreviousAsync()) ([bool])) }
        'stop'      { return (Await ($session.TryStopAsync()) ([bool])) }
        default     { return $false }
    }
}

# ---------------------------------------------------------------------------
# window liveness (the watcher should not outlive the skin)
# ---------------------------------------------------------------------------

function Test-SkinAlive {
    if (-not ('ReaMusicWindow' -as [type])) {
        Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;

public static class ReaMusicWindow
{
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);

    public static bool Exists(string folder)
    {
        bool found = false;
        EnumWindows((h, l) =>
        {
            if (!IsWindowVisible(h)) return true;
            var cls = new StringBuilder(64); GetClassName(h, cls, 64);
            if (cls.ToString() != "RainmeterMeterWindow") return true;
            var txt = new StringBuilder(1024); GetWindowText(h, txt, 1024);
            if (txt.ToString().StartsWith(folder, StringComparison.OrdinalIgnoreCase)) { found = true; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
"@
    }
    return [ReaMusicWindow]::Exists((Join-Path $skinRoot ''))
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------

if ($Action -ne '') {
    $ok = Invoke-Action $Action
    if (-not $Quiet) { Write-Output ("{0}: {1}" -f $Action, $ok) }
    exit 0
}

if ($SeekTo -ge 0) {
    $session = Get-Session
    if ($null -eq $session) { exit 0 }
    $timeline=$session.GetTimelineProperties()
    $SeekTo=[Math]::Max(0,[Math]::Min($SeekTo,($timeline.EndTime.TotalSeconds-$timeline.StartTime.TotalSeconds)))
    $ticks = [long]([Math]::Round(($SeekTo+$timeline.StartTime.TotalSeconds) * 10000000))
    $ok = Await ($session.TryChangePlaybackPositionAsync($ticks)) ([bool])
    Write-Output ("seek {0}s: {1}" -f [Math]::Round($SeekTo, 2), $ok)
    exit 0
}

if (-not $Watch) {
    $snap = New-Snapshot
    Write-State $snap
    if ($Dump) { $snap | ConvertTo-Json -Compress }
    else { Write-Output ("{0} - {1} [{2}] {3}/{4}s" -f $snap.title, $snap.artist, $snap.state, [Math]::Round($snap.position, 1), [Math]::Round($snap.duration, 1)) }
    exit 0
}

# resident mode: one watcher per desktop, dies with the skin
$mutex = New-Object System.Threading.Mutex($false, 'Local\macOSMusicWatcher')
$owns = $false
try { $owns = $mutex.WaitOne(0, $false) } catch [Threading.AbandonedMutexException] { $owns = $true } catch { $owns = $false }
if (-not $owns) { exit 0 }

$lastSignature = ''
$lastWrite = [DateTime]::MinValue
$lastPosition = -1.0
$deadTicks = 0
$tick = 0

try {
    while ($true) {
        try{$snap = New-Snapshot}catch{
            $script:Manager=$null
            Start-Sleep -Milliseconds 1500
            continue
        }

        # Write when something visible changed, when the position moved on, or
        # at least every 2s so a stalled poll still refreshes the clock.
        $signature = '{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}|{8}|{9}' -f `
            $snap.hasSession, $snap.app, $snap.title, $snap.artist, $snap.album, $snap.state, `
            $snap.coverKey, $snap.duration, $snap.canNext, $snap.canSeek
        $positionMoved = [Math]::Abs($snap.position - $lastPosition) -ge 0.35
        $stale = ([DateTime]::UtcNow - $lastWrite).TotalSeconds -ge 2.0

        if ($signature -ne $lastSignature -or $positionMoved -or $stale) {
            Write-State $snap
            $lastSignature = $signature
            $lastPosition = $snap.position
            $lastWrite = [DateTime]::UtcNow
            Trim-Covers $snap.cover
        }

        $tick++
        if ($tick % 24 -eq 0) {
            if (Test-SkinAlive) { $deadTicks = 0 } else { $deadTicks++ }
            if ($deadTicks -ge 3) { break }
        }

        Start-Sleep -Milliseconds $IntervalMs
    }
} finally {
    if ($owns) { try { $mutex.ReleaseMutex() } catch { } }
    $mutex.Dispose()
}
