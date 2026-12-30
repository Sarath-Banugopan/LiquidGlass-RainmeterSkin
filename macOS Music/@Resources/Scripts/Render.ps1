#requires -version 5
<#
    Renders the card assets for the macOS Music skin.

    Two products, both cached by a content hash so Rainmeter (which caches
    images by file name) always loads a fresh file:

      card  - glass-<hash>.png : the plasmoid's liquid-glass shader ported to
              C# (GlassGen.cs), tinted with the current album's sampled colour.
      art   - art-<hash>.png   : album art, cover-fit and masked. Square layout
              gets a full-bleed squircle card with the black gradient baked in;
              every other layout gets a rounded thumbnail.

    Layout geometry comes from the skin's Lua (one source of truth), so this
    script only deals with pixels. It ends by pointing the meters at the new
    files through !SetVariable, because a changed file name is what makes
    Rainmeter reload the texture.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ConfigId,
    [string]$ConfigFile = '',
    [double]$SkinX = -1,
    [double]$SkinY = -1,
    [int]$W = 0,
    [int]$H = 0,
    [ValidateSet('glass', 'solid')][string]$Style = 'glass',
    [ValidateSet('dark', 'light')][string]$Appearance = 'dark',
    [ValidateSet('card', 'thumb', 'none')][string]$ArtMode = 'thumb',
    [int]$ArtW = 0,
    [int]$ArtH = 0,
    [double]$ArtRadius = 12,
    [double]$CornerRadius = 100,
    [double]$Roundness = 7.5,
    [double]$RefractThickness = 35,
    [double]$RefractIOR = 1.7,
    [double]$RefractScale = 65,
    [double]$ChromaPct = 30,
    [double]$TintPct = 10,
    [double]$SpecPct = 70,
    [double]$BlurRadius = 6,
    [switch]$Lyrics,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
# The skin stores these as percentages, the way the plasmoid config does.
$ChromaStrength = $ChromaPct / 100.0
$TintAlpha = $TintPct / 100.0
$SpecStrength = $SpecPct / 100.0
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

$skinRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$resources = Join-Path $skinRoot '@Resources'
$imagesDir = Join-Path $resources 'Images'
$cacheDir = Join-Path $resources 'Cache'
if (-not (Test-Path -LiteralPath $imagesDir)) { New-Item -ItemType Directory -Force -Path $imagesDir | Out-Null }
if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null }

# ---------------------------------------------------------------------------
# album state (written by NowPlaying.ps1)
# ---------------------------------------------------------------------------

$state=@{}
$statePath=Join-Path $cacheDir 'state.json'
if(Test-Path -LiteralPath $statePath){
    try{$snapshot=[IO.File]::ReadAllText($statePath)|ConvertFrom-Json;foreach($property in $snapshot.PSObject.Properties){$state[$property.Name]=$property.Value}}catch{}
}
$cover = [string]$state['cover']
$hasArt = $cover -ne '' -and (Test-Path -LiteralPath $cover)

# ---------------------------------------------------------------------------
# window rect (fallback when the caller did not pass geometry)
# ---------------------------------------------------------------------------

if (-not ('ReaMusicWindowRect' -as [type])) {
    Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;

public static class ReaMusicWindowRect
{
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }

    public static int[] Find(string fileName)
    {
        int[] found = null;
        EnumWindows((h, l) =>
        {
            if (!IsWindowVisible(h)) return true;
            var cls = new StringBuilder(64); GetClassName(h, cls, 64);
            if (cls.ToString() != "RainmeterMeterWindow") return true;
            var txt = new StringBuilder(1024); GetWindowText(h, txt, 1024);
            // Rainmeter titles a skin window with the config's full path, so
            // match on the file name: that works wherever the skin is installed.
            if (fileName.Length == 0 || !txt.ToString().EndsWith(fileName, StringComparison.OrdinalIgnoreCase)) return true;
            RECT r; GetWindowRect(h, out r);
            found = new int[] { r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top };
            return false;
        }, IntPtr.Zero);
        return found;
    }
}
"@
}

# Locate the skin window so the wallpaper is sampled where the card actually
# sits. Rainmeter has no built-in for a skin's screen position.
$rect = [ReaMusicWindowRect]::Find($ConfigFile)
if ($null -ne $rect) {
    # The card meter sits at 0,0, so the window's top-left is the card's.
    $SkinX = $rect[0]
    $SkinY = $rect[1]
    if ($W -le 0) { $W = $rect[2] }
    if ($H -le 0) { $H = $rect[3] }
}
if ($W -le 0) { $W = 200 }
if ($H -le 0) { $H = 200 }
if ($SkinX -lt 0) { $SkinX = 0 }
if ($SkinY -lt 0) { $SkinY = 0 }

