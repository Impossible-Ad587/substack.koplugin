--[[
Quiet drawings for articles that have no picture. The drawing comes from the
title, so an article always gets the same one, on every screen and at any size.

draw(p, w, h, title): p.rect(x, y, w, h, grey) paints; grey is 0 (black) - 255.
]]

local M = {}

-- A repeatable stream of numbers from some text (plain arithmetic, so it gives
-- the same result on every device).
local function dice(text)
    local s = 7
    for i = 1, #text do s = (s * 31 + text:byte(i)) % 2147483647 end
    local function roll() s = (s * 16807 + 11) % 2147483647 return s / 2147483647 end
    for _ = 1, 4 do roll() end
    return {
        num = function(a, b) return a + (b - a) * roll() end,
        int = function(a, b) return math.min(b, a + math.floor((b - a + 1) * roll())) end,
        pick = function(t) return t[math.min(#t, 1 + math.floor(#t * roll()))] end,
    }
end

local floor, sqrt, sin, pi = math.floor, math.sqrt, math.sin, math.pi

--- Clips everything to the picture and rounds to pixels.
local function pen(p, w, h)
    local q = {}
    function q.rect(x, y, rw, rh, c)
        local x0, y0 = math.max(0, floor(x + 0.5)), math.max(0, floor(y + 0.5))
        local x1, y1 = math.min(w, floor(x + rw + 0.5)), math.min(h, floor(y + rh + 0.5))
        if x1 > x0 and y1 > y0 then p.rect(x0, y0, x1 - x0, y1 - y0, c) end
    end
    -- An ellipse, or the part of it between rows from and to.
    function q.oval(cx, cy, rx, ry, c, from, to)
        for y = math.max(0, floor(cy - ry), from or 0), math.min(h - 1, floor(cy + ry), to or h) do
            local t = (y + 0.5 - cy) / ry
            if t > -1 and t < 1 then
                local half = rx * sqrt(1 - t * t)
                q.rect(cx - half, y, half * 2, 1, c)
            end
        end
    end
    -- Everything below a curve.
    function q.below(f, c, step)
        step = step or 2
        for x = 0, w - 1, step do
            local y = f(x + step / 2)
            q.rect(x, y, step, h - y, c)
        end
    end
    return q
end

local PALE = { 238, 221, 204 }

local DRAWINGS = {
    -- Hills under a sun
    function(q, d, w, h, u)
        q.rect(0, 0, w, h, d.pick(PALE))
        q.oval(w * d.num(0.2, 0.8), h * d.num(0.2, 0.36), u * 0.12, u * 0.12, 255)
        local n = d.int(3, 5)
        for i = 1, n do
            local base = h * (0.34 + 0.5 * i / n)
            local a, b = u * d.num(0.05, 0.12), u * d.num(0.02, 0.05)
            local l, m, s, t = u * d.num(0.9, 1.7), u * d.num(0.3, 0.6), d.num(0, 6), d.num(0, 6)
            q.below(function(x) return base + a * sin(x / l * 2 * pi + s) + b * sin(x / m * 2 * pi + t) end,
                floor(187 - 153 * i / n))
        end
    end,
    -- Rings, like a tree or a dropped stone
    function(q, d, w, h, u)
        local light, dark = d.pick(PALE), d.pick({ 51, 85, 119 })
        q.rect(0, 0, w, h, light)
        local cx, cy = w * d.pick({ 0.5, 0.28, 0.72 }), h * d.pick({ 0.5, 1.0, 0.75 })
        local step, n = u * d.num(0.1, 0.15), 9
        for i = n, 1, -1 do q.oval(cx, cy, step * i, step * i, i % 2 == 0 and light or dark) end
    end,
    -- The sun going down into the sea
    function(q, d, w, h, u)
        q.rect(0, 0, w, h, d.pick(PALE))
        local line = h * d.num(0.52, 0.62)
        local cx, r = w * d.num(0.35, 0.65), u * d.num(0.22, 0.3)
        q.oval(cx, line, r, r, d.pick({ 34, 68, 102 }), 0, floor(line) - 1)
        local y, k = line + u * 0.045, 0
        while y < h do
            local half = r * (1.05 - k * 0.1) + u * d.num(-0.05, 0.08)
            if half > u * 0.04 then q.rect(cx - half, y, half * 2, u * 0.022, 68) end
            y, k = y + u * 0.066, k + 1
        end
    end,
    -- Quarter circles in a grid
    function(q, d, w, h, u)
        local light = d.pick(PALE)
        q.rect(0, 0, w, h, light)
        local s = u / 3
        local x0 = (w - math.ceil(w / s) * s) / 2
        local greys = { 51, 102, 153, 187 }
        local n = math.ceil(w / s)
        for gy = 0, 2 do
            for gx = 0, n - 1 do
                local x, y = x0 + gx * s, gy * s
                local right, down, c = d.int(0, 1) == 1, d.int(0, 1) == 1, d.pick(greys)
                for i = 0, floor(s) do
                    local t = down and (s - i) or i
                    local len = sqrt(math.max(0, s * s - t * t))
                    q.rect(right and (x + s - len) or x, y + i, len, 1, c)
                end
            end
        end
    end,
    -- A row of rounded columns
    function(q, d, w, h, u)
        q.rect(0, 0, w, h, d.pick(PALE))
        local cw = u * 0.13
        local n = floor(w / (cw * 1.5)) - 1
        if n % 2 == 0 then n = n - 1 end
        local x = (w - (n * 1.5 - 0.5) * cw) / 2
        for i = 1, n do
            local top = h * d.num(0.2, 0.66)
            local c = d.pick({ 34, 85, 136, 170 })
            q.oval(x + cw / 2, top + cw / 2, cw / 2, cw / 2, c, 0, floor(top + cw / 2))
            q.rect(x, top + cw / 2, cw, h, c)
            x = x + cw * 1.5
        end
    end,
    -- Balanced stones
    function(q, d, w, h, u)
        q.rect(0, 0, w, h, d.pick(PALE))
        local y, rx = h * 0.88, u * 0.34
        q.rect(0, y, w, h, 187)
        local n = d.int(3, 4)
        for i = 1, n do
            local ry = u * d.num(0.085, 0.11)
            q.oval(w / 2 + u * d.num(-0.04, 0.04), y - ry, rx, ry, d.pick(i % 2 == 0 and { 119, 153 } or { 34, 68 }))
            y, rx = y - ry * 1.92, rx * d.num(0.66, 0.8)
        end
    end,
    -- Long parallel waves
    function(q, d, w, h, u)
        q.rect(0, 0, w, h, d.pick(PALE))
        local n, a, l, s = d.int(6, 8), u * d.num(0.05, 0.09), u * d.num(0.7, 1.3), d.num(0, 6)
        local c, bold = d.pick({ 51, 85 }), d.int(2, 5)
        for i = 0, n do
            local base = h * (i + 0.5) / (n + 1)
            local t = i == bold and u * 0.05 or u * 0.02
            for x = 0, w - 1, 2 do q.rect(x, base + a * sin(x / l * 2 * pi + s + i * 0.35) - t / 2, 2, t, c) end
        end
    end,
    -- A moon in a dark sky
    function(q, d, w, h, u)
        local sky = d.pick({ 34, 51, 68 })
        q.rect(0, 0, w, h, sky)
        for _ = 1, floor(12 * w / u) do
            local r = u * 0.008 + u * d.num(0, 0.006)
            q.oval(w * d.num(0.04, 0.96), h * d.num(0.05, 0.7), r, r, 187)
        end
        local cx, cy, r = w * 0.5, h * 0.42, u * 0.23
        q.oval(cx, cy, r, r, 238)
        local shift = d.pick({ -0.7, -0.4, 0.4, 0.7, 3 })
        q.oval(cx + r * shift, cy - r * 0.12, r * 0.94, r * 0.94, sky)
        q.below(function(x) return h * 0.84 + u * 0.03 * sin(x / u * 5) end, 0)
    end,
}
M.count = #DRAWINGS

---------------------------------------------------------------------------
-- The reading garden: one plant per finished article
---------------------------------------------------------------------------

local PLANTS = {
    -- flower
    function(q, d, x, y, t, k)
        local r = t * d.num(0.12, 0.15)
        q.rect(x - k / 2, y - t + r, k, t - r, 68)
        q.oval(x + r * 0.72, y - t * 0.38, r * 0.74, r * 0.3, 102)
        for i = 0, 5 do
            local a = i * pi / 3
            q.oval(x + r * sin(a), y - t + r + r * sin(a + pi / 2), r * 0.62, r * 0.62, 136)
        end
        q.oval(x, y - t + r, r * 0.5, r * 0.5, 34)
    end,
    -- round tree
    function(q, d, x, y, t, k)
        local r = t * d.num(0.2, 0.25)
        q.rect(x - k * 0.8, y - t + r, k * 1.6, t - r, 51)
        q.oval(x, y - t + r, r, r, d.pick({ 85, 119 }))
    end,
    -- fir
    function(q, d, x, y, t, k)
        q.rect(x - k * 0.8, y - t * 0.2, k * 1.6, t * 0.2, 51)
        local c = d.pick({ 51, 85 })
        for part = 0, 2 do
            local top, len = y - t + part * t * 0.22, t * 0.38
            local wide = t * (0.12 + part * 0.05)
            for i = 0, floor(len) do q.rect(x - wide * i / len, top + i, 2 * wide * i / len, 1, c) end
        end
    end,
    -- grass with seed heads
    function(q, d, x, y, t, k)
        for i = -1, 1 do
            local tall = t * (i == 0 and 1 or d.num(0.6, 0.85))
            for s = 0, floor(tall) do
                local f = s / tall
                q.rect(x + i * t * 0.14 * f * f - k * 0.35, y - s, k * 0.7, 1, 85)
            end
            q.oval(x + i * t * 0.14, y - tall, k * 1.1, t * 0.08, 51)
        end
    end,
    -- tulip
    function(q, d, x, y, t, k)
        local r = t * 0.13
        q.rect(x - k / 2, y - t + r, k, t - r, 68)
        q.oval(x, y - t + r, r * 0.85, r * 1.2, d.pick({ 51, 102, 136 }), floor(y - t + r * 0.6))
        q.oval(x - r * 0.45, y - t + r * 0.8, r * 0.42, r, 85)
        q.oval(x + r * 0.45, y - t + r * 0.8, r * 0.42, r, 85)
        q.oval(x - r * 0.8, y - t * 0.3, r * 0.82, r * 0.28, 102)
    end,
}

local PER_ROW, ROWS = 8, 3

--- list = { { title=, minutes= }, ... }, oldest first. A plant doesn't move once
-- it has grown; longer reads grow taller. The first ones stand in front, later
-- ones in rows further back, smaller and paler. When every place is taken (24
-- articles), new plants replace the oldest.
function M.garden(p, w, h, list)
    local q = pen(p, w, h)
    q.rect(0, 0, w, h, 238)
    local ground = h * 0.86
    local places = PER_ROW * ROWS
    local at = {}
    for i = math.max(1, #list - places + 1), #list do at[(i - 1) % places] = { i = i, a = list[i] } end
    for row = ROWS - 1, 0, -1 do
        local scale, pale = 0.8 ^ row, row * 0.33
        local far = {}
        for k, v in pairs(q) do far[k] = v end
        -- Mist: greys drift towards the sky's with distance.
        local function mist(c) return floor(c + (225 - c) * pale) end
        far.rect = function(x, y, rw, rh, c) q.rect(x, y, rw, rh, mist(c)) end
        far.oval = function(cx, cy, rx, ry, c, a, b) q.oval(cx, cy, rx, ry, mist(c), a, b) end
        for n = 0, PER_ROW - 1 do
            local spot = at[row * PER_ROW + n]
            if spot then
                local d = dice((spot.a.title or "") .. "#" .. spot.i)
                -- The golden ratio spreads them evenly however many there are.
                local x = w * (0.09 + 0.82 * ((0.5 + row * 0.27 + n * 0.618034) % 1))
                local t = h * (0.25 + 0.4 * math.min(1, (spot.a.minutes or 5) / 20)) * d.num(0.9, 1.1) * scale
                d.pick(PLANTS)(far, d, x, ground + h * (0.03 - row * 0.012), t, math.max(2, h * 0.012 * scale))
            end
        end
    end
    q.below(function(x) return ground + h * 0.03 + h * 0.012 * sin(x / w * 7) end, 170)
end

function M.draw(p, w, h, title)
    title = tostring(title or "")
    local d = dice(title ~= "" and title or "?")
    DRAWINGS[d.int(1, #DRAWINGS)](pen(p, w, h), d, w, h, math.min(w, h))
end

return M
