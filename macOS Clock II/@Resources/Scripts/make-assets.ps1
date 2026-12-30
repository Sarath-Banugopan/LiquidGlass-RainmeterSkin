# Generates the clock's vector artwork (plate, tick ring, hands, hinge) as
# anti-aliased PNGs, using the exact geometry from the plasmoid's main.qml
# Canvas code at its 200px default size.
#
#   powershell -ExecutionPolicy Bypass -File make-assets.ps1
#
# Re-run only if you change ClockSize or the geometry below. Emits the white
# (glass / dark) palette and the dark-on-light palette used by Solid Light.
[CmdletBinding()]
param([int]$Size = 200)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$images = Join-Path (Split-Path $PSScriptRoot -Parent) 'Images'
if (-not (Test-Path -LiteralPath $images)) { New-Item -ItemType Directory -Force -Path $images | Out-Null }

$SS = 4  # supersample factor for anti-aliasing

function New-Canvas([int]$w, [int]$h) {
    $bmp = New-Object System.Drawing.Bitmap ($w * $SS), ($h * $SS), ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceOver
    $g.Clear([System.Drawing.Color]::Transparent)
    return @{ Bmp = $bmp; G = $g }
}

function Save-Downscaled($canvas, [int]$w, [int]$h, [string]$path) {
    $canvas.G.Dispose()
    $small = New-Object System.Drawing.Bitmap $w, $h, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g2 = [System.Drawing.Graphics]::FromImage($small)
    $g2.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
    $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g2.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g2.DrawImage($canvas.Bmp, (New-Object System.Drawing.Rectangle 0, 0, $w, $h))
    $g2.Dispose()
    $small.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $small.Dispose()
    $canvas.Bmp.Dispose()
    Write-Output "wrote $path (${w}x$h)"
}

$scale = $Size / 200.0
$face = $Size * 0.84                                   # 168 at 200px
$r = ($face / 2.0)                                     # 84
$tickW = $r * 0.020
$tickLen = $r * 0.09
$outerR = $r - $tickW * 2                              # 80.64
$lineW = ($r * 0.0336) * 0.9 * 1.15 * 1.35             # 3.944
$minuteLen = ($outerR + ($outerR - $tickLen)) / 2.0
$hourLen = $minuteLen * 0.65
$lineLen = $hourLen * 0.40 * 0.90 * 1.10               # 19.784
$hw = $lineW / 2.0

# ---------- plate discs ----------
function New-Plate([string]$name, [int]$a, [int]$cr, [int]$cg, [int]$cb) {
    $c = New-Canvas $face $face
    $b = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($a, $cr, $cg, $cb))
    $c.G.FillEllipse($b, 0, 0, [float]($face * $SS), [float]($face * $SS))
    $b.Dispose()
    Save-Downscaled $c ([int]$face) ([int]$face) (Join-Path $images $name)
}

New-Plate 'plate.png' 51 255 255 255                   # glass: white @ 20%
New-Plate 'plate-solid-dark.png' 255 0x34 0x34 0x36    # solid dark: #343436
New-Plate 'plate-solid-light.png' 255 0xFF 0xFF 0xFF   # solid light: #ffffff

# ---------- tick ring: 12 pill-shaped hour lines ----------
function New-Ticks([string]$name, [int]$a, [int]$cr, [int]$cg, [int]$cb) {
    $ticks = New-Canvas $face $face
    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($a, $cr, $cg, $cb))
    $tcx = $face / 2.0 * $SS
    $tcy = $face / 2.0 * $SS
    for ($i = 0; $i -lt 12; $i++) {
        $ticks.G.ResetTransform()
        $ticks.G.TranslateTransform([float]$tcx, [float]$tcy)
        $ticks.G.RotateTransform([float]($i * 30))
        $p = New-Object System.Drawing.Drawing2D.GraphicsPath
        $x0 = -$hw; $y0 = -$outerR; $w = $lineW; $h = $lineLen; $rad = $hw
        $p.AddArc([float](($x0 + $rad) * $SS), [float](($y0 + $rad) * $SS), [float]($rad * 2 * $SS), [float]($rad * 2 * $SS), 180, 90)
        $p.AddArc([float](($x0 + $w - $rad) * $SS), [float](($y0 + $rad) * $SS), [float]($rad * 2 * $SS), [float]($rad * 2 * $SS), 270, 90)
        $p.AddArc([float](($x0 + $w - $rad) * $SS), [float](($y0 + $h - $rad) * $SS), [float]($rad * 2 * $SS), [float]($rad * 2 * $SS), 0, 90)
        $p.AddArc([float](($x0 + $rad) * $SS), [float](($y0 + $h - $rad) * $SS), [float]($rad * 2 * $SS), [float]($rad * 2 * $SS), 90, 90)
        $p.CloseFigure()
        $ticks.G.FillPath($brush, $p)
        $p.Dispose()
    }
    $ticks.G.ResetTransform()
    $brush.Dispose()
    Save-Downscaled $ticks ([int]$face) ([int]$face) (Join-Path $images $name)
}

