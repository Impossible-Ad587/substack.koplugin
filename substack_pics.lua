--[[
Small pictures kept on the device: publication logos (and writers' photos), and
covers for new posts that aren't downloaded yet. All of them are optional: when
one is missing, lists show a letter tile or no picture.

Dependencies are passed in, so this can be tested outside KOReader:
Pics.new{ dir=, lfs=, get = function(url, file) -> true | nil, err }
]]

local SH = require("substack_html")

local Pics = {}
Pics.__index = Pics

Pics.LOGO_PX, Pics.COVER_PX = 160, 240
Pics.MAX_COVERS = 30 -- newest posts that get a cover (about 0.5 MB in all)

function Pics.new(deps) return setmetatable(deps, Pics) end

local function safe(s) return (tostring(s or ""):lower():gsub("[^%w%-_%.]", "_"):sub(1, 110)) end

function Pics:logoPath(key) return self.dir .. "/logo-" .. safe(key) .. ".jpg" end
function Pics:coverPath(host, slug) return self.dir .. "/cover-" .. safe(host) .. "-" .. safe(slug) .. ".jpg" end

--- The file if there is a picture in it. An empty file means "asked for, and
-- there isn't one": don't show it, and don't ask again.
function Pics:have(path)
    local size = self.lfs.attributes(path, "size")
    if size and size > 0 then return path end
    return nil, size == 0
end

--- Fetches url as a px × px JPEG. Returns "ok", "missing" (this picture can't
-- be had) or "stop" (the network or Substack said no: don't try more now).
function Pics:fetch(url, path, px)
    local tmp = path .. ".part"
    local ok, err = self.get(SH.squareUrl(url, px), tmp)
    if ok and (self.lfs.attributes(tmp, "size") or 0) > 0 then
        os.remove(path)
        if os.rename(tmp, path) then return "ok" end
    end
    os.remove(tmp)
    local code = tonumber(tostring(err or ""):match("^HTTP (%d+)"))
    if code and code >= 400 and code < 500 and code ~= 429 then
        local fh = io.open(path, "wb")
        if fh then fh:close() end
        return "missing"
    end
    return "stop"
end

--- jobs = { { url=, path=, px= }, ... }. progress(i, n) returns false to stop.
-- Returns the paths that arrived.
function Pics:fetchAll(jobs, progress)
    local got = {}
    for i, j in ipairs(jobs) do
        if progress and not progress(i, #jobs) then break end
        local r = self:fetch(j.url, j.path, j.px)
        if r == "ok" then got[#got + 1] = j.path elseif r == "stop" then break end
    end
    return got
end

--- Deletes every picture not in keep = { [path] = true }.
function Pics:prune(keep)
    if self.lfs.attributes(self.dir, "mode") ~= "directory" then return end
    local old = {}
    for name in self.lfs.dir(self.dir) do
        local path = self.dir .. "/" .. name
        if (name:match("^logo%-") or name:match("^cover%-")) and not keep[path] then old[#old + 1] = path end
    end
    for _, path in ipairs(old) do os.remove(path) end
end

return Pics
