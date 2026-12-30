-- LRCLIB/local LRC presentation and lifecycle. Never invent timing for plain text.
local M={}
function M.Key(st)
  if not st then return '' end
  return st.lyricsKey or ((st.artist or '')..'|'..(st.title or '')..'|'..(st.album or '')..'|'..math.floor((tonumber(st.duration) or 0)+.5))
end
function M.Index(lines,pos,offset)
  local idx=0
  for i,line in ipairs(lines) do if line.t<=pos+offset then idx=i else break end end
  return idx
end
function M.New(skin,setVar,lyrics)
  local self={enabled=false,pos=0,tick=0,due=0,inflight=false,failures=0,lastBody='',scroll=0,scrollUntil=0,slots={},settings={}}
  function self:ReadSettings()
    local f=io.open(skin:GetVariable('@')..'Settings.inc','rb')
    if f then
      local body=f:read('*a');f:close();self.settings={}
      for k,v in body:gmatch('([^\r\n=]+)=([^\r\n]*)') do self.settings[k]=v end
    end
  end
  function self:Render()
    if not self.enabled then return end
    self.slots={}
    if lyrics.state~='lines' and lyrics.state~='plain' then
      local message=lyrics.message or ''
      if lyrics.state=='loading' then message='Loading lyrics'
      elseif lyrics.state=='instrumental' then message='Instrumental'
      elseif message=='' then message='No matching lyrics' end
      for i=1,5 do setVar('LyricsT'..i,i==3 and message or '');setVar('LyricsA'..i,i==3 and 220 or 0) end
      return
    end
    local offset=(tonumber(self.settings.LyricsOffsetMs) or 200)/1000
    local idx=lyrics.state=='lines' and M.Index(lyrics.lines,self.pos,offset) or 0
    lyrics.index=idx
    local first=lyrics.state=='plain' and 1 or math.max(1,idx-2)
    if self.tick<self.scrollUntil or lyrics.state=='plain' then first=first+self.scroll end
    first=math.max(1,math.min(math.max(1,#lyrics.lines-4),first))
    local inactive=math.max(0,math.min(255,(tonumber(self.settings.LyricsInactiveOpacity) or 40)*2.55))
    for i=1,5 do
      local line=lyrics.lines[first+i-1];self.slots[i]=line
      setVar('LyricsT'..i,line and (line.text~='' and line.text or '[Instrumental]') or '')
      setVar('LyricsA'..i,line and ((lyrics.state=='plain' or first+i-1==idx) and 255 or math.floor(inactive)) or 0)
    end
  end
  function self:ReadResult()
    if self.inflight or self.force then return false end
    local path=skin:GetVariable('@')..'Cache\\lyrics.lua'
    local f=io.open(path,'rb');if not f then return false end
    local body=f:read('*a');f:close()
    if body==self.lastBody then return false end
    local chunk=loadstring(body);if not chunk then return false end
    local ok,data=pcall(chunk)
    if not ok or type(data)~='table' or data.key~=lyrics.key then return false end
    self.lastBody=body;lyrics.state=data.state or 'none';lyrics.lines=data.lines or {};lyrics.message=data.message or '';lyrics.source=data.source
    self.inflight=false
    if lyrics.state=='error' then self.failures=math.min(7,self.failures+1);self.due=self.tick+math.min(300,5*2^(self.failures-1))*4
    else self.failures=0;self.due=0 end
    self:Render();return true
  end
  function self:Request(force)
    if not self.enabled then return end
    if self.settings.LyricsEnabled=='0' then lyrics.state='disabled';lyrics.message='Lyrics disabled in Settings.inc';self:Render();return end
    if not self.settings.LyricsTitleOverride or self.settings.LyricsTitleOverride=='' then
      if not self.state or not self.state.title or self.state.title=='' then lyrics.state='none';lyrics.message='Nothing playing';self:Render();return end
    end
    if self.inflight then self.pending=true;self.force=force or self.force;return end
    lyrics.state='loading';lyrics.message='';self.lastBody='';self.inflight=true;self.requested=self.tick
    setVar('LyricsFetchForce',force and '-Force' or '')
    skin:Bang('!UpdateMeasure','MeasureLyricsFetch');skin:Bang('!CommandMeasure','MeasureLyricsFetch','Run')
    self:Render()
  end
  function self:Finished()
    self.inflight=false;self:ReadResult()
    if self.pending or lyrics.state=='loading' then self.pending=false;self.due=self.tick+1 end
  end
  function self:Refresh(force)
    self:ReadSettings();self.scroll=0
    if force then self.force=true;self.due=self.tick+1;self.lastBody='';lyrics.state='idle'
    elseif lyrics.state=='idle' then self.due=self.tick+1 end
    self:Render()
  end
  function self:SetVisible(on,st)
    self.enabled=on;self.state=st;self:ReadSettings()
    setVar('LyricsVisible',on and 1 or 0)
    if on then self:Refresh(false) end
  end
  function self:Update(st,pos,tick)
    self.state=st;self.pos=pos;self.tick=tick
    if not self.enabled then return end
    local key=M.Key(st)
    if key~=lyrics.key then
      lyrics.key=key;lyrics.lines={};lyrics.state='idle';lyrics.index=0;lyrics.message='';self.scroll=0;self.failures=0;self.lastBody='';self.due=tick+2
    end
    if tick%60==0 then self:ReadSettings() end
    self:ReadResult()
    if self.inflight and tick-(self.requested or 0)>240 then self.inflight=false;lyrics.state='error';lyrics.message='Lyrics lookup timed out';self.due=tick+20 end
    if self.due>0 and tick>=self.due then
      self.due=0
      if self.inflight then self.pending=true else local force=self.force;self.force=false;self:Request(force) end
    end
    if lyrics.state~='plain' and self.scrollUntil>0 and tick>=self.scrollUntil then self.scroll=0;self.scrollUntil=0 end
    self:Render()
  end
  function self:Scroll(delta)
    self.scroll=math.max(-#lyrics.lines,math.min(#lyrics.lines,self.scroll+delta));self.scrollUntil=self.tick+8;self:Render()
  end
  function self:Seek(slot)
    local line=self.slots[slot]
    if not line or line.t<0 or not self.state or not self.state.canSeek then return end
    setVar('SeekSeconds',string.format('%.3f',line.t));skin:Bang('!UpdateMeasure','MeasureSeek');skin:Bang('!CommandMeasure','MeasureSeek','Run')
  end
  return self
end
function M.Test()
  local lines={{t=1,text='a'},{t=2.5,text='b'},{t=5,text='c'}}
  assert(M.Index(lines,0,.2)==0 and M.Index(lines,2.35,.2)==2 and M.Index(lines,5,0)==3)
  assert(M.Key{artist='A',title='B',album='C',duration=10.6}=='A|B|C|11')
  local vars,commands={},{}
  local fake={GetVariable=function() return '__no_test_cache__/' end,Bang=function(_,...) commands[#commands+1]={...} end}
  local state={artist='A',title='B',album='C',duration=10.6,canSeek=true}
  local lyric={key=M.Key(state),state='lines',lines=lines}
  local engine=M.New(fake,function(k,v)vars[k]=v end,lyric)
  engine.enabled=true;engine.state=state;engine.pos=2.35;engine.settings={LyricsOffsetMs='200'};engine:Render()
  assert(vars.LyricsA2==255 and engine.slots[2].t==2.5,'Active lyric/highlight differs')
  engine:Seek(2);assert(vars.SeekSeconds=='2.500','Line seek did not use timestamp')
  lyric.state='plain';lyric.lines={}
  for i=1,8 do lyric.lines[i]={t=-1,text='Original test line '..i} end
  engine.pos=999;engine:Render();assert(vars.LyricsT1=='Original test line 1','Plain text invented playback timing')
  engine:Scroll(2);assert(vars.LyricsT1=='Original test line 3','Plain manual scrolling failed')
  local before=#commands;engine:Seek(1);assert(#commands==before,'Plain text attempted a seek')
  engine.enabled=false;engine:Request(false);assert(#commands==before,'Hidden lyrics made a request')
  engine.enabled=true;engine.state=state;engine:Refresh(true)
  engine:Update(state,1,engine.tick+1)
  assert(engine.inflight and vars.LyricsFetchForce=='-Force','Forced refresh was cancelled by an existing result')
  return 'PASS: lyric identity, timing tolerance, active highlighting, pre-roll, line seek, plain manual scrolling, hidden-view request suppression'
end
return M
