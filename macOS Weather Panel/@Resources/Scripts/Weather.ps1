#requires -version 5.1
# WeatherData.qml behavior port. GPL-3.0-or-later; upstream Jack Faith.
[CmdletBinding()]
param([switch]$Force, [string]$Fixture = '', [string]$OutputPath = '')
$ErrorActionPreference = 'Stop'
$resources = Split-Path $PSScriptRoot -Parent
$inv = [Globalization.CultureInfo]::InvariantCulture
$utf8 = New-Object Text.UTF8Encoding($false)
if (!$OutputPath) { $OutputPath = Join-Path $resources 'Cache\weather.txt' }
[IO.Directory]::CreateDirectory((Split-Path $OutputPath -Parent)) | Out-Null
$config = @{}
foreach ($line in [IO.File]::ReadAllLines((Join-Path $resources 'Variables.inc'))) {
    if ($line -match '^\s*([^;\[=]+?)\s*=(.*)$') { $config[$matches[1].Trim()] = $matches[2].Trim() }
}
function Read-State {
    $s = [ordered]@{}
    if (Test-Path -LiteralPath $OutputPath) {
        foreach ($line in [IO.File]::ReadAllLines($OutputPath)) {
            if ($line -match '^([^=]+)=(.*)$') { $s[$matches[1]] = $matches[2] }
        }
    }
    return ,$s
}
function Save-State($s) {
    $lines = foreach ($key in $s.Keys) { '{0}={1}' -f $key, ([string]$s[$key] -replace '[\r\n\t\[\]#]', ' ') }
    $temp = $OutputPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    [IO.File]::WriteAllLines($temp, [string[]]$lines, $utf8)
    Move-Item -LiteralPath $temp -Destination $OutputPath -Force
}
function Round-Temp($v) { return [Math]::Floor([double]$v + 0.5).ToString($inv) }
function Icon-For([int]$code, [bool]$night) {
    switch ($code) {
        0 { if ($night) { return 'clearnight' }; return 'sunny' }
        {$_ -in 1,2} { if ($night) { return 'partlycloudynight' }; return 'partlysunny' }
        3 { return 'cloudy' }
        {$_ -in 45,48} { return 'fog' }
        {$_ -in 51,53,55} { if ($night) { return 'nightdrizzle' }; return 'drizzle' }
        {$_ -in 56,57,66,67} { return 'sleet' }
        {$_ -in 61,63,80,81} { return 'rain' }
        {$_ -in 65,82} { return 'heavyrain' }
        {$_ -in 71,73,75} { return 'snow' }
        {$_ -in 77,85,86} { return 'scatteredsnow' }
        {$_ -in 95,96,99} { return 'thunderbolt' }
        default { if ($night) { return 'clearnight' }; return 'sunny' }
    }
}
function Condition-For([int]$code) {
    $conditions = @{0='Clear';1='Mainly Clear';2='Partly Cloudy';3='Overcast';45='Fog';48='Rime Fog';51='Light Drizzle';53='Drizzle';55='Dense Drizzle';56='Freezing Drizzle';57='Heavy Freezing Drizzle';61='Slight Rain';63='Rain';65='Heavy Rain';66='Freezing Rain';67='Heavy Freezing Rain';71='Slight Snow';73='Snow';75='Heavy Snow';77='Snow Grains';80='Light Showers';81='Showers';82='Heavy Showers';85='Light Snow Showers';86='Heavy Snow Showers';95='Thunderstorm';96='Thunderstorm with Hail';99='Heavy Thunderstorm'}
    if ($conditions.ContainsKey($code)) { return $conditions[$code] }; return 'Unknown'
}
function Local-Time($s) { return [datetime]::SpecifyKind([datetime]::Parse($s, $inv), [DateTimeKind]::Unspecified) }
function Display-Hour([datetime]$t) { if ($t.Minute) { return $t.ToString('h:mm tt', $inv) }; return $t.ToString('h tt', $inv) }
function Night-At([datetime]$time, $daily) {
    $day = $time.ToString('yyyy-MM-dd', $inv)
    $i = [Array]::IndexOf([string[]]$daily.time, $day)
    if ($i -ge 0) { return ($time -lt (Local-Time $daily.sunrise[$i]) -or $time -ge (Local-Time $daily.sunset[$i])) }
    return ($time.Hour -lt 7 -or $time.Hour -ge 19)
}
$hash = [Security.Cryptography.SHA256]::Create()
$identity = '{0}|{1}|{2}|{3}' -f $config.Location,$config.Latitude,$config.Longitude,$config.TemperatureUnit
$key = [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($identity))).Replace('-','')
$mutex = New-Object Threading.Mutex($false, ('Local\MacWeather-' + [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($OutputPath))).Replace('-','')))
$locked = $false
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { return }
    $state = Read-State
    $unix = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $refresh = 1800
    if ($config.RefreshSeconds -match '^\d+$') { $refresh = [Math]::Max(60,[int]$config.RefreshSeconds) }
    if (!$Force -and !$Fixture -and $state.ConfigKey -eq $key -and $state.Status -eq 'Online' -and ($unix - [long]$state.FetchedAt) -lt $refresh) { return }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $city = $config.Location
    $lat = 0.0; $lon = 0.0
    if ($Fixture) { $response = Get-Content -Raw -LiteralPath $Fixture | ConvertFrom-Json }
    else {
        $lat = 0.0; $lon = 0.0
        $hasLat = [double]::TryParse($config.Latitude, [Globalization.NumberStyles]::Float, $inv, [ref]$lat)
        $hasLon = [double]::TryParse($config.Longitude, [Globalization.NumberStyles]::Float, $inv, [ref]$lon)
        if (($hasLat -ne $hasLon) -or ($config.Latitude -and !$hasLat) -or ($config.Longitude -and !$hasLon)) { throw 'Enter both valid coordinates, or leave both blank.' }
        if ($hasLat -and ($lat -lt -90 -or $lat -gt 90 -or $lon -lt -180 -or $lon -gt 180)) { throw 'Coordinates are outside valid ranges.' }
        if (!$hasLat) {
            if ($state.ConfigKey -eq $key -and $state.Latitude -and $state.Longitude) {
                $lat = [double]::Parse($state.Latitude,$inv); $lon = [double]::Parse($state.Longitude,$inv); $city = $state.City
            } else {
                $geo = Invoke-RestMethod -Uri ('https://geocoding-api.open-meteo.com/v1/search?name=' + [uri]::EscapeDataString($city) + '&count=1&language=en&format=json') -TimeoutSec 20
                if (!$geo.results -or !$geo.results.Count) { throw 'Location not found. Check Variables.inc.' }
                $lat = $geo.results[0].latitude; $lon = $geo.results[0].longitude; $city = $geo.results[0].name
            }
        }
        $unit = if ($config.TemperatureUnit -eq '1') { 'fahrenheit' } else { 'celsius' }
        $url = 'https://api.open-meteo.com/v1/forecast?latitude=' + $lat.ToString($inv) + '&longitude=' + $lon.ToString($inv) + '&current=temperature_2m,weather_code,is_day&hourly=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min,weather_code,sunrise,sunset&temperature_unit=' + $unit + '&timezone=auto&forecast_days=7'
        $response = Invoke-RestMethod -Uri $url -TimeoutSec 25
    }
    if (!$response.current -or !$response.daily -or !$response.hourly -or $null -eq $response.current.temperature_2m) { throw 'Incomplete weather response.' }
    # Compare wall-clock times in the forecast location, never the PC's local zone.
    $now = [datetime]::SpecifyKind([datetime]::UtcNow.AddSeconds([int]$response.utc_offset_seconds),[DateTimeKind]::Unspecified)
    if ($Fixture) { $now = Local-Time $response.current.time }
    $daily = $response.daily; $hourly = $response.hourly
    $today = [Array]::IndexOf([string[]]$daily.time, $now.ToString('yyyy-MM-dd',$inv))
    if ($today -lt 0) { throw 'Forecast dates do not contain today.' }
    $s = [ordered]@{ConfigKey=$key;Status='Online';Error='';FetchedAt=$unix;City=$city;Latitude=$lat.ToString($inv);Longitude=$lon.ToString($inv);Unit=$config.TemperatureUnit;Temperature=(Round-Temp $response.current.temperature_2m);Condition=(Condition-For $response.current.weather_code);Icon=(Icon-For $response.current.weather_code (-not [bool]$response.current.is_day));High=(Round-Temp $daily.temperature_2m_max[$today]);Low=(Round-Temp $daily.temperature_2m_min[$today]);Timezone=$response.timezone;Updated=$now.ToString('h:mm tt',$inv)}
    $slots = New-Object Collections.Generic.List[object]
    for ($i=0; $i -lt $hourly.time.Count -and $slots.Count -lt 7; $i++) {
        $t = Local-Time $hourly.time[$i]
        if ($t -le $now) { continue }
        $slots.Add(@{Time=$t;Label=(Display-Hour $t);Value=((Round-Temp $hourly.temperature_2m[$i]) + [char]176);Icon=(Icon-For $hourly.weather_code[$i] (Night-At $t $daily))})
    }
    if ($slots.Count) {
        $last = $slots[$slots.Count-1].Time
        # Include a next-day sunrise/sunset if the hourly strip crosses midnight.
        for ($d=$today; $d -lt [Math]::Min($today+2,$daily.time.Count); $d++) {
            foreach ($event in @('sunrise','sunset')) {
                $t = Local-Time $daily.$event[$d]
                if ($t -gt $now -and $t -lt $last) { $slots.Add(@{Time=$t;Label=(Display-Hour $t);Value=($event.Substring(0,1).ToUpper()+$event.Substring(1));Icon=$event}) }
            }
        }
    }
    $orderedSlots = @($slots | Sort-Object { $_.Time } | Select-Object -First 6)
    $s.HourCount = $orderedSlots.Count
    for ($i=0; $i -lt $orderedSlots.Count; $i++) { $n=$i+1; $s["Hour${n}Time"]=$orderedSlots[$i].Label; $s["Hour${n}Value"]=$orderedSlots[$i].Value; $s["Hour${n}Icon"]=$orderedSlots[$i].Icon }
    $lows = @(); $highs = @()
    for ($i=$today; $i -lt [Math]::Min($today+6,$daily.time.Count); $i++) { $lows += [double](Round-Temp $daily.temperature_2m_min[$i]); $highs += [double](Round-Temp $daily.temperature_2m_max[$i]) }
    $min = ($lows | Measure-Object -Minimum).Minimum; $max = ($highs | Measure-Object -Maximum).Maximum
    $range = $max-$min; $s.DayCount = [Math]::Min(5,$daily.time.Count-$today-1)
    for ($n=1; $n -le $s.DayCount; $n++) {
        $i=$today+$n; $low=[double](Round-Temp $daily.temperature_2m_min[$i]); $high=[double](Round-Temp $daily.temperature_2m_max[$i])
        $s["Day${n}Name"]=(Local-Time $daily.time[$i]).ToString('ddd',$inv); $s["Day${n}Low"]=$low.ToString($inv); $s["Day${n}High"]=$high.ToString($inv); $s["Day${n}Icon"]=(Icon-For $daily.weather_code[$i] $false)
        $s["Day${n}Start"]=$(if ($range -gt 0) { (($low-$min)/$range).ToString('0.######',$inv) } else { '0' })
        $s["Day${n}Width"]=$(if ($range -gt 0) { (($high-$low)/$range).ToString('0.######',$inv) } else { '1' })
    }
    Save-State $s
} catch {
    $s = Read-State
    if ($s.ConfigKey -ne $key) { $s = [ordered]@{City=$config.Location;Temperature='--';Condition='Weather unavailable';High='--';Low='--';Icon='cloudy';HourCount=0;DayCount=0} }
    $s.Status='Offline'; $s.Error=$_.Exception.Message; $s.AttemptedAt=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    Save-State $s
    Write-Output ('Weather: ' + $_.Exception.Message)
    exit 1
} finally { if ($locked) { $mutex.ReleaseMutex() }; $mutex.Dispose() }
