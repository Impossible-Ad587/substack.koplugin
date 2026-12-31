--[[
EPUB 2 builder for single articles and multi-article digests.
Pure Lua (uses substack_zip), so it can be tested outside KOReader.
]]

local SH = require("substack_html")
local Zip = require("substack_zip")

local M = {}

-- The article design. Written for e-ink: real black for text, greys only where
-- they stay legible, hairlines instead of boxes, and spacing between paragraphs
-- (as on the web) rather than first-line indents.
-- %ALIGN% is replaced by "justify" or "left" (see M.css).
local CSS = [[
@page { margin: 0; }
body { margin: 0; padding: 0; line-height: 1.55; text-align: %ALIGN%; hyphens: %HYPH%; widows: 2; orphans: 2; }
p { margin: 0 0 0.85em 0; text-indent: 0; text-align: %ALIGN%; }
a { color: #000; text-decoration: underline; }
b, strong { font-weight: bold; }

.header { margin: 1.2em 0 0 0; }
p.pub { font-family: "Noto Sans", sans-serif; font-size: 0.7em; text-transform: uppercase; letter-spacing: 0.14em; margin: 0 0 1.1em 0; text-align: center; hyphens: none; }
h1.title { font-size: 1.7em; font-weight: bold; margin: 0 0 0.45em 0; text-align: center; line-height: 1.22; hyphens: none; }
p.subtitle { font-size: 1.08em; font-style: italic; margin: 0 0 0.9em 0; line-height: 1.42; text-align: center; hyphens: none; }
p.meta { font-family: "Noto Sans", sans-serif; font-size: 0.74em; margin: 0; line-height: 1.4; text-align: center; hyphens: none; }
.header + hr { width: 12%; margin: 1.5em auto 1.8em auto; border: 0; border-top: 1px solid #000; }

h1, h2, h3, h4, h5, h6 { font-family: "Noto Sans", sans-serif; font-weight: bold; text-align: left; line-height: 1.28; hyphens: none; page-break-after: avoid; page-break-inside: avoid; }
h1 { font-size: 1.36em; margin: 1.5em 0 0.55em 0; }
h2 { font-size: 1.26em; margin: 1.5em 0 0.55em 0; }
h3 { font-size: 1.12em; margin: 1.4em 0 0.5em 0; }
h4, h5, h6 { font-size: 1em; margin: 1.3em 0 0.4em 0; }
h1.title, h1.digest-title { font-family: inherit; }

img { max-width: 100%; height: auto; }
img.w25 { width: 25%; max-width: 25%; }
img.m25 { max-width: 25%; }
img.w30 { width: 30%; max-width: 30%; }
img.m30 { max-width: 30%; }
img.w35 { width: 35%; max-width: 35%; }
img.m35 { max-width: 35%; }
img.w40 { width: 40%; max-width: 40%; }
img.m40 { max-width: 40%; }
img.w45 { width: 45%; max-width: 45%; }
img.m45 { max-width: 45%; }
img.w50 { width: 50%; max-width: 50%; }
img.m50 { max-width: 50%; }
img.w55 { width: 55%; max-width: 55%; }
img.m55 { max-width: 55%; }
img.w60 { width: 60%; max-width: 60%; }
img.m60 { max-width: 60%; }
img.w65 { width: 65%; max-width: 65%; }
img.m65 { max-width: 65%; }
img.w70 { width: 70%; max-width: 70%; }
img.m70 { max-width: 70%; }
img.w75 { width: 75%; max-width: 75%; }
img.m75 { max-width: 75%; }
img.w80 { width: 80%; max-width: 80%; }
img.m80 { max-width: 80%; }
img.w85 { width: 85%; max-width: 85%; }
img.m85 { max-width: 85%; }
img.w90 { width: 90%; max-width: 90%; }
img.m90 { max-width: 90%; }
img.w95 { width: 95%; max-width: 95%; }
img.m95 { max-width: 95%; }
img.w100 { width: 100%; max-width: 100%; }
img.m100 { max-width: 100%; }
p.divider { text-align: center; margin: 1.6em 0; }
figure, .captioned-image-container { margin: 1.4em 0; text-align: center; page-break-inside: avoid; }
figure p, .captioned-image-container p { text-align: center; }
figcaption, .image-caption { font-family: "Noto Sans", sans-serif; font-size: 0.72em; color: #000; line-height: 1.4; margin-top: 0.6em; text-align: center; hyphens: none; }
.img-alt { font-family: "Noto Sans", sans-serif; font-size: 0.78em; color: #000; }

blockquote { margin: 1.3em 0; padding: 0 1.2em; font-style: italic; }
blockquote p { margin-bottom: 0.6em; }
.pullquote { margin: 2em 0; padding: 0 1em; page-break-inside: avoid; }
.pullquote p { font-size: 1.24em; font-style: italic; line-height: 1.36; text-align: center; hyphens: none; }

ul, ol { margin: 0 0 1em 0; padding-left: 1.5em; }
li { margin: 0 0 0.45em 0; }
li p { margin: 0 0 0.35em 0; }
hr { width: 12%; height: 0; background-color: transparent; margin: 2em auto; border: 0; border-top: 1px solid #000; }

pre { white-space: pre-wrap; font-size: 0.78em; line-height: 1.4; text-align: left; margin: 1.2em 0; padding: 0.7em 0.8em; background-color: #eee; hyphens: none; }
code { font-size: 0.88em; hyphens: none; }
pre code { font-size: 1em; }
table { border-collapse: collapse; margin: 1.2em 0; font-size: 0.86em; }
th, td { border-bottom: 1px solid #999; padding: 0.35em 0.6em 0.35em 0; text-align: left; vertical-align: top; }

p.embed, .paywall { font-family: "Noto Sans", sans-serif; font-size: 0.82em; text-align: center; border: 1px solid #999; margin: 1.6em 0; hyphens: none; }
p.embed { padding: 0.6em 0.8em; }
.paywall { padding: 0.8em 1em 0 1em; }

a.footnote-anchor { font-size: 0.72em; vertical-align: super; line-height: 0; text-decoration: none; font-weight: bold; }
.footnote { font-size: 0.86em; line-height: 1.42; margin: 0 0 0.6em 0; }

.end { text-align: center; text-indent: 0; margin: 2em 0 1.4em 0; font-size: 0.5em; }
.footer { font-family: "Noto Sans", sans-serif; font-size: 0.74em; color: #000; line-height: 1.45; text-align: center; margin: 0; padding-top: 0.4em; hyphens: none; }

h2.comments-title { font-size: 1.4em; margin: 1.2em 0 1.2em 0; text-align: center; }
.comment { margin: 0 0 1.1em 0; padding-bottom: 0.3em; border-bottom: 1px solid #bbb; }
.comment.reply { margin-left: 1.2em; padding-left: 0.8em; border-left: 2px solid #999; border-bottom: 0; }
.comment p { font-size: 0.92em; margin: 0 0 0.5em 0; text-align: left; }
.comment p.comment-meta { font-family: "Noto Sans", sans-serif; font-size: 0.72em; color: #000; margin: 0 0 0.3em 0; }

h1.digest-title { font-size: 1.9em; text-align: center; line-height: 1.2; margin: 2em 0 1.2em 0; }
.digest-toc p { text-align: center; margin: 0 0 1.1em 0; line-height: 1.35; hyphens: none; }
.digest-toc a { text-decoration: none; font-weight: bold; }
.digest-toc span.meta { font-family: "Noto Sans", sans-serif; font-size: 0.74em; color: #000; }
]]

--- The stylesheet, with body text "justify" (default) or "left" aligned.
function M.css(align)
    -- Hyphenation is there to help justified lines; ragged ones read better without.
    return (CSS:gsub("%%ALIGN%%", align == "left" and "left" or "justify")
        :gsub("%%HYPH%%", align == "left" and "none" or "auto"))
end

--- Pixel size of JPEG or PNG data: width, height; or nil.
function M.imageSize(d)
    if type(d) ~= "string" then return nil end
    local function n(i) local x, y = d:byte(i, i + 1) return x and y and x * 256 + y end
    if d:sub(2, 4) == "PNG" then return n(19), n(23) end
    if d:sub(1, 2) ~= "\255\216" then return nil end
    local i = 3
    while i + 8 < #d do
        if d:byte(i) ~= 255 then return nil end
        local m = d:byte(i + 1)
        if m == 255 then
            i = i + 1
        elseif m >= 0xC0 and m <= 0xCF and m ~= 0xC4 and m ~= 0xC8 and m ~= 0xCC then
            return n(i + 7), n(i + 5)
        else
            i = i + 2 + (n(i + 2) or #d)
        end
    end
end

--- Sizes pictures so they sit in the text instead of taking over a page:
-- landscape ones fill the column; square and tall ones are narrower, all about
-- as high as a wide photo. Small ones are never blown up. (Hold a picture in
-- KOReader to see it full screen.) data(name) returns a picture's bytes.
local function sizeImages(html, data)
    return (html:gsub('<img (class="[^"]*" )src="(images/[^"]+)"', '<img src="%2"')
        :gsub('<img src="(images/[^"]+)"', function(src)
            local w, h = M.imageSize(data(src))
            if not w or not h or w < 1 or h < 1 then return nil end
            local ratio = h / w
            local part = ratio <= 0.7 and 100 or math.max(25, math.min(100, math.floor(56 / ratio / 5 + 0.5) * 5))
            return '<img class="' .. (w >= 480 and "w" or "m") .. part .. '" src="' .. src .. '"'
        end))
end

--- A title without stray spaces, whose last word never sits alone on a line.
local function tidyTitle(title)
    local t = SH.plain(title or "")
    local _, spaces = t:gsub(" ", "")
    if spaces >= 3 and not t:find("\194\160[^ ]*$") then t = t:gsub(" (%S+)$", "\194\160%1") end
    return t
end

--- Paragraphs that are only a divider ("~", "* * *") go in the middle.
local function centreDividers(html)
    return (html:gsub("<p>([^<>]*)</p>", function(t)
        if #t < 24 and t:find("%S") and t:match("^[%s~%*%-_=%.#\194\160\183\226\128\162\147\148]+$") then
            return '<p class="divider">' .. t .. "</p>"
        end
    end))
end

--- The link at the end: words, not a long address.
local function tidyFooter(html)
    return (html:gsub('(<p class="footer">)[%a ]*:%s*(<a href="[^"]*">)[^<]*</a>', "%1%2Read online</a>"))
end

--- The header line of an article with a readable date and the given name.
local function freshHeader(html, name)
    html = html:gsub('(<p class="meta">)(.-)(</p>)', function(a, t, z)
        return a .. t:gsub("%d%d%d%d%-%d%d%-%d%d", SH.longDate) .. z
    end, 1)
    if name and name ~= "" then
        html = html:gsub('(<p class="pub">).-(</p>)', function(a, z) return a .. SH.escape(name) .. z end, 1)
    end
    return html
end

--- Gives an article saved earlier the current design. The structure of the
-- text isn't touched, so reading position and highlights keep pointing at the
-- same places. name (optional) = the publication's name.
-- Returns true if the file was changed.
function M.restyle(path, align, name)
    local want = M.css(align)
    local have = Zip.readEntry(path, "^OEBPS/style%.css$")
    if not have then return false end
    local new = {}
    local ART = "OEBPS/article.xhtml"
    local html = Zip.readEntry(path, "^OEBPS/article%.xhtml$")
    if html then
        local fresh = freshHeader(html, name)
        if have ~= want then
            fresh = centreDividers(tidyFooter(fresh))
            fresh = fresh:gsub('(<h1 class="title">)([^<]*)(</h1>)', function(a, t, z)
                return a .. tidyTitle(t) .. z
            end, 1)
            fresh = sizeImages(fresh, function(src)
                return Zip.readEntry(path, "^OEBPS/" .. src:gsub("%p", "%%%0") .. "$")
            end)
            fresh = fresh:gsub('(<p class="embed"><a href="([^"]*)">)%[Embedded media%]', function(a, src)
                return a .. SH.embedLabel(src)
            end)
        end
        if fresh ~= html then new[ART] = fresh end
    end
    if have ~= want then new["OEBPS/style.css"] = want end
    if not next(new) then return false end
    return Zip.replace(path, new) == true
end

local MEDIA = {
    jpg = "image/jpeg", jpeg = "image/jpeg", png = "image/png", gif = "image/gif",
    webp = "image/webp", svg = "image/svg+xml",
}

local function mediaType(name)
    return MEDIA[(name:match("%.(%w+)$") or "jpg"):lower()] or "image/jpeg"
end

local function xhtml(title, body)
    return '<?xml version="1.0" encoding="utf-8"?>\n'
        .. '<!DOCTYPE html>\n'
        .. '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en">\n'
        .. '<head><meta charset="utf-8"/>'
        .. '<title>' .. SH.escape(title) .. '</title>'
        .. '<link rel="stylesheet" type="text/css" href="style.css"/></head>\n<body>\n'
        .. body .. '\n</body></html>\n'
end

--- Header + body + footer for one article (an XHTML fragment).
function M.articleFragment(a)
    local parts = { '<div class="header">' }
    if a.publication then parts[#parts + 1] = '<p class="pub">' .. SH.escape(a.publication) .. '</p>' end
    parts[#parts + 1] = '<h1 class="title">' .. SH.escape(tidyTitle(a.title)) .. '</h1>'
    if a.subtitle and a.subtitle ~= "" then
        parts[#parts + 1] = '<p class="subtitle">' .. SH.escape(a.subtitle) .. '</p>'
    end
    local meta = {}
    if a.author then meta[#meta + 1] = SH.escape(a.author) end
    if a.date then meta[#meta + 1] = SH.escape(SH.longDate(a.date)) end
    local rt = SH.readingTime(a.words)
    if rt then meta[#meta + 1] = rt end
    if #meta > 0 then parts[#parts + 1] = '<p class="meta">' .. table.concat(meta, " · ") .. '</p>' end
    parts[#parts + 1] = '</div><hr/>'
    parts[#parts + 1] = a.body or ""
    if a.paywalled then
        parts[#parts + 1] = '<div class="paywall"><p><b>This post is for paid subscribers.</b> '
            .. 'Only the free preview was available. If you subscribe, sign in under Substack → Account '
            .. 'and re-download this post.</p></div>'
    end
    parts[#parts + 1] = '<p class="end">■</p>'
    if a.url then
        parts[#parts + 1] = '<p class="footer"><a href="' .. SH.escape(a.url) .. '">Read online</a></p>'
    end
    return table.concat(parts)
end

local function opf(meta, manifest, spine)
    local m = {
        '<?xml version="1.0" encoding="utf-8"?>\n',
        '<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="bookid" version="3.0">\n',
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">\n',
        '<dc:title>', SH.escape(meta.title), '</dc:title>\n',
        '<dc:language>', meta.language or "en", '</dc:language>\n',
        '<dc:identifier id="bookid">', SH.escape(meta.identifier), '</dc:identifier>\n',
    }
    m[#m + 1] = '<meta property="dcterms:modified">' .. os.date("!%Y-%m-%dT%H:%M:%SZ") .. '</meta>\n'
    if meta.author then m[#m + 1] = '<dc:creator>' .. SH.escape(meta.author) .. '</dc:creator>\n' end
    if meta.publisher then m[#m + 1] = '<dc:publisher>' .. SH.escape(meta.publisher) .. '</dc:publisher>\n' end
    if meta.date then m[#m + 1] = '<dc:date>' .. SH.escape(meta.date) .. '</dc:date>\n' end
    if meta.description then m[#m + 1] = '<dc:description>' .. SH.escape(meta.description) .. '</dc:description>\n' end
    if meta.source then m[#m + 1] = '<dc:source>' .. SH.escape(meta.source) .. '</dc:source>\n' end
    m[#m + 1] = '<dc:subject>Substack</dc:subject>\n'
    if meta.series then m[#m + 1] = '<meta name="calibre:series" content="' .. SH.escape(meta.series) .. '"/>\n' end
    if meta.cover_id then m[#m + 1] = '<meta name="cover" content="' .. meta.cover_id .. '"/>\n' end
    m[#m + 1] = '</metadata>\n<manifest>\n'
    m[#m + 1] = '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>\n'
    m[#m + 1] = '<item id="css" href="style.css" media-type="text/css"/>\n'
    m[#m + 1] = '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>\n'
    for _, it in ipairs(manifest) do
        m[#m + 1] = '<item id="' .. it.id .. '" href="' .. SH.escape(it.href) .. '" media-type="' .. it.type .. '"'
            .. (it.properties and (' properties="' .. it.properties .. '"') or "") .. '/>\n'
    end
    m[#m + 1] = '</manifest>\n<spine toc="ncx">\n'
    for _, id in ipairs(spine) do m[#m + 1] = '<itemref idref="' .. id .. '"/>\n' end
    m[#m + 1] = '</spine>\n'
    m[#m + 1] = '</package>\n'
    return table.concat(m)
end

local function ncx(meta, points)
    local m = {
        '<?xml version="1.0" encoding="utf-8"?>\n',
        '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">\n',
        '<head><meta name="dtb:uid" content="', SH.escape(meta.identifier), '"/>',
        '<meta name="dtb:depth" content="1"/><meta name="dtb:totalPageCount" content="0"/>',
        '<meta name="dtb:maxPageNumber" content="0"/></head>\n',
        '<docTitle><text>', SH.escape(meta.title), '</text></docTitle>\n<navMap>\n',
    }
    for i, p in ipairs(points) do
        m[#m + 1] = '<navPoint id="np' .. i .. '" playOrder="' .. i .. '"><navLabel><text>'
            .. SH.escape(p.label) .. '</text></navLabel><content src="' .. SH.escape(p.src) .. '"/></navPoint>\n'
    end
    m[#m + 1] = '</navMap>\n</ncx>\n'
    return table.concat(m)
end

local function nav(title, points)
    local li = {}
    for _, p in ipairs(points) do
        li[#li + 1] = '<li><a href="' .. SH.escape(p.src) .. '">' .. SH.escape(p.label) .. '</a></li>'
    end
    return xhtml(title, '<nav epub:type="toc" id="toc"><h1>Contents</h1><ol>' .. table.concat(li) .. '</ol></nav>')
end

local CONTAINER = '<?xml version="1.0" encoding="UTF-8"?>\n'
    .. '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    .. '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>'
    .. '</rootfiles></container>\n'

local function finish(zip, tmp, out_path)
    zip:close()
    os.remove(out_path)
    local ok, err = os.rename(tmp, out_path)
    if not ok then os.remove(tmp) return nil, err end
    return true
end

--- Builds a single-article EPUB.
-- a = { title, subtitle, author, publication, date, url, words, paywalled, id,
--       body = XHTML fragment (images referenced as "images/<name>"),
--       images = { {name=, path=}, ... }, cover = {name=, path=} | nil,
--       comments = XHTML fragment | nil }
function M.buildArticle(out_path, a)
    local tmp = out_path .. ".part"
    local zip, err = Zip.newWriter(tmp)
    if not zip then return nil, err end
    zip:add("mimetype", "application/epub+zip")
    zip:add("META-INF/container.xml", CONTAINER)
    zip:add("OEBPS/style.css", M.css(a.align))

    local manifest, spine, points = {}, {}, {}
    local meta = {
        title = a.title, author = a.author, publisher = a.publication, series = a.publication,
        date = a.date, description = a.subtitle, source = a.url,
        identifier = "urn:substack:" .. tostring(a.id or a.url or a.title),
    }
    if a.cover then
        local cname = "images/" .. a.cover.name
        if zip:addFile("OEBPS/" .. cname, a.cover.path) then
            table.insert(manifest, { id = "cover-image", href = cname, type = mediaType(cname), properties = "cover-image" })
            meta.cover_id = "cover-image"
        end
    end
    local by_name = {}
    for _, img in ipairs(a.images or {}) do by_name["images/" .. img.name] = img.path end
    local fragment = sizeImages(centreDividers(M.articleFragment(a)), function(src)
        local fh = by_name[src] and io.open(by_name[src], "rb")
        local data = fh and fh:read("*a")
        if fh then fh:close() end
        return data
    end)
    zip:add("OEBPS/article.xhtml", xhtml(a.title, fragment))
    table.insert(manifest, { id = "article", href = "article.xhtml", type = "application/xhtml+xml" })
    table.insert(spine, "article")
    table.insert(points, { label = a.title, src = "article.xhtml" })
    if a.comments then
        zip:add("OEBPS/comments.xhtml", xhtml("Comments", a.comments))
        table.insert(manifest, { id = "comments", href = "comments.xhtml", type = "application/xhtml+xml" })
        table.insert(spine, "comments")
        table.insert(points, { label = "Comments", src = "comments.xhtml" })
    end
    for i, img in ipairs(a.images or {}) do
        local href = "images/" .. img.name
        if zip:addFile("OEBPS/" .. href, img.path) then
            table.insert(manifest, { id = "img" .. i, href = href, type = mediaType(href) })
        end
    end
    zip:add("OEBPS/content.opf", opf(meta, manifest, spine))
    zip:add("OEBPS/toc.ncx", ncx(meta, points))
    zip:add("OEBPS/nav.xhtml", nav(meta.title, points))
    return finish(zip, tmp, out_path)
end

--- Builds a digest EPUB from article EPUBs this plugin created.
-- items = { {path=, title=, publication=, author=, date=}, ... }
-- Returns number of included articles, or nil, err.
function M.buildDigest(out_path, title, items, align)
    local tmp = out_path .. ".part"
    local zip, err = Zip.newWriter(tmp)
    if not zip then return nil, err end
    zip:add("mimetype", "application/epub+zip")
    zip:add("META-INF/container.xml", CONTAINER)
    zip:add("OEBPS/style.css", M.css(align))

    local manifest, spine, points, toc_lines = {}, {}, {}, {}
    local chapters = {}
    local n_img = 0
    for _, it in ipairs(items) do
        local entries = Zip.read(it.path)
        if entries then
            local files = {}
            for _, e in ipairs(entries) do files[e.name] = e.data end
            local art = files["OEBPS/article.xhtml"]
            local body = art and art:match("<body[^>]*>(.*)</body>")
            if body then
                local ch = #chapters + 1
                local prefix = string.format("images/ch%02d/", ch)
                local fix = function(s) return (s:gsub('src="images/', 'src="' .. prefix)) end
                body = fix(body)
                local comments = files["OEBPS/comments.xhtml"]
                comments = comments and comments:match("<body[^>]*>(.*)</body>")
                if comments then body = body .. fix(comments) end
                for name, data in pairs(files) do
                    local img = name:match("^OEBPS/images/(.+)$")
                    if img and not img:match("^cover%.") then
                        n_img = n_img + 1
                        local href = prefix .. img
                        zip:add("OEBPS/" .. href, data)
                        table.insert(manifest, { id = "img" .. n_img, href = href, type = mediaType(href) })
                    end
                end
                local fname = string.format("ch%02d.xhtml", ch)
                zip:add("OEBPS/" .. fname, xhtml(it.title or "Article", body))
                chapters[ch] = { file = fname, item = it }
            end
        end
    end
    if #chapters == 0 then
        zip:close()
        os.remove(tmp)
        return nil, "no articles could be read"
    end

    for i, c in ipairs(chapters) do
        local label = (c.item.title or "Article")
        local sub = c.item.publication and (" — " .. c.item.publication) or ""
        toc_lines[#toc_lines + 1] = '<p><a href="' .. c.file .. '">' .. SH.escape(label) .. '</a>'
            .. (c.item.publication and ('<br/><span class="meta">' .. SH.escape(c.item.publication) .. '</span>') or '') .. '</p>'
        table.insert(manifest, { id = "ch" .. i, href = c.file, type = "application/xhtml+xml" })
        table.insert(points, { label = label .. sub, src = c.file })
    end
    zip:add("OEBPS/title.xhtml", xhtml(title, '<h1 class="digest-title">' .. SH.escape(title) .. '</h1>'
        .. '<div class="digest-toc">' .. table.concat(toc_lines) .. '</div>'))
    table.insert(manifest, 1, { id = "titlepage", href = "title.xhtml", type = "application/xhtml+xml" })
    table.insert(spine, "titlepage")
    table.insert(points, 1, { label = "Contents", src = "title.xhtml" })
    for i = 1, #chapters do table.insert(spine, "ch" .. i) end

    local meta = {
        title = title, author = "Substack", publisher = "Substack", series = "Substack Digest",
        date = os.date("%Y-%m-%d"), identifier = "urn:substack:digest:" .. os.time(),
    }
    zip:add("OEBPS/content.opf", opf(meta, manifest, spine))
    zip:add("OEBPS/toc.ncx", ncx(meta, points))
    zip:add("OEBPS/nav.xhtml", nav(meta.title, points))
    local ok, ferr = finish(zip, tmp, out_path)
    if not ok then return nil, ferr end
    return #chapters
end

return M
