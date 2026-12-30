#requires -version 5.1
[CmdletBinding()]
param([string]$StatePath='', [string]$Out='', [switch]$Force, [string]$FixtureResponse='')
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'LyricsCore.ps1')
. (Join-Path $PSScriptRoot 'Genius.ps1')
$resources=Split-Path $PSScriptRoot -Parent
$cache=Join-Path $resources 'Cache'
[IO.Directory]::CreateDirectory($cache)|Out-Null
if(!$StatePath){$StatePath=Join-Path $cache 'state.json'}
if(!$Out){$Out=Join-Path $cache 'lyrics.lua'}
$settings=Get-MusicSettings (Join-Path $resources 'Settings.inc')
$key='';$requestHash='';$source='';$matchedId=$null
function Write-Result([string]$status,$lines,[string]$message=''){
 $sb=New-Object Text.StringBuilder
 [void]$sb.AppendLine('return {')
 [void]$sb.AppendLine(('key="{0}", state="{1}", message="{2}", source="{3}",' -f (ConvertTo-LuaString $key),$status,(ConvertTo-LuaString $message),(ConvertTo-LuaString $source)))
 [void]$sb.AppendLine('lines={')
 foreach($line in $lines){[void]$sb.AppendLine(('{{t={0},text="{1}"}},' -f ([double]$line.t).ToString('0.###',[Globalization.CultureInfo]::InvariantCulture),(ConvertTo-LuaString ([string]$line.text))))}
 [void]$sb.AppendLine('}}')
 $temp=$Out+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
 [IO.File]::WriteAllText($temp,$sb.ToString(),(New-Object Text.UTF8Encoding($false)))
 Move-Item -LiteralPath $temp -Destination $Out -Force
 $summary=@{key=$key;state=$status;lineCount=@($lines).Count;message=$message;source=$source;matchedId=$matchedId;at=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()}
 [IO.File]::WriteAllText($Out+'.status.json',($summary|ConvertTo-Json -Compress),(New-Object Text.UTF8Encoding($false)))
 Write-Output ('lyrics: '+$status+'; lines='+@($lines).Count+'; source='+$source)
}
$httpFailure=$false
$deadline=[DateTime]::UtcNow.AddSeconds(48)
function Get-Record([string]$url,[bool]$html=$false){
 try{
  $remaining=[int][Math]::Floor(($deadline-[DateTime]::UtcNow).TotalSeconds)
  if($remaining -lt 1){$script:httpFailure=$true;return $null}
  $timeout=[Math]::Min(8,$remaining)
  $headers=@{'User-Agent'='macOSMusicRainmeter/1.4 (local Rainmeter lyrics client)'}
  if($html){return (Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec $timeout -Headers $headers).Content}
  return Invoke-RestMethod -Uri $url -TimeoutSec $timeout -Headers $headers
 }catch{
  $code=try{[int]$_.Exception.Response.StatusCode}catch{0}
  if($code -ne 404){$script:httpFailure=$true}
  return $null
 }
}
function Enc([string]$v){return [uri]::EscapeDataString($v)}
try{
 if(!(Test-Path -LiteralPath $StatePath)){Write-Result 'none' @() 'Waiting for player';exit 0}
 $state=[IO.File]::ReadAllText($StatePath)|ConvertFrom-Json
 $key=Get-LyricsKey $state
 if($settings.LyricsEnabled -eq '0'){Write-Result 'disabled' @() 'Lyrics disabled in Settings.inc';exit 0}
 $candidates=@(Get-LyricsCandidates $state $settings)
 if(!$state.title -and !$settings.LyricsTitleOverride){Write-Result 'none' @() 'Nothing playing';exit 0}
 if($settings.LocalLyricsFile){
  $local=$settings.LocalLyricsFile
  if(![IO.Path]::IsPathRooted($local)){$local=Join-Path $resources $local}
  if(!(Test-Path -LiteralPath $local)){Write-Result 'error' @() 'Local lyrics file not found';exit 1}
  $content=[IO.File]::ReadAllText($local)
  $lines=@(ConvertFrom-Lrc $content);$source='local'
  if($lines.Count){Write-Result 'lines' $lines}else{$plain=@($content -split '\r?\n'|ForEach-Object{[pscustomobject]@{t=-1;text=$_}});Write-Result 'plain' $plain}
  exit 0
 }
 $hash=[Security.Cryptography.SHA256]::Create()
 $identity='v2|'+$key+'|'+$settings.LyricsArtistOverride+'|'+$settings.LyricsTitleOverride+'|'+$settings.GeniusFallback
 $requestHash=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($identity))).Replace('-','')
 $lyricsCache=Join-Path $cache 'Lyrics';[IO.Directory]::CreateDirectory($lyricsCache)|Out-Null
 $cachePath=Join-Path $lyricsCache ($requestHash+'.json')
 $record=$null;$cachedMissing=$false
 if(!$Force -and !$FixtureResponse -and (Test-Path -LiteralPath $cachePath)){
  $saved=[IO.File]::ReadAllText($cachePath)|ConvertFrom-Json
  $age=([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-[long]$saved.at)
  $ttl=if($saved.record.provider -eq 'Genius'){86400}else{604800}
  if($saved.record -and $age -lt $ttl){$record=$saved.record;$source=if($record.provider){$record.provider}else{'LRCLIB'}}
  elseif($saved.missing -and $age -lt 21600){$cachedMissing=$true}
 }
 if(!$record -and !$cachedMissing){
  [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
  if($FixtureResponse){$record=Select-LyricsRecord ([IO.File]::ReadAllText($FixtureResponse)|ConvertFrom-Json) $candidates ([double]$state.duration);$source='fixture'}
  else{
   # Try structured YouTube Artist - Song first; raw metadata remains a fallback.
   $ordered=@($candidates);[Array]::Reverse($ordered)
   foreach($candidate in @($ordered|Select-Object -First 2)){
    if(!$candidate.artist -or !$candidate.title){continue}
    $url='https://lrclib.net/api/get?artist_name='+(Enc $candidate.artist)+'&track_name='+(Enc $candidate.title)
    if($state.album){$url+='&album_name='+(Enc ([string]$state.album))}
    if([double]$state.duration -gt 0){$url+='&duration='+[Math]::Floor([double]$state.duration+0.5)}
    $response=Get-Record $url
    $record=Select-LyricsRecord $response $candidates ([double]$state.duration)
    if($record){break}
   }
   if(!$record){
    $query=$ordered[0].artist+' '+$ordered[0].title
    $response=Get-Record ('https://lrclib.net/api/search?q='+(Enc $query))
    $record=Select-LyricsRecord $response $candidates ([double]$state.duration)
   }
   $source='LRCLIB'
   if(!$record -and $settings.GeniusFallback -ne '0'){
    $record=Get-GeniusLyricsRecord $ordered {param($url,$html) Get-Record $url $html}
    if($record){$source='Genius'}
   }
  }
  if($record -or !$httpFailure){
   $saved=@{at=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds();missing=(!$record);record=$record}
   [IO.File]::WriteAllText($cachePath,($saved|ConvertTo-Json -Depth 8),(New-Object Text.UTF8Encoding($false)))
  }
 }
 if(!$record){
  if($httpFailure){Write-Result 'error' @() 'Lyrics service unavailable - retrying';exit 1}
  Write-Result 'none' @() 'No matching lyrics. Check artist/title or use a local LRC file.';exit 0
 }
 $matchedId=$record.id
 if($record.instrumental){Write-Result 'instrumental' @() 'Instrumental';exit 0}
 $lines=@(ConvertFrom-Lrc ([string]$record.syncedLyrics))
 if($lines.Count){Write-Result 'lines' $lines;exit 0}
 if($record.plainLyrics){$lines=@($record.plainLyrics -split '\r?\n'|ForEach-Object{[pscustomobject]@{t=-1;text=$_.TrimEnd()}});Write-Result 'plain' $lines;exit 0}
 Write-Result 'none' @() 'No matching lyrics'
}catch{
 Write-Result 'error' @() ('Lyrics error: '+$_.Exception.Message)
 exit 1
}
