--!nocheck
--[[
MenuBase — reusable Drawing-based menu framework for Roblox executors.

Load it, create a menu, declare tabs, start it:

    local MenuBase = loadstring(readfile("menu_base.lua"))()
    local menu = MenuBase.new({
        brand = "myscript.xyz",
        handle = "__MyMenu",          -- _G handle for stop/toggle/state
        store = cfg,                   -- your plain config table
        accentKey = "accent",          -- optional: store key holding a Color3 accent
        configDir = "myscript",        -- folder used by saveConfig/loadConfig
    })
    menu:addTab("Main", function(b)
        local g = b:group("Main", 10, 44, 300, 366, true)
        g:check("Enabled", cfg, "enabled")
        g:slider("Speed", cfg, "speed", 1, 100, { suffix = "%", decimals = 1 })
        g:combo({ "Low", "Medium", "High" }, cfg, "quality")
        g:colorRow("Color", cfg, "color")
        g:button("Do Thing", function() menu:toast("done") end)
        g:endGroup()
    end)
    menu:start()

Everything is drawn with the executor's `Drawing` library (Square / Circle /
Line / Text only — no rounded-rect primitive), so rounded corners are built
from 4 circles + 2 squares and borders are a 1px-larger backing shape.
]]

local MenuBase = {}

local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end
local function hex(h)
    h = tostring(h):gsub("#", "")
    return Color3.fromRGB(tonumber(h:sub(1, 2), 16) or 0, tonumber(h:sub(3, 4), 16) or 0, tonumber(h:sub(5, 6), 16) or 0)
end

local function toHex(c)
    return string.format("#%02X%02X%02X",
        math.clamp(math.floor(c.R * 255 + 0.5), 0, 255),
        math.clamp(math.floor(c.G * 255 + 0.5), 0, 255),
        math.clamp(math.floor(c.B * 255 + 0.5), 0, 255))
end

local function isColor(v)
    if typeof then
        if typeof(v) == "Color3" then return true end
    end
    return type(v) == "table" and type(v.R) == "number" and type(v.G) == "number" and type(v.B) == "number"
end

local function cl(a, b, t)
    return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

local function inRect(mx, my, x, y, w, h)
    return mx >= x and mx <= x + w and my >= y and my <= y + h
end

