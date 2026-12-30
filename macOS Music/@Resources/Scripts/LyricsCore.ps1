# Pure metadata/LRC helpers; GPL-3.0-or-later.
function Get-MusicSettings([string]$path) {
 $settings=@{}
 if(Test-Path -LiteralPath $path){foreach($line in [IO.File]::ReadAllLines($path)){if($line -match '^\s*([^;\[=]+?)\s*=(.*)$'){$settings[$matches[1].Trim()]=$matches[2].Trim()}}}
 return $settings
}
function Get-LyricsKey($state){
 if($state.lyricsKey){return [string]$state.lyricsKey}
 return '{0}|{1}|{2}|{3}' -f $state.artist,$state.title,$state.album,[Math]::Floor([double]$state.duration+0.5)
}
function ConvertTo-LuaString([string]$s){
 return $s.Replace('\','\\').Replace('"','\"').Replace("`r",'').Replace("`n",'\n').Replace("`t",'\t') -replace '[\x00-\x08\x0b\x0c\x0e-\x1f]',''
}
function Normalize-LyricsName([string]$s){return ([regex]::Replace($s.ToLowerInvariant(),'[^\p{L}\p{Nd}]+',' ').Trim())}
function Clean-VideoTitle([string]$s){
 $s=$s -replace '(?i)[\(\[][^\)\]]*(official|music video|lyric|audio|visuali[sz]er|hd|4k)[^\)\]]*[\)\]]',''
 $s=$s -replace '(?i)\s*[|]\s*(official.*|lyrics.*|.*music video.*)$',''
 return $s.Trim()
}
function Get-LyricsCandidates($state,$settings){
 $artist=[string]$state.artist;$title=[string]$state.title
 if($settings.LyricsArtistOverride){$artist=$settings.LyricsArtistOverride}
 if($settings.LyricsTitleOverride){$title=$settings.LyricsTitleOverride}
 $out=New-Object Collections.Generic.List[object]
 $out.Add([pscustomobject]@{artist=$artist;title=$title})
 $clean=Clean-VideoTitle $title
 if($clean -ne $title){$out.Add([pscustomobject]@{artist=$artist;title=$clean})}
 # Music videos commonly expose channel name as Artist and Artist - Song as Title.
 if(!$settings.LyricsTitleOverride -and $clean -match '^(.{2,100}?)\s+[-\u2013\u2014]\s+(.{1,200})$'){
  $singer=$matches[1].Trim().TrimStart('@').Trim()
  $song=($matches[2] -split '\|')[0].Trim()
  $out.Add([pscustomobject]@{artist=$singer;title=$song})
 }
 return $out.ToArray()
}
function Select-LyricsRecord($records,$candidates,[double]$duration){
 $best=$null;$bestScore=-1
 foreach($record in @($records)){
  if(!$record -or (!$record.syncedLyrics -and !$record.plainLyrics -and !$record.instrumental)){continue}
  $rt=Normalize-LyricsName (Clean-VideoTitle ([string]$record.trackName));$ra=Normalize-LyricsName ([string]$record.artistName)
  foreach($candidate in $candidates){
   $ct=Normalize-LyricsName (Clean-VideoTitle $candidate.title);$ca=Normalize-LyricsName $candidate.artist
   if(!$ct -or $rt -ne $ct){continue}
   $artistMatch=$ca -and ($ra -eq $ca -or $ra.StartsWith($ca+' ') -or $ca.StartsWith($ra+' '))
   $delta=if($duration -gt 0 -and [double]$record.duration -gt 0){[Math]::Abs([double]$record.duration-$duration)}else{0}
   if($duration -gt 0 -and $delta -gt [Math]::Max(15,$duration*.12)){continue}
   # With unknown artist, require a close duration and exact title to avoid unrelated hits.
   if(!$artistMatch -and ($ca -or $duration -le 0 -or $delta -gt 5)){continue}
   $score=100+$(if($artistMatch){50}else{0})+[Math]::Max(0,30-$delta)+$(if($record.syncedLyrics){5}else{0})
   if($score -gt $bestScore){$best=$record;$bestScore=$score}
  }
 }
 return $best
}
function ConvertFrom-Lrc([string]$content){
 $lines=New-Object Collections.Generic.List[object];$offset=0
 if($content -match '(?im)^\[offset:([+-]?\d+)\]'){$offset=[int]$matches[1]/1000.0}
 foreach($line in ($content -split '\r?\n')){
  $tags=[regex]::Matches($line,'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]')
  if(!$tags.Count){continue}
  $text=[regex]::Replace($line,'^(?:\[\d{1,3}:\d{2}(?:[.:]\d{1,3})?\])+','').Trim()
  foreach($tag in $tags){
   $fraction=if($tag.Groups[3].Success){[double]::Parse('0.'+$tag.Groups[3].Value,[Globalization.CultureInfo]::InvariantCulture)}else{0}
   $t=[Math]::Max([double]0,[double]([int]$tag.Groups[1].Value*60+[int]$tag.Groups[2].Value+$fraction-$offset))
   $lines.Add([pscustomobject]@{t=$t;text=$text})
  }
 }
 return @($lines|Sort-Object t)
}
function ConvertFrom-GeniusHtml([string]$html){
 # Capture only public lyric containers, including nested divs; exclude page UI.
 $html=[regex]::Replace($html,'(?is)<!--.*?-->|<(script|style)\b[^>]*>.*?</\1\s*>','')
 $parts=New-Object Collections.Generic.List[string]
 $body=New-Object Text.StringBuilder
 $depth=0
 foreach($token in [regex]::Matches($html,'<[^>]+>|[^<]+')){
  $s=$token.Value
  if($depth -eq 0){
   if($s -match '(?is)^<div\b[^>]*\bdata-lyrics-container\s*=\s*["'']true["'']'){$depth=1;[void]$body.Clear()}
   continue
  }
  if($s -match '(?is)^<div\b'){$depth++;continue}
  if($s -match '(?is)^</div\s*>'){
   $depth--
   if($depth -eq 0){$parts.Add([Net.WebUtility]::HtmlDecode($body.ToString()).Trim());continue}
   [void]$body.AppendLine();continue
  }
  if($s -match '(?is)^<(br\b|/p\s*>)'){[void]$body.AppendLine();continue}
  if(!$s.StartsWith('<')){[void]$body.Append($s)}
 }
 return (($parts.ToArray() -join "`n`n") -replace "`r",'').Trim()
}
