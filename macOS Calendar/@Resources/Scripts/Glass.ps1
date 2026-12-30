#requires -version 5.1
# Clock-II wallpaper glass pipeline, adapted for rectangular weather cards.
[CmdletBinding()]
param([double]$SkinX=0,[double]$SkinY=0,[switch]$Force,[string]$Wallpaper='', [string]$Out='',[double]$CardWidth=200,[double]$CardHeight=200,[ValidateSet(0,1,2)][int]$StyleMode=0)
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=New-Object Text.UTF8Encoding($false)
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
$resources=Split-Path $PSScriptRoot -Parent
$settings=@{}
foreach($line in [IO.File]::ReadAllLines((Join-Path $resources 'Variables.inc'))) {
    if($line -match '^\s*([^;\[=]+?)\s*=(.*)$') {$settings[$matches[1].Trim()]=$matches[2].Trim()}
}
$inv=[Globalization.CultureInfo]::InvariantCulture
function Number($key,$default) {
    $value=0.0
    if([double]::TryParse($settings[$key],[Globalization.NumberStyles]::Float,$inv,[ref]$value)){return $value}
    return $default
}
$scale=Number 'Scale' 1
$width=[int][Math]::Ceiling($CardWidth*$scale)
$height=[int][Math]::Ceiling($CardHeight*$scale)
if($width -lt 1 -or $height -lt 1 -or $width -gt 4096 -or $height -gt 4096){throw 'Invalid glass dimensions (maximum 4096 pixels).'}
$corner=(Number 'CornerRadius' 100)*$scale
$roundness=Number 'Roundness' 7.5
$thickness=(Number 'RefractThickness' 35)*$scale
$ior=Number 'RefractIOR' 1.7
$refract=(Number 'RefractScale' 65)*$scale
$chroma=Number 'ChromaStrength' 0.30
$tint=Number 'TintAlpha' 0.10
$spec=Number 'SpecStrength' 0.70
$blur=(Number 'BlurRadius' 6)*$scale
if($ior -le 0 -or $roundness -lt 2 -or $thickness -le 0){throw 'Invalid glass refraction/roundness settings.'}
if(!$Wallpaper) {
    try {$Wallpaper=(Get-ItemProperty 'HKCU:\Control Panel\Desktop' -Name Wallpaper).Wallpaper} catch {}
    if(!$Wallpaper -or !(Test-Path -LiteralPath $Wallpaper)) {
        $fallback=Join-Path $env:APPDATA 'Microsoft\Windows\Themes\TranscodedWallpaper'
        $Wallpaper=if(Test-Path -LiteralPath $fallback){$fallback}else{''}
    }
}
$screen=[Windows.Forms.Screen]::FromPoint((New-Object Drawing.Point([int]($SkinX+$width/2),[int]($SkinY+$height/2)))).Bounds
$stamp=if($Wallpaper -and (Test-Path -LiteralPath $Wallpaper)){(Get-Item -LiteralPath $Wallpaper).LastWriteTimeUtc.Ticks}else{0}
$signature=(@($StyleMode,$Wallpaper,$stamp,$SkinX,$SkinY,$screen.X,$screen.Y,$screen.Width,$screen.Height,$width,$height,$corner,$roundness,$thickness,$ior,$refract,$chroma,$tint,$spec,$blur) | ForEach-Object {[Convert]::ToString($_,$inv)}) -join '|'
$sha=[Security.Cryptography.SHA256]::Create()
$hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($signature))).Replace('-','').Substring(0,20)
$cache=Join-Path $resources 'Cache\Glass'
[IO.Directory]::CreateDirectory($cache)|Out-Null
if(!$Out){$Out=Join-Path $cache ('glass-'+$hash+'.png')}
if($Force -or !(Test-Path -LiteralPath $Out)) {
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'GlassGen.cs'))) -ReferencedAssemblies 'System.Drawing'
    $temp=$Out+'.'+[guid]::NewGuid().ToString('N')+'.tmp.png'
    $solidColor=if($StyleMode -eq 2){'#FFFFFF'}else{'#1A1B1E'}
    [GlassGen]::Render($Wallpaper,$screen.Width,$screen.Height,$SkinX-$screen.X,$SkinY-$screen.Y,$width,$height,$corner,$roundness,$thickness,$ior,$refract,$chroma,$tint,$spec,$blur,($StyleMode -ne 0),$solidColor,$temp)
    Move-Item -LiteralPath $temp -Destination $Out -Force
}
# Bound generated textures without touching other cache contents or subfolders.
Get-ChildItem -LiteralPath $cache -File -Filter 'glass-*.png' |
    Where-Object { $_.Name -match '^glass-[A-F0-9]{20}\.png$' -and $_.FullName -ne $Out } |
    Sort-Object LastWriteTimeUtc -Descending | Select-Object -Skip 63 |
    ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
Write-Output $Out
