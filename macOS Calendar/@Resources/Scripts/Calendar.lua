local model,year,month,todayKey,tick,position,rawEvents,agenda,scroll
local rows,scale,w,h,label,first,mode,fg,secondary,accent,card
local function set(m,k,v) if SKIN:GetMeter(m) then SKIN:Bang('!SetOption',m,k,tostring(v)) end end
local function hide(m,v) set(m,'Hidden',v and 1 or 0) end
local function text(m,v) set(m,'Text',v) end
local function color(hex,alpha)
  local r,g,b=hex:match('#(%x%x)(%x%x)(%x%x)')
  return r and (tonumber(r,16)..','..tonumber(g,16)..','..tonumber(b,16)..','..(alpha or 255)) or '75,158,255,255'
end
local function safeText(s)
  -- Encode UTF-8 as Rainmeter BMP character references across its ANSI Lua bridge.
  local out={};local i=1
  while i<=#s do
    local a=s:byte(i);local cp=a;local n=1
    if a>=194 and a<224 then n=2;cp=(a-192)*64+(s:byte(i+1) or 128)-128
    elseif a>=224 and a<240 then n=3;cp=(a-224)*4096+((s:byte(i+1) or 128)-128)*64+(s:byte(i+2) or 128)-128
    elseif a>=240 then n=4;cp=65535 end
    if a<128 and a~=35 and a~=91 and a~=93 then out[#out+1]=string.char(a)
    elseif cp<65535 then out[#out+1]='[\\'..cp..']' else out[#out+1]='?' end
    i=i+n
  end
  return table.concat(out)
end
local function dateStart(t) return os.time{year=t.year,month=t.month,day=t.day,hour=0,min=0,sec=0} end
local function hour(t) local d=os.date('*t',t);return ((d.hour+11)%12+1)..':'..string.format('%02d',d.min)..(d.hour>=12 and ' PM' or ' AM') end
function ApplyGlass()
  local path=SKIN:GetMeasure('mGlass'):GetStringValue():gsub('^%s+',''):gsub('%s+$','')
  local f=io.open(path,'rb');if not f then return end
  local signature=f:read(8);f:close()
  if signature~=string.char(137)..'PNG\r\n'..string.char(26)..'\n' then return end
  set('MeterGlass','ImageName',path);hide('MeterGlass',false);hide('MeterBackground',true)
  SKIN:Bang('!UpdateMeter','MeterGlass');SKIN:Bang('!Redraw')
end
local function paintAgenda()
  local wide=w>=2*h
  hide('MeterAgendaHitArea',not wide)
  local visible=math.max(1,math.min(12,math.floor((h*0.82)/(label*2.8+h*.025))))
  scroll=math.max(0,math.min(scroll,math.max(0,#agenda-visible)))
  hide('MeterEmpty',not wide or #agenda>0)
  local status=''
  local f=io.open(SKIN:GetVariable('@')..'Cache\\events.tsv.status','rb');if f then status=f:read('*a');f:close() end
  text('MeterEventStatus',safeText(status));hide('MeterEventStatus',not wide or status=='')
  local x=h*.09;local width=w-h-h*.04-h*.18
  local y=h*.09
  for i=1,12 do
    local ev=agenda[scroll+i];local show=wide and i<=visible and ev~=nil
    for _,suffix in ipairs({'Card','Pill','Title','Time'}) do hide('MeterEvent'..i..suffix,not show) end
    if show then
      local header=ev.header
      local rowh=header and label*1.4 or label*2.8
      local titleX=x+(header and 0 or 14)
      set('MeterEvent'..i..'Card','X',x*scale);set('MeterEvent'..i..'Card','Y',y*scale)
      set('MeterEvent'..i..'Card','Shape',string.format('Rectangle 0,0,%.4f,%.4f,%.4f | Fill Color %s | StrokeWidth 0',width*scale,rowh*scale,rowh*.25*scale,card))
      hide('MeterEvent'..i..'Card',header)
      set('MeterEvent'..i..'Pill','X',(x+rowh*.22)*scale);set('MeterEvent'..i..'Pill','Y',(y+rowh*.22)*scale)
      set('MeterEvent'..i..'Pill','Shape',string.format('Rectangle 0,0,%.4f,%.4f,%.4f | Fill Color %s | StrokeWidth 0',3*scale,rowh*.56*scale,1.5*scale,color(ev.color or '#4B9EFF')))
      hide('MeterEvent'..i..'Pill',header)
      set('MeterEvent'..i..'Title','X',titleX*scale);set('MeterEvent'..i..'Title','Y',(y+(rowh-label*1.25)/2)*scale)
      set('MeterEvent'..i..'Title','W',(width-(header and 0 or 76))*scale)
      set('MeterEvent'..i..'Title','FontSize',(header and label or h*.052)*.75*scale)
      set('MeterEvent'..i..'Title','FontColor',header and secondary or fg)
      text('MeterEvent'..i..'Title',safeText(ev.title))
      set('MeterEvent'..i..'Time','X',(x+width-7)*scale);set('MeterEvent'..i..'Time','Y',(y+(rowh-label*1.1)/2)*scale)
      text('MeterEvent'..i..'Time',ev.time or '');hide('MeterEvent'..i..'Time',header)
      y=y+rowh+h*.025
    end
  end
end
local function rebuildAgenda()
  local now=os.date('*t');local start=dateStart(now)
  local nextDay=os.time{year=now.year,month=now.month,day=now.day+1,hour=0}
  local daysToNext=(7-(model.Weekday(now.year,now.month,now.day)-first)%7)
  local weekEnd=os.time{year=now.year,month=now.month,day=now.day+daysToNext,hour=0}
  local look=tonumber(SKIN:GetVariable('EventLookaheadDays','30')) or 30
  if look~=7 and look~=14 and look~=30 and look~=60 then look=30 end
  local last=os.time{year=now.year,month=now.month,day=now.day+look,hour=0}
  local buckets={{},{},{}};local seen={}
  for _,ev in ipairs(rawEvents) do
    local key=ev.title..'|'..ev.start
    if ev.finish>start and ev.start<last and not seen[key] then
      seen[key]=true
      local bucket=ev.start<nextDay and 1 or (ev.start<weekEnd and 2 or 3)
      local d=os.date('*t',ev.start)
      local labelTime=bucket==1 and (ev.allDay and 'All day' or hour(ev.start)) or (bucket==2 and (os.date('%a',ev.start)..' '..d.day) or (os.date('%b',ev.start)..' '..d.day))
      buckets[bucket][#buckets[bucket]+1]={title=ev.title,color=ev.color,time=labelTime,start=ev.start,allDay=ev.allDay}
    end
  end
  agenda={}
  for j,bucket in ipairs(buckets) do
    table.sort(bucket,function(a,b)
      local ad=os.date('%Y%m%d',a.start);local bd=os.date('%Y%m%d',b.start)
      if ad~=bd then return ad<bd end
      if a.allDay~=b.allDay then return a.allDay end
      return a.start<b.start
    end)
    if #bucket>0 then
      agenda[#agenda+1]={header=true,title=({'Events today','This week','Upcoming'})[j]}
      for _,ev in ipairs(bucket) do agenda[#agenda+1]=ev end
    end
  end
  paintAgenda()
end
function LoadEvents()
  local f=io.open(SKIN:GetVariable('@')..'Cache\\events.tsv','rb')
  if f then
    rawEvents={}
    for line in f:lines() do
      local fields={};for v in (line..'\t'):gmatch('(.-)\t') do fields[#fields+1]=v end
      if #fields>=5 and tonumber(fields[2]) and tonumber(fields[3]) then rawEvents[#rawEvents+1]={title=fields[1],start=tonumber(fields[2]),finish=tonumber(fields[3]),allDay=fields[4]=='1',color=fields[5]} end
    end
    f:close()
  end
  rebuildAgenda();SKIN:Bang('!UpdateMeter','*');SKIN:Bang('!Redraw')
end
function Render()
  local now=os.date('*t');rows=model.BuildMonth(year,month,first)
  text('MeterMonth',model.Months[month]:upper());set('MeterMonth','ToolTipText',model.Months[month]..' '..year..' | Click for today; scroll to change month')
  local wide=w>=2*h;local panelW=wide and h or w;local origin=wide and w-h or 0
  local margin=math.floor(h*.09+.5);local top=math.floor(h*.14+.5);local gap=math.floor(h*.02+.5)
  local cellW=(panelW-2*margin)/7
  local cellH=(h-margin-top-2*label*1.4-2*gap)/6
  local gridY=top+2*label*1.4+2*gap
  set('MeterMonth','X',(origin+margin+cellW*.5-label*.25)*scale);set('MeterMonth','Y',top*scale)
  set('MeterMonth','FontColor',accent)
  local badge=math.min(cellW,cellH)*1.02
  hide('MeterTodayGlass',true);hide('MeterTodaySolid',true)
  for c=1,7 do
    text('MeterWeek'..c,({'S','M','T','W','T','F','S'})[(c-1+first)%7+1])
    set('MeterWeek'..c,'X',(origin+margin+(c-.5)*cellW)*scale);set('MeterWeek'..c,'Y',(top+label*1.4+gap)*scale)
    local dow=(c-1+first)%7;set('MeterWeek'..c,'FontColor',(dow==0 or dow==6) and fg..',115' or fg..',191')
  end
  for i=1,42 do
    local c=(i-1)%7;local r=math.floor((i-1)/7);local day=rows[i]
    local current=day==now.day and year==now.year and month==now.month
    local x=origin+margin+(c+.5)*cellW;local cy=gridY+(r+.5)*cellH
    text('MeterDay'..i,day>0 and day or '')
    set('MeterDay'..i,'X',x*scale);set('MeterDay'..i,'Y',(cy-label*.66)*scale)
    set('MeterDay'..i,'FontColor',current and '255,255,255' or (((c+first)%7==0 or (c+first)%7==6) and fg..',115' or fg))
    hide('MeterDay'..i,day==0 or (current and mode==0))
    if current then
      local bx=(x+label*.04-badge/2)*scale;local by=(cy-label*.05-badge/2)*scale
      if mode==0 then
        set('MeterTodayGlass','ImageName',SKIN:GetVariable('@')..'Images\\today-'..now.day..'.png')
        set('MeterTodayGlass','X',bx);set('MeterTodayGlass','Y',by);set('MeterTodayGlass','W',badge*scale);set('MeterTodayGlass','H',badge*scale);hide('MeterTodayGlass',false)
      else
        set('MeterTodaySolid','X',bx);set('MeterTodaySolid','Y',by)
        set('MeterTodaySolid','Shape',string.format('Ellipse %.4f,%.4f,%.4f | Fill Color %s | StrokeWidth 0',badge*scale/2,badge*scale/2,badge*scale/2,accent));hide('MeterTodaySolid',false)
      end
    end
  end
  paintAgenda();SKIN:Bang('!UpdateMeter','*');SKIN:Bang('!Redraw')
end
function ChangeMonth(delta)
  year,month=model.Shift(year,month,delta)
  if year<1900 then year=1900;month=1 elseif year>9998 then year=9998;month=12 end
  Render()
end
function Today() local n=os.date('*t');year=n.year;month=n.month;Render() end
function ScrollEvents(delta) scroll=scroll+delta;paintAgenda();SKIN:Bang('!UpdateMeter','*');SKIN:Bang('!Redraw') end
function Initialize()
  model=dofile(SKIN:GetVariable('@')..'Scripts\\CalendarModel.lua')
  local n=os.date('*t');year=n.year;month=n.month;todayKey=os.date('%Y%m%d');tick=0;position='';rawEvents={};agenda={};scroll=0
  scale=tonumber(SKIN:GetVariable('Scale','1')) or 1
  w=tonumber(SKIN:ReplaceVariables(SKIN:GetVariable('CardWidth','200'))) or 200;h=tonumber(SKIN:ReplaceVariables(SKIN:GetVariable('CardHeight','200'))) or 200
  first=tonumber(SKIN:GetVariable('FirstDayOfWeek','0'))==1 and 1 or 0
  mode=tonumber(SKIN:GetVariable('StyleMode','0')) or 0
  label=math.max(10,math.floor(h*.058+.5))
  fg=mode==2 and '26,27,30' or '255,255,255';secondary=fg..',140'
  accent=mode==0 and '255,255,255' or (mode==2 and '215,0,21' or '255,59,48')
  card=mode==2 and '0,0,0,20' or '255,255,255,26'
  SKIN:Bang('!SetVariable','FG',fg);SKIN:Bang('!SetVariable','Secondary',secondary)
  SKIN:Bang('!SetVariable','Card',mode==2 and '255,255,255' or '26,27,30')
end
function Update()
  tick=tick+1
  if tick==1 then Render();LoadEvents();SKIN:Bang('!CommandMeasure','mEvents','Run') end
  if tick%60==0 then SKIN:Bang('!CommandMeasure','mEvents','Run') end
  if todayKey~=os.date('%Y%m%d') then todayKey=os.date('%Y%m%d');Today();rebuildAgenda() end
  do
    local pos=SKIN:GetX()..','..SKIN:GetY()
    if pos~=position or tick%60==0 then position=pos;SKIN:Bang('!CommandMeasure','mGlass','Run') end
  end
  return month
end
function SelfTest()
  local result=model.Test()
  local saved=rawEvents
  local n=os.date('*t');local start=dateStart(n)
  local tomorrow=os.time{year=n.year,month=n.month,day=n.day+1,hour=0}
  rawEvents={
    {title='Ongoing all-day',start=start-86400,finish=tomorrow+86400,allDay=true,color='#4B9EFF'},
    {title='Timed today',start=start+36000,finish=start+39600,allDay=false,color='#4B9EFF'},
    {title='Timed today',start=start+36000,finish=start+39600,allDay=false,color='#4B9EFF'},
    {title='Outside lookahead',start=start+100*86400,finish=start+101*86400,allDay=true,color='#4B9EFF'}
  }
  rebuildAgenda()
  assert(#agenda==3 and agenda[1].title=='Events today' and agenda[2].title=='Ongoing all-day' and agenda[3].title=='Timed today','Agenda grouping/deduplication/lookahead failed')
  local encoded=safeText(string.char(194,176));assert(encoded=='[\\176]','UTF-8 bridge conversion failed')
  rawEvents=saved;scroll=0;rebuildAgenda();Render()
  result=result..'; agenda overlap, all-day sort, deduplication, lookahead and UTF-8 bridge'
  local f=assert(io.open(SKIN:GetVariable('@')..'Cache\\self-test.txt','w'));f:write(result);f:close()
end