# ---------------------------------------------------------------------------
# wallpaper
# ---------------------------------------------------------------------------

$wallpaper = ''
try { $wallpaper = (Get-ItemProperty 'HKCU:\Control Panel\Desktop' -Name Wallpaper -ErrorAction Stop).Wallpaper } catch { }
if ([string]::IsNullOrWhiteSpace($wallpaper) -or -not (Test-Path -LiteralPath $wallpaper)) {
    $fallback = Join-Path $env:APPDATA 'Microsoft\Windows\Themes\TranscodedWallpaper'
    $wallpaper = if (Test-Path -LiteralPath $fallback) { $fallback } else { '' }
}
$wallpaperStamp = ''
if ($wallpaper -ne '') {
    $info = Get-Item -LiteralPath $wallpaper -ErrorAction SilentlyContinue
    if ($info) { $wallpaperStamp = '{0}|{1}' -f $info.FullName, $info.LastWriteTimeUtc.Ticks }
}

# ---------------------------------------------------------------------------
# tint colours (main.qml / MacOSColors.qml)
# ---------------------------------------------------------------------------

$glassTint = if ($Appearance -eq 'light') { '#ffffff' } else { '#000000' }
$solidBg = if ($Appearance -eq 'light') { '#ffffff' } else { '#1a1b1e' }

$tint = $glassTint
$tintBottom = ''
$alpha = $TintAlpha

if ($Style -eq 'solid') {
    if ($hasArt -and $state['gradTop']) {
        $tint = $state['gradTop']
        $tintBottom = $state['gradBottom']
    } else {
        $tint = $solidBg
        $tintBottom = ''
    }
    $alpha = 1.0
} elseif ($hasArt -and $state['tint']) {
    $tint = $state['tint']
    $tintBottom = $state['tintBottom']
    $alpha = [Math]::Max($TintAlpha, 0.15)
}

$overlayColor = ''
$overlayAlpha = 0.0
if ($Lyrics) {
    $overlayColor = if ($state['gradBottom']) { $state['gradBottom'] } else { '#0e0f11' }
    $overlayAlpha = 0.55
}

# ---------------------------------------------------------------------------
# signatures + file names
# ---------------------------------------------------------------------------

function New-Hash([string]$text) {
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($text))
    return (-join ($bytes[0..6] | ForEach-Object { $_.ToString('x2') }))
}

$glassSignature = '{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}|{8}|{9}|{10}|{11}|{12}|{13}|{14}|{15}' -f `
    $wallpaperStamp, $SkinX, $SkinY, $W, $H, $Style, $tint, $tintBottom, $alpha, `
    $CornerRadius, $Roundness, $RefractThickness, $RefractIOR, $RefractScale, $ChromaStrength, $SpecStrength
$glassSignature += ('|{0}|{1}|{2}|{3}|{4}' -f $BlurRadius, $Lyrics, $overlayColor, $overlayAlpha, $Appearance)
# Files are namespaced per config: several layouts can be loaded at once and
# each must keep its own renders (cleanup below is scoped the same way).
# #CURRENTCONFIG# is the skin folder, not the config, so it cannot be used
# here; the skin passes its own ConfigId instead.
$configSlug = ($ConfigId -replace '[^A-Za-z0-9]+', '-').Trim('-')
if ($configSlug -eq '') { $configSlug = 'default' }
$glassHash = New-Hash $glassSignature
$glassFile = Join-Path $imagesDir ("glass-$configSlug-$glassHash.png")

$artFile = ''
if ($ArtMode -ne 'none' -and $hasArt -and $ArtW -gt 0 -and $ArtH -gt 0) {
    $coverInfo = Get-Item -LiteralPath $cover -ErrorAction SilentlyContinue
    $coverStamp = if ($coverInfo) { '{0}|{1}' -f $coverInfo.Length, $coverInfo.LastWriteTimeUtc.Ticks } else { $cover }
    $artSignature = '{0}|{1}|{2}|{3}|{4}|{5}|{6}' -f $coverStamp, $ArtMode, $ArtW, $ArtH, $ArtRadius, $Roundness, $W
    $artHash = New-Hash $artSignature
    $artFile = Join-Path $imagesDir ("art-$configSlug-$artHash.png")
}

# ---------------------------------------------------------------------------
# render
# ---------------------------------------------------------------------------

