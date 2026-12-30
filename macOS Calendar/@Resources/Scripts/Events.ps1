#requires -version 5.1
# Adapt KDE's calendar plugin boundary to an explicit local CSV source.
param([string]$InputPath='', [string]$OutputPath='')
$ErrorActionPreference='Stop'
$resources=Split-Path $PSScriptRoot -Parent
if(!$InputPath){$InputPath=Join-Path $resources 'Events.csv'}
if(!$OutputPath){$OutputPath=Join-Path $resources 'Cache\events.tsv'}
[IO.Directory]::CreateDirectory((Split-Path $OutputPath -Parent))|Out-Null
$inv=[Globalization.CultureInfo]::InvariantCulture
function Parse-Date([string]$value){
 if($value -match '(Z|[+-]\d\d:\d\d)$'){return [datetimeoffset]::Parse($value,$inv).LocalDateTime}
 return [datetime]::Parse($value,$inv,[Globalization.DateTimeStyles]::AllowWhiteSpaces)
}
try {
 $rows=New-Object Collections.Generic.List[string]
 $invalid=0
 foreach($event in @(Import-Csv -LiteralPath $InputPath -Encoding UTF8)){
  try{
   if(!$event.Title -or !$event.Start){throw 'Each event needs Title and Start'}
   $start=Parse-Date $event.Start
   $allDay=$event.AllDay -match '^(true|1|yes)$'
   if($allDay){$start=$start.Date}
   $end=if($event.End){Parse-Date $event.End}elseif($allDay){$start.AddDays(1)}else{$start.AddHours(1)}
   if($end -le $start){throw 'End must be later than Start (all-day End is exclusive)'}
   $title=([string]$event.Title -replace '[\r\n\t]',' ')
   $type=if($event.Type -in @('Event','Todo','Journal','Holiday')){$event.Type}else{'Event'}
   $color=if($event.Color -match '^#[0-9a-fA-F]{6}$' -and $event.Color -ne '#000000'){$event.Color}else{@{Event='#4B9EFF';Todo='#FF9500';Journal='#34C759';Holiday='#FF6B6B'}[$type]}
   $rows.Add((@($title,([DateTimeOffset]$start).ToUnixTimeSeconds(),([DateTimeOffset]$end).ToUnixTimeSeconds(),([int]$allDay),$color)-join "`t"))
  }catch{$invalid++}
 }
 $temp=$OutputPath+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
 [IO.File]::WriteAllLines($temp,[string[]]$rows,(New-Object Text.UTF8Encoding($false)))
 Move-Item -LiteralPath $temp -Destination $OutputPath -Force
 $status=if($invalid){"$invalid invalid event row(s) skipped; check Events.csv"}else{''}
 [IO.File]::WriteAllText($OutputPath+'.status',$status)
}catch{
 # Retain the previous good event cache if the source cannot be read.
 [IO.File]::WriteAllText($OutputPath+'.status',('Unable to read Events.csv: '+$_.Exception.Message))
 exit 1
}