New-Ticks 'ticks.png' 191 255 255 255
New-Ticks 'ticks-dark.png' 191 0x1A 0x1B 0x1E

# ---------- hands ----------
function New-Hand([string]$name, [double]$totalLen, [double]$stemW, [double]$pillW, [double]$stemEnd, [int]$a, [int]$cr, [int]$cg, [int]$cb) {
    $half = [int][Math]::Ceiling($totalLen + 2)
    $canvas = New-Canvas ($half * 2) ($half * 2)
    $g = $canvas.G
    $g.TranslateTransform([float]($half * $SS), [float]($half * $SS))
    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($a, $cr, $cg, $cb))

    $g.FillRectangle($brush, [float](-$stemW / 2 * $SS), [float](-$stemEnd * $SS), [float]($stemW * $SS), [float]($stemEnd * $SS))

    $pr = $pillW / 2.0
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $topY = (-$totalLen + $pr) * $SS
    $botY = (-$stemEnd - $pr) * $SS
    $p.AddArc([float](-$pr * $SS), [float]$topY, [float]($pr * 2 * $SS), [float]($pr * 2 * $SS), 180, 180)
    $p.AddArc([float](-$pr * $SS), [float]$botY, [float]($pr * 2 * $SS), [float]($pr * 2 * $SS), 0, 180)
    $p.CloseFigure()
    $g.FillPath($brush, $p)
    $p.Dispose()
    $brush.Dispose()
    $g.ResetTransform()
    Save-Downscaled $canvas ($half * 2) ($half * 2) (Join-Path $images $name)
}

New-Hand 'hour.png' $hourLen ($r * 0.0336) ($r * 0.065) ($r * 0.15) 235 255 255 255
New-Hand 'minute.png' $minuteLen ($r * 0.0336) ($r * 0.065) ($r * 0.15) 235 255 255 255
New-Hand 'hour-dark.png' $hourLen ($r * 0.0336) ($r * 0.065) ($r * 0.15) 255 0x1A 0x1B 0x1E
New-Hand 'minute-dark.png' $minuteLen ($r * 0.0336) ($r * 0.065) ($r * 0.15) 255 0x1A 0x1B 0x1E

# ---------- second hand: plain rect, orange, reaches the tick outer edge ----------
$secLen = $outerR
$secTail = $r * 0.15
$secHalfW = $r * 0.007 * 1.3
$secHalf = [int][Math]::Ceiling($secLen + 2)
$sec = New-Canvas ($secHalf * 2) ($secHalf * 2)
$sec.G.TranslateTransform([float]($secHalf * $SS), [float]($secHalf * $SS))
$secBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 0xF6, 0xA0, 0x29))
$sec.G.FillRectangle($secBrush, [float](-$secHalfW * $SS), [float](-$secLen * $SS), [float]($secHalfW * 2 * $SS), [float](($secLen + $secTail) * $SS))
$secBrush.Dispose()
$sec.G.ResetTransform()
Save-Downscaled $sec ($secHalf * 2) ($secHalf * 2) (Join-Path $images 'second.png')

# ---------- pivot disc + hinge dot ----------
function New-Dot([string]$name, [double]$radius, [int]$a, [int]$cr, [int]$cg, [int]$cb) {
    $c = New-Canvas 12 12
    $b = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($a, $cr, $cg, $cb))
    $c.G.FillEllipse($b, [float]((6 - $radius) * $SS), [float]((6 - $radius) * $SS), [float]($radius * 2 * $SS), [float]($radius * 2 * $SS))
    $b.Dispose()
    Save-Downscaled $c 12 12 (Join-Path $images $name)
}

New-Dot 'pivot.png' ($r * 0.050) 235 255 255 255
New-Dot 'pivot-dark.png' ($r * 0.050) 255 0x1A 0x1B 0x1E
New-Dot 'hinge.png' ($r * 0.035) 255 0xF6 0xA0 0x29

Write-Output ("geometry: face={0:N2} r={1:N2} tickW={2:N3} lineW={3:N3} lineLen={4:N3} hourLen={5:N3} minuteLen={6:N3} secLen={7:N3}" -f $face, $r, $tickW, $lineW, $lineLen, $hourLen, $minuteLen, $secLen)