local function tw(s, size)
    local w = 0
    for ch in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        w = w + ((#ch > 1) and size or size * 0.56)
    end
    return w
end

local function rgbToHsv(c)
    local mx = math.max(c.R, c.G, c.B)
    local mn = math.min(c.R, c.G, c.B)
    local d = mx - mn
    local v = mx
    local s = (mx <= 0.0001) and 0 or d / mx
    local h = 0
    if d > 0.0001 then
        if mx == c.R then h = ((c.G - c.B) / d + (c.G < c.B and 6 or 0)) % 6
        elseif mx == c.G then h = (c.B - c.R) / d + 2
        else h = (c.R - c.G) / d + 4 end
        h = h * 60
    end
    return h, s, v
end

local function hsvToRgb(h, s, v)
    local c = v * s
    local x = c * (1 - math.abs((h / 60) % 2 - 1))
    local m = v - c
    local r, g, b = 0, 0, 0
    if h < 60 then r, g = c, x
    elseif h < 120 then r, g = x, c
    elseif h < 180 then g, b = c, x
    elseif h < 240 then g, b = x, c
    elseif h < 300 then r, b = x, c
    else r, b = c, x end
    return Color3.new(r + m, g + m, b + m)
end

local DEFAULT_THEME = {
    bg = hex("070709"), border = hex("16161F"), headerBg = hex("14141B"), line = hex("14141B"),
    groupBg = hex("09090C"), groupBr = hex("15151C"),
    track = hex("17171F"), trackHi = hex("3A3A44"), thumb = hex("26262E"), thumbBr = hex("35353F"),
    boxOff = hex("0A0A0E"), boxOffBr = hex("1E1E28"),
    textOff = hex("787884"), textOn = hex("F0F0F5"), labelOff = hex("7F7F8C"), labelOn = hex("D8D8E4"),
    valOff = hex("8B8B98"), white = hex("FFFFFF"),
    tabOff = hex("6F6F7A"), popupBg = hex("0C0C12"), popupBr = hex("1E1E2B"),
    comboBg = hex("0C0C11"), comboBr = hex("16161E"), comboText = hex("9B9BA8"),
    btnBg = hex("0D0D13"), btnHov = hex("161620"), btnBr = hex("1A1A24"), btnBrHov = hex("2E2E40"),
    rowText = hex("848490"), dim = hex("555562"), footer = hex("848490"),
    sep = hex("14141B"),
}

local DEFAULT_PALETTE = {
    hex("3B82F6"), hex("0EA5E9"), hex("22D3EE"), hex("FFFFFF"),
    hex("00FF00"), hex("3DF593"), hex("FB5B7A"), hex("FF0000"),
}

local ToggleType = Enum.UserInputType.MouseButton2

function MenuBase.new(opts)
    opts = opts or {}
    local UIS = game:GetService("UserInputService")
    local RunService = game:GetService("RunService")

    local W = opts.width or 628
    local H = opts.height or 444
    local CONTENT = { x = 10, y = 44, w = W - 20, h = H - 78 }

    local ToggleKeyName = opts.toggleKey or "RightShift"

    local T = setmetatable({}, { __index = DEFAULT_THEME })
    if opts.theme then for k, v in pairs(opts.theme) do T[k] = v end end

    local PALETTE = opts.palette or DEFAULT_PALETTE
    local GRID_COLS, GRID_ROWS, HUE_SEGS = 32, 14, 48

    local store = opts.store or {}
    local _accent = opts.accent or rgb(59, 130, 246)
    local function accent()
        if opts.accentKey then
            local c = store[opts.accentKey]
            if isColor(c) then return c end
        end
        return _accent
    end

    local m = { store = store, running = false, lastErr = nil }
    local running = false
    local connInput, connChanged, connRender

    -- =================================================================
    --  ui state
    -- =================================================================
    local menuVisible = opts.defaultVisible ~= false
    local activeTab = 1
    local tabDefs = {}
    local tabs = {}
    local chrome = {}
    local tabTexts = {}
    local indicator = nil
    local allObjs = {}
    local placedEntries = {}
    local caches = setmetatable({}, { __mode = "k" })
    local anims = {}
    local popups = {}
    local openPopup = nil
    local dragColorPart = nil
    local activeSlider = nil
    local capturingKey = nil
    local pressedBtn = nil
    local dragging = false
    local dragOffX, dragOffY = 0, 0
    local prevDown = false
    local indX, indW = 0, 0
    local lastVp = Vector2.new(1280, 720)
    local toast = { text = "", timer = 0 }
    local rebuildRequested = false
    local frame = { x = 0, y = 0, init = false, recenter = false }
    local lastFx, lastFy = nil, nil

    local curG = nil
    local curTab = nil
    local curY = 0
    local nextId = 0
    local function uid() nextId = nextId + 1; return nextId end

    local function animate(key, target, speed, dt)
        local cur = anims[key]
        if cur == nil then anims[key] = target; return target end
        local k = 1 - math.exp(-speed * dt)
        cur = cur + (target - cur) * k
        if math.abs(target - cur) < 0.001 then cur = target end
        anims[key] = cur
        return cur
    end

    -- =================================================================
    --  drawing primitives
    -- =================================================================
    local function make(kind, props)
        local o = Drawing.new(kind)
        if props then
            for k, v in pairs(props) do o[k] = v end
        end
        o.Visible = false
        caches[o] = { Visible = false }
        allObjs[#allObjs + 1] = o
        return o
    end

    local function rawSet(o, k, v)
        local c = caches[o]
        if not c then c = {}; caches[o] = c end
        if c[k] ~= v then c[k] = v; o[k] = v end
    end

    -- Rounded rect proxy: filled = 2 core squares + 4 corner circles.
    -- A border is the same proxy 1px larger on every side drawn behind its fill.
    local setp
    local function rrLayout(p)
        local x, y, w, h = p.x, p.y, p.w, p.h
        if w <= 0 or h <= 0 then return end
        local r = p.r
        if not p.filled then
            x = x - 1; y = y - 1; w = w + 2; h = h + 2
            r = r + 1
        end
        r = math.min(r, w * 0.5, h * 0.5)
        rawSet(p.main, "Position", Vector2.new(x + r, y))
        rawSet(p.main, "Size", Vector2.new(math.max(w - 2 * r, 0.001), h))
        rawSet(p.mid, "Position", Vector2.new(x, y + r))
        rawSet(p.mid, "Size", Vector2.new(w, math.max(h - 2 * r, 0.001)))
        local cx = { x + r, x + w - r, x + r, x + w - r }
        local cy = { y + r, y + r, y + h - r, y + h - r }
        for i = 1, 4 do
            rawSet(p.corners[i], "Radius", r)
            rawSet(p.corners[i], "Position", Vector2.new(cx[i], cy[i]))
        end
    end

    local function makeRR(filled, radius, props)
        local z = (props and props.ZIndex) or 5
        if not filled then z = z - 2 end
        local color = (props and props.Color) or rgb(255, 255, 255)
        local p = { __rr = true, filled = filled, r = radius, x = 0, y = 0, w = 1, h = 1, parts = {} }
        p.main = make("Square", { Filled = true, Color = color, Thickness = 1, ZIndex = z })
        p.mid = make("Square", { Filled = true, Color = color, Thickness = 1, ZIndex = z })
        p.corners = {}
        for i = 1, 4 do
            p.corners[i] = make("Circle", { Filled = true, Color = color, Radius = radius, Thickness = 1, NumSides = 12, ZIndex = z })
        end
        p.parts = { p.main, p.mid, p.corners[1], p.corners[2], p.corners[3], p.corners[4] }
        caches[p] = {}
        if props then
            for k, v in pairs(props) do setp(p, k, v) end
        end
        setp(p, "Visible", false)
        return p
    end

    setp = function(o, k, v)
        if type(o) == "table" and o.__rr then
            if k == "Position" then
                o.x = v.X; o.y = v.Y
                rrLayout(o)
            elseif k == "Size" then
                o.w = v.X; o.h = v.Y
                rrLayout(o)
            elseif k == "Color" then
                if o.cc ~= v then
                    o.cc = v
                    for i = 1, #o.parts do rawSet(o.parts[i], "Color", v) end
                end
            elseif k == "Transparency" then
                if o.tr ~= v then
                    o.tr = v
                    for i = 1, #o.parts do rawSet(o.parts[i], "Transparency", v) end
                end
            elseif k == "Visible" then
                if o.vv ~= v then
                    o.vv = v
                    for i = 1, #o.parts do rawSet(o.parts[i], "Visible", v) end
                end
            elseif k == "Thickness" then
                o.thick = v
                rrLayout(o)
            end
            return
        end
        rawSet(o, k, v)
    end

    local function apos(o, lx, ly)
        setp(o, "Position", Vector2.new(frame.x + lx, frame.y + ly))
    end

    local function reg(o, lx, ly, g)
        local e = { o = o, lx = lx, ly = ly, g = g }
        placedEntries[#placedEntries + 1] = e
        if g then g.entries[#g.entries + 1] = e end
        setp(o, "Position", Vector2.new(frame.x + lx, frame.y + ly))
        return o
    end

    -- =================================================================
    --  groups
    -- =================================================================
    local function beginGroup(title, x, y, w, h, scrollable)
        local g = {
            x = x, y = y, w = w, h = h, scrollY = 0, scrollable = scrollable or false,
            widgets = {}, entries = {}, objs = {}, tab = curTab, title = title,
            contentTop = y + 28, contentH = h - 29, contentHeight = 0,
        }
        local bg = makeRR(true, 4, { Color = T.groupBg, Size = Vector2.new(w, h), ZIndex = 2 })
        local br = makeRR(false, 4, { Color = T.groupBr, Size = Vector2.new(w, h), ZIndex = 3 })
        local ttl = make("Text", { Text = title, Size = 12.5, Color = accent(), Outline = false, ZIndex = 7 })
        local ln = make("Square", { Filled = true, Color = T.sep, Size = Vector2.new(w - 2, 1), Thickness = 1, ZIndex = 3 })
        reg(bg, x, y, nil); reg(br, x, y, nil); reg(ttl, x + 10, y + 4, nil); reg(ln, x + 1, y + 27, nil)
        g.objs = { bg, br, ttl, ln }
        g.titleObj = ttl
        g.bg, g.br = bg, br
        g.scrollBar = makeRR(true, 1.4, { Color = accent(), Size = Vector2.new(2.8, 24), ZIndex = 8 })
        curG = g
        curTab.groups[#curTab.groups + 1] = g
        curY = y + 28 + 8
        return g
    end

    local function endGroup()
        local g = curG
        if not g then return end
        local bottom = g.y + 28
        for i = 1, #g.widgets do
            local wd = g.widgets[i]
            local b = wd.baseY + wd.h
            if b > bottom then bottom = b end
        end
        g.contentHeight = bottom - (g.y + 28) + 6
        g.maxScroll = math.max(0, g.contentHeight - g.contentH - 8)
        curG = nil
        curY = 0
    end

    local function curLeft() return curG.x + 11 end
    local function curRight() return curG.x + curG.w - 11 - (curG.scrollable and 4 or 0) end

    local function addWidget(wd)
        local g = curG
        wd.g = g
        wd.baseY = wd.y
        g.widgets[#g.widgets + 1] = wd
        wd.rightX = curRight()
        return wd
    end

    local function pushObj(wd, o)
        wd.objs[#wd.objs + 1] = o
        return o
    end

    local function widgetPlace(wd, o, lx, ly)
        reg(o, lx, ly, wd.g or curG)
        return o
    end

    -- =================================================================
    --  popups
    -- =================================================================
    local function closePopup()
        if not openPopup then return end
        for i = 1, #openPopup.objs do setp(openPopup.objs[i], "Visible", false) end
        openPopup = nil
        dragColorPart = nil
    end

    local function makeComboPopup(wd, items)
        local p = { kind = "combo", wd = wd, items = items, w = wd.w }
        local ph = #items * 22 + 6
        p.ph = ph
        local bg = makeRR(true, 3, { Color = T.popupBg, Size = Vector2.new(wd.w, ph), ZIndex = 20 })
        local br = makeRR(false, 3, { Color = T.popupBr, Size = Vector2.new(wd.w, ph), ZIndex = 21 })
        local hl = makeRR(true, 2, { Color = accent(), Size = Vector2.new(wd.w - 8, 22), ZIndex = 22 })
        setp(hl, "Transparency", 0.82)
        local dot = make("Circle", { Filled = true, Color = accent(), Radius = 2.2, Thickness = 1, NumSides = 12, ZIndex = 24 })
        p.bg, p.br, p.hl, p.dot = bg, br, hl, dot
        p.objs = { bg, br, hl, dot }
        p.texts = {}
        for i = 1, #items do
            local t = make("Text", { Text = items[i], Size = 12, Color = T.textOff, Outline = false, ZIndex = 23 })
            p.texts[i] = t
            p.objs[#p.objs + 1] = t
        end
        return p
    end

    local function makePalettePopup(wd)
        local pw, ph = 192, 180
        return { kind = "palette", wd = wd, pw = pw, ph = ph, hue = 0, sat = 1, val = 1, built = false, objs = {} }
    end

    local function buildPalettePicker(p)
        if p.built then return end
        p.built = true
        local pw, ph = p.pw, p.ph
        local bg = makeRR(true, 5, { Color = T.popupBg, Size = Vector2.new(pw, ph), ZIndex = 20 })
        local br = makeRR(false, 5, { Color = T.popupBr, Size = Vector2.new(pw, ph), ZIndex = 21 })
        p.bg, p.br = bg, br
        p.objs[#p.objs + 1] = bg
        p.objs[#p.objs + 1] = br
        local cw, ch = 172 / GRID_COLS, 112 / GRID_ROWS
        p.grid = {}
        for r = 0, GRID_ROWS - 1 do
            for c = 0, GRID_COLS - 1 do
                local o = make("Square", { Filled = true, Color = rgb(255, 255, 255), Size = Vector2.new(cw + 1.2, ch + 1.2), Thickness = 1, ZIndex = 22 })
                p.grid[#p.grid + 1] = o
                p.objs[#p.objs + 1] = o
            end
        end
        p.hueSegs = {}
        local segW = 172 / HUE_SEGS
        for i = 0, HUE_SEGS - 1 do
            local o = make("Square", { Filled = true, Color = rgb(255, 0, 0), Size = Vector2.new(segW + 1.2, 10), Thickness = 1, ZIndex = 22 })
            p.hueSegs[#p.hueSegs + 1] = o
            p.objs[#p.objs + 1] = o
        end
        p.presets = {}
        for i = 1, 8 do
            local o = make("Square", { Filled = true, Color = PALETTE[i] or rgb(255, 255, 255), Size = Vector2.new(18, 14), Thickness = 1, ZIndex = 23 })
            p.presets[i] = o
            p.objs[#p.objs + 1] = o
        end
        p.marker = make("Circle", { Filled = false, Color = rgb(255, 255, 255), Radius = 4.5, Thickness = 1.5, NumSides = 16, ZIndex = 24 })
        p.hueMark = make("Square", { Filled = true, Color = rgb(255, 255, 255), Size = Vector2.new(4, 13), Thickness = 1, ZIndex = 24 })
        p.objs[#p.objs + 1] = p.marker
        p.objs[#p.objs + 1] = p.hueMark
    end

    local function updatePaletteFromMouse(p, lmx, lmy)
        if dragColorPart == "sv" then
            p.sat = math.clamp((lmx - (p.lx + 10)) / 172, 0, 1)
            p.val = math.clamp(1 - (lmy - (p.ly + 10)) / 112, 0, 1)
        elseif dragColorPart == "hue" then
            p.hue = math.clamp((lmx - (p.lx + 10)) / 172, 0, 1) * 359.9
        end
        p.set(hsvToRgb(p.hue, p.sat, p.val))
    end

    local function openPopupFor(p, wd)
        if openPopup == p then closePopup(); return end
        closePopup()
        if p.kind == "palette" then
            buildPalettePicker(p)
            local c = p.get()
            if c then
                local h, s, v = rgbToHsv(c)
                p.hue, p.sat, p.val = h, s, v
            end
            local ax = wd.swX or wd.x
            local ay = wd.y + 3.5
            p.lx = math.clamp(ax + 24 - p.pw, 8, W - p.pw - 8)
            p.ly = ay + 11 + 6
            if p.ly + p.ph > H + 24 then p.ly = math.max(8, ay - p.ph - 6) end
        else
            p.lx = wd.x
            p.ly = wd.boxY + 22 + 3
            if p.ly + p.ph > H - 24 then p.ly = wd.boxY - p.ph - 3 end
        end
        openPopup = p
        for i = 1, #p.objs do setp(p.objs[i], "Visible", true) end
    end

    -- =================================================================
    --  widgets
    -- =================================================================
    local function check(label, tbl, key, o)
        o = o or {}
        local colorKey, keybindKey, inlineKey = o.color, o.keybind, o.inline
        local g = curG
        local x, rightX = curLeft(), curRight()
        local y = curY
        local id = uid()
        local wd = {
            kind = "check", id = id, x = x, y = y, w = rightX - x, h = 23,
            tbl = tbl, key = key, colorKey = colorKey, keybindKey = keybindKey, inlineKey = inlineKey,
            anim = (tbl[key] and 1) or 0, onChange = o.onChange,
        }
        wd.objs = {}
        local labelW = tw(label, 12)
        wd.labelW = labelW

        wd.box = pushObj(wd, makeRR(true, 3, { Color = T.boxOff, Size = Vector2.new(14, 14), ZIndex = 5 }))
        wd.boxBr = pushObj(wd, makeRR(false, 3, { Color = T.boxOffBr, Size = Vector2.new(14, 14), ZIndex = 6 }))
        wd.ck1 = pushObj(wd, make("Line", { Color = rgb(255, 255, 255), Thickness = 1.85, ZIndex = 8 }))
        wd.ck2 = pushObj(wd, make("Line", { Color = rgb(255, 255, 255), Thickness = 1.85, ZIndex = 8 }))
        wd.label = pushObj(wd, make("Text", { Text = label, Size = 12, Color = T.textOff, Outline = false, ZIndex = 7 }))
        widgetPlace(wd, wd.box, x, y + 2)
        widgetPlace(wd, wd.boxBr, x, y + 2)
        widgetPlace(wd, wd.label, x + 21, y + 2)

        if colorKey then
            local sx = rightX - 24 - (keybindKey and 46 or 0)
            wd.swX = sx
            wd.sw = pushObj(wd, makeRR(true, 2, { Color = tbl[colorKey], Size = Vector2.new(24, 11), ZIndex = 6 }))
            wd.swBr = pushObj(wd, makeRR(false, 2, { Color = rgb(255, 255, 255), Size = Vector2.new(24, 11), ZIndex = 7 }))
            setp(wd.swBr, "Transparency", 0.84)
            wd.sw = widgetPlace(wd, wd.sw, sx, y + 3.5)
            widgetPlace(wd, wd.swBr, sx, y + 3.5)
            wd.palette = makePalettePopup(wd)
            popups[#popups + 1] = wd.palette
            wd.palette.get = function() return tbl[colorKey] end
            wd.palette.set = function(c) tbl[colorKey] = c; if wd.onChange then wd.onChange() end end
        end

        if keybindKey then
            wd.kbBg = pushObj(wd, makeRR(true, 2, { Color = accent(), Size = Vector2.new(18, 18), ZIndex = 5 }))
            wd.kbBr = pushObj(wd, make("Square", { Filled = false, Color = T.boxOffBr, Size = Vector2.new(18, 18), Thickness = 1, ZIndex = 6 }))
            wd.kbTxt = pushObj(wd, make("Text", { Text = "", Size = 11.5, Color = T.textOn, Center = true, Outline = false, ZIndex = 7 }))
            wd.lastKeyLabel = nil
        end

        if inlineKey then
            local tx = x + 21 + labelW + 22
            wd.inX = tx
            wd.inBox = pushObj(wd, makeRR(true, 3, { Color = T.boxOff, Size = Vector2.new(14, 14), ZIndex = 5 }))
            wd.inBr = pushObj(wd, makeRR(false, 3, { Color = T.boxOffBr, Size = Vector2.new(14, 14), ZIndex = 6 }))
            wd.inCk1 = pushObj(wd, make("Line", { Color = rgb(255, 255, 255), Thickness = 1.85, ZIndex = 8 }))
            wd.inCk2 = pushObj(wd, make("Line", { Color = rgb(255, 255, 255), Thickness = 1.85, ZIndex = 8 }))
            wd.inLbl = pushObj(wd, make("Text", { Text = o.inlineLabel or "Toggle", Size = 12, Color = T.textOff, Outline = false, ZIndex = 7 }))
            widgetPlace(wd, wd.inBox, tx, y + 2)
            widgetPlace(wd, wd.inBr, tx, y + 2)
            widgetPlace(wd, wd.inLbl, tx + 20, y + 2)
            wd.inAnim = (tbl[inlineKey] and 1) or 0
        end

        addWidget(wd)
        curY = y + 23
        return wd
    end

    local function slider(label, tbl, key, minv, maxv, o)
        o = o or {}
        local decimals = o.decimals or 3
        local suffix = o.suffix or ""
        local g = curG
        local x, rightX = curLeft(), curRight()
        local y = curY
        local width = rightX - x
        local id = uid()
        local wd = {
            kind = "slider", id = id, x = x, y = y, w = width, h = 29,
            tbl = tbl, key = key, min = minv, max = maxv, suffix = suffix, decimals = decimals,
            onChange = o.onChange,
        }
        wd.objs = {}
        wd.lbl = pushObj(wd, make("Text", { Text = label, Size = 12, Color = T.labelOff, Outline = false, ZIndex = 6 }))
        wd.val = pushObj(wd, make("Text", { Text = "", Size = 11.5, Color = T.valOff, Outline = false, ZIndex = 6 }))
        wd.trk = pushObj(wd, makeRR(true, 1.5, { Color = T.track, Size = Vector2.new(width, 3), ZIndex = 4 }))
        wd.fil = pushObj(wd, makeRR(true, 1.5, { Color = accent(), Size = Vector2.new(0.001, 3), ZIndex = 5 }))
        wd.thumb = pushObj(wd, make("Circle", { Filled = true, Color = T.thumb, Radius = 4, Thickness = 1, NumSides = 16, ZIndex = 6 }))
        wd.thumbBr = pushObj(wd, make("Circle", { Filled = false, Color = T.thumbBr, Radius = 4, Thickness = 1, NumSides = 16, ZIndex = 7 }))
        widgetPlace(wd, wd.lbl, x, y)
        widgetPlace(wd, wd.trk, x, y + 18.5)
        addWidget(wd)
        curY = y + 29
        return wd
    end

    local function combo(items, tbl, key, label, o)
        o = o or {}
        local g = curG
        local x, rightX = curLeft(), curRight()
        local y = curY
        local width = rightX - x
        local hasLabel = label ~= nil and label ~= ""
        local id = uid()
        local wd = {
            kind = "combo", id = id, x = x, y = y, w = width, tbl = tbl, key = key,
            items = items, hasLabel = hasLabel, boxY = y, h = hasLabel and 45 or 27,
            animOpen = 0, onChange = o.onChange,
        }
        wd.objs = {}
        if hasLabel then
            wd.lbl = pushObj(wd, make("Text", { Text = label, Size = 12, Color = hex("E6E6EE"), Outline = false, ZIndex = 6 }))
            widgetPlace(wd, wd.lbl, x, y)
            wd.boxY = y + 18
        end
        wd.bg = pushObj(wd, makeRR(true, 3, { Color = T.comboBg, Size = Vector2.new(width, 22), ZIndex = 4 }))
        wd.br = pushObj(wd, makeRR(false, 3, { Color = T.comboBr, Size = Vector2.new(width, 22), ZIndex = 5 }))
        wd.txt = pushObj(wd, make("Text", { Text = items[(tbl[key] or 0) + 1] or "?", Size = 12, Color = T.comboText, Outline = false, ZIndex = 6 }))
        wd.chev1 = pushObj(wd, make("Line", { Color = T.tabOff, Thickness = 1.35, ZIndex = 6 }))
        wd.chev2 = pushObj(wd, make("Line", { Color = T.tabOff, Thickness = 1.35, ZIndex = 6 }))
        widgetPlace(wd, wd.bg, x, wd.boxY)
        widgetPlace(wd, wd.br, x, wd.boxY)
        widgetPlace(wd, wd.txt, x + 8, wd.boxY + 3)
        wd.popup = makeComboPopup(wd, items)
        popups[#popups + 1] = wd.popup
        addWidget(wd)
        curY = y + wd.h
        return wd
    end

    local function colorRow(label, tbl, key, o)
        o = o or {}
        local g = curG
        local x, rightX = curLeft(), curRight()
        local y = curY
        local id = uid()
        local wd = { kind = "color", id = id, x = x, y = y, w = rightX - x, h = 23, tbl = tbl, key = key, onChange = o.onChange }
        wd.objs = {}
        local sx = rightX - 24
        wd.swX = sx
        wd.sw = pushObj(wd, makeRR(true, 2, { Color = tbl[key], Size = Vector2.new(24, 11), ZIndex = 6 }))
        wd.swBr = pushObj(wd, makeRR(false, 2, { Color = rgb(255, 255, 255), Size = Vector2.new(24, 11), ZIndex = 7 }))
        setp(wd.swBr, "Transparency", 0.84)
        wd.lbl = pushObj(wd, make("Text", { Text = label, Size = 12, Color = T.rowText, Outline = false, ZIndex = 6 }))
        widgetPlace(wd, wd.lbl, x, y + 2)
        widgetPlace(wd, wd.sw, sx, y + 3.5)
        widgetPlace(wd, wd.swBr, sx, y + 3.5)
        wd.palette = makePalettePopup(wd)
        popups[#popups + 1] = wd.palette
        wd.palette.get = function() return tbl[key] end
        wd.palette.set = function(c) tbl[key] = c; if wd.onChange then wd.onChange() end end
        addWidget(wd)
        curY = y + 23
        return wd
    end

    local function button(label, fn, o)
        o = o or {}
        local g = curG
        local x = curLeft()
        local y = curY
        local w = o.width or (tw(label, 12) + 22)
        local h = o.height or 24
        local id = uid()
        local wd = { kind = "button", id = id, x = x, y = y, w = w, h = h, fn = fn, anim = 0, down = false }
        wd.objs = {}
        wd.bg = pushObj(wd, makeRR(true, 3, { Color = T.btnBg, Size = Vector2.new(w, h), ZIndex = 4 }))
        wd.br = pushObj(wd, makeRR(false, 3, { Color = T.btnBr, Size = Vector2.new(w, h), ZIndex = 5 }))
        wd.txt = pushObj(wd, make("Text", { Text = label, Size = 12, Color = hex("E8E8F0"), Center = true, Outline = false, ZIndex = 6 }))
        widgetPlace(wd, wd.bg, x, y)
        widgetPlace(wd, wd.br, x, y)
        widgetPlace(wd, wd.txt, x + w * 0.5, y + (h - 16) * 0.5)
        addWidget(wd)
        curY = y + h + 6
        return wd
    end

    local function watermarkText(text)
        local g = curG
        local x, rightX = curLeft(), curRight()
        local ln = make("Square", { Filled = true, Color = T.sep, Size = Vector2.new(rightX - x, 1), Thickness = 1, ZIndex = 4 })
        local tx = make("Text", { Text = text, Size = 10.5, Color = T.dim, Outline = false, ZIndex = 6 })
        local wd = { kind = "watermark", x = x, y = curY, w = rightX - x, h = 34, objs = {} }
        pushObj(wd, ln); pushObj(wd, tx)
        widgetPlace(wd, ln, x, curY + 8)
        widgetPlace(wd, tx, x, curY + 16)
        addWidget(wd)
        curY = curY + 34
        return wd
    end

    -- =================================================================
    --  widget input + render
    -- =================================================================
    local function toggleKeyCapture(tbl, key)
        if capturingKey and capturingKey.tbl == tbl and capturingKey.key == key then
            capturingKey = nil
        else
            capturingKey = { tbl = tbl, key = key }
        end
    end

    local function setSliderFromMouse(wd, lmx)
        local f = (lmx - wd.x) / wd.w
        f = math.clamp(f, 0, 1)
        local raw = wd.min + f * (wd.max - wd.min)
        local n = math.floor((raw - wd.min) / 0.0001 + 0.5)
        local v = wd.min + n * 0.0001
        v = math.clamp(v, wd.min, wd.max)
        if wd.decimals == 0 then v = math.floor(v + 0.5) end
        v = tonumber(string.format("%.4f", v))
        wd.tbl[wd.key] = v
        if wd.onChange then wd.onChange() end
    end

    local function handleWidgetPress(wd, lmx, lmy)
        local k = wd.kind
        if k == "check" then
            if wd.colorKey and inRect(lmx, lmy, wd.swX, wd.y, 24, wd.h) then
                openPopupFor(wd.palette, wd)
                return true
            end
            if wd.keybindKey and inRect(lmx, lmy, wd.rightX - 60, wd.y, 60, wd.h) then
                toggleKeyCapture(wd.tbl, wd.keybindKey)
                return true
            end
            if wd.inlineKey and inRect(lmx, lmy, wd.inX, wd.y, 64, wd.h) then
                wd.tbl[wd.inlineKey] = not wd.tbl[wd.inlineKey]
                if wd.onChange then wd.onChange() end
                return true
            end
            if inRect(lmx, lmy, wd.x, wd.y, 21 + wd.labelW, wd.h) then
                wd.tbl[wd.key] = not wd.tbl[wd.key]
                if wd.onChange then wd.onChange() end
                return true
            end
        elseif k == "slider" then
            if inRect(lmx, lmy, wd.x, wd.y + 13, wd.w, 12) then
                activeSlider = wd
                setSliderFromMouse(wd, lmx)
                return true
            end
        elseif k == "combo" then
            if inRect(lmx, lmy, wd.x, wd.boxY, wd.w, 22) then
                openPopupFor(wd.popup, wd)
                return true
            end
        elseif k == "color" then
            if inRect(lmx, lmy, wd.x, wd.y, wd.w, wd.h) then
                openPopupFor(wd.palette, wd)
                return true
            end
        elseif k == "button" then
            if inRect(lmx, lmy, wd.x, wd.y, wd.w, wd.h) then
                pressedBtn = wd
                wd.down = true
                return true
            end
        end
        return false
    end

    local function drawCheckMark(l1, l2, bx, by, size, progress)
        if progress <= 0.01 then
            setp(l1, "Visible", false); setp(l2, "Visible", false)
            return
        end
        progress = math.clamp(progress, 0, 1)
        local p0x, p0y = bx + size * 0.18, by + size * 0.52
        local p1x, p1y = bx + size * 0.40, by + size * 0.74
        local p2x, p2y = bx + size * 0.82, by + size * 0.26
        setp(l1, "Transparency", progress)
        setp(l2, "Transparency", progress)
        setp(l1, "Visible", true)
        if progress < 0.45 then
            local t = progress / 0.45
            setp(l1, "From", Vector2.new(frame.x + p0x, frame.y + p0y))
            setp(l1, "To", Vector2.new(frame.x + p0x + (p1x - p0x) * t, frame.y + p0y + (p1y - p0y) * t))
            setp(l2, "Visible", false)
        else
            local t = (progress - 0.45) / 0.55
            setp(l1, "From", Vector2.new(frame.x + p0x, frame.y + p0y))
            setp(l1, "To", Vector2.new(frame.x + p1x, frame.y + p1y))
            setp(l2, "From", Vector2.new(frame.x + p1x, frame.y + p1y))
            setp(l2, "To", Vector2.new(frame.x + p1x + (p2x - p1x) * t, frame.y + p1y + (p2y - p1y) * t))
            setp(l2, "Visible", true)
        end
    end

    local function renderWidget(wd, lmx, lmy, dt)
        local k = wd.kind
        local acc = accent()
        if k == "check" then
            local on = wd.tbl[wd.key] and true or false
            wd.anim = animate("cb_" .. wd.id, on and 1 or 0, 16, dt)
            setp(wd.box, "Color", cl(T.boxOff, acc, wd.anim))
            setp(wd.boxBr, "Color", cl(T.boxOffBr, acc, wd.anim))
            setp(wd.label, "Color", cl(T.textOff, T.textOn, wd.anim))
            drawCheckMark(wd.ck1, wd.ck2, wd.x + 2, wd.y + 4, 10, wd.anim)
            if wd.colorKey then setp(wd.sw, "Color", wd.tbl[wd.colorKey]) end
            if wd.keybindKey then
                local listening = (capturingKey ~= nil and capturingKey.tbl == wd.tbl and capturingKey.key == wd.keybindKey) and true or false
                local lbl = listening and "..." or tostring(wd.tbl[wd.keybindKey] or "?")
                if wd.lastKeyLabel ~= lbl then
                    wd.lastKeyLabel = lbl
                    setp(wd.kbTxt, "Text", lbl)
                end
                local cw = math.max(18, tw(lbl, 11.5) + 8)
                local cx = wd.rightX - cw
                setp(wd.kbBg, "Visible", listening)
                setp(wd.kbBr, "Visible", false)
                setp(wd.kbBg, "Size", Vector2.new(cw, 18))
                apos(wd.kbBg, cx, wd.y + 0.5)
                apos(wd.kbTxt, wd.rightX - cw * 0.5, wd.y + 2)
                setp(wd.kbBg, "Color", acc)
                setp(wd.kbBg, "Transparency", listening and 0.82 or 1)
                setp(wd.kbTxt, "Color", listening and acc or hex("E6E6EE"))
            end
            if wd.inlineKey then
                local on2 = wd.tbl[wd.inlineKey] and true or false
                wd.inAnim = animate("cbt_" .. wd.id, on2 and 1 or 0, 16, dt)
                setp(wd.inBox, "Color", cl(T.boxOff, acc, wd.inAnim))
                setp(wd.inBr, "Color", cl(T.boxOffBr, acc, wd.inAnim))
                setp(wd.inLbl, "Color", cl(T.textOff, hex("E8E8F0"), wd.inAnim))
                drawCheckMark(wd.inCk1, wd.inCk2, wd.inX + 2, wd.y + 4, 10, wd.inAnim)
            end
        elseif k == "slider" then
            local v = wd.tbl[wd.key] or wd.min
            local frac = (wd.max > wd.min) and math.clamp((v - wd.min) / (wd.max - wd.min), 0, 1) or 0
            local str = string.format("%." .. wd.decimals .. "f", v) .. wd.suffix
            setp(wd.val, "Text", str)
            apos(wd.val, wd.x + wd.w - tw(str, 11.5), wd.y)
            local draggingNow = (activeSlider == wd)
            local hover = inRect(lmx, lmy, wd.x, wd.y + 6, wd.w, 20) or draggingNow
            local smooth = animate("sl_" .. wd.id, frac, 28, dt)
            local fw = math.max(wd.w * smooth, 0.001)
            setp(wd.fil, "Size", Vector2.new(fw, 3))
            setp(wd.fil, "Color", acc)
            apos(wd.fil, wd.x, wd.y + 18.5)
            setp(wd.thumb, "Color", draggingNow and T.trackHi or T.thumb)
            apos(wd.thumb, wd.x + wd.w * smooth, wd.y + 20)
            setp(wd.thumbBr, "Color", T.thumbBr)
            apos(wd.thumbBr, wd.x + wd.w * smooth, wd.y + 20)
            setp(wd.lbl, "Color", hover and T.labelOn or T.labelOff)
            setp(wd.val, "Color", hover and T.white or T.valOff)
        elseif k == "combo" then
            local sel = wd.tbl[wd.key] or 0
            setp(wd.txt, "Text", wd.items[sel + 1] or "?")
            local isOpen = (openPopup == wd.popup)
            local hover = inRect(lmx, lmy, wd.x, wd.boxY, wd.w, 22) or isOpen
            local openT = animate("cmb_" .. wd.id, isOpen and 1 or 0, 18, dt)
            setp(wd.br, "Color", cl(T.comboBr, acc, openT))
            local cx, cy = wd.x + wd.w - 12, wd.boxY + 11
            local hw, hh = 3.75, 2.1
            local topY = isOpen and (cy + hh) or (cy - hh)
            local midY = isOpen and (cy - hh) or (cy + hh)
            local cc = (hover or isOpen) and acc or T.tabOff
            setp(wd.chev1, "Color", cc); setp(wd.chev2, "Color", cc)
            setp(wd.chev1, "From", Vector2.new(frame.x + cx - hw, frame.y + topY))
            setp(wd.chev1, "To", Vector2.new(frame.x + cx, frame.y + midY))
            setp(wd.chev2, "From", Vector2.new(frame.x + cx, frame.y + midY))
            setp(wd.chev2, "To", Vector2.new(frame.x + cx + hw, frame.y + topY))
            setp(wd.txt, "Color", cl(T.comboText, T.textOn, openT))
        elseif k == "color" then
            setp(wd.sw, "Color", wd.tbl[wd.key])
            local hover = inRect(lmx, lmy, wd.x, wd.y, wd.w, wd.h) or openPopup == wd.palette
            setp(wd.swBr, "Color", hover and acc or rgb(255, 255, 255))
            setp(wd.lbl, "Color", hover and T.labelOn or T.rowText)
        elseif k == "button" then
            local hover = inRect(lmx, lmy, wd.x, wd.y, wd.w, wd.h)
            wd.anim = animate("btn_" .. wd.id, hover and 1 or 0, 16, dt)
            if wd.down then
                setp(wd.bg, "Color", acc)
                setp(wd.br, "Color", acc)
            else
                setp(wd.bg, "Color", cl(T.btnBg, T.btnHov, wd.anim))
                setp(wd.br, "Color", cl(T.btnBr, T.btnBrHov, wd.anim))
            end
        end
    end

    -- =================================================================
    --  visibility + scroll
    -- =================================================================
    local function clipOk(g, wd)
        local top = g.contentTop
        local bot = g.y + g.h
        return wd.y >= top - 0.5 and (wd.y + wd.h) <= bot + 8
    end

    local function refreshVis()
        for t = 1, #tabs do
            local tab = tabs[t]
            local active = (t == activeTab) and menuVisible
            for gi = 1, #tab.groups do
                local g = tab.groups[gi]
                for i = 1, #g.objs do setp(g.objs[i], "Visible", active) end
                for wi = 1, #g.widgets do
                    local wd = g.widgets[wi]
                    local show = active and clipOk(g, wd)
                    for i = 1, #wd.objs do setp(wd.objs[i], "Visible", show) end
                end
            end
        end
        for i = 1, #chrome do setp(chrome[i], "Visible", menuVisible) end
        for i = 1, #tabTexts do setp(tabTexts[i], "Visible", menuVisible) end
        if indicator then setp(indicator, "Visible", menuVisible) end
        for i = 1, #popups do
            local p = popups[i]
            if p ~= openPopup then
                for j = 1, #p.objs do setp(p.objs[j], "Visible", false) end
            end
        end
    end

    local function layoutGroup(g)
        for i = 1, #g.widgets do
            local wd = g.widgets[i]
            wd.y = wd.baseY - g.scrollY
        end
        for i = 1, #g.entries do
            local e = g.entries[i]
            setp(e.o, "Position", Vector2.new(frame.x + e.lx, frame.y + e.ly - g.scrollY))
        end
    end

    local function repositionAll()
        for i = 1, #placedEntries do
            local e = placedEntries[i]
            local sy = (e.g and e.g.scrollY) or 0
            setp(e.o, "Position", Vector2.new(frame.x + e.lx, frame.y + e.ly - sy))
        end
        for gi = 1, #tabs do
            local tab = tabs[gi]
            for i = 1, #tab.groups do layoutGroup(tab.groups[i]) end
        end
    end

    -- =================================================================
    --  popup rendering / click
    -- =================================================================
    local function renderPopups(lmx, lmy)
        if not openPopup then return end
        local p = openPopup
        local ox, oy = p.lx, p.ly
        apos(p.bg, ox, oy); apos(p.br, ox, oy)
        local acc = accent()
        if p.kind == "palette" then
            local bx, by = ox + 10, oy + 10
            local cw, ch = 172 / GRID_COLS, 112 / GRID_ROWS
            local idx = 0
            for r = 0, GRID_ROWS - 1 do
                for c = 0, GRID_COLS - 1 do
                    idx = idx + 1
                    local o = p.grid[idx]
                    setp(o, "Color", hsvToRgb(p.hue, (c + 0.5) / GRID_COLS, 1 - (r + 0.5) / GRID_ROWS))
                    apos(o, bx + c * cw - 0.3, by + r * ch - 0.3)
                end
            end
            local segW = 172 / HUE_SEGS
            for i = 0, HUE_SEGS - 1 do
                setp(p.hueSegs[i + 1], "Color", hsvToRgb(i / HUE_SEGS * 360, 1, 1))
                apos(p.hueSegs[i + 1], ox + 10 + i * segW - 0.3, oy + 130)
            end
            for i = 1, 8 do apos(p.presets[i], ox + 10 + (i - 1) * 22, oy + 150) end
            apos(p.marker, bx + p.sat * 172, by + (1 - p.val) * 112)
            apos(p.hueMark, ox + 10 + (p.hue / 360) * 172 - 2, oy + 128.5)
        else
            local wd = p.wd
            local sel = wd.tbl[wd.key] or 0
            for i = 1, #p.items do
                local ry = oy + 3 + (i - 1) * 22
                apos(p.texts[i], ox + 8, ry + 4)
                local hover = inRect(lmx, lmy, ox, ry, p.w, 22)
                local active = (i - 1 == sel)
                setp(p.texts[i], "Color", active and hex("F2F2F8") or (hover and hex("E6E6EE") or hex("8D8D9A")))
            end
            local hlY = oy + 3 + sel * 22
            setp(p.hl, "Color", acc)
            setp(p.hl, "Size", Vector2.new(p.w - 8, 22))
            apos(p.hl, ox + 4, hlY)
            setp(p.hl, "Visible", true)
            setp(p.dot, "Color", acc)
            apos(p.dot, ox + p.w - 7, hlY + 11)
        end
    end

    local function handlePopupClick(lmx, lmy)
        local p = openPopup
        if not p then return false end
        if p.kind == "palette" then
            local bx, by = p.lx + 10, p.ly + 10
            if inRect(lmx, lmy, bx, by, 172, 112) then
                dragColorPart = "sv"
                updatePaletteFromMouse(p, lmx, lmy)
                return true
            elseif inRect(lmx, lmy, p.lx + 10, p.ly + 130, 172, 10) then
                dragColorPart = "hue"
                updatePaletteFromMouse(p, lmx, lmy)
                return true
            end
            for i = 1, 8 do
                if inRect(lmx, lmy, p.lx + 10 + (i - 1) * 22, p.ly + 150, 18, 14) then
                    local preset = PALETTE[i]
                    p.set(preset)
                    local h, s, v = rgbToHsv(preset)
                    p.hue, p.sat, p.val = h, s, v
                    closePopup()
                    return true
                end
            end
        else
            for i = 1, #p.items do
                if inRect(lmx, lmy, p.lx, p.ly + 3 + (i - 1) * 22, p.w, 22) then
                    p.wd.tbl[p.wd.key] = i - 1
                    if p.wd.onChange then p.wd.onChange() end
                    closePopup()
                    return true
                end
            end
        end
        closePopup()
        return true
    end

    -- =================================================================
    --  builder API
    -- =================================================================
    local ui = {}

    local function makeGroupAPI(g)
        local api = {}
        local function withG()
            curG = g
        end
        function api:check(label, tbl, key, o) withG(); return check(label, tbl, key, o) end
        function api:slider(label, tbl, key, minv, maxv, o) withG(); return slider(label, tbl, key, minv, maxv, o) end
        function api:combo(items, tbl, key, label, o) withG(); return combo(items, tbl, key, label, o) end
        function api:colorRow(label, tbl, key, o) withG(); return colorRow(label, tbl, key, o) end
        function api:button(label, fn, o) withG(); return button(label, fn, o) end
        function api:watermark(text) withG(); return watermarkText(text) end
        function api:space(px) withG(); curY = curY + (px or 8) end
        function api:endGroup() endGroup(); return api end
        return api
    end

    function ui:group(title, x, y, w, h, scrollable)
        return makeGroupAPI(beginGroup(title, x, y, w, h, scrollable))
    end

    -- =================================================================
    --  chrome + build / destroy
    -- =================================================================
    local function destroyUI()
        if openPopup then closePopup() end
        for i = 1, #allObjs do pcall(function() allObjs[i]:Remove() end) end
        allObjs = {}
        placedEntries = {}
        caches = setmetatable({}, { __mode = "k" })
        dragColorPart = nil
        tabs = {}
        chrome = {}
        tabTexts = {}
        popups = {}
        anims = {}
        indicator = nil
        activeSlider = nil
        pressedBtn = nil
        capturingKey = nil
        dragging = false
        curG = nil
        curTab = nil
        nextId = 0
        if toast.bg then pcall(function() toast.bg:Remove() end) end
        if toast.br then pcall(function() toast.br:Remove() end) end
        if toast.txt then pcall(function() toast.txt:Remove() end) end
        toast.bg, toast.br, toast.txt = nil, nil, nil
    end

    local function buildUI()
        local acc = accent()
        local function chromeObj(o) chrome[#chrome + 1] = o; return o end

        local shadow = chromeObj(makeRR(true, 6, { Color = rgb(0, 0, 0), Size = Vector2.new(W, H), Transparency = 0.45, ZIndex = 0 }))
        reg(shadow, 5, 6, nil)
        local frameBg = chromeObj(makeRR(true, 6, { Color = T.bg, Size = Vector2.new(W, H), ZIndex = 1 }))
        reg(frameBg, 0, 0, nil)
        local frameBr = chromeObj(makeRR(false, 6, { Color = T.border, Size = Vector2.new(W, H), ZIndex = 2 }))
        reg(frameBr, 0, 0, nil)
        local hdrLine = chromeObj(make("Square", { Filled = true, Color = T.headerBg, Size = Vector2.new(W - 2, 1), Thickness = 1, ZIndex = 2 }))
        reg(hdrLine, 1, 34, nil)
        local brand = chromeObj(make("Text", { Text = opts.brand or "menu", Size = 12.5, Color = acc, Outline = false, ZIndex = 7 }))
        reg(brand, 12, 10, nil)
        if opts.footer ~= false then
            local footLine = chromeObj(make("Square", { Filled = true, Color = T.sep, Size = Vector2.new(W - 2, 1), Thickness = 1, ZIndex = 2 }))
            reg(footLine, 1, H - 24, nil)
            local footL = chromeObj(make("Text", { Text = opts.footerLeft or "Lua", Size = 11, Color = acc, Outline = false, ZIndex = 6 }))
            reg(footL, 12, H - 18, nil)
            local footRtxt = opts.footerRight or ("Menu: " .. ToggleKeyName)
            local footR = chromeObj(make("Text", { Text = footRtxt, Size = 11, Color = T.footer, Outline = false, ZIndex = 6 }))
            reg(footR, W - 12 - tw(footRtxt, 11), H - 18, nil)
        end

        local n = #tabDefs
        local gap = opts.tabGap or 14
        local totalW = 0
        local widths = {}
        for i = 1, n do
            widths[i] = tw(tabDefs[i].name, 12) + 2
            totalW = totalW + widths[i] + (i < n and gap or 0)
        end
        local cx = W - 12 - totalW
        for i = 1, n do
            local tab = { groups = {}, x = cx, w = widths[i] }
            tabs[i] = tab
            local t = chromeObj(make("Text", { Text = tabDefs[i].name, Size = 12, Color = T.tabOff, Center = true, Outline = false, ZIndex = 7 }))
            reg(t, cx + widths[i] * 0.5, 11, nil)
            tabTexts[i] = t
            cx = cx + widths[i] + gap
        end
        indicator = chromeObj(make("Square", { Filled = true, Color = acc, Size = Vector2.new(tabs[1] and tabs[1].w or 40, 2), Thickness = 1, ZIndex = 7 }))
        reg(indicator, 0, 38.5, nil)
        if tabs[1] then
            indX = tabs[1].x; indW = tabs[1].w
        else
            indX, indW = 0, 0
        end

        -- toast
        toast.bg = makeRR(true, 3, { Color = T.bg, Size = Vector2.new(10, 22), ZIndex = 24 })
        toast.br = makeRR(false, 3, { Color = acc, Size = Vector2.new(10, 22), ZIndex = 25 })
        toast.txt = make("Text", { Text = "", Size = 11.5, Color = T.textOn, Outline = false, ZIndex = 26 })
        toast.bg.Visible = false; toast.br.Visible = false; toast.txt.Visible = false

        for i = 1, n do
            curTab = tabs[i]
            tabDefs[i].builder(ui)
        end
        curTab = nil
        curG = nil
        refreshVis()
    end

    local function rebuildUI()
        local keepTab = activeTab
        destroyUI()
        buildUI()
        activeTab = math.clamp(keepTab, 1, math.max(#tabs, 1))
        refreshVis()
    end

    -- =================================================================
    --  input handlers
    -- =================================================================
    local function handlePress(mx, my, lmx, lmy)
        if openPopup then
            handlePopupClick(lmx, lmy)
            return
        end
        if lmy >= 0 and lmy <= 34 then
            for i = 1, #tabs do
                local t = tabs[i]
                if lmx >= t.x - 4 and lmx <= t.x + t.w + 4 then
                    if activeTab ~= i then
                        closePopup()
                        activeSlider = nil
                        activeTab = i
                        refreshVis()
                    end
                    return
                end
            end
            local dragLimit = (tabs[1] and (tabs[1].x - 10)) or (W - 290)
            if lmx >= 0 and lmx < dragLimit then
                dragging = true
                dragOffX = mx - frame.x
                dragOffY = my - frame.y
                return
            end
        end
        if lmx < CONTENT.x or lmx > CONTENT.x + CONTENT.w or lmy < CONTENT.y or lmy > CONTENT.y + CONTENT.h then
            return
        end
        local tab = tabs[activeTab]
        if not tab then return end
        for gi = 1, #tab.groups do
            local g = tab.groups[gi]
            if lmx >= g.x and lmx <= g.x + g.w and lmy >= g.y and lmy <= g.y + g.h then
                local ws = g.widgets
                for i = #ws, 1, -1 do
                    local wd = ws[i]
                    if clipOk(g, wd) then
                        if handleWidgetPress(wd, lmx, lmy) then return end
                    end
                end
            end
        end
    end

    local function onInputBegan(input)
        if capturingKey then
            if input.UserInputType == Enum.UserInputType.Keyboard then
                local kc = input.KeyCode
                if kc ~= Enum.KeyCode.Unknown then
                    if kc == Enum.KeyCode.Escape then
                        capturingKey = nil
                    else
                        local c = capturingKey
                        capturingKey = nil
                        if c.tbl and c.key then
                            c.tbl[c.key] = kc.Name
                        end
                    end
                end
            elseif input.UserInputType == ToggleType then
                local c = capturingKey
                capturingKey = nil
                if c.tbl and c.key then
                    c.tbl[c.key] = ToggleType.Name == "MouseButton2" and "Mouse 2" or ToggleType.Name
                end
            end
            return
        end
        if input.UserInputType == Enum.UserInputType.Keyboard then
            if input.KeyCode == Enum.KeyCode[ToggleKeyName] then
                m:toggle()
            elseif input.KeyCode == Enum.KeyCode.Escape and openPopup then
                closePopup()
            end
        end
    end

    local function onInputChanged(input)
        if input.UserInputType ~= Enum.UserInputType.MouseWheel then return end
        if not menuVisible then return end
        local okm, mpos = pcall(function() return UIS:GetMouseLocation() end)
        if not okm or not mpos then return end
        local lmx, lmy = mpos.X - frame.x, mpos.Y - frame.y
        local tab = tabs[activeTab]
        if not tab then return end
        for gi = 1, #tab.groups do
            local g = tab.groups[gi]
            if g.scrollable and lmx >= g.x and lmx <= g.x + g.w and lmy >= g.y + 28 and lmy <= g.y + g.h then
                local delta = input.Position.Z
                g.scrollY = math.clamp(g.scrollY - delta * 26, 0, g.maxScroll or 0)
                layoutGroup(g)
                refreshVis()
                return
            end
        end
    end

    -- =================================================================
    --  render loop
    -- =================================================================
    local function renderStep(dt)
        if rebuildRequested then
            rebuildRequested = false
            rebuildUI()
        end
        dt = math.clamp(dt or 0.016, 0.001, 0.1)
        local vp = Vector2.new(1280, 720)
        local okvp, v = pcall(function() return workspace.CurrentCamera.ViewportSize end)
        if okvp and v then vp = v end
        if vp.X ~= lastVp.X or vp.Y ~= lastVp.Y then
            lastVp = vp
            frame.recenter = true
        end
        if not frame.init or frame.recenter then
            frame.x = math.floor((vp.X - W) * 0.5)
            frame.y = math.floor((vp.Y - H) * 0.5) - 20
            frame.init = true
            frame.recenter = false
            repositionAll()
        end

        local okm, mpos = pcall(function() return UIS:GetMouseLocation() end)
        local mx, my = 0, 0
        if okm and mpos then mx, my = mpos.X, mpos.Y end
        local okd, down = pcall(function() return UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) end)
        down = (okd and down == true) or false
        local pressed = down and not prevDown
        local released = (not down) and prevDown
        prevDown = down

        local acc = accent()
        if toast.timer > 0 then
            toast.timer = math.max(0, toast.timer - dt)
        end

        if not menuVisible then
            if toast.bg and toast.bg.Visible then
                toast.bg.Visible = false; toast.br.Visible = false; toast.txt.Visible = false
            end
            return
        end

        if dragging then
            if down then
                frame.x = math.floor(mx - dragOffX)
                frame.y = math.floor(my - dragOffY)
            else
                dragging = false
            end
        end
        if frame.x < 60 - W then frame.x = 60 - W end
        if frame.x > vp.X - 60 then frame.x = vp.X - 60 end
        if frame.y < 0 then frame.y = 0 end
        if frame.y > vp.Y - 34 then frame.y = vp.Y - 34 end

        if frame.x ~= lastFx or frame.y ~= lastFy then
            lastFx, lastFy = frame.x, frame.y
            repositionAll()
        end

        if pressed then
            handlePress(mx, my, mx - frame.x, my - frame.y)
        end
        if released and pressedBtn then
            local wd = pressedBtn
            wd.down = false
            pressedBtn = nil
            if inRect(mx - frame.x, my - frame.y, wd.x, wd.y, wd.w, wd.h) then
                pcall(wd.fn)
            end
        end
        if activeSlider then
            if down then
                setSliderFromMouse(activeSlider, mx - frame.x)
            else
                activeSlider = nil
            end
        end
        if dragColorPart and openPopup and openPopup.kind == "palette" then
            if down then
                updatePaletteFromMouse(openPopup, mx - frame.x, my - frame.y)
            else
                dragColorPart = nil
            end
        end

        local lmx, lmy = mx - frame.x, my - frame.y

        if indicator then setp(indicator, "Color", acc) end
        local tab = tabs[activeTab]
        if tab then
            for gi = 1, #tab.groups do
                local g = tab.groups[gi]
                setp(g.titleObj, "Color", acc)
                local sb = g.scrollBar
                local maxS = g.maxScroll or 0
                local showBar = g.scrollable and maxS > 12
                setp(sb, "Visible", showBar)
                if showBar then
                    local trackH = g.contentH - 8
                    local thumbH = math.max(24, trackH * (g.contentH / (g.contentHeight > 0 and g.contentHeight or 1)))
                    local thumbY = g.contentTop + 4 + (g.scrollY / maxS) * (trackH - thumbH)
                    setp(sb, "Color", acc)
                    setp(sb, "Size", Vector2.new(2.8, thumbH))
                    apos(sb, g.x + g.w - 5, thumbY)
                end
            end
            local k = 1 - math.exp(-20 * dt)
            indX = indX + (tab.x - indX) * k
            indW = indW + (tab.w - indW) * k
            setp(indicator, "Size", Vector2.new(indW, 2))
            apos(indicator, indX, 38.5)
        end
        for i = 1, #tabs do
            local aT = animate("tab_" .. i, (i == activeTab) and 1 or 0, 16, dt)
            setp(tabTexts[i], "Color", cl(T.tabOff, T.textOn, aT))
        end

        if tab then
            for gi = 1, #tab.groups do
                local g = tab.groups[gi]
                local ws = g.widgets
                for i = 1, #ws do
                    local wd = ws[i]
                    if clipOk(g, wd) then
                        renderWidget(wd, lmx, lmy, dt)
                        if wd.onChange then wd.onChange() end
                    end
                end
            end
        end

        if openPopup then
            renderPopups(lmx, lmy)
        end

        if toast.timer > 0 and toast.text ~= "" then
            local tstr = toast.text
            local twd = tw(tstr, 11.5) + 20
            local tx, ty = 12, H - 24 - 24
            setp(toast.bg, "Visible", true); setp(toast.br, "Visible", true); setp(toast.txt, "Visible", true)
            setp(toast.bg, "Size", Vector2.new(twd, 22))
            setp(toast.br, "Size", Vector2.new(twd, 22))
            setp(toast.br, "Color", acc)
            setp(toast.txt, "Text", tstr)
            apos(toast.bg, tx, ty); apos(toast.br, tx, ty); apos(toast.txt, tx + 10, ty + 4)
        elseif toast.bg then
            setp(toast.bg, "Visible", false); setp(toast.br, "Visible", false); setp(toast.txt, "Visible", false)
        end
    end

    -- =================================================================
    --  config: generic save / load (walks the store table)
    -- =================================================================
    local CONFIG_DIR = opts.configDir or "menu"

    local function configPath(name)
        return CONFIG_DIR .. "/" .. tostring(name) .. ".ini"
    end

    local function serializeStore()
        local keys = {}
        for k, v in pairs(store) do
            if type(k) == "string" then
                local tv = type(v)
                if tv == "boolean" or tv == "number" or tv == "string" or isColor(v) then
                    keys[#keys + 1] = k
                end
            end
        end
        table.sort(keys)
        local lines = {}
        for _, k in ipairs(keys) do
            local v = store[k]
            if type(v) == "boolean" then
                v = v and "1" or "0"
            elseif isColor(v) then
                v = "#" .. toHex(v)
            end
            lines[#lines + 1] = k .. "=" .. tostring(v)
        end
        return table.concat(lines, "\n")
    end

    function m:configPath(name) return configPath(name) end

    function m:configExists(name)
        local ok, res = pcall(function()
            return isfile ~= nil and isfile(configPath(name))
        end)
        return ok and res == true
    end

    function m:saveConfig(name)
        local ok, err = pcall(function()
            if not writefile then error("writefile is not available in this executor") end
            if makefolder then pcall(makefolder, CONFIG_DIR) end
            writefile(configPath(name), serializeStore())
        end)
        if not ok then
            self.lastErr = err
            return false, err
        end
        return true
    end

    function m:loadConfig(name)
        local data
        local ok = pcall(function()
            if isfile and isfile(configPath(name)) then
                data = readfile(configPath(name))
            end
        end)
        if not ok or not data then return false end
        for line in tostring(data):gmatch("[^\r\n]+") do
            local k, v = line:match("^([^=]+)=(.*)$")
            if k and v and store[k] ~= nil then
                local cur = store[k]
                if type(cur) == "boolean" then
                    store[k] = (v == "1" or v == "true")
                elseif type(cur) == "number" then
                    local n = tonumber(v)
                    if n then store[k] = n end
                elseif type(cur) == "string" then
                    store[k] = v
                elseif isColor(cur) and #v == 7 and v:sub(1, 1) == "#" then
                    store[k] = hex(v)
                end
            end
        end
        return true
    end

    -- =================================================================
    --  public API
    -- =================================================================
    function m:addTab(name, builder)
        tabDefs[#tabDefs + 1] = { name = tostring(name), builder = builder }
        if running then rebuildRequested = true end
        return self
    end

    function m:toast(text)
        toast.text = tostring(text or "")
        toast.timer = 2.4
    end

    function m:setAccent(c)
        _accent = c
        if opts.accentKey then store[opts.accentKey] = c end
        return self
    end

    function m:getAccent()
        return accent()
    end

    function m:rebuild()
        rebuildRequested = true
    end

    function m:refresh()
        refreshVis()
    end

    function m:toggle()
        menuVisible = not menuVisible
        if not menuVisible then closePopup(); activeSlider = nil; dragging = false end
        refreshVis()
    end

    function m:setVisible(v)
        menuVisible = v and true or false
        if not menuVisible then closePopup(); activeSlider = nil; dragging = false end
        refreshVis()
    end

    function m:isOpen() return menuVisible end

    function m:start()
        if running then return self end
        if opts.handle and _G[opts.handle] and _G[opts.handle] ~= self and type(_G[opts.handle].stop) == "function" then
            pcall(_G[opts.handle].stop)
        end
        running = true
        self.running = true
        buildUI()
        frame.init = false
        connInput = UIS.InputBegan:Connect(onInputBegan)
        connChanged = UIS.InputChanged:Connect(onInputChanged)
        connRender = RunService.RenderStepped:Connect(function(dt)
            local ok, err = pcall(renderStep, dt)
            if not ok then
                local now = os.clock()
                if not self.lastErr or now - self.lastErr > 2 then
                    self.lastErr = now
                    print("[" .. (opts.handle or "menu") .. "] render error: " .. tostring(err))
                end
            end
        end)
        if opts.handle then _G[opts.handle] = self end
        if opts.printOnLoad then
            print("[" .. (opts.handle or "menu") .. "] loaded — " .. #tabs .. " tabs, " .. #allObjs .. " drawings.")
        end
        return self
    end

    function m:stop()
        if not running then return end
        running = false
        self.running = false
        if connInput then pcall(function() connInput:Disconnect() end) end
        if connChanged then pcall(function() connChanged:Disconnect() end) end
        if connRender then pcall(function() connRender:Disconnect() end) end
        connInput, connChanged, connRender = nil, nil, nil
        destroyUI()
        toast.timer = 0
    end

    return m
end

return MenuBase
