# Public Genius search/page fallback. No embedded app token or browser cookies.
function Get-GeniusLyricsRecord($candidates,[scriptblock]$fetch){
 foreach($candidate in @($candidates|Select-Object -First 2)){
  if(!$candidate.artist -or !$candidate.title){continue}
  $query=[uri]::EscapeDataString($candidate.artist+' '+$candidate.title)
  $response=& $fetch ('https://genius.com/api/search/song?q='+$query) $false
  $records=New-Object Collections.Generic.List[object]
  foreach($section in @($response.response.sections)){
   foreach($hit in @($section.hits)){
    if($hit.type -ne 'song'){continue}
    $song=$hit.result
    $records.Add([pscustomobject]@{id=$song.id;trackName=$song.title;artistName=$song.primary_artist.name;duration=0;syncedLyrics='';plainLyrics='candidate';instrumental=$false;url=$song.url;provider='Genius'})
   }
  }
  # Exact normalized title/artist checks also reject translations and unrelated hits.
  $record=Select-LyricsRecord $records.ToArray() @($candidate) 0
  if(!$record){continue}
  $uri=$null
  if(![uri]::TryCreate([string]$record.url,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.Host -ne 'genius.com' -or $uri.AbsolutePath -notmatch '^/[^/]+-lyrics$'){continue}
  $html=& $fetch $uri.AbsoluteUri $true
  if(!$html){return $null}
  $record.plainLyrics=ConvertFrom-GeniusHtml ([string]$html)
  if($record.plainLyrics){return $record}
  # A changed page format is retryable, not a permanent negative match.
  $script:httpFailure=$true
  return $null
 }
 return $null
}
