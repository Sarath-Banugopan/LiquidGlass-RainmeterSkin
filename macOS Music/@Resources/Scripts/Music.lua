-- Music.lua — layout + now-playing glue for the macOS Music skin.
--
-- The plasmoid picks one of four layouts from the widget's aspect ratio
-- (main.qml: square / wide / bar / tallwide). Rainmeter has no layout engine,
-- so every position, size and font in this skin comes from here: the Lua reads
-- the skin's current size, picks the layout with the same breakpoints, and
-- pushes the resulting geometry into #Variables# the meters read. It also
-- consumes Cache\state.lua (written by NowPlaying.ps1) and schedules the
-- C# glass / album-art renders when any of their inputs change.

local geoW, geoH, geoX, geoY = 200, 200, 0, 0
local tick = 0

local lastLayoutSig = ''
local lastTextSig = ''
local lastRenderSig = ''
local pendingSig = ''
local pendingTicks = 0

local lyricsEngine
local lyricsOn = false
local stateTable = nil
local lyrics = { state = 'idle', lines = {}, key = '', index = -2 }
local currentPos = 0

-- Forward declaration. dumpDebug() calls the lyrics loader before the loader
-- is defined; a bare `local function` there would resolve to a nil global and
-- abort the whole update before any meter was written.
local loadLyricsFile

-- Rainmeter's FontSize is in points; the QML sizes are pixels (96 DPI).
local function pt(px) return px * 0.75 end

local anchorPos = 0
local anchorTick = 0
local lastSeq = -1
local duration = 0

local function clamp(v, a, b)
    if v < a then return a elseif v > b then return b else return v end
end

local function round(v) return math.floor(v + 0.5) end