if (-not ('GlassGen' -as [type])) {
    Add-Type -TypeDefinition (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'GlassGen.cs')) `
        -ReferencedAssemblies 'System.Drawing'
}
if (-not ('ImageTools' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'ImageTools.cs') -ReferencedAssemblies 'System.Drawing'
}

$didWork = $false

if ($Force -or -not (Test-Path -LiteralPath $glassFile)) {
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $tmp = [System.IO.Path]::ChangeExtension($glassFile, '.tmp.png')
    [GlassGen]::Render(
        $wallpaper, $screen.Width, $screen.Height, $SkinX, $SkinY,
        $W, $H, $CornerRadius, $Roundness, $RefractThickness, $RefractIOR,
        $RefractScale, $ChromaStrength,
        $tint, $tintBottom, $alpha, $SpecStrength,
        $BlurRadius, ($Style -eq 'solid'),
        $overlayColor, $overlayAlpha,
        $tmp)
    Move-Item -LiteralPath $tmp -Destination $glassFile -Force
    $didWork = $true
}

if ($artFile -ne '' -and ($Force -or -not (Test-Path -LiteralPath $artFile))) {
    if ($ArtMode -eq 'card') {
        # Square layout: full-bleed art under the layout's black gradient.
        $stops = '0:0.35,0.35:0.45,0.85:0.90,1:0.97'
        [ImageTools]::PrepareArt($cover, $artFile, $W, $H, $ArtRadius, $Roundness, 'card', $stops) | Out-Null
    } else {
        [ImageTools]::PrepareArt($cover, $artFile, $ArtW, $ArtH, $ArtRadius, 2.0, 'thumb', '') | Out-Null
    }
    $didWork = $true
}

# Keep one render per kind and per config; older hashes would pile up
# otherwise. The slug is compared exactly: a plain "-Filter" glob also matches
# another layout's files (the slug "macOS-Music" is a prefix of
# "macOS-Music-macOS-Music-Wide-ini") and would delete them.
function Remove-StaleRenders([string]$kind, [string]$slug, [string]$keep) {
    $pattern = '^' + [regex]::Escape($kind) + '-(.+)-([0-9a-f]{14})$'
    Get-ChildItem -LiteralPath $imagesDir -Filter "$kind-*.png" -ErrorAction SilentlyContinue |
        Where-Object {
            $_.BaseName -match $pattern -and $Matches[1] -eq $slug -and $_.FullName -ne $keep
        } |
        Remove-Item -Force -ErrorAction SilentlyContinue
}
Remove-StaleRenders 'glass' $configSlug $glassFile
Remove-StaleRenders 'art' $configSlug $artFile

# ---------------------------------------------------------------------------
# point the meters at the renders
# ---------------------------------------------------------------------------

$rainmeter = Join-Path $env:ProgramFiles 'Rainmeter\Rainmeter.exe'
if (Test-Path -LiteralPath $rainmeter) {
    # Hand the results back to the skin. A bang cannot be targeted at one
    # config reliably (#CURRENTCONFIG# is the skin folder), so the paths are
    # written to a per-config file that Music.lua picks up instead.
    $resultPath = Join-Path $cacheDir ("render-$configSlug.lua")
    $result = @(
        'return {',
        ('  glass = "{0}",' -f ($glassFile -replace '\\', '\\')),
        ('  art = "{0}",' -f ($artFile -replace '\\', '\\')),
        ('  hasArt = {0},' -f ([int]$hasArt)),
        '}'
    ) -join "`r`n"
    # Rainmeter's Lua cannot load a file that starts with a UTF-8 BOM, so the
    # result is written as plain UTF-8 bytes instead.
    [System.IO.File]::WriteAllText($resultPath, $result, (New-Object System.Text.UTF8Encoding($false)))
}

# Trail of what was rendered and from which inputs; debug.txt covers the
# layout, this covers the pixels.
$logLine = '{0:o} cfg=[{1}] {2}x{3} @{4},{5} {6}/{7} art={8} {9}x{10} -> {11}' -f `
    (Get-Date), $ConfigId, $W, $H, $SkinX, $SkinY, $Style, $Appearance, $ArtMode, $ArtW, $ArtH, (Split-Path -Leaf $glassFile)
Add-Content -LiteralPath (Join-Path $cacheDir 'render.log') -Value $logLine

Write-Output ("render: {0}x{1} {2}/{3} art={4} glass={5}" -f $W, $H, $Style, $Appearance, $(if ($artFile) { $artFile } else { 'none' }), $glassFile)
