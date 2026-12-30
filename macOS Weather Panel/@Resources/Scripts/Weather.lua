-- Rainmeter presentation + refresh scheduler. Weather I/O runs in a hidden worker.
local last, tick, due, failures, state = '', 0, 1, 0, {}
-- Rainmeter 4.5's Lua bang bridge uses the Windows ANSI code page.
local degree = string.char(176)
local glassPosition = ''
function ApplyGlass()
  local measure=SKIN:GetMeasure('mGlass')
  if not measure or tonumber(SKIN:GetVariable('Glass','1'))~=1 then return end
  local path=measure:GetStringValue():gsub('^%s+',''):gsub('%s+$','')
  local f=io.open(path,'rb')
  if not f then return end
  local signature=f:read(8);f:close()
  if signature~=string.char(137)..'PNG\r\n'..string.char(26)..'\n' then return end
  SKIN:Bang('!SetOption','MeterGlass','ImageName',path)
  SKIN:Bang('!ShowMeter','MeterGlass')
  SKIN:Bang('!HideMeter','MeterBackground')
  SKIN:Bang('!UpdateMeter','MeterGlass');SKIN:Bang('!Redraw')
end
local function option(m,k,v)
  if SKIN:GetMeter(m) then SKIN:Bang('!SetOption',m,k,tostring(v)) end
end
local function text(m,v)
  -- The weather cache is UTF-8; normalize its degree symbol for Lua bangs.
  option(m,'Text',(v or '--'):gsub(string.char(194,176),degree))
end
local function icon(m,name)
  option(m,'ImageName',SKIN:GetVariable('@')..'Icons\\'..SKIN:GetVariable('IconSet')..'\\'..(name or 'cloudy')..'.png')
end
function Initialize()
  local light = tonumber(SKIN:GetVariable('Theme')) == 1
  SKIN:Bang('!SetVariable','FG',light and '30,31,35' or '255,255,255')
  SKIN:Bang('!SetVariable','Secondary',light and '30,31,35,153' or '255,255,255,153')
  SKIN:Bang('!SetVariable','Card',light and '250,250,252,250' or '26,27,30,250')
  SKIN:Bang('!SetVariable','Separator',light and '0,0,0,28' or '255,255,255,32')
  SKIN:Bang('!SetVariable','BarBG',light and '0,0,0,20' or '255,255,255,20')
  SKIN:Bang('!SetVariable','BarFG',light and '30,31,35,128' or '255,255,255,128')
  if light and SKIN:GetVariable('IconSet') == 'mono-light' then SKIN:Bang('!SetVariable','IconSet','mono-dark') end
end
function Refresh()
  SKIN:Bang('!CommandMeasure','mForce','Run')
  due=tick+math.max(60,tonumber(SKIN:GetVariable('RefreshSeconds')) or 1800)
end
function Update()
  tick=tick+1
  if SKIN:GetMeasure('mGlass') and tonumber(SKIN:GetVariable('Glass','1'))==1 then
    local pos=tostring(SKIN:GetX())..','..tostring(SKIN:GetY())
    if pos~=glassPosition or tick%60==0 then
      glassPosition=pos
      SKIN:Bang('!CommandMeasure','mGlass','Run')
    end
  end
  if tick >= due then
    SKIN:Bang('!CommandMeasure','mFetch','Run')
    due=tick+math.max(60,tonumber(SKIN:GetVariable('RefreshSeconds')) or 1800)
  end
  local f=io.open(SKIN:GetVariable('@')..'Cache\\weather.txt','rb')
  if not f then return 0 end
  local data=f:read('*a');f:close()
  if data==last then return 0 end
  last=data; state={}
  for k,v in data:gmatch('([^\r\n=]+)=([^\r\n]*)') do state[k]=v end
  if state.Status=='Offline' then
    failures=math.min(failures+1,7)
    due=tick+math.min(300,5*2^(failures-1))
  else failures=0 end
  text('MeterCity',state.City)
  text('MeterTemperature',(state.Temperature or '--')..degree)
  text('MeterPanelTemperature',(state.Temperature or '--')..degree)
  text('MeterCondition',state.Condition)
  text('MeterHighLow','H:'..(state.High or '--')..degree..'  L:'..(state.Low or '--')..degree)
  local tip=(state.Status=='Offline' and ('Offline: '..(state.Error or '')..' | Last good forecast retained') or ('Updated '..(state.Updated or '')..' ('..(state.Timezone or '')..')'))..' | Open-Meteo'
  for _,m in ipairs({'MeterBackground','MeterGlass','MeterPanelBackground','MeterPanelTemperature','MeterCurrentIcon','MeterPanelIcon'}) do option(m,'ToolTipText',tip) end
  icon('MeterCurrentIcon',state.Icon);icon('MeterPanelIcon',state.Icon)
  text('MeterStatus',state.Status=='Offline' and 'Offline - click to retry' or '')
  for i=1,6 do
    local p='Hour'..i
    local hidden=i>(tonumber(state.HourCount) or 0)
    for _,suffix in ipairs({'Time','Value','Icon'}) do option('Meter'..p..suffix,'Hidden',hidden and 1 or 0) end
    text('Meter'..p..'Time',state[p..'Time']);text('Meter'..p..'Value',state[p..'Value']);icon('Meter'..p..'Icon',state[p..'Icon'])
  end
  for i=1,5 do
    local p='Day'..i
    for _,suffix in ipairs({'Name','Low','High','Icon','Bar'}) do option('Meter'..p..suffix,'Hidden',i>(tonumber(state.DayCount) or 0) and 1 or 0) end
    text('Meter'..p..'Name',state[p..'Name']);text('Meter'..p..'Low',(state[p..'Low'] or '--')..degree);text('Meter'..p..'High',(state[p..'High'] or '--')..degree);icon('Meter'..p..'Icon',state[p..'Icon'])
    local w=(tonumber(SKIN:GetVariable('ForecastWidth')) or 288)-24
    local scale=tonumber(SKIN:GetVariable('Scale')) or 1
    local barW=w*0.52*scale
    local start=math.max(0,math.min(1,tonumber(state[p..'Start']) or 0))
    local len=math.max(0,math.min(1-start,tonumber(state[p..'Width']) or 1))
    local actual=math.min(barW,math.max(4*scale,len*barW))
    local offset=math.min(barW-actual,start*barW)
    option('Meter'..p..'Bar','Shape2',string.format('Rectangle %.4f,0,%.4f,%.4f,%.4f | Fill Color #BarFG# | StrokeWidth 0',offset,actual,4*scale,2*scale))
  end
  SKIN:Bang('!UpdateMeter','*');SKIN:Bang('!Redraw')
  return 1
end
