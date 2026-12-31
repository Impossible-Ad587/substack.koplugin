--[[
The Substack app screen: a calm, full-screen list view for e-ink. One centre
axis, rows of one height, white space instead of lines.

One widget (View) draws every screen of the plugin: a title, one or two buttons, rows of articles / publications / settings, and a tab bar. It is drawn
directly (no nested containers), so page turns stay quick on a Kindle.

View:new{
    title      = "Inbox",
    subtitle   = "12 unread · synced 2 h ago",
    items      = { row, ... },
    chips      = { { text=, active=, action= }, ... },
    tabs       = { { key=, text= }, ... }, tab = "inbox", on_tab = function(key),
    on_menu    = function,        -- ≡ button
    on_close   = function,        -- × or ‹ button, Back key, swipe down
    root       = true,            -- shows × (leave the app) rather than ‹ (back)
}

Rows (all have action / hold_action):
    { kind = "lead",    kicker, title, subtitle, meta, percent, thumb }
    { kind = "article", kicker, title, meta, percent, thumb, dim, new }
    { kind = "pub",     title, meta, value }
    { kind = "section", title }
    { kind = "group",   title, value, folded }
    { kind = "button",  title, primary }
    { kind = "empty",   title, note }
    { text, mandatory, note, checked, chevron, disabled }      -- plain row
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local Screen = Device.screen

local Art = require("substack_art")
local SH = require("substack_html")
local Zip = require("substack_zip")

local M = {}

local BLACK = Blitbuffer.Color8(0x00)
local DARK  = Blitbuffer.Color8(0x00) -- secondary text: small type needs near-black on e-ink
local MID   = Blitbuffer.Color8(0x44)
local RULE  = Blitbuffer.Color8(0x88)
local PALE  = Blitbuffer.Color8(0xE6)
local WHITE = Blitbuffer.Color8(0xFF)

local function S(n) return Screen:scaleBySize(n) end

---------------------------------------------------------------------------
-- Type
---------------------------------------------------------------------------

local FACES = {
    serif       = { "noto/NotoSerif-Regular.ttf", "NotoSerif-Regular.ttf", "cfont" },
    serif_bold  = { "noto/NotoSerif-Bold.ttf", "NotoSerif-Bold.ttf", "tfont" },
    sans        = { "noto/NotoSans-Regular.ttf", "NotoSans-Regular.ttf", "cfont" },
    sans_bold   = { "noto/NotoSans-Bold.ttf", "NotoSans-Bold.ttf", "tfont" },
}
local resolved = {}

local function face(style, size)
    if resolved[style] then return Font:getFace(resolved[style], size) end
    for _, name in ipairs(FACES[style]) do
        local ok, f = pcall(Font.getFace, Font, name, size)
        if ok and f then
            resolved[style] = name
            return f
        end
    end
    return Font:getFace("cfont", size)
end

---------------------------------------------------------------------------
-- Cover pictures (read out of the article's own EPUB)
---------------------------------------------------------------------------

-- Small finished pictures, shared by every screen, oldest dropped first.
-- This plugin's own icons folder, next to this file.
local ICONS = (debug.getinfo(1, "S").source:match("^@(.*/)") or "") .. "icons/"

local thumbs, thumb_order = {}, {}
local MAX_THUMBS = 40

function M.clearThumbs()
    for _, t in pairs(thumbs) do if t.bb then t.bb:free() end end
    thumbs, thumb_order = {}, {}
end

--- Forget one article's pictures (after it was downloaded again or deleted).
function M.forgetThumb(path)
    for i = #thumb_order, 1, -1 do
        local key = thumb_order[i]
        if key:sub(1, #path + 1) == path .. "|" then
            if thumbs[key] and thumbs[key].bb then thumbs[key].bb:free() end
            thumbs[key] = nil
            table.remove(thumb_order, i)
        end
    end
end

--- Small, very dark pictures turn into black squares on e-ink: open them up.
local function brighten(bb, w, h)
    local count, sum = {}, 0
    for v = 0, 255 do count[v] = 0 end
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            local v = bb:getPixel(x, y):getColor8().a
            count[v], sum = count[v] + 1, sum + v
        end
    end
    if sum / (w * h) >= 80 then return end
    -- The brightest few percent become white, and shadows are lifted.
    local top, seen = 255, 0
    while top > 40 and seen < w * h * 0.02 do seen = seen + count[top] top = top - 1 end
    local to = {}
    for v = 0, 255 do to[v] = Blitbuffer.Color8(math.floor(255 * math.min(1, v / top) ^ 0.6 + 0.5)) end
    for y = 0, h - 1 do
        for x = 0, w - 1 do bb:setPixel(x, y, to[bb:getPixel(x, y):getColor8().a]) end
    end
end

local function pictureData(path)
    if path:match("%.epub$") then return Zip.readEntry(path, "^OEBPS/images/cover%.") end
    local fh = io.open(path, "rb")
    if not fh then return nil end
    local data = fh:read("*a")
    fh:close()
    return data and #data > 0 and data or nil
end

local function renderCover(path, w, h)
    local data = pictureData(path)
    if not data then return nil end
    local RenderImage = require("ui/renderimage")
    local full = RenderImage:renderImageData(data, #data)
    if not full then return nil end
    local iw, ih = full:getWidth(), full:getHeight()
    if iw < 1 or ih < 1 then full:free() return nil end
    -- Fill the box and crop the overflow, like object-fit: cover.
    local scale = math.max(w / iw, h / ih)
    local sw, sh = math.max(w, math.ceil(iw * scale)), math.max(h, math.ceil(ih * scale))
    local scaled = RenderImage:scaleBlitBuffer(full, sw, sh)
    local color = Screen.isColorEnabled and Screen:isColorEnabled()
    local out = Blitbuffer.new(w, h, color and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8)
    out:blitFrom(scaled, 0, 0, math.floor((sw - w) / 2), math.floor((sh - h) * 0.35), w, h) -- people are usually above the middle
    if scaled ~= full then scaled:free() end
    full:free()
    if w <= 200 and not color then pcall(brighten, out, w, h) end
    return out
end

--- The drawing for a title, at double size and scaled down when small, which
-- smooths its edges.
local garden_list = {}
function M.setGarden(list) garden_list = list end

local function renderArt(title, w, h)
    local k = w < 400 and 2 or 1
    local bb = Blitbuffer.new(w * k, h * k, Blitbuffer.TYPE_BB8)
    local pen = { rect = function(x, y, rw, rh, c) bb:paintRect(x, y, rw, rh, Blitbuffer.Color8(c)) end }
    if title:match("^garden ") then Art.garden(pen, w * k, h * k, garden_list) else Art.draw(pen, w * k, h * k, title) end
    if k == 1 then return bb end
    local small = require("ui/renderimage"):scaleBlitBuffer(bb, w, h)
    if small ~= bb then bb:free() end
    return small
end

--- An article's cover (path = the EPUB) or a picture file, cropped to w × h;
-- nil if there isn't one.
local function thumb(path, w, h)
    if type(path) ~= "string" then return nil end
    local title = path:match("^art:(.*)$")
    if not title and not (path:match("%.epub$") or path:match("%.jpg$") or path:match("%.png$")) then return nil end
    local key = path .. "|" .. w .. "x" .. h
    if thumbs[key] then return thumbs[key].bb end
    local ok, bb = pcall(title and renderArt or renderCover, title or path, w, h)
    if not ok then
        logger.warn("Substack: couldn't draw cover", path, bb)
        bb = nil
    end
    thumbs[key] = { bb = bb }
    thumb_order[#thumb_order + 1] = key
    return bb
end

--- Drops the oldest pictures. Only called between screens, never while a page
-- that may still be drawing them is on display.
local function trimThumbs()
    while #thumb_order > MAX_THUMBS do
        local old = table.remove(thumb_order, 1)
        if thumbs[old] and thumbs[old].bb then thumbs[old].bb:free() end
        thumbs[old] = nil
    end
end

---------------------------------------------------------------------------
-- A small canvas: things to draw, positioned relative to their row
---------------------------------------------------------------------------

local Canvas = {}
Canvas.__index = Canvas

local function newCanvas() return setmetatable({ ops = {}, widgets = {}, h = 0 }, Canvas) end

function Canvas:rect(x, y, w, h, color)
    self.ops[#self.ops + 1] = function(bb, ox, oy) bb:paintRect(ox + x, oy + y, w, h, color) end
end

function Canvas:round(x, y, w, h, color, r)
    self.ops[#self.ops + 1] = function(bb, ox, oy) bb:paintRoundedRect(ox + x, oy + y, w, h, color, r) end
end

--- Looked up again at paint time: the picture may have been dropped from the
-- shared cache while another screen was on top.
-- drawing = true for icons, which should turn white on black with the page.
function Canvas:image(x, y, w, h, path, drawing)
    self.ops[#self.ops + 1] = function(bb, ox, oy)
        local src = thumb(path, w, h)
        if not src then return end
        if Screen.sw_dithering and bb.ditherblitFrom then
            bb:ditherblitFrom(src, ox + x, oy + y, 0, 0, w, h)
        else
            bb:blitFrom(src, ox + x, oy + y, 0, 0, w, h)
        end
        -- Night mode inverts the whole screen: invert photos first so they
        -- come out the right way round.
        if Screen.night_mode and not drawing then bb:invertRect(ox + x, oy + y, w, h) end
    end
end

--- Softens the corners of a picture. outlined: also a hairline around it, so
-- white logos don't vanish into the page.
function Canvas:roundCorners(x, y, w, h, r, outlined)
    for i = 0, r - 1 do
        local cut = math.ceil(r - math.sqrt(r * r - (r - i - 0.5) ^ 2))
        for _, yy in ipairs({ y + i, y + h - 1 - i }) do
            self:rect(x, yy, cut, 1, WHITE)
            self:rect(x + w - cut, yy, cut, 1, WHITE)
        end
    end
    if outlined then
        self.ops[#self.ops + 1] = function(bb, ox, oy) bb:paintBorder(ox + x, oy + y, w, h, 1, RULE, r) end
    end
end

--- A picture, or a pale tile with an initial when there is none, so every row
-- in a list has the same shape.
function Canvas:tile(x, y, s, path, name, outlined, art)
    if art and not thumb(path, s, s) then path = "art:" .. art end
    if thumb(path, s, s) then
        self:image(x, y, s, s, path)
        self:roundCorners(x, y, s, s, S(8), outlined)
        return
    end
    self:round(x, y, s, s, PALE, S(8))
    name = tostring(name or "")
    if name:lower():match("^the %S") then name = name:sub(5) end
    local initial = name:match("[%z\1-\127\194-\244][\128-\191]*") or "·"
    local tw = TextWidget:new{ padding = 0, text = initial:upper(), face = face("serif", math.floor(s / S(1) * 0.42)), fgcolor = DARK, max_width = s }
    local sz = tw:getSize()
    self:put(tw, x + math.floor((s - sz.w) / 2), y + math.floor((s - sz.h) / 2))
end

function Canvas:put(widget, x, y)
    self.widgets[#self.widgets + 1] = widget
    self.ops[#self.ops + 1] = function(bb, ox, oy) widget:paintTo(bb, ox + x, oy + y) end
end

--- One line of text, cut with an ellipsis at max_w. align: "left" | "right" | "center"
-- within max_w. Returns width, height.
function Canvas:line(text, style, size, x, y, max_w, color, align)
    if not text or text == "" or max_w < 1 then return 0, 0 end
    text = SH.plain(text)
    local tw = TextWidget:new{ padding = 0, text = text, face = face(style, size), fgcolor = color or BLACK, max_width = max_w }
    local sz = tw:getSize()
    if align == "right" then x = x + max_w - sz.w
    elseif align == "center" then x = x + math.floor((max_w - sz.w) / 2) end
    self:put(tw, x, y)
    return sz.w, sz.h
end

--- Wrapped text, at most max_lines (then an ellipsis). Returns height.
function Canvas:text(text, style, size, x, y, w, max_lines, color, align, leading)
    if not text or text == "" then return 0 end
    text = SH.plain(text)
    local args = {
        text = text, face = face(style, size), width = w, fgcolor = color or BLACK,
        line_height = leading or 0.22, alignment = align or "left",
    }
    local function build(extra)
        local a = {}
        for k, v in pairs(args) do a[k] = v end
        for k, v in pairs(extra or {}) do a[k] = v end
        return TextBoxWidget:new(a)
    end
    local tb = build()
    local lh = tb:getLineHeight()
    if tb:getSize().h > lh * max_lines + 1 then
        tb:free()
        tb = build{ height = lh * max_lines, height_adjust = true, height_overflow_show_ellipsis = true }
    end
    -- A centred headline on two lines: make them about the same length.
    if args.alignment == "center" and tb:getSize().h > lh * 1.5 and tb:getSize().h <= lh * max_lines + 1 and not tb.height then
        for _, part in ipairs({ 0.55, 0.65, 0.75, 0.85, 0.93 }) do
            local nw = math.floor(w * part)
            local try = build{ width = nw }
            if try:getSize().h <= tb:getSize().h then
                tb:free()
                tb, x = try, x + math.floor((w - nw) / 2)
                break
            end
            try:free()
        end
    end
    self:put(tb, x, y)
    return tb:getSize().h
end

function Canvas:progress(x, y, w, percent)
    local h = S(3)
    self:rect(x, y, w, h, RULE)
    self:rect(x, y, math.max(S(4), math.floor(w * math.min(1, percent or 0))), h, BLACK)
end

function Canvas:paint(bb, x, y)
    for _, op in ipairs(self.ops) do op(bb, x, y) end
end

function Canvas:free()
    for _, w in ipairs(self.widgets) do if w.free then w:free() end end
    self.widgets, self.ops = {}, {}
end

---------------------------------------------------------------------------
-- Rows. Each builder returns a canvas with its height set.
---------------------------------------------------------------------------

local Row = {}

--- The article at the top of the Inbox: one picture, one centred headline.
function Row.lead(it, w)
    local c = newCanvas()
    local y = S(10)
    local ih = math.floor(w * (it.ratio or 0.42))
    local pic = it.thumb
    if it.art and not thumb(pic, w, ih) then pic = "art:" .. it.art end
    if thumb(pic, w, ih) then
        c:image(0, y, w, ih, pic)
        c:roundCorners(0, y, w, ih, S(10))
        y = y + ih + S(16)
    else
        y = y + S(14)
    end
    y = y + c:text(it.title, "serif_bold", 24, S(16), y, w - S(32), 2, BLACK, "center", 0.2) + S(6)
    local meta = it.meta or ""
    if it.kicker then meta = it.kicker .. (meta ~= "" and ("  ·  " .. meta) or "") end
    local _, mh = c:line(meta, "sans", 13.5, S(16), y, w - S(32), DARK, "center")
    y = y + mh
    if it.percent then
        local pw = math.floor(w * 0.3)
        y = y + S(12)
        c:progress(math.floor((w - pw) / 2), y, pw, it.percent)
        y = y + S(3)
    end
    c.h = y + S(16)
    return c
end

--- The year's reading garden, with a line under it.
function Row.garden(it, w)
    local c = newCanvas()
    local ih = math.floor(w * 0.44)
    c:image(0, S(10), w, ih, "art:" .. it.art)
    c:roundCorners(0, S(10), w, ih, S(10))
    local _, h = c:line(it.meta, "sans", 13.5, S(16), S(10) + ih + S(12), w - S(32), DARK, "center")
    c.h = S(10) + ih + S(12) + h + S(14)
    return c
end

--- A few numbers side by side: { { "12", "in total" }, ... }
function Row.stats(it, w)
    local c = newCanvas()
    local cw, h = math.floor(w / #it.stats), 0
    for i, st in ipairs(it.stats) do
        local x = (i - 1) * cw
        local _, nh = c:line(tostring(st[1]), "serif_bold", 30, x, S(12), cw, BLACK, "center")
        local _, lh = c:line(st[2], "sans", 13.5, x + S(4), S(12) + nh + S(1), cw - S(8), DARK, "center")
        h = math.max(h, nh + lh)
    end
    c.h = h + S(13) + S(14)
    return c
end

--- Every article row is the same height, with its text centred on the picture.
function Row.article(it, w)
    local c = newCanvas()
    local ts, pad, gap = S(74), S(12), S(20)
    local x, tw = ts + gap, w - ts - gap
    c:tile(0, pad, ts, it.thumb, it.kicker or it.initial or it.title, false, it.art)
    local meta = it.meta or ""
    if it.kicker then meta = it.kicker .. (meta ~= "" and ("  ·  " .. meta) or "") end
    -- Measured first, then placed in the middle.
    local t = newCanvas()
    local y = t:text(it.title, "serif_bold", 17.5, 0, 0, tw, 2, it.dim and MID or BLACK, "left", 0.2)
    if meta ~= "" then
        y = y + S(5)
        local _, mh = t:line(meta, "sans", 13.5, 0, y, tw, DARK)
        y = y + mh
    end
    if it.percent then
        y = y + S(6)
        t:progress(0, y, math.floor(tw * 0.4), it.percent)
        y = y + S(3)
    end
    local top = math.max(0, pad + math.floor((ts - y) / 2))
    c.ops[#c.ops + 1] = function(bb, ox, oy) t:paint(bb, ox + x, oy + top) end
    c.widgets[#c.widgets + 1] = t -- freed with the row
    c.h = ts + 2 * pad
    return c
end

--- A publication: its logo, its name, and a quiet line about it.
function Row.pub(it, w)
    local c = newCanvas()
    local ts, pad, gap = S(50), S(11), S(20)
    c:tile(0, pad, ts, it.thumb, it.title, true)
    local x, tw = ts + gap, w - ts - gap
    local vw = 0
    if it.value and it.value ~= "" then
        vw = c:line(it.value, "sans", 13.5, x, pad + S(4), tw, DARK, "right") + S(14)
    end
    local _, h = c:line(it.title, "serif_bold", 17.5, x, pad + S(1), tw - vw, it.dim and MID or BLACK)
    c:line(it.meta, "sans", 13.5, x, pad + S(3) + h, tw, DARK)
    c.h = ts + 2 * pad
    return c
end

function Row.section(it, w)
    local c = newCanvas()
    local y = S(18)
    local _, h = c:line(it.title, "sans", 13.5, 0, y, w, DARK, "center")
    c.h = y + h + S(8)
    return c
end

--- A writer's heading in a grouped list, centred. Folded ones show a count.
function Row.group(it, w)
    local c = newCanvas()
    local y = S(16)
    local text = it.title .. (it.folded and ("   +" .. tostring(it.count or it.value or "")) or "")
    local _, h = c:line(text, "sans_bold", 14, 0, y, w, BLACK, "center")
    y = y + h + S(6)
    local rw = S(24)
    c:rect(math.floor((w - rw) / 2), y, rw, S(1), BLACK)
    c.h = y + S(8)
    return c
end

--- A pill in the middle of the page.
function Row.button(it, w)
    local c = newCanvas()
    local top, h = S(7), S(46)
    local bw = math.floor(w * 0.72)
    local x, r = math.floor((w - bw) / 2), math.floor(h / 2)
    c:round(x, top, bw, h, it.primary and BLACK or MID, r)
    if not it.primary then c:round(x + S(1), top + S(1), bw - 2 * S(1), h - 2 * S(1), WHITE, r - S(1)) end
    local tw = TextWidget:new{ padding = 0, text = it.title or it.text, face = face(it.primary and "sans_bold" or "sans", 15.5),
                               fgcolor = it.primary and WHITE or BLACK, max_width = bw - S(36) }
    local sz = tw:getSize()
    c:put(tw, x + math.floor((bw - sz.w) / 2), top + math.floor((h - sz.h) / 2))
    c.h = top * 2 + h
    return c
end

function Row.empty(it, w)
    local c = newCanvas()
    local pad = S(40)
    local y = it.compact and S(20) or S(90)
    y = y + c:text(it.title, "serif_bold", 24, pad, y, w - 2 * pad, 3, BLACK, "center", 0.2) + S(10)
    if it.note then y = y + c:text(it.note, "serif", 16.5, pad, y, w - 2 * pad, 8, DARK, "center", 0.3) end
    c.h = y + S(22)
    return c
end

--- Plain row: label, optional small note, value on the right, tick or chevron.
function Row.plain(it, w)
    local c = newCanvas()
    local top = S(16)
    local right = w
    if it.chevron then
        local n, cy = S(6), top + S(12)
        for i = 0, n - 1 do
            c:rect(w - n - 1 + i, cy - (n - i), S(2), 1, MID)
            c:rect(w - n - 1 + i, cy + (n - i) - 1, S(2), 1, MID)
        end
        right = right - n - S(14)
    elseif it.checked ~= nil then
        local d, by = S(22), top + S(1)
        local r = it.radio and math.floor(d / 2) or S(4)
        c:round(w - d, by, d, d, BLACK, r)
        if not it.checked then
            local b = S(2)
            c:round(w - d + b, by + b, d - 2 * b, d - 2 * b, WHITE, math.max(1, r - b))
        else
            local tw = TextWidget:new{ padding = 0, text = "✓", face = face("sans_bold", 14), fgcolor = WHITE }
            local sz = tw:getSize()
            c:put(tw, w - d + math.floor((d - sz.w) / 2), by + math.floor((d - sz.h) / 2))
        end
        right = right - d - S(16)
    end
    local color = it.disabled and MID or BLACK
    local vw = 0
    if it.mandatory and it.mandatory ~= "" then
        vw = c:line(it.mandatory, "sans", 14, 0, top + S(1), right, DARK, "right") + S(14)
    end
    local y = top + c:text(it.text, it.bold and "sans_bold" or "sans", 16.5, 0, top, right - vw, 3, color, "left", 0.25)
    if it.note then y = y + S(1) + c:text(it.note, "sans", 13, 0, y + S(1), right, 2, DARK, "left", 0.25) end
    c.h = y + S(14)
    return c
end

---------------------------------------------------------------------------
-- The screen
---------------------------------------------------------------------------

local View = InputContainer:extend{
    name = "substack_view",
    covers_fullscreen = true,
    title = "",
    items = nil,
    start = 1,
}
M.View = View

function View:init()
    self.items = self.items or {}
    self.sw, self.sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
    self.margin = S(34)
    self.cw = self.sw - 2 * self.margin
    self.starts = self.starts or { 1 }
    self.turns = 0
    if Device:isTouchDevice() then
        local function range(ges) return { GestureRange:new{ ges = ges, range = self.dimen } } end
        self.ges_events = {
            TapView = range("tap"),
            HoldView = range("hold"),
            SwipeView = range("swipe"),
        }
    end
    if Device:hasKeys() then
        local group = Device.input and Device.input.group or {}
        self.key_events = { CloseView = { { group.Back or "Back" } } }
        if group.PgFwd then self.key_events.NextView = { { group.PgFwd } } end
        if group.PgBack then self.key_events.PrevView = { { group.PgBack } } end
    end
    trimThumbs()
    self:layout()
end

function View:getSize() return self.dimen end

function View:freeCanvases()
    for _, p in ipairs(self.placed or {}) do p.c:free() end
    self.placed = {}
end

function View:place(c, x, y) self.placed[#self.placed + 1] = { c = c, x = x, y = y } end

function View:hit(x, y, w, h, tap, hold, flash)
    self.hits[#self.hits + 1] = { x = x, y = y, w = w, h = h, tap = tap, hold = hold, flash = flash }
end

--- Title in the middle; one button on each side, the same distance from the edge.
function View:layoutHeader()
    local m, w = self.margin, self.cw
    local c = newCanvas()
    local top = S(26)
    local side = S(50)
    local cy = top + S(19)
    -- Left: ≡ on the main screens, ‹ everywhere else.
    if not self.root then
        local n = S(9)
        for i = 0, n do
            c:rect(m + i, cy - i, S(2), 1, BLACK)
            c:rect(m + i, cy + i, S(2), 1, BLACK)
        end
        self:hit(0, 0, m + side + S(10), top + S(50), function() self:onCloseView() end)
    elseif self.on_menu then
        for i = -1, 1 do c:rect(m, cy + i * S(7) - 1, S(20), S(1.5), BLACK) end
        self:hit(0, 0, m + side + S(10), top + S(50), function() self.on_menu() end)
    end
    -- Right: × on the main screens.
    if self.root then
        local r = S(8)
        local cx = m + w - r - S(1)
        for i = -r, r do
            c:rect(cx + i, cy + i, S(2), 1, BLACK)
            c:rect(cx + i, cy - i, S(2), 1, BLACK)
        end
        self:hit(self.sw - m - side - S(10), 0, m + side + S(10), top + S(50), function() self:onCloseView() end)
    end
    local x, tw = m + side, w - 2 * side
    local y = top
    local probe = TextWidget:new{ padding = 0, text = self.title, face = face("serif_bold", 26) }
    local long = probe:getSize().w > tw
    probe:free()
    if long then -- an article's title: two smaller lines instead of a cut one
        y = y + S(3) + c:text(self.title, "serif_bold", 20, x, y + S(3), tw, 2, BLACK, "center", 0.22) + S(4)
    else
        local _, th = c:line(self.title, "serif_bold", 26, x, y, tw, BLACK, "center")
        y = y + th
    end
    if self.subtitle and self.subtitle ~= "" then
        local _, sh = c:line(self.subtitle, "sans", 13.5, x, y + S(1), tw, DARK, "center")
        y = y + sh + S(1)
    end
    self:place(c, 0, 0)
    return y + S(10)
end

--- One or two buttons under the title, centred as a group.
function View:layoutChips(y)
    if not self.chips or #self.chips == 0 then return y end
    local c = newCanvas()
    local h, gap = S(34), S(12)
    local top = y + S(2)
    local made, total = {}, -gap
    for _, chip in ipairs(self.chips) do
        local tw = TextWidget:new{ padding = 0, text = chip.text, face = face(chip.active and "sans_bold" or "sans", 14),
                                   fgcolor = chip.active and WHITE or BLACK, max_width = math.floor(self.cw / #self.chips) - S(44) }
        local sz = tw:getSize()
        local w = math.max(sz.w + S(32), S(96))
        made[#made + 1] = { chip = chip, tw = tw, sz = sz, w = w }
        total = total + w + gap
    end
    local x = math.floor((self.sw - total) / 2)
    for _, p in ipairs(made) do
        local r = math.floor(h / 2)
        c:round(x, top, p.w, h, p.chip.active and BLACK or MID, r)
        if not p.chip.active then c:round(x + S(1), top + S(1), p.w - 2 * S(1), h - 2 * S(1), WHITE, r - S(1)) end
        c:put(p.tw, x + math.floor((p.w - p.sz.w) / 2), top + math.floor((h - p.sz.h) / 2))
        local action = p.chip.action
        self:hit(x - math.floor(gap / 2), top - S(6), p.w + gap, h + S(12), function() if action then action() end end)
        x = x + p.w + gap
    end
    self:place(c, 0, 0)
    return top + h + S(10)
end

--- Tab bar, and room above it for the page number. Returns where rows must stop.
function View:layoutFooter()
    local bottom = self.sh
    if self.tabs then
        local h, icon = S(74), S(27)
        local c = newCanvas()
        local top = self.sh - h
        c:rect(self.margin, top, self.cw, 1, RULE)
        -- Four equal parts within the page margins, each centred.
        local tw = math.floor(self.cw / #self.tabs)
        for i, t in ipairs(self.tabs) do
            local active = t.key == self.tab
            local x = self.margin + (i - 1) * tw
            local file = ICONS .. t.key .. (active and "-on" or "") .. ".png"
            local ly = top + S(24)
            if thumb(file, icon, icon) then
                c:image(x + math.floor((tw - icon) / 2), top + S(11), icon, icon, file, true)
                ly = top + S(11) + icon + S(3)
            end
            c:line(t.text, active and "sans_bold" or "sans", 13.5, x + S(2), ly, tw - S(4), BLACK, "center")
            local key = t.key
            local x0 = i == 1 and 0 or x -- the outer tabs reach the screen's edges
            local x1 = i == #self.tabs and self.sw or x + tw
            self:hit(x0, top, x1 - x0, h, function()
                if active then self:toTop() elseif self.on_tab then self.on_tab(key) end
            end)
        end
        self:place(c, 0, 0)
        bottom = top
    end
    self.pager_h = S(36)
    self.pager_y = bottom - self.pager_h
    return self.pager_y
end

--- ‹  2  › in the middle. Each half of the strip is a button.
function View:layoutPager()
    local first, last, n = self.starts[#self.starts], self.last or 0, #self.items
    if first <= 1 and last >= n then return end
    local c = newCanvas()
    local y, mid = self.pager_y, math.floor(self.sw / 2)
    c:line(tostring(#self.starts), "sans", 13.5, mid - S(30), y + S(8), S(60), DARK, "center")
    local cy, a = y + S(17), S(5)
    if first > 1 then
        for i = 0, a do
            c:rect(mid - S(38) + i, cy - i, S(1.5), 1, BLACK)
            c:rect(mid - S(38) + i, cy + i, S(1.5), 1, BLACK)
        end
        self:hit(0, y, mid, self.pager_h, function() self:prevPage() end, function() self:toTop() end)
    end
    if last < n then
        for i = 0, a do
            c:rect(mid + S(38) - i - S(1), cy - i, S(1.5), 1, BLACK)
            c:rect(mid + S(38) - i - S(1), cy + i, S(1.5), 1, BLACK)
        end
        self:hit(mid, y, self.sw - mid, self.pager_h, function() self:nextPage() end)
    end
    self:place(c, 0, 0)
end

function View:buildRow(it)
    local build = Row[it.kind or "plain"] or Row.plain
    return build(it, self.cw)
end

--- one_page: shrink the front picture until everything fits on one screen.
function View:layout()
    self:layoutOnce()
    local lead = self.items[1]
    while self.one_page and lead and lead.kind == "lead" and self.last < #self.items
            and #self.starts == 1 and (lead.ratio or 0.42) > 0.2 do
        lead.ratio = (lead.ratio or 0.42) - 0.04
        self:layoutOnce()
    end
end

function View:layoutOnce()
    self:freeCanvases()
    self.hits = {}
    local y = self:layoutHeader()
    y = self:layoutChips(y)
    self.content_y = y
    local bottom = self:layoutFooter()
    -- Rows from the current start until the page is full.
    local i = self.starts[#self.starts]
    while #self.starts > 1 and i > #self.items do -- the list got shorter
        table.remove(self.starts)
        i = self.starts[#self.starts]
    end
    self.last = i - 1
    local rows, start_y = {}, y
    while i <= #self.items do
        local it = self.items[i]
        local c = self:buildRow(it)
        if y + c.h > bottom and self.last >= self.starts[#self.starts] then
            c:free()
            break
        end
        -- A heading never sits alone at the foot of a page.
        if (it.kind == "section" or it.kind == "group") and not it.folded and i < #self.items
                and y + c.h + S(80) > bottom and self.last >= self.starts[#self.starts] then
            c:free()
            break
        end
        rows[#rows + 1] = { c = c, it = it }
        y = y + c.h
        self.last = i
        i = i + 1
    end
    -- A full page shares its leftover space between the rows, so it ends as
    -- evenly as it begins.
    local spare = (self.last < #self.items or (self.one_page and #rows > 2)) and #rows > 0 and math.floor(math.max(0, bottom - y) / #rows) or 0
    spare = math.min(spare, S(30))
    y = start_y
    for _, r in ipairs(rows) do
        local it, c = r.it, r.c
        self:place(c, self.margin, y + math.floor(spare / 2))
        if it.action or it.hold_action then
            self:hit(0, y, self.sw, c.h + spare, it.action and not it.disabled and function() it.action() end or nil,
                it.hold_action and function() it.hold_action() end or nil, it.kind ~= "button")
        end
        y = y + c.h + spare
    end
    self:layoutPager()
end

function View:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    bb:paintRect(x, y, self.sw, self.sh, WHITE)
    for _, p in ipairs(self.placed) do p.c:paint(bb, x + p.x, y + p.y) end
end

---------------------------------------------------------------------------
-- Moving around
---------------------------------------------------------------------------

function View:redraw()
    self:layout()
    self.turns = self.turns + 1
    -- A full flash now and then clears e-ink ghosting.
    UIManager:setDirty(self, self.turns % 5 == 0 and "flashui" or "ui")
end

function View:nextPage()
    if (self.last or 0) >= #self.items then return true end
    self.starts[#self.starts + 1] = self.last + 1
    self:redraw()
    return true
end

function View:prevPage()
    if #self.starts <= 1 then return true end
    table.remove(self.starts)
    self:redraw()
    return true
end

function View:toTop()
    if #self.starts <= 1 then return true end
    self.starts = { 1 }
    self:redraw()
    return true
end

--- Same signature as KOReader's Menu, so callers don't care which one they have.
-- page: -1 keeps the current page; anything else goes back to the top.
function View:switchItemTable(title, items, page)
    if title then self.title = title end
    if items then self.items = items end
    if page ~= -1 then self.starts = { 1 } end
    if self.before_layout then self.before_layout(self) end
    self:redraw()
end

function View:findHit(pos)
    if not pos then return nil end
    -- Later areas (tabs, pager) sit on top of earlier ones only by position,
    -- so the first match is right.
    for _, h in ipairs(self.hits) do
        if pos.x >= h.x and pos.x < h.x + h.w and pos.y >= h.y and pos.y < h.y + h.h then return h end
    end
end

--- Blink the row under the finger, as KOReader's own buttons do.
local function flash(h)
    if not h.flash then return end
    if G_reader_settings and G_reader_settings.isFalse and G_reader_settings:isFalse("flash_ui") then return end
    pcall(function()
        local region = Geom:new{ x = h.x, y = h.y, w = h.w, h = h.h }
        Screen.bb:invertRect(h.x, h.y, h.w, h.h)
        UIManager:setDirty(nil, "fast", region)
        UIManager:forceRePaint()
        if UIManager.yieldToEPDC then UIManager:yieldToEPDC() end
        Screen.bb:invertRect(h.x, h.y, h.w, h.h)
        UIManager:setDirty(nil, "ui", region)
    end)
end

function View:onTapView(_arg, ges)
    local h = self:findHit(ges and ges.pos)
    if h and h.tap then
        flash(h)
        h.tap()
    end
    return true
end

function View:onHoldView(_arg, ges)
    local h = self:findHit(ges and ges.pos)
    if h and h.hold then h.hold() end
    return true
end

function View:onSwipeView(_arg, ges)
    local d = ges and ges.direction
    if d == "west" then self:nextPage()
    elseif d == "east" then self:prevPage()
    elseif d == "south" then self:onCloseView()
    elseif d == "north" then self:nextPage()
    else UIManager:setDirty(self, "full") end -- diagonal swipe: refresh the screen
    return true
end

function View:onNextView() return self:nextPage() end
function View:onPrevView() return self:prevPage() end

function View:onCloseView()
    if self.on_close then self.on_close() else UIManager:close(self) end
    return true
end

function View:onShow()
    -- Pictures leave a faint ghost on e-ink. Main screens, and any screen with a
    -- front picture, start with a proper refresh to clear the page before.
    local lead = self.items[1] and self.items[1].kind == "lead"
    UIManager:setDirty(self, (self.tabs or lead) and "flashui" or "ui")
    return true
end

function View:onCloseWidget()
    local lead = self.items[1] and self.items[1].kind == "lead"
    self:freeCanvases()
    UIManager:setDirty(nil, lead and "flashui" or "ui")
end

---------------------------------------------------------------------------
-- Panels: choices and questions, in the same style as the screens
---------------------------------------------------------------------------

-- Takes the same fields as KOReader's ButtonDialog (title, buttons) or
-- ConfirmBox (text, ok_text, ok_callback, cancel_text, cancel_callback), so
-- either can be replaced by it. Tapping outside closes it.
local Sheet = InputContainer:extend{ name = "substack_sheet" }
M.Sheet = Sheet

function Sheet:init()
    self.sw, self.sh = Screen:getWidth(), Screen:getHeight()
    local whole = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
    if Device:isTouchDevice() then
        self.ges_events = {
            TapSheet = { GestureRange:new{ ges = "tap", range = whole } },
            SwipeSheet = { GestureRange:new{ ges = "swipe", range = whole } },
        }
    end
    if Device:hasKeys() then
        local group = Device.input and Device.input.group or {}
        self.key_events = { CloseSheet = { { group.Back or "Back" } } }
    end
    local w = math.floor(self.sw * 0.84)
    local pad = S(28)
    local tw = w - 2 * pad
    local c = newCanvas()
    self.canvas, self.hits = c, {}
    local y = S(26)
    -- The first paragraph is the heading, anything after it is detail.
    local text = tostring(self.title or self.text or "")
    local head, rest = text:match("^(.-)\n%s*\n(.*)$")
    head, rest = head or text, rest
    if #head > 90 then head, rest = nil, text end
    if head and head ~= "" then
        y = y + c:text(head, "serif_bold", 19, pad, y, tw, 4, BLACK, "center", 0.22) + S(8)
    end
    if rest and rest ~= "" then
        local list = rest:find("\n") ~= nil
        y = y + c:text(rest, "sans", 14.5, pad, y, tw, 18, DARK, list and "left" or "center", 0.32) + S(8)
    end
    y = y + S(8)
    if self.buttons then y = self:layoutChoices(c, y, w) else y = self:layoutQuestion(c, y, w, pad) end
    if y > self.sh * 0.94 then
        c:free()
        error("panel doesn't fit the screen") -- the caller falls back to KOReader's own
    end
    self.box = { x = math.floor((self.sw - w) / 2), y = math.floor((self.sh - y) / 2), w = w, h = y }
    self.dimen = Geom:new{ x = self.box.x, y = self.box.y, w = w, h = y }
end

local CLOSERS = { Cancel = true, Close = true, ["Stay on this page"] = true }

--- One choice per line, or two side by side, with hairlines between.
function Sheet:layoutChoices(c, y, w)
    local rows, closes = {}, false
    for _, row in ipairs(self.buttons) do
        rows[#rows + 1] = row
        for _, b in ipairs(row) do if CLOSERS[b.text] then closes = true end end
    end
    if not closes then
        rows[#rows + 1] = { { text = "Cancel", quiet = true, callback = function() UIManager:close(self) end } }
    end
    local h, inset = S(50), S(28)
    for _, row in ipairs(rows) do
        c:rect(inset, y, w - 2 * inset, 1, RULE)
        local bw = math.floor(w / #row)
        for i, b in ipairs(row) do
            local on = b.text:match("^✓ ") ~= nil
            local x = (i - 1) * bw
            local tw = TextWidget:new{ padding = 0, text = SH.plain(b.text), face = face(on and "sans_bold" or "sans", 15.5),
                                       fgcolor = b.quiet and MID or BLACK, max_width = bw - S(24) }
            local sz = tw:getSize()
            c:put(tw, x + math.floor((bw - sz.w) / 2), y + math.floor((h - sz.h) / 2))
            if i > 1 then c:rect(x, y + S(13), 1, h - S(26), RULE) end
            self.hits[#self.hits + 1] = { x = x, y = y, w = bw, h = h, tap = b.callback }
        end
        y = y + h
    end
    return y + S(8)
end

--- Two pills: no on the left, yes on the right.
function Sheet:layoutQuestion(c, y, w, pad)
    local gap, h = S(14), S(46)
    local bw = math.floor((w - 2 * pad - gap) / 2)
    local r = math.floor(h / 2)
    y = y + S(6)
    local function pill(x, text, solid, fn)
        c:round(x, y, bw, h, solid and BLACK or MID, r)
        if not solid then c:round(x + S(1), y + S(1), bw - 2 * S(1), h - 2 * S(1), WHITE, r - S(1)) end
        local tw = TextWidget:new{ padding = 0, text = text, face = face(solid and "sans_bold" or "sans", 15),
                                   fgcolor = solid and WHITE or BLACK, max_width = bw - S(20) }
        local sz = tw:getSize()
        c:put(tw, x + math.floor((bw - sz.w) / 2), y + math.floor((h - sz.h) / 2))
        self.hits[#self.hits + 1] = { x = x, y = y, w = bw, h = h, tap = fn }
    end
    pill(pad, self.cancel_text or "Cancel", false, function() self:dismiss() end)
    pill(pad + bw + gap, self.ok_text or "OK", true, function()
        UIManager:close(self)
        if self.ok_callback then self.ok_callback() end
    end)
    return y + h + S(26)
end

function Sheet:dismiss()
    UIManager:close(self)
    if self.cancel_callback then self.cancel_callback() end
end

function Sheet:getSize() return self.dimen end

function Sheet:paintTo(bb, _x, _y)
    local b, r, edge = self.box, S(18), S(1.5)
    bb:paintRoundedRect(b.x - edge, b.y - edge, b.w + 2 * edge, b.h + 2 * edge, BLACK, r + edge)
    bb:paintRoundedRect(b.x, b.y, b.w, b.h, WHITE, r)
    self.canvas:paint(bb, b.x, b.y)
end

function Sheet:onTapSheet(_arg, ges)
    local p, b = ges and ges.pos, self.box
    if not p then return true end
    if p.x < b.x or p.x >= b.x + b.w or p.y < b.y or p.y >= b.y + b.h then
        self:dismiss()
        return true
    end
    for _, h in ipairs(self.hits) do
        if p.x >= b.x + h.x and p.x < b.x + h.x + h.w and p.y >= b.y + h.y and p.y < b.y + h.y + h.h then
            if h.tap then h.tap() end
            break
        end
    end
    return true
end

function Sheet:onSwipeSheet() self:dismiss() return true end
function Sheet:onCloseSheet() self:dismiss() return true end

function Sheet:region()
    local b, e = self.box, S(3)
    return Geom:new{ x = b.x - e, y = b.y - e, w = b.w + 2 * e, h = b.h + 2 * e }
end

function Sheet:onShow()
    UIManager:setDirty(self, function() return "ui", self:region() end)
    return true
end

function Sheet:onCloseWidget()
    self.canvas:free()
    -- A full flash of just this patch, so the panel leaves no ghost.
    UIManager:setDirty(nil, function() return "flashui", self:region() end)
end

return M
