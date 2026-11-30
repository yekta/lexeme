--[[
The stylesheet that makes KOReader set a page the way the Kindle does. crengine
floors lengths where the Kindle rounds, so line heights get half a pixel added.
Books converted from KFX keep vertical margins in line heights, which KFX Input
writes as em × 1.2; they're scaled back so they follow the line spacing.

It's set before the book loads as well as after: crengine styles every element as it loads, and
a stylesheet that changes once it has loaded makes it style them all again (a quarter of the time
a first opening takes, and twice the memory). Before loading, the engine can't read the book's
files, so its stylesheets are read from the EPUB itself; after, the engine's copy decides.
]]
local ffi = require("ffi")

local Typography = {}

local KFX_LINE_HEIGHT_EM = 1.2

local function em(value)
    if value == "0" then return 0 end
    local number = value:match("^(-?[%d.]+)em$")
    return number and tonumber(number)
end

local function declarations(block)
    local result = {}
    for prop, value in block:gmatch("([%w-]+)%s*:%s*([^;]+)") do
        result[prop] = value:gsub("%s*!important", ""):match("^%s*(.-)%s*$")
    end
    return result
end

local function verticalMargins(decls)
    local top, bottom
    if decls.margin then
        local parts = {}
        for part in decls.margin:gmatch("%S+") do table.insert(parts, part) end
        top, bottom = em(parts[1]), em(parts[3] or parts[1])
    end
    if decls["margin-top"] then top = em(decls["margin-top"]) end
    if decls["margin-bottom"] then bottom = em(decls["margin-bottom"]) end
    return top, bottom
end

local function rules(css)
    local result = {}
    css = css:gsub("/%*.-%*/", "")
    for selector, block in css:gmatch("([^{}@]+){([^{}]*)}") do
        selector = selector:match("^%s*(.-)%s*$")
        if selector ~= "" then table.insert(result, { selector = selector, decls = declarations(block) }) end
    end
    return result
end