local function unicodeText(s)
    local out={};local i=1;s=tostring(s)
    while i<=#s do
        local a=s:byte(i);local cp=a;local n=1
        if a>=194 and a<224 then n=2;cp=(a-192)*64+(s:byte(i+1) or 128)-128
        elseif a>=224 and a<240 then n=3;cp=(a-224)*4096+((s:byte(i+1) or 128)-128)*64+(s:byte(i+2) or 128)-128
        elseif a>=240 then n=4;cp=65535 end
        if a<128 and a~=35 and a~=91 and a~=93 then out[#out+1]=string.char(a)
        elseif cp<65535 then out[#out+1]='['..string.char(92)..cp..']' else out[#out+1]='?' end
        i=i+n
    end
    return table.concat(out)
end
local function setVar(name, value)
    if name=='TrackText' or name=='ArtistText' or name:match('^LyricsT%d$') then value=unicodeText(value) end
    SKIN:Bang('!SetVariable', name, tostring(value))
end

local function updateMeters()
    SKIN:Bang('!UpdateMeter', '*')
    SKIN:Bang('!Redraw')
end

local function num(name, fallback)
    local v = tonumber(SKIN:GetVariable(name))
    if v == nil then return fallback end
    return v
end

-- ---------------------------------------------------------------------------
-- inputs
-- ---------------------------------------------------------------------------

local function readGeo()
    local m = SKIN:GetMeasure('MeasureGeo')
    if not m then return nil end
    local s = m:GetStringValue()
    local w, h, x, y = string.match(s or '', '(%-?%d+)/(%-?%d+)/(%-?%d+)/(%-?%d+)')
    if not w then return nil end
    return { w = tonumber(w), h = tonumber(h), x = tonumber(x), y = tonumber(y) }
end

local function readState()
    local path = SKIN:GetVariable('@') .. 'Cache\\state.lua'
    local chunk = loadfile(path)
    if not chunk then return nil end
    local ok, t = pcall(chunk)
    if ok and type(t) == 'table' then return t end
    return nil
end

-- ---------------------------------------------------------------------------
-- layout (ported breakpoints + geometry from main.qml / the four layouts)
-- ---------------------------------------------------------------------------

local function iconRow(iconSize, gap)
    local box = iconSize * 1.6
    local width = box * 3 + gap * 2
    return box, width
end

local function resolveLayout(w, h)
    local ar = w / math.max(1, h)
    local forced = string.lower(SKIN:GetVariable('Layout') or 'auto')
    local name
    if forced == 'square' or forced == 'wide' or forced == 'bar' or forced == 'tall' then
        name = forced
    elseif ar >= 3.0 then
        name = 'bar'
    elseif ar >= 1.6 then
        name = 'wide'
    elseif ar <= 0.85 and h >= w * 1.55 then
        name = 'tall'
    else
        name = 'square'
    end

    local cornerRadius = num('CornerRadius', 100)
    local L = { name = name, w = w, h = h, showBar = false, showTime = false, showLyrics = false, align = 'Center' }

    if name == 'square' then
        local s = math.min(w, h)
        local m = round(s * 0.08)
        L.art = { mode = 'card', x = 0, y = 0, w = w, h = h, radius = math.min(cornerRadius, s * 0.22) }

        local iconSize = math.max(20, round(s * 0.11))
        local box, rowW = iconRow(iconSize, round(s * 0.08))
        local rowX = round(w / 2 - rowW / 2)
        local ctrlY = h - m - box

        L.titleSize = math.max(13, round(s * 0.0683))
        L.titleH = round(s * 0.0735) + 4
        L.artistSize = math.max(9, round(s * 0.0494))
        L.artistH = math.max(13, round(s * 0.0504)) + 4
        L.artistY = ctrlY - round(s * 0.04) - L.artistH
        L.titleY = L.artistY - 2 - L.titleH

        L.titleX, L.titleW = w / 2, w - 2 * m
        L.artistX, L.artistW = w / 2, w - 2 * m
        L.ctrl = { x = rowX, y = ctrlY, size = box, gap = round(s * 0.08), icon = iconSize }
        L.showBar, L.showTime, L.showLyrics = false, false, false

    elseif name == 'wide' then
        local s = h
        local m = round(h * 0.08)
        local contentW, contentH = w - 2 * m, h - 2 * m
        local timeSize = math.max(9, round(s * 0.046))
        local sliderH = 14 + timeSize + 4
        local topH = contentH - sliderH - round(s * 0.03)

        L.art = { mode = 'thumb', x = m, y = m, w = topH, h = topH, radius = round(topH * 0.08) }

        local rightX = m + topH + m
        local rightW = (w - m) - rightX
        local iconSize = math.max(20, round(s * 0.136))
        local gapRow = round(s * 0.06)
        local box, rowW = iconRow(iconSize, gapRow)
        local titleSize = math.max(11, round(s * 0.081))
        local titleH = round(s * 0.09) + 4
        local artistSize = math.max(9, round(s * 0.059))
        local artistH = math.max(11, round(s * 0.059)) + 4
        local infoH = titleH + artistH + 2
        local groupH = infoH + round(s * 0.03) + box
        local groupY = m + round(topH / 2 - groupH / 2)

        L.titleSize, L.titleH = titleSize, titleH
        L.artistSize, L.artistH = artistSize, artistH
        L.titleX, L.titleW = rightX + rightW / 2, rightW
        L.artistX, L.artistW = rightX + rightW / 2, rightW
        L.titleY = groupY
        L.artistY = groupY + titleH + 2
        L.ctrl = { x = round(rightX + rightW / 2 - rowW / 2), y = groupY + infoH + round(s * 0.03), size = box, gap = gapRow, icon = iconSize }

        L.barX, L.barW = m, contentW
        L.barY = h - m - timeSize - 4 - 14 + round((14 - 3) / 2)
        L.timeY = h - m - timeSize
        L.timeSize = timeSize
        L.showBar, L.showTime, L.showLyrics = true, true, true

        local btnH = round(s * 0.09)
        local btnFont = math.max(8, round(s * 0.05))
        local btnW = round(s * 0.0726) + round(s * 0.025) + math.floor(btnFont * 3.1) + round(s * 0.08)
        -- QML pins this to the top-right, where it collides with the centred
        -- title on a short card; the transport row's right edge is clear.
        L.btn = { x = w - m - btnW, y = round(L.ctrl.y + box / 2 - btnH / 2), w = btnW, h = btnH }

    elseif name == 'bar' then
        local pad = round(h * 0.12)
        local artH = h - 2 * pad
        L.art = { mode = 'thumb', x = pad, y = pad, w = artH, h = artH, radius = round(artH * 0.12) }

        local iconSize = math.max(14, round(h * 0.28))
        local gap = round(h * 0.08)
        local box, rowW = iconRow(iconSize, gap)
        local ctrlX = w - pad - rowW

        L.titleSize = math.max(8, round(h * 0.19))
        L.titleH = round(h * 0.26) + 2
        L.artistSize = math.max(6, round(h * 0.14))
        L.artistH = math.max(8, round(h * 0.15)) + 2
        L.titleX, L.titleW = pad + artH + pad, (ctrlX - round(pad * 0.5)) - (pad + artH + pad)
        L.artistX, L.artistW = L.titleX, L.titleW
        L.titleY = pad
        L.artistY = pad + L.titleH + 1
        L.titleAlign = 'Left'
        L.artistAlign = 'Left'
        L.ctrl = { x = ctrlX, y = round(h / 2 - box / 2), size = box, gap = gap, icon = iconSize }

        L.barX, L.barW, L.barH = L.titleX, L.titleW, 3
        L.barY = h - pad - 3
        L.showBar, L.showTime, L.showLyrics = true, false, false

    else -- tall
        local s = w
        local m = round(w * 0.08)
        local contentW = w - 2 * m
        L.art = { mode = 'thumb', x = m, y = m, w = contentW, h = contentW, radius = round(contentW * 0.08) }

        L.titleSize = math.max(11, round(s * 0.065))
        L.titleH = round(s * 0.08) + 4
        L.artistSize = math.max(9, round(s * 0.05))
        L.artistH = math.max(10, round(s * 0.055)) + 4
        L.titleX, L.titleW = m, contentW
        L.artistX, L.artistW = m, contentW
        L.titleY = m + L.art.h + round(s * 0.03)
        L.artistY = L.titleY + L.titleH + 2
        L.titleAlign = 'Left'
        L.artistAlign = 'Left'

        local timeSize = math.max(8, round(s * 0.038))
        local sliderH = 14 + timeSize + 4
        local iconSize = math.max(15, round(s * 0.102))
        local gap = round(s * 0.08)
        local box, rowW = iconRow(iconSize, gap)
        local ctrlY = h - m - sliderH - round(s * 0.03) - box
        L.ctrl = { x = round(w / 2 - rowW / 2), y = ctrlY, size = box, gap = gap, icon = iconSize }

        L.barX, L.barW = m, contentW
        L.barY = h - m - timeSize - 4 - 14 + round((14 - 3) / 2)
        L.timeY = h - m - timeSize
        L.timeSize = timeSize
        L.showBar, L.showTime, L.showLyrics = true, true, true

        local btnH = round(s * 0.075)
        local btnFont = math.max(7, round(s * 0.038))
        local btnW = round(s * 0.0528) + round(s * 0.02) + math.floor(btnFont * 3.1) + round(s * 0.08)
        L.btn = { x = w - m - btnW, y = m + L.art.h + round(s * 0.03) + L.titleH + L.artistH + 8, w = btnW, h = btnH }
    end

    L.align = L.titleAlign or 'Center'
    L.artistAlign = L.artistAlign or L.align
    L.barH = L.barH or 3
    L.timeSize = L.timeSize or 9
    return L
end

local function dumpDebug(L)
    if (SKIN:GetVariable('Debug') or '0') ~= '1' then return end
    -- One file per layout: every variant shares the skin's Cache folder, so a
    -- single debug file would be overwritten by whichever variant updated last.
    local id = SKIN:GetVariable('ConfigId') or 'default'
    local path = SKIN:GetVariable('@') .. 'Cache\\debug-' .. id .. '.txt'
    local f = io.open(path, 'w')
    if not f then return end
    local lines = {
        'geo=' .. geoW .. 'x' .. geoH .. ' @' .. geoX .. ',' .. geoY,
        'layout=' .. L.name .. ' card=' .. L.w .. 'x' .. L.h,
        'art=' .. L.art.mode .. ' ' .. round(L.art.w) .. 'x' .. round(L.art.h) .. ' @' .. round(L.art.x) .. ',' .. round(L.art.y) .. ' r=' .. round(L.art.radius),
        'title y=' .. round(L.titleY) .. ' size=' .. L.titleSize .. ' x=' .. round(L.titleX) .. ' w=' .. round(L.titleW),
        'artist y=' .. round(L.artistY) .. ' size=' .. L.artistSize,
        'ctrl x=' .. round(L.ctrl.x) .. ' y=' .. round(L.ctrl.y) .. ' box=' .. round(L.ctrl.size) .. ' gap=' .. round(L.ctrl.gap),
        'bar x=' .. round(L.barX or 0) .. ' y=' .. round(L.barY or 0) .. ' w=' .. round(L.barW or 0) .. ' h=' .. (L.barH or 0),
        'time y=' .. round(L.timeY or 0) .. ' size=' .. (L.timeSize or 0),
        'btn=' .. (L.btn and (round(L.btn.x) .. ',' .. round(L.btn.y) .. ' ' .. round(L.btn.w) .. 'x' .. round(L.btn.h)) or 'none'),
        'lyricsOn=' .. tostring(lyricsOn) .. ' state=' .. tostring(lyrics and lyrics.state) .. ' lines=' .. (lyrics and #lyrics.lines or 0),
        'lyricsTry=' .. tostring(lyrics and lyrics.try),
        'stateTitle=' .. tostring(stateTable and stateTable.title or 'NIL'),
        'resources=' .. tostring(SKIN:GetVariable('@')),
        'loadable=' .. tostring(loadfile(SKIN:GetVariable('@') .. 'Cache\\state.lua') ~= nil),
        'lyricsFile=' .. tostring(loadLyricsFile() ~= nil),
    }
    -- Every geometry variable the layout drives, so the generator can bake the
    -- same numbers into each variant's ini. Rainmeter sizes the skin window
    -- before the first update runs, so the ini defaults must already describe
    -- the right layout or the card ends up with dead space around it.
    local geomVars = {
        'ArtX', 'ArtY', 'ArtW', 'ArtH', 'ArtRadius', 'ArtMode',
        'TitleX', 'TitleY', 'TitleW', 'TitleH', 'TitleSize', 'TitleAlign',
        'ArtistX', 'ArtistY', 'ArtistW', 'ArtistH', 'ArtistSize', 'ArtistAlign',
        'IconSize', 'CtrlSize', 'CtrlY', 'PrevX', 'PlayX', 'NextX',
        'BarX', 'BarY', 'BarW', 'BarH', 'TimeY', 'TimeSize', 'ShowBar', 'ShowTime',
        'LyricsBtnX', 'LyricsBtnY', 'LyricsBtnW', 'LyricsBtnH', 'ShowLyricsBtn',
        'LyricsPad', 'LyricsSize',
        'LyricsY1', 'LyricsY2', 'LyricsY3', 'LyricsY4', 'LyricsY5',
    }
    for i = 1, #geomVars do
        lines[#lines + 1] = 'var=' .. geomVars[i] .. '=' .. tostring(SKIN:GetVariable(geomVars[i]))
    end
    f:write(table.concat(lines, '\n'))
    f:close()
end

local function applyLayout(L)
    setVar('LayoutActive', L.name)
    setVar('IconSize', string.format('%.1f', L.ctrl.icon))
    lastIconSig = ''

    setVar('ArtX', L.art.x)
    setVar('ArtY', L.art.y)
    setVar('ArtW', L.art.w)
    setVar('ArtH', L.art.h)
    setVar('ArtRadius', round(L.art.radius))
    setVar('ArtMode', L.art.mode)

    setVar('TitleX', round(L.titleX))
    setVar('TitleY', round(L.titleY))
    setVar('TitleW', round(L.titleW))
    setVar('TitleH', round(L.titleH))
    setVar('TitleSize', string.format('%.2f', pt(L.titleSize)))
    setVar('TitleAlign', L.align)

    setVar('ArtistX', round(L.artistX))
    setVar('ArtistY', round(L.artistY))
    setVar('ArtistW', round(L.artistW))
    setVar('ArtistH', round(L.artistH))
    setVar('ArtistSize', string.format('%.2f', pt(L.artistSize)))
    setVar('ArtistAlign', L.artistAlign)

    local box = L.ctrl.size
    local gap = L.ctrl.gap
    setVar('CtrlSize', round(box))
    setVar('CtrlY', round(L.ctrl.y))
    setVar('PrevX', round(L.ctrl.x))
    setVar('PlayX', round(L.ctrl.x + box + gap))
    setVar('NextX', round(L.ctrl.x + 2 * (box + gap)))

    setVar('BarX', round(L.barX or 0))
    setVar('BarY', round(L.barY or 0))
    setVar('BarW', round(L.barW or 0))
    setVar('BarH', L.barH)
    setVar('TimeY', round(L.timeY or 0))
    setVar('TimeSize', string.format('%.2f', pt(L.timeSize)))
    setVar('ShowBar', L.showBar and 1 or 0)
    setVar('ShowTime', L.showTime and 1 or 0)

    if L.btn then
        setVar('LyricsBtnX', round(L.btn.x))
        setVar('LyricsBtnY', round(L.btn.y))
        setVar('LyricsBtnW', round(L.btn.w))
        setVar('LyricsBtnH', round(L.btn.h))
        setVar('ShowLyricsBtn', L.showLyrics and 1 or 0)
    else
        setVar('ShowLyricsBtn', 0)
        setVar('LyricsBtnX',0)
        setVar('LyricsBtnY',0)
        setVar('LyricsBtnW',0)
        setVar('LyricsBtnH',0)
    end

    -- Lyrics block geometry: five lines around the active one, always inside
    -- the card. A short card cannot fit the full-size line height, and lines
    -- that spill past the card stretch the skin window beyond the card's own
    -- size, which leaves dead space under the glass.
    local pad = round(L.w * 0.06)
    local size = math.max(11, round(L.w * 0.052))
    local lineH = round(size * 2.1)
    local availH = L.h - 2 * pad
    if 5 * lineH > availH then
        lineH = math.max(6, math.floor(availH / 5))
        size = math.max(8, round(lineH / 2.1))
    end
    local midY = round(L.h * 0.52)
    setVar('LyricsLineH',lineH)
    setVar('LyricsPad', pad)
    setVar('LyricsSize', string.format('%.2f', pt(size)))
    for i = 1, 5 do
        local y = midY + (i - 3) * lineH
        y = math.max(pad, math.min(L.h - pad, y))
        setVar('LyricsY' .. i, round(y))
    end

    updateMeters()
    dumpDebug(L)
end

-- ---------------------------------------------------------------------------
-- state -> skin
-- ---------------------------------------------------------------------------

local function hexToRgb(hex)
    if type(hex) ~= 'string' then return nil end
    local r, g, b = string.match(hex, '^#(%x%x)(%x%x)(%x%x)$')
    if not r then return nil end
    return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
end

local function formatTime(sec)
    sec = math.max(0, math.floor(sec or 0))
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then
        return string.format('%d:%02d:%02d', h, m, s)
    end
    return string.format('%d:%02d', m, s)
end

local function palette(state)
    local style = SKIN:GetVariable('Style') or 'glass'
    local appearance = SKIN:GetVariable('Appearance') or 'dark'
    local hasArt = state ~= nil and type(state.cover) == 'string' and state.cover ~= ''

    local text
    if style == 'glass' then
        text = { 255, 255, 255 }
    elseif hasArt then
        -- Solid follows the sampled brightness (MacOSColors.effectiveLight)
        if state.isDark == false then text = { 26, 27, 30 } else text = { 255, 255, 255 } end
    elseif appearance == 'light' then
        text = { 26, 27, 30 }
    else
        text = { 255, 255, 255 }
    end

    local accent = text
    if hasArt then
        local r, g, b = hexToRgb(state.primary)
        if r then accent = { r, g, b } end
    end
    return text, accent
end

local lastIconSig = ''

-- The plasmoid ships its own SVGs (play triangle with rounded corners, two
-- triangles for prev/next). Rainmeter's icon fonts only have bar+triangle
-- versions, so the geometry is rebuilt here as vector shapes.
local function pt(x, y, s) return string.format('%.1f,%.1f', x * s, y * s) end

local function iconPaths(s)
    local function tri(a, b, c)
        return pt(a[1], a[2], s) .. ' | LineTo ' .. pt(b[1], b[2], s) .. ' | LineTo ' .. pt(c[1], c[2], s) .. ' | ClosePath 1'
    end
    return {
        play = tri({ 0.105, 0.053 }, { 1.0, 0.5 }, { 0.105, 0.947 }),
        prevA = tri({ 0.539, 0.198 }, { 0.0, 0.5 }, { 0.539, 0.802 }),
        prevB = tri({ 1.0, 0.198 }, { 0.461, 0.5 }, { 1.0, 0.802 }),
        nextA = tri({ 0.461, 0.198 }, { 1.0, 0.5 }, { 0.461, 0.802 }),
        nextB = tri({ 0.0, 0.198 }, { 0.539, 0.5 }, { 0.0, 0.802 }),
    }
end

local function setIcons(color, s, playing)
    local P = iconPaths(s)
    local fill = ' | Fill Color ' .. color .. ' | StrokeWidth 0'

    SKIN:Bang('!SetOption', 'MeterPrev', 'PathPrevA', P.prevA)
    SKIN:Bang('!SetOption', 'MeterPrev', 'PathPrevB', P.prevB)
    SKIN:Bang('!SetOption', 'MeterPrev', 'Shape', 'Path PathPrevA' .. fill)
    SKIN:Bang('!SetOption', 'MeterPrev', 'Shape2', 'Path PathPrevB' .. fill)

    SKIN:Bang('!SetOption', 'MeterNext', 'PathNextA', P.nextA)
    SKIN:Bang('!SetOption', 'MeterNext', 'PathNextB', P.nextB)
    SKIN:Bang('!SetOption', 'MeterNext', 'Shape', 'Path PathNextA' .. fill)
    SKIN:Bang('!SetOption', 'MeterNext', 'Shape2', 'Path PathNextB' .. fill)

    SKIN:Bang('!SetOption', 'MeterPlay', 'PathPlayA', P.play)
    if playing then
        local barW, barH, radius = 0.306 * s, 0.894 * s, 0.055 * s
        local left = string.format('Rectangle %.1f,%.1f,%.1f,%.1f,%.1f', 0.132 * s, 0.053 * s, barW, barH, radius)
        local right = string.format('Rectangle %.1f,%.1f,%.1f,%.1f,%.1f', 0.562 * s, 0.053 * s, barW, barH, radius)
        SKIN:Bang('!SetOption', 'MeterPlay', 'Shape', left .. fill)
        SKIN:Bang('!SetOption', 'MeterPlay', 'Shape2', right .. fill)
    else
        SKIN:Bang('!SetOption', 'MeterPlay', 'Shape', 'Path PathPlayA' .. fill)
        SKIN:Bang('!SetOption', 'MeterPlay', 'Shape2', 'Rectangle 0,0,0,0 | Fill Color 0,0,0,0 | StrokeWidth 0')
    end

    SKIN:Bang('!UpdateMeter', 'MeterPrev')
    SKIN:Bang('!UpdateMeter', 'MeterPlay')
    SKIN:Bang('!UpdateMeter', 'MeterNext')
end

-- ---------------------------------------------------------------------------
-- lyrics
--
-- Rainmeter's Lua has no HTTP client, so Lyrics.ps1 does the lrclib request and
-- writes Cache\lyrics.lua; this script only loads and renders it.
-- ---------------------------------------------------------------------------

function loadLyricsFile()
    local chunk = loadfile(SKIN:GetVariable('@') .. 'Cache\\lyrics.lua')
    if not chunk then return nil end
    local ok, t = pcall(chunk)
    if ok and type(t) == 'table' then return t end
    return nil
end

-- Visibility is a variable rather than !ShowMeter/!HideMeter: those override a
-- meter's Hidden option, which already drives layout and art fallbacks.
local function setLyricsVisible(on)
    setVar('LyricsVisible', on and 1 or 0)
    SKIN:Bang('!UpdateMeter', '*')
    SKIN:Bang('!Redraw')
end

local function renderLyrics()
    if lyricsEngine then lyricsEngine:Render() end
end
function SeekToLine(slot) if lyricsEngine then lyricsEngine:Seek(tonumber(slot)) end end
function ScrollLyrics(delta) if lyricsEngine then lyricsEngine:Scroll(tonumber(delta));updateMeters() end end
function LyricsFinished() if lyricsEngine then lyricsEngine:Finished();updateMeters() end end
local function pollLyrics()
    if lyricsEngine then lyricsEngine:Update(stateTable,currentPos,tick) end
end
local function applyState(state, L)
    local text, accent = palette(state)
    local textColor = string.format('%d,%d,%d,255', text[1], text[2], text[3])
    local subColor = string.format('%d,%d,%d,140', text[1], text[2], text[3])
    local accentColor = string.format('%d,%d,%d,255', accent[1], accent[2], accent[3])
    local iconColor = textColor

    local title = (state and state.title ~= '' and state.title) or 'Not Playing'
    local artist = (state and state.artist ~= '' and state.artist) or '—'
    local playing = state ~= nil and state.state == 'playing'
    local durationSec = (state and tonumber(state.duration)) or 0
    duration = durationSec

    -- position: anchor to each fresh snapshot, extrapolate between them
    if state and tonumber(state.at) ~= lastSeq then
        lastSeq = tonumber(state.at)
        anchorPos = tonumber(state.position) or 0
        anchorTick = tick
    end

    local pos = anchorPos
    if playing then
        pos = anchorPos + (tick - anchorTick) * 0.25
        if durationSec > 0 then pos = math.min(pos, durationSec) end
    end

    currentPos = pos

    local barW = num('BarW', 0)
    local fillW = 0
    if durationSec > 0 and barW > 0 then
        fillW = math.floor(barW * clamp(pos / durationSec, 0, 1) + 0.5)
    end

    local iconSize = num('IconSize', 22)
    local iconSig = iconColor .. '|' .. tostring(playing) .. '|' .. string.format('%.1f', iconSize)
    if iconSig ~= lastIconSig then
        lastIconSig = iconSig
        setIcons(iconColor, iconSize, playing)
    end

    local sig = table.concat({
        title, artist, textColor, subColor, accentColor,
        tostring(fillW), formatTime(pos), formatTime(durationSec)
    }, '|')
    if sig == lastTextSig then return end
    lastTextSig = sig

    setVar('TrackText', title)
    setVar('ArtistText', artist)
    setVar('TextColor', textColor)
    setVar('SubTextColor', subColor)
    setVar('IconColor', iconColor)
    setVar('AccentColor', accentColor)
    setVar('FillW', fillW)
    setVar('PosText', formatTime(pos))
    setVar('LenText', formatTime(durationSec))
    updateMeters()

    if lyricsOn then renderLyrics() end
end

-- ---------------------------------------------------------------------------
-- render scheduling (glass + album art are expensive, so debounce them)
-- ---------------------------------------------------------------------------

-- Render.ps1 cannot push the finished image paths into this skin with a bang:
-- #CURRENTCONFIG# is the skin folder, so a bang would land on every layout in
-- it. The script writes Cache\render-<ConfigId>.lua instead and the skin
-- picks the result up here.
local lastRenderResult = ''

local function applyRenderResult()
    local id = SKIN:GetVariable('ConfigId') or 'default'
    local path = SKIN:GetVariable('@') .. 'Cache\\render-' .. id .. '.lua'
    local f = io.open(path, 'r')
    if not f then return end
    local body = f:read('*a')
    f:close()
    if body == lastRenderResult then return end
    lastRenderResult = body

    local chunk = loadfile(path)
    if not chunk then return end
    local ok, t = pcall(chunk)
    if not ok or type(t) ~= 'table' then return end

    if t.glass and t.glass ~= '' then setVar('CardImage', t.glass) end
    setVar('ArtImage', (t.art and t.art ~= '') and t.art or '#@#Images\\blank.png')
    setVar('HasArt', t.hasArt or 0)
    updateMeters()
end

local function maybeRender(L)
    local coverKey = ''
    if stateTable and stateTable.coverKey then coverKey = stateTable.coverKey end
    local sig = table.concat({
        L.name, geoW, geoH, geoX, geoY, L.art.mode, round(L.art.w), round(L.art.h), round(L.art.radius),
        coverKey, SKIN:GetVariable('Style'), SKIN:GetVariable('Appearance'), lyricsOn and 1 or 0
    }, '|')

    if sig == lastRenderSig then return end
    if sig ~= pendingSig then
        pendingSig = sig
        pendingTicks = 3
        return
    end
    pendingTicks = pendingTicks - 1
    if pendingTicks > 0 then return end

    lastRenderSig = sig
    local args = string.format(
        '-W %d -H %d -SkinX %d -SkinY %d -ArtMode %s -ArtW %d -ArtH %d -ArtRadius %.1f%s',
        geoW, geoH, geoX, geoY, L.art.mode, round(L.art.w), round(L.art.h), L.art.radius,
        lyricsOn and ' -Lyrics' or '')
    setVar('RenderArgs', args)
    SKIN:Bang('!CommandMeasure', 'MeasureRender', 'Run')
end

-- ---------------------------------------------------------------------------
-- actions
-- ---------------------------------------------------------------------------

function SeekToMouse(mx)
    mx = tonumber(mx)
    local barX = num('BarX', 0)
    local barW = num('BarW', 0)
    if not mx or barW <= 0 or duration <= 0 or not stateTable or not stateTable.canSeek then return end
    local rel = clamp((mx - barX) / barW, 0, 1)
    local target = rel * duration
    anchorPos = target
    anchorTick = tick
    setVar('SeekSeconds', string.format('%.2f', target))
    SKIN:Bang('!UpdateMeasure','MeasureSeek');SKIN:Bang('!CommandMeasure', 'MeasureSeek', 'Run')
end

function ToggleLyrics()
    lyricsOn=not lyricsOn
    lastRenderSig=''
    setVar('LyricsBtnColor',lyricsOn and '255,255,255,120' or '255,255,255,75')
    lyricsEngine:SetVisible(lyricsOn,stateTable)
    updateMeters()
end
function RefreshLyrics(force)
    if lyricsEngine then lyricsEngine:Refresh(force==true);updateMeters() end
end
function MediaAction(action)
    if not stateTable then return end
    if action=='next' and not stateTable.canNext then return end
    if action=='prev' and not stateTable.canPrev then return end
    if action=='playpause' and not stateTable.canPlay and not stateTable.canPause then return end
    setVar('MediaAction',action)
    SKIN:Bang('!UpdateMeasure','MeasureAction');SKIN:Bang('!CommandMeasure','MeasureAction','Run')
end
-- ---------------------------------------------------------------------------
-- lifecycle
-- ---------------------------------------------------------------------------

function Update()
    tick = tick + 1
    stateTable = nil

    local geo = readGeo()
    if geo and geo.w > 0 and geo.h > 0 then
        geoW, geoH, geoX, geoY = geo.w, geo.h, geo.x, geo.y
    end

    stateTable = readState()
    if stateTable and tonumber(stateTable.at) and os.time()*1000-stateTable.at>10000 then stateTable=nil end
    if tick%20==0 then SKIN:Bang('!CommandMeasure','MeasureBridge','Run') end

    -- Card size comes from the ini, not from the window: the window is sized by
    -- these meters, so measuring it would feed our own output back in.
    geoW = num('CardW', 200)
    geoH = num('CardH', 200)

    local L = resolveLayout(geoW, geoH)
    local layoutSig = table.concat({ L.name, geoW, geoH, round(L.art.w), round(L.art.h) }, '|')
    if layoutSig ~= lastLayoutSig then
        applyLayout(L)
        lastLayoutSig = layoutSig
        lastTextSig = ''
    end

    applyState(stateTable, L)

    pollLyrics()

    if tick%240==0 then lastRenderSig='' end
    maybeRender(L)
    applyRenderResult()
    dumpDebug(L)
end

function Initialize()
    lyricsEngine=dofile(SKIN:GetVariable('@')..'Scripts\\LyricsView.lua').New(SKIN,setVar,lyrics)
    tick = 0
    lastLayoutSig = ''
    lastTextSig = ''
    lastRenderSig = ''
    pendingSig = ''
    pendingTicks = 0
end
