#requires -version 5
<#
    Renders the liquid-glass card for the Rainmeter skin.

    The shader pipeline is a C# port of the plasmoid's GLSL (GlassGen.cs,
    compiled at runtime with Add-Type so the skin needs nothing installed).

    The skin's screen position is read from its own Rainmeter window, so the
    crop always matches where the skin actually sits. Results are cached: if
    neither the position, the size, the settings nor the wallpaper changed,
    the script exits without re-rendering.

    Manual use:
      powershell -ExecutionPolicy Bypass -File Glass.ps1
      powershell -ExecutionPolicy Bypass -File Glass.ps1 -Force -SkinX 100 -SkinY 200
#>
[CmdletBinding()]
param(
    [double]$SkinX = -1,
    [double]$SkinY = -1,
    [int]$Size = 200,
    [double]$CornerRadius = 100,
    [double]$Roundness = 7.5,
    [double]$RefractThickness = 35,
    [double]$RefractIOR = 1.7,
    [double]$RefractScale = 65,
    [double]$ChromaStrength = 0.30,
    [double]$TintAlpha = 0.10,
    [double]$SpecStrength = 0.70,
    [double]$BlurRadius = 6,
    [ValidateSet('glass', 'solid')][string]$Style = 'glass',
    [string]$SolidColor = '#1A1B1E',
    [string]$Out = '',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

$skinRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$resources = Join-Path $skinRoot '@Resources'
$imagesDir = Join-Path $resources 'Images'
if ([string]::IsNullOrWhiteSpace($Out)) { $Out = '' }

# --- locate the skin window (class RainmeterMeterWindow, title = full ini path) ---
if (-not ('ReaSkinWindow' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class ReaSkinWindow
{
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }

    public static string[] FindIniTitles(string folder)
    {
        var list = new System.Collections.Generic.List<string>();
        EnumWindows((h, l) =>
        {
            if (!IsWindowVisible(h)) return true;
            var cls = new StringBuilder(64); GetClassName(h, cls, 64);
            if (cls.ToString() != "RainmeterMeterWindow") return true;
            var txt = new StringBuilder(1024); GetWindowText(h, txt, 1024);
            if (txt.ToString().StartsWith(folder, StringComparison.OrdinalIgnoreCase)) list.Add(txt.ToString());
            return true;
        }, IntPtr.Zero);
        return list.ToArray();
    }

    public static int[] RectForTitle(string title)
    {
        int[] found = null;
        EnumWindows((h, l) =>
        {
            var txt = new StringBuilder(1024); GetWindowText(h, txt, 1024);
            if (!string.Equals(txt.ToString(), title, StringComparison.OrdinalIgnoreCase)) return true;
            RECT r; GetWindowRect(h, out r);
            found = new int[] { r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top };
            return false;
        }, IntPtr.Zero);
        return found;
    }
}
"@
}

$titles = [ReaSkinWindow]::FindIniTitles((Join-Path $skinRoot ''))
$rect = $null
$windowTitle = $null
if ($titles.Count -gt 0) {
    $preferred = $titles | Where-Object { $_ -like '*macOS Clock II.ini' } | Select-Object -First 1
    if (-not $preferred) { $preferred = $titles[0] }
    $windowTitle = $preferred
    $rect = [ReaSkinWindow]::RectForTitle($preferred)
}
if ($null -ne $rect) {
    if ($SkinX -lt 0) { $SkinX = $rect[0] }
    if ($SkinY -lt 0) { $SkinY = $rect[1] }
} else {
    if ($SkinX -lt 0) { $SkinX = 0 }
    if ($SkinY -lt 0) { $SkinY = 0 }
}

# --- wallpaper ---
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

$signature = '{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}|{8}|{9}|{10}|{11}|{12}|{13}|{14}' -f `
    $wallpaperStamp, $SkinX, $SkinY, $Size, $CornerRadius, $Roundness, $RefractThickness, `
    $RefractIOR, $RefractScale, $ChromaStrength, $TintAlpha, $SpecStrength, $BlurRadius, $Style, $SolidColor

# Rainmeter caches images by file name, so every distinct render gets its own
# name. The hash makes a re-render after a move/wallpaper/settings change land
# in a new file that the meter will actually load.
$sha = [System.Security.Cryptography.SHA1]::Create()
$hashBytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($signature))
$hash = -join ($hashBytes[0..5] | ForEach-Object { $_.ToString('x2') })
if ([string]::IsNullOrWhiteSpace($Out)) { $Out = Join-Path $imagesDir ("glass-$hash.png") }

if (-not (Test-Path -LiteralPath $Out) -or $Force) {
    $source = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'GlassGen.cs')
    if (-not ('GlassGen' -as [type])) {
        Add-Type -TypeDefinition $source -ReferencedAssemblies 'System.Drawing'
    }

    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $tmp = [System.IO.Path]::ChangeExtension($Out, '.tmp.png')

[GlassGen]::Render(
    $wallpaper,
    $screen.Width,
    $screen.Height,
    $SkinX,
    $SkinY,
    $Size,
    $Size,
    $CornerRadius,
    $Roundness,
    $RefractThickness,
    $RefractIOR,
    $RefractScale,
    $ChromaStrength,
    $TintAlpha,
    $SpecStrength,
    $BlurRadius,
    ($Style -eq 'solid'),
    $SolidColor,
    $tmp
)

    Move-Item -LiteralPath $tmp -Destination $Out -Force

    # Drop renders for other positions / wallpapers.
    Get-ChildItem -LiteralPath $imagesDir -Filter 'glass-*.png' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -ne $Out } |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

# Point the meter at the render. A new file name is what makes Rainmeter
# actually reload the texture; the same name is a harmless no-op.
if ($windowTitle) {
    # Rainmeter's command line resolves a config by folder name; the glass skin
    # is the folder's default ini ("<folder>\<folder>.ini").
    $config = Split-Path $skinRoot -Leaf
    $rainmeter = Join-Path $env:ProgramFiles 'Rainmeter\Rainmeter.exe'
    if (Test-Path -LiteralPath $rainmeter) {
        & $rainmeter '!SetOption' 'MeterCard' 'ImageName' $Out $config | Out-Null
        & $rainmeter '!UpdateMeter' 'MeterCard' $config | Out-Null
        & $rainmeter '!Redraw' $config | Out-Null
    }
}

Write-Output ("glass: {0} {1}x{1} at ({2},{3}) style={4}" -f $Out, $Size, $SkinX, $SkinY, $Style)
