--[[
How articles look when they open: font, size, margins and line spacing.

KOReader keeps these per document. Rather than change your settings for books,
this writes them into each article's own settings before it opens. Adjust the
text while reading (KOReader's bottom menu) and the change is picked up when
the article closes, so every other article follows.
]]

local M = {}

-- Raise when DEFAULT changes, so articles opened before pick it up.
local DESIGN = 2

M.DEFAULT = {
    font = "Noto Serif", -- comes with KOReader on every device
    size = 23,
    spacing = 100,       -- the stylesheet already sets comfortable leading
    margins = 34,        -- left and right
    top = 42, bottom = 24, -- clear of a status bar drawn over the page
}

M.SIZES = { { 20, "Small" }, { 23, "Medium" }, { 26, "Large" }, { 30, "Extra large" } }
M.MARGINS = { { 16, "Narrow" }, { 34, "Comfortable" }, { 56, "Wide" } }

function M.get(settings)
    local saved = settings:readSetting("look")
    local look = {}
    for k, v in pairs(M.DEFAULT) do look[k] = v end
    for k, v in pairs(type(saved) == "table" and saved or {}) do look[k] = v end
    look.rev = DESIGN * 10000 + (settings:readSetting("look_rev") or 1)
    return look
end

--- Saves changes ({ font=, size=, ... }). Articles opened before pick them up
-- the next time they're opened.
function M.set(settings, changes)
    local saved = settings:readSetting("look")
    saved = type(saved) == "table" and saved or {}
    for k, v in pairs(changes) do saved[k] = v end
    settings:saveSetting("look", saved)
    settings:saveSetting("look_rev", (settings:readSetting("look_rev") or 1) + 1)
    settings:flush()
end

--- Writes the look into an article's settings, if it doesn't have the current
-- one yet. ds = KOReader's DocSettings object for the article.
function M.apply(ds, look)
    if ds:readSetting("substack_look_rev") == look.rev then return false end
    ds:saveSetting("font_face", look.font)
    ds:saveSetting("copt_font_size", look.size)
    ds:saveSetting("copt_line_spacing", look.spacing)
    ds:saveSetting("copt_h_page_margins", { look.margins, look.margins })
    ds:saveSetting("copt_t_page_margin", look.top)
    ds:saveSetting("copt_b_page_margin", look.bottom)
    ds:saveSetting("copt_sync_t_b_page_margins", 0)
    ds:saveSetting("copt_embedded_css", 1)
    ds:saveSetting("substack_look_rev", look.rev)
    ds:flush()
    return true
end

--- What changed while reading? Compares the open document with the look and
-- returns a table of changes, or nil.
function M.changes(ui, look)
    local conf = ui.document and ui.document.configurable
    if type(conf) ~= "table" then return nil end
    local new = {}
    local function check(key, value, kind)
        if type(value) == kind and value ~= look[key] then new[key] = value end
    end
    check("size", conf.font_size, "number")
    check("spacing", conf.line_spacing, "number")
    check("top", conf.t_page_margin, "number")
    check("bottom", conf.b_page_margin, "number")
    if type(conf.h_page_margins) == "table" then check("margins", conf.h_page_margins[1], "number") end
    if type(ui.font) == "table" then check("font", ui.font.font_face, "string") end
    return next(new) and new or nil
end

return M