-- The OPF's stylesheets. Found by their media type rather than by going through every item: a
-- long book lists thousands (Woolf's complete works took half a second at each open).
local function cssHrefs(opf)
    local hrefs, from = {}, 1
    while true do
        local at = opf:find('media-type="text/css"', from, true)
        if not at then return hrefs end
        local open = at
        while open > 1 and opf:byte(open) ~= 60 do open = open - 1 end -- back to its "<"
        local close = opf:find(">", at, true) or #opf
        local item = opf:sub(open, close)
        local href = item:find("^<item%s") and item:match('href="([^"]+)"')
        if href then table.insert(hrefs, href) end
        from = close + 1
    end
end

-- The book's own stylesheets, as listed in its OPF.
local function bookCss(document)
    if not document.getDocumentFileContent then return "" end
    local container = document:getDocumentFileContent("META-INF/container.xml")
    local opf_path = container and container:match('full%-path="([^"]+)"')
    local opf = opf_path and document:getDocumentFileContent(opf_path)
    if not opf then return "" end
    local base = opf_path:match("^(.*/)") or ""
    local parts = {}
    for _, href in ipairs(cssHrefs(opf)) do
        local css = document:getDocumentFileContent(base .. href)
        if css then table.insert(parts, css) end
    end
    return table.concat(parts, "\n")
end

-- Zip files -----------------------------------------------------------------------
-- An EPUB's stylesheets are read straight from its zip's central directory, which says where each
-- file is: going through the archive file by file took 1.7 s for a book of 5,000 files.

local zlib_ok, libz = pcall(function()
    require("ffi/zlib_h")
    ffi.cdef[[
typedef struct lexeme_z_stream {
    const char *next_in; unsigned avail_in; unsigned long total_in;
    uint8_t *next_out; unsigned avail_out; unsigned long total_out;
    const char *msg; void *state; void *zalloc; void *zfree; void *opaque;
    int data_type; unsigned long adler; unsigned long reserved;
} lexeme_z_stream;
int inflateInit2_(lexeme_z_stream *, int, const char *, int);
int inflate(lexeme_z_stream *, int);
int inflateEnd(lexeme_z_stream *);
const char *zlibVersion(void);
]]
    return ffi.loadlib("z", 1)
end)

local Z_FINISH, Z_STREAM_END = 4, 1

-- A zip entry's deflated data, inflated to its `size` bytes; nil if it doesn't come out so.
local function inflateRaw(data, size)
    local out = ffi.new("uint8_t[?]", math.max(size, 1))
    local stream = ffi.new("lexeme_z_stream")
    if libz.inflateInit2_(stream, -15, libz.zlibVersion(), ffi.sizeof(stream)) ~= 0 then return nil end
    stream.next_in, stream.avail_in = data, #data
    stream.next_out, stream.avail_out = out, size
    local result = libz.inflate(stream, Z_FINISH)
    local total = tonumber(stream.total_out)
    libz.inflateEnd(stream)
    if result ~= Z_STREAM_END or total ~= size then return nil end
    return ffi.string(out, size)
end

local function u16(s, i)
    local a, b = s:byte(i, i + 1)
    return a + b * 256
end

local function u32(s, i)
    local a, b, c, d = s:byte(i, i + 3)
    return a + b * 256 + c * 65536 + d * 16777216
end

-- The files of the zip at `path` whose names `wanted` accepts, by name; nil when the zip can't be
-- read this way (zip64, encrypted or unexpected entries).
local function zipFiles(path, wanted)
    if not zlib_ok then return nil end
    local f = io.open(path, "rb")
    if not f then return nil end
    local files = {}
    local ok = pcall(function()
        local size = f:seek("end")
        local tail_size = math.min(size, 65557) -- the end record, and a comment up to 64 KB
        f:seek("set", size - tail_size)
        local tail = f:read(tail_size)
        local at
        for i = #tail - 21, 1, -1 do
            if tail:byte(i) == 0x50 and tail:sub(i, i + 3) == "PK\5\6" then at = i break end
        end
        assert(at, "no end record")
        local count, directory_size, directory_at = u16(tail, at + 10), u32(tail, at + 12), u32(tail, at + 16)
        assert(count ~= 0xFFFF and directory_at ~= 0xFFFFFFFF, "zip64")
        f:seek("set", directory_at)
        local directory = f:read(directory_size)
        assert(directory and #directory == directory_size, "short directory")
        local i = 1
        for _ = 1, count do
            assert(directory:sub(i, i + 3) == "PK\1\2", "bad entry")
            local flags, method = u16(directory, i + 8), u16(directory, i + 10)
            local packed, unpacked = u32(directory, i + 20), u32(directory, i + 24)
            local name_size = u16(directory, i + 28)
            local name = directory:sub(i + 46, i + 45 + name_size)
            local header_at = u32(directory, i + 42)
            i = i + 46 + name_size + u16(directory, i + 30) + u16(directory, i + 32)
            if wanted(name) then
                assert(flags % 2 == 0, "encrypted")
                f:seek("set", header_at)
                local header = f:read(30)
                assert(header and header:sub(1, 4) == "PK\3\4", "bad local header")
                f:seek("set", header_at + 30 + u16(header, 27) + u16(header, 29))
                local data = f:read(packed) or ""
                assert(#data == packed, "short data")
                if method == 0 then
                    files[name] = data
                else
                    assert(method == 8, "unknown method")
                    files[name] = assert(inflateRaw(data, unpacked), "bad data")
                end
            end
        end
    end)
    f:close()
    return ok and files or nil
end

local function stylesheetFile(name)
    return name == "META-INF/container.xml" or name:match("%.[Oo][Pp][Ff]$") or name:match("%.[Cc][Ss][Ss]$")
end

-- The same files gone through entry by entry, for a zip the above can't read.
local function archiveFiles(path)
    local ok, Archiver = pcall(require, "ffi/archiver")
    if not ok then return nil end
    local reader = Archiver.Reader:new()
    if not reader:open(path) then return nil end
    local files = {}
    for entry in reader:iterate() do
        if stylesheetFile(entry.path) then files[entry.path] = reader:extractToMemory(entry.path) end
    end
    reader:close()
    return files
end

-- The book's container.xml, OPF and stylesheets read from the EPUB file, as a document whose
-- getDocumentFileContent serves them; nil when it isn't an EPUB or can't be read.
local function epubFiles(path)
    if not (path and path:lower():match("%.epub$")) then return nil end
    local files = zipFiles(path, stylesheetFile) or archiveFiles(path)
    if not files then return nil end
    local function decoded(name)
        return (name:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
    end
    return { getDocumentFileContent = function(_, name) return files[name] or files[decoded(name)] end }
end

-- Parsed rules by document: "early" from the file before the engine has loaded it, "loaded" after.
local cache = setmetatable({}, { __mode = "k" })

local function bookRules(document)
    -- Only KOReader's documents say whether they're loaded; anything else can read its files.
    local loaded = document._loaded ~= false
    local kept = cache[document] or {}
    cache[document] = kept
    local key = loaded and "loaded" or "early"
    if kept[key] then return kept[key] end
    local source = document
    if not loaded then source = epubFiles(document.file) end
    local ok, css = false, ""
    if source then ok, css = pcall(bookCss, source) end
    css = ok and css or ""
    kept[key] = { rules = rules(css), kfx = css:find("%.class_s%w+%s*{") ~= nil }
    return kept[key]
end

local function number(n)
    return (string.format("%.4f", n):gsub("0+$", ""):gsub("%.$", ""))
end

-- Font sizes from which text counts as display type, by unit.
local DISPLAY_SIZE = { em = 1.5, rem = 1.5, ["%"] = 150, pt = 18, px = 24 }

local function displaySize(value)
    if not value then return false end
    value = value:lower()
    if value == "x-large" or value == "xx-large" or value == "xxx-large" then return true end
    local amount, unit = value:match("^([%d.]+)%s*(%a*%%?)$")
    local least = DISPLAY_SIZE[unit]
    return least ~= nil and tonumber(amount) ~= nil and tonumber(amount) >= least
end

-- One selector of a list, for an element that keeps the book's line height: a heading, a drop
-- cap, display type, or a line height of 0 (images and spacers set flush).
local function decorative(selector, decls)
    local subject = (selector:match("([^%s>+~]+)$") or selector):lower()
    if subject:match("^h[1-6]$") or subject:match("^h[1-6][^%w_%-]") then return true end
    if subject:find("first%-letter") then return true end
    local float = decls.float and decls.float:lower()
    if float == "left" or float == "right" then return true end
    if displaySize(decls["font-size"]) then return true end
    return tonumber(decls["line-height"]:match("^[%d.]+")) == 0
end

--[[
The selectors of a book's rule that keep the line height it sets, joined; nil for none. Running
text follows the reader's line spacing even where the book sets its own (as Readium CSS does for
p, li and div): books made from Word documents give every paragraph a fixed one.
]]
function Typography.keepsLineHeight(rule)
    if not rule.decls["line-height"] then return nil end
    local kept = {}
    for part in rule.selector:gmatch("[^,]+") do
        local selector = part:match("^%s*(.-)%s*$")
        if selector ~= "" and decorative(selector, rule.decls) then table.insert(kept, selector) end
    end
    return #kept > 0 and table.concat(kept, ", ") or nil
end

-- The reader's font replaces the book's, as on a Kindle with Publisher Font off; code stays monospace.
local FONT_FAMILY_CSS = [[
body, body * { font-family: inherit !important; }
listing, plaintext, xmp, samp, tt, kbd, pre, code { font-family: monospace !important; }]]

--[[
`opts`: size_px (the body font size), scale (font-size multiple on body, for
sizes past crengine's limit), line_height (pitch as a multiple of the font
size), paragraph_em and letter_em (extra space), document, publisher_font (keeps the book's fonts).
]]
function Typography.css(opts)
    local out = opts.publisher_font and {} or { FONT_FAMILY_CSS }
    if opts.scale and opts.scale ~= 1 then
        table.insert(out, string.format("body { font-size: %sem !important; }", number(opts.scale)))
    end
    local line_height = opts.line_height + 0.5 / opts.size_px
    table.insert(out, string.format("body, body * { line-height: %sem !important; }", number(line_height)))
    if opts.letter_em > 0 then
        table.insert(out, string.format("body, body * { letter-spacing: %sem !important; }", number(opts.letter_em)))
    end
    local book = opts.document and bookRules(opts.document) or { rules = {} }
    for _, rule in ipairs(book.rules) do
        local selectors = Typography.keepsLineHeight(rule)
        if selectors then
            table.insert(out, string.format("%s { line-height: %s !important; }", selectors,
                rule.decls["line-height"]))
        end
    end
    if book.kfx then
        local per_em = opts.line_height / KFX_LINE_HEIGHT_EM
        for _, rule in ipairs(book.rules) do
            local top, bottom = verticalMargins(rule.decls)
            if top or bottom then
                local decls = {}
                if top then
                    local extra = rule.selector:find("^%.class_s") and opts.paragraph_em or 0
                    table.insert(decls, string.format("margin-top: %sem !important;", number(top * per_em + extra)))
                end
                if bottom then
                    table.insert(decls, string.format("margin-bottom: %sem !important;", number(bottom * per_em)))
                end
                table.insert(out, rule.selector .. " { " .. table.concat(decls, " ") .. " }")
            end
        end
    elseif opts.paragraph_em > 0 then
        table.insert(out, string.format("p { margin-top: %sem !important; }", number(opts.paragraph_em)))
    end
    return table.concat(out, "\n")
end

return Typography
