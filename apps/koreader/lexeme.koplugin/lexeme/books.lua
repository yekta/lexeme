-- The books in the home folder, with their metadata, covers and reading state.
local Blitbuffer = require("ffi/blitbuffer")
local BookList = require("ui/widget/booklist")
local Device = require("device")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local ReadHistory = require("readhistory")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local AmazonLibrary = require("lexeme/amazon_library")
local Languages = require("lexeme/languages")
local LibraryCache = require("lexeme/library_cache")

local Books = {}

-- What the library calls each file type it lists.
local KINDS = {
    epub = "books", epub3 = "books", mobi = "books", azw = "books", azw3 = "books", prc = "books",
    pdb = "books", fb2 = "books", fb3 = "books",
    cbz = "comics", cbr = "comics", cbt = "comics",
    pdf = "documents", djvu = "documents", djv = "documents", txt = "documents", rtf = "documents",
    doc = "documents", docx = "documents", odt = "documents", chm = "documents", html = "documents",
    htm = "documents", xhtml = "documents", md = "documents", xps = "documents", oxps = "documents",
}

local COVER_SPECS = { max_cover_w = 600, max_cover_h = 900 }

function Books.homeDir()
    return G_reader_settings:readSetting("home_dir") or Device.home_dir or "/mnt/us/documents"
end

-- coverbrowser's metadata store; nil when that plugin is disabled.
local function infoManager()
    local ok, manager = pcall(require, "bookinfomanager")
    return ok and manager or nil
end

local function stripExtension(file)
    return file:gsub("%.[^.]+$", "")
end

local function lastReadTimes()
    local times = {}
    for _, entry in ipairs(ReadHistory.hist) do
        times[entry.file] = entry.time
    end
    return times
end

-- Title and authors from coverbrowser's store, whose rows come with their covers; kept while
-- the file is unchanged and until the next extraction.
local metadata = {}

local function bookMetadata(path, mtime, manager)
    local known = metadata[path]
    if known and known.mtime == mtime then return known.meta end
    local meta = manager:getBookInfo(path, false)
    meta = meta and { title = meta.title, authors = meta.authors, language = meta.language or false } or false
    metadata[path] = { mtime = mtime, meta = meta }
    return meta
end

-- The day a book was marked read and, for a converted copy, the Amazon id of the book it was made from,
-- both from its settings; kept with KOReader's book info, which the library cache file holds while those
-- settings are unchanged, so they're read once.
local function markedReadOn(path, info)
    if info.lexeme_read_on == nil or info.lexeme_amazon_id == nil then
        local settings = DocSettings:open(path)
        local summary = settings:readSetting("summary")
        info.lexeme_read_on = summary and summary.modified or false
        info.lexeme_amazon_id = require("lexeme/amazon_import").bookId(settings) or false
    end
    return info.lexeme_read_on or nil, info.lexeme_amazon_id or nil
end

-- `arrived`: when the file was put on the device (see AmazonLibrary.lastOpened).
local function describe(path, file, mtime, read_times, manager, arrived)
    local kind = KINDS[(file:match("%.([^.]+)$") or ""):lower()]
    local book = { path = path, title = stripExtension(file), authors = nil, added = mtime or 0, kind = kind }
    local meta = manager and bookMetadata(path, mtime, manager)
    if meta then
        if meta.title and meta.title ~= "" then book.title = meta.title end
        book.authors = meta.authors
        book.has_meta = true
    end
    local info = BookList.getBookInfo(path)
    book.opened = info.been_opened
    book.percent = info.percent_finished
    book.status = info.been_opened and (info.status or "reading") or "new"
    -- Settings without a position are of a book that was only marked, never opened in KOReader.
    local only_marked = info.been_opened and not info.percent_finished
    if only_marked and book.status == "reading" then book.status = "new" end
    -- A book in the history has its settings read when finished books are counted (Reading.finished).
    if book.status == "complete" and not read_times[path] then
        book.read_on, book.amazon_id = markedReadOn(path, info)
    end
    book.last_read = read_times[path] or 0
    -- What the Kindle's own reader did with the book: its progress until KOReader opens the
    -- book, and its last open for the "recent" order.
    local amazon = AmazonLibrary.forPath(path)
    if amazon then
        -- A converted copy takes its original's last open: the original's file is elsewhere.
        local converted = path:find("/Converted/", 1, true)
        local opened = converted and amazon.last_access or AmazonLibrary.lastOpened(amazon, arrived)
        book.last_read = math.max(book.last_read, opened)
        if not info.percent_finished and (amazon.percent > 0 or amazon.read) then
            book.percent = amazon.percent
            if amazon.read and not info.been_opened then
                book.status = "complete"
            elseif book.status == "new" and amazon.percent > 0 then
                book.status = "reading"
            end
        end
        -- A converted copy isn't a new book: it takes the original's place in "recent".
        if path:find("/Converted/", 1, true) then book.recent = book.last_read end
    end
    return book
end

function Books.forPath(path)
    local attr = lfs.attributes(path) or {}
    return describe(path, path:match("([^/]+)$"), attr.modification, lastReadTimes(), infoManager(), attr.change)
end

-- The book's description from its metadata, as plain text, or nil.
function Books.description(path)
    local manager = infoManager()
    local meta = manager and manager:getBookInfo(path, false)
    local html = meta and meta.description
    if not html or html == "" then return nil end
    local text = html:gsub("<[Bb][Rr]%s*/?>", "\n"):gsub("</[Pp]>", "\n\n"):gsub("<[^>]+>", "")
    text = text:gsub("&nbsp;", " "):gsub("&amp;", "&"):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"')
        :gsub("&#39;", "'"):gsub("&rsquo;", "’"):gsub("&lsquo;", "‘"):gsub("&ldquo;", "“"):gsub("&rdquo;", "”")
    return (text:gsub("\n%s*\n%s*\n+", "\n\n"):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Whether a MOBI-family file (.mobi, .azw, .azw3, .prc) is locked to a Kindle: its first record's
-- encryption field isn't 0. KOReader can't open those, so the library leaves them out; an
-- unlocked copy, if there is one, lives in Converted. Kept per path while the file is unchanged.
local MOBI_KINDS = { mobi = true, azw = true, azw3 = true, prc = true }
local locked_files = {}

local function mobiLocked(path, mtime)
    local known = locked_files[path]
    if known and known.mtime == mtime then return known.locked end
    local locked = false
    local f = io.open(path, "rb")
    if f then
        local head = f:read(86)
        if head and #head == 86 and head:sub(61, 68) == "BOOKMOBI" then
            local a, b, c, d = head:byte(79, 82)
            f:seek("set", ((a * 256 + b) * 256 + c) * 256 + d)
            local record = f:read(14)
            if record and #record == 14 then
                local hi, lo = record:byte(13, 14)
                locked = hi * 256 + lo ~= 0
            end
        end
        f:close()
    end
    locked_files[path] = { mtime = mtime, locked = locked }
    return locked
end

-- Folders the library never lists from; they hold most of a Kindle's files.
local function skipsFolder(path, name)
    return name:sub(1, 1) == "." or name:find("%.sdr$") or name == "dictionaries"
        or name == "Kindle Reference" or path:find("/Downloads/Items01$")
end

-- util.findFiles, without going into the folders above, as a walk that can stop and go on:
-- walk(deadline) calls callback(path, name, attributes) for each file, in the order a recursive
-- walk would, until time.now() passes deadline (nil: to the end), and returns true when done.
local function fileWalker(dir, callback)
    local time = require("ui/time")
    local stack = {}
    local function enter(path)
        local ok, iter, dir_obj = pcall(lfs.dir, path)
        if ok then table.insert(stack, { path = path, iter = iter, dir_obj = dir_obj }) end
    end
    enter(dir)
    return function(deadline)
        while #stack > 0 do
            local top = stack[#stack]
            local name = top.iter(top.dir_obj)
            if name == nil then
                table.remove(stack)
            elseif name ~= "." and name ~= ".." then
                local path = top.path .. "/" .. name
                -- An entry of such a name isn't looked up at all (through the Kindle's FUSE layer,
                -- with a .sdr folder beside most books): a folder of that name is skipped, and a
                -- file of that name isn't one the library lists (hidden, or not a book's extension).
                if not skipsFolder(path, name) then
                    local attr = lfs.attributes(path) or {}
                    if attr.mode == "directory" then
                        enter(path)
                    elseif attr.mode == "file" or attr.mode == "link" then
                        callback(path, name, attr)
                    end
                end
                if deadline and time.now() > deadline then return false end
            end
        end
        return true
    end
end

-- The library as last scanned.
local last_scan
-- What the library cache file held when it was read (on the first scan), and each listed book's
-- settings file key from the last scan.
local stored
local sidecar_keys = {}

-- The first scan starts from the library cache file: titles, authors and locks are the in-memory
-- caches' starting points (each checked against the file's time as usual), reading states are
-- handed to KOReader's book list for books whose settings file hasn't changed.
local function loadStored()
    stored = LibraryCache.load()
    for path, known in pairs(stored.metadata or {}) do
        if metadata[path] == nil then metadata[path] = known end
    end
    for path, known in pairs(stored.locked or {}) do
        if locked_files[path] == nil then locked_files[path] = known end
    end
end

local function primeInfo(path)
    local key = LibraryCache.sidecarKey(path)
    local previous = sidecar_keys[path]
    sidecar_keys[path] = key
    if BookList.hasBookInfoCache(path) then
        -- Known since a scan that saw the settings file as it is now; otherwise it's read again,
        -- as KOReader only updates parts of it when a book closes.
        if previous == key then return end
        BookList.resetBookInfoCache(path)
    end
    local entry = stored.info and stored.info[path]
    if entry and entry.sidecar == key then BookList.book_info_cache[path] = entry.info end
end

-- What the next first scan starts from. A reading state is kept only if it can be checked: it came
-- from a settings file where KOReader keeps them, or the book has none.
local function storeScan(list)
    local data = { metadata = {}, locked = {}, info = {} }
    for _, book in ipairs(list) do
        local path = book.path
        local known = metadata[path]
        if known and known.meta then data.metadata[path] = known end
        local info = BookList.book_info_cache[path]
        local key = sidecar_keys[path]
        if info and key ~= nil and (key or not info.been_opened) then
            -- As it is now: it's written later (LibraryCache.flush), and KOReader changes it in place.
            local copy = {}
            for name, value in pairs(info) do copy[name] = value end
            data.info[path] = { sidecar = key, info = copy }
        end
    end
    for path, known in pairs(locked_files) do data.locked[path] = known end
    LibraryCache.save(data)
end

function Books.scanned()
    return last_scan ~= nil
end

-- The scan as steps: step(seconds) works for about that long and returns the library once it's
-- all scanned (nil until then), so the UI can take input in between. Books.scan() is one step.
function Books.scanInSteps()
    if not stored then loadStored() end
    local time = require("ui/time")
    local manager = infoManager()
    local read_times = lastReadTimes()
    local list = {}
    local walk = fileWalker(Books.homeDir(), function(path, file, attr)
        -- Amazon's own downloads (Downloads/Items01) are its copies; KOReader keeps converted ones in Books.
        if file:sub(1, 1) == "." or path:find("/%.") or path:find("%.sdr/") or path:find("/dictionaries/")
            or path:find("/Kindle Reference/") or path:find("/Downloads/Items01/") then
            return
        end
        local ext = file:match("%.([^.]+)$")
        if not ext or not KINDS[ext:lower()] then return end
        if not DocumentRegistry:hasProvider(path) then return end
        if MOBI_KINDS[ext:lower()] and mobiLocked(path, attr.modification) then return end
        primeInfo(path)
        table.insert(list, describe(path, file, attr.modification, read_times, manager, attr.change))
    end)
    return function(seconds)
        if not walk(seconds and time.now() + time.s(seconds)) then return nil end
        last_scan = list
        storeScan(list)
        return list
    end
end

function Books.scan()
    return Books.scanInSteps()()
end

-- The last scan, with the book read last described again: all that closing a book changes. Shown
-- while the library is scanned again in case files came or went. nil before the first scan.
function Books.lastScan()
    if not last_scan then return nil end
    local recent = ReadHistory.hist[1] and ReadHistory.hist[1].file
    local list = {}
    for i, book in ipairs(last_scan) do
        list[i] = book.path == recent and Books.forPath(book.path) or book
    end
    last_scan = list
    return list
end

-- Describes one book of the last scan again, after its settings changed.
function Books.describeAgain(path)
    for i, book in ipairs(last_scan or {}) do
        if book.path == path then
            last_scan[i] = Books.forPath(path)
            return
        end
    end
end

-- The books the library shows as read, as last scanned.
function Books.markedRead()
    local list = {}
    for _, book in ipairs(last_scan or {}) do
        if book.status == "complete" then table.insert(list, book) end
    end
    return list
end

-- What the library shows of each book, to tell whether a new scan changed anything.
function Books.signature(list)
    local parts = {}
    for i, book in ipairs(list) do
        parts[i] = table.concat({ book.path, book.title, book.authors or "", book.added, book.last_read,
            book.recent or "", book.status, book.percent or "" }, "\1")
    end
    return table.concat(parts, "\2")
end

-- Names as they sort: without case or accents, as search matches them, so "École" is beside "Eco"
-- rather than after "Zola". Kept, as a sort asks for each many times.
local sort_names = {}

local function sortName(text)
    local name = sort_names[text]
    if not name then
        name = Languages.fold(text)
        sort_names[text] = name
    end
    return name
end

local function titleBefore(a, b)
    local ta, tb = sortName(a.title), sortName(b.title)
    if ta ~= tb then return ta < tb end
    return a.title < b.title
end

-- Each sort in ascending order: oldest, A to Z.
local SORTS = {
    recent = function(a, b)
        local ta = a.recent or math.max(a.last_read, a.added)
        local tb = b.recent or math.max(b.last_read, b.added)
        if ta ~= tb then return ta < tb end
        return titleBefore(b, a)
    end,
    title = titleBefore,
    author = function(a, b)
        local aa, ab = sortName(Books.surname(a.authors)), sortName(Books.surname(b.authors))
        if aa ~= ab then return aa < ab end
        return titleBefore(a, b)
    end,
    added = function(a, b) return a.added < b.added end,
}

-- "Paul Auster" -> "Auster"; books without an author sort last.
function Books.surname(authors)
    if not authors or authors == "" then return "~" end
    local first = authors:match("^[^\n,&;]+") or authors
    return first:match("(%S+)%s*$") or first
end

function Books.statusKey(book)
    if book.status == "new" then return "unread" end
    if book.status == "complete" then return "read" end
    return "in_progress"
end

-- `filters` maps a group ("status", "kind") to the set of values it lets through;
-- an empty set lets everything through.
-- Every book's language as coverbrowser keeps it, { [path] = language or false }, read in one query
-- when first needed: asking book by book reads each book's cover with it, seconds for a library.
local stored_languages

local function storedLanguages()
    if stored_languages then return stored_languages end
    stored_languages = {}
    local manager = infoManager()
    if not manager then return stored_languages end
    local ok, err = pcall(function()
        manager:openDbConnection()
        local stmt = manager.db_conn:prepare("SELECT directory, filename, language FROM bookinfo")
        for row in stmt:rows() do
            if row[1] and row[2] then stored_languages[row[1] .. row[2]] = row[3] or false end
        end
        stmt:close()
    end)
    if not ok then require("logger").warn("Lexeme: book languages:", err) end
    return stored_languages
end

-- The book's language as a code ("en", "tr", ...) from its metadata, or "other". Looked up the first
-- time it's asked for (the library cache may hold metadata from before languages were kept) and kept
-- with the book's metadata from then on.
function Books.language(book)
    if book.language then return book.language end
    local known = metadata[book.path]
    local meta = known and known.meta
    if meta and meta.language == nil then
        local language = storedLanguages()[book.path]
        if language == nil then
            local manager = infoManager()
            local info = manager and manager:getBookInfo(book.path, false)
            language = info and info.language or false
        end
        meta.language = language
    end
    book.language = meta and Languages.code(meta.language) or "other"
    return book.language
end

local function valueOf(book, group)
    if group == "status" then return Books.statusKey(book) end
    if group == "language" then return Books.language(book) end
    return book.kind
end

function Books.matches(book, filters)
    for group, set in pairs(filters or {}) do
        if next(set) then
            if not set[valueOf(book, group)] then return false end
        end
    end
    return true
end

function Books.count(list, group, value)
    local n = 0
    for _, book in ipairs(list) do
        if valueOf(book, group) == value then n = n + 1 end
    end
    return n
end

-- The languages the books are in, the most books first, "other" last: { { code, count } }.
function Books.languages(list)
    local counts = {}
    for _, book in ipairs(list) do
        local code = Books.language(book)
        counts[code] = (counts[code] or 0) + 1
    end
    local out = {}
    for code, count in pairs(counts) do table.insert(out, { code = code, count = count }) end
    table.sort(out, function(a, b)
        if (a.code == "other") ~= (b.code == "other") then return b.code == "other" end
        if a.count ~= b.count then return a.count > b.count end
        return a.code < b.code
    end)
    return out
end

function Books.query(list, filters, sort, descending)
    local result = {}
    for _, book in ipairs(list) do
        if Books.matches(book, filters) then table.insert(result, book) end
    end
    local ascending = SORTS[sort] or SORTS.recent
    table.sort(result, descending and function(a, b) return ascending(b, a) end or ascending)
    return result
end

local cover_cache = {}
-- The paint each cover was last drawn in, counted by Books.nextPaint.
local cover_paint, paint = {}, 0
-- Covers kept scaled, about 110 KB each: paging back a few pages draws them at once, and paging
-- through the whole library doesn't keep all of them (300 books held 30 MB).
local MAX_COVERS = 60
local cover_count = 0

-- Frees the covers drawn longest ago, down to MAX_COVERS, never those on the screen now.
local function dropOldCovers()
    while cover_count > MAX_COVERS do
        local oldest, oldest_paint
        for key, drawn in pairs(cover_paint) do
            if cover_cache[key] and drawn < paint and (not oldest_paint or drawn < oldest_paint) then
                oldest, oldest_paint = key, drawn
            end
        end
        if not oldest then return end
        cover_cache[oldest]:free()
        cover_cache[oldest] = nil
        cover_paint[oldest] = nil
        cover_count = cover_count - 1
    end
end

--[[
The picture Amazon's library shows for a book from the Kindle store, while it's a whole cover. Many are
better copies than the cover inside the book: Woolf's ran from 45 to 205 in grey, so its blacks and
whites came out as greys, where Amazon's runs from 5 to 245. Some are 60 x 40 stand-ins, or another
edition's cover too small to fill a cover's place, and the book's own cover is drawn instead.
]]
local MIN_THUMBNAIL_H = 400

--[[
A smaller thumbnail of the same picture still has Amazon's tones. Books sent to the Kindle, and the
copies in documents/Converted, carry the Kindle's own greyscale copy of their cover, often flatter than
the thumbnail: The Brothers Karamazov's black background is 37 of 255 in the book, 0 in the thumbnail.
Such a cover keeps its own detail and takes the thumbnail's tones, by matching the two histograms. A
thumbnail of another picture (another edition's cover, a 60 x 40 stand-in) is left out: the two must
match, block by block, at SAME_PICTURE or better.
]]
local MIN_TONES_H = 150
local SAME_PICTURE = 0.8
local GRID_W, GRID_H = 12, 18

-- What each Kindle thumbnail was found to be for: "cover", a tone table (uint8_t[256]), or false
-- (nothing). Kept so the small ones aren't decoded again each time a cover is drawn.
local thumbnail_use = {}

local function greyImage(image)
    if image:getType() == Blitbuffer.TYPE_BB8 then return image end
    local w, h = image:getWidth(), image:getHeight()
    local grey = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    grey:blitFrom(image, 0, 0, 0, 0, w, h)
    image:free()
    return grey
end

local function decode(file)
    local ok, image = pcall(RenderImage.renderImageFile, RenderImage, file, false)
    if not ok or not image then return nil end
    return greyImage(image)
end

-- Mean grey of each block of a GRID_W x GRID_H grid over a BB8 picture.
local function blockMeans(bb)
    local w, h, stride = bb:getWidth(), bb:getHeight(), tonumber(bb.stride)
    local data = ffi.cast("uint8_t *", bb.data)
    local means = {}
    local function span(i, size, count)
        local from = math.floor(i * size / count)
        return from, math.max(from + 1, math.floor((i + 1) * size / count))
    end
    for by = 0, GRID_H - 1 do
        local y0, y1 = span(by, h, GRID_H)
        for bx = 0, GRID_W - 1 do
            local x0, x1 = span(bx, w, GRID_W)
            local sum = 0
            for y = y0, y1 - 1 do
                local row = data + y * stride
                for x = x0, x1 - 1 do sum = sum + row[x] end
            end
            means[#means + 1] = sum / ((y1 - y0) * (x1 - x0))
        end
    end
    return means
end

local function correlation(a, b)
    local n, ma, mb = #a, 0, 0
    for i = 1, n do ma, mb = ma + a[i], mb + b[i] end
    ma, mb = ma / n, mb / n
    local sab, saa, sbb = 0, 0, 0
    for i = 1, n do
        local da, db = a[i] - ma, b[i] - mb
        sab, saa, sbb = sab + da * db, saa + da * da, sbb + db * db
    end
    if saa == 0 or sbb == 0 then return 0 end
    return sab / math.sqrt(saa * sbb)
end

-- The cumulative share of a BB8 picture's pixels at or below each grey.
local function cumulative(bb)
    local w, h, stride = bb:getWidth(), bb:getHeight(), tonumber(bb.stride)
    local data = ffi.cast("uint8_t *", bb.data)
    local counts = ffi.new("uint32_t[256]")
    for y = 0, h - 1 do
        local row = data + y * stride
        for x = 0, w - 1 do
            local v = row[x]
            counts[v] = counts[v] + 1
        end
    end
    local shares, total = {}, 0
    for v = 0, 255 do
        total = total + counts[v]
        shares[v] = total / (w * h)
    end
    return shares
end

-- The tone table that gives the book's cover the thumbnail's tones, or nil when the thumbnail
-- isn't the same picture. Compared at the thumbnail's size, so both are equally soft.
local function toneTable(cover, thumbnail)
    local tw, th = thumbnail:getWidth(), thumbnail:getHeight()
    local small = RenderImage:scaleBlitBuffer(cover, tw, th, false)
    if small ~= cover then small = greyImage(small) end
    local same = correlation(blockMeans(small), blockMeans(thumbnail)) >= SAME_PICTURE
    local from = same and cumulative(small)
    if small ~= cover then small:free() end
    if not same then return nil end
    local to = cumulative(thumbnail)
    local tones, u = ffi.new("uint8_t[256]"), 0
    for v = 0, 255 do
        while u < 255 and to[u] < from[v] - 1e-9 do u = u + 1 end
        tones[v] = u
    end
    return tones
end

local function applyTones(bb, tones)
    if bb:getType() ~= Blitbuffer.TYPE_BB8 then return end
    local w, h, stride = bb:getWidth(), bb:getHeight(), tonumber(bb.stride)
    local data = ffi.cast("uint8_t *", bb.data)
    for y = 0, h - 1 do
        local row = data + y * stride
        for x = 0, w - 1 do row[x] = tones[row[x]] end
    end
end

-- The Kindle's thumbnail of a book when it's a whole cover. Else, when it can lend its tones: the tone
-- table found before, or the thumbnail itself and its file to find one from (the caller frees it).
local function amazonThumbnail(path)
    local entry = AmazonLibrary.forPath(path)
    local file = entry and entry.thumbnail
    local use = file and thumbnail_use[file]
    if not file or use == false or lfs.attributes(file, "mode") ~= "file" then return nil end
    if use and use ~= "cover" then return nil, use end
    local image = decode(file)
    if not image then
        thumbnail_use[file] = false
        return nil
    end
    local w, h = image:getWidth(), image:getHeight()
    if h >= MIN_THUMBNAIL_H and h > w then
        thumbnail_use[file] = "cover"
        return image
    end
    if h >= MIN_TONES_H then return nil, nil, image, file end
    thumbnail_use[file] = false
    image:free()
    return nil
end

-- Returns the cover scaled to fit w x h, or nil when there is none (yet): a cover set in KOReader,
-- else Amazon's picture of a store book, else the cover inside the book, in the tones of the
-- Kindle's smaller thumbnail of it when there is one.
-- `contain`: the cover fitted whole into w x h, as the Kindle's library grid shows them, rather than a
-- taller book-shaped one trimmed to the box.
function Books.cover(book, w, h, contain)
    local key = book.path .. "|" .. w .. "|" .. h .. (contain and "|contain" or "")
    cover_paint[key] = paint
    local cached = cover_cache[key]
    if cached ~= nil then return cached or nil end
    local image, tones, thumbnail, thumbnail_file
    if not DocSettings:findCustomCoverFile(book.path) then
        image, tones, thumbnail, thumbnail_file = amazonThumbnail(book.path)
    end
    if not image then
        local manager = infoManager()
        local meta = manager and manager:getBookInfo(book.path, true)
        image = meta and meta.cover_bb
        if thumbnail then
            if image then
                tones = image:getType() == Blitbuffer.TYPE_BB8 and toneTable(image, thumbnail) or nil
                thumbnail_use[thumbnail_file] = tones or false
            end
            thumbnail:free()
        end
        if not image then
            if meta then cover_cache[key] = false end
            return nil
        end
    end
    local cover = Books.fill(image, w, h, contain)
    if tones then applyTones(cover, tones) end
    cover_cache[key] = cover
    cover_count = cover_count + 1
    dropOldCovers()
    return cover
end

-- Book-shaped covers take the box's full width and their own height, as on the
-- Kindle, so a taller cover stands taller; only one taller than the box is
-- trimmed. Anything far from book-shaped (a square logo) is fitted whole.
local function isBookShaped(iw, ih, w, h)
    local ratio, box = ih / iw, h / w
    return ratio > box * 0.8 and ratio < box * 1.25
end

function Books.fill(image, w, h, contain)
    local iw, ih = image:getWidth(), image:getHeight()
    if contain or not isBookShaped(iw, ih, w, h) then
        local k = math.min(w / iw, h / ih)
        return RenderImage:scaleBlitBuffer(image, math.floor(iw * k + 0.5), math.floor(ih * k + 0.5), true)
    end
    local sh = math.floor(ih * w / iw + 0.5)
    local scaled = RenderImage:scaleBlitBuffer(image, w, sh, true)
    if sh <= h then return scaled end
    local cropped = Blitbuffer.new(w, h, scaled:getType())
    cropped:blitFrom(scaled, 0, 0, 0, math.floor((sh - h) / 2), w, h)
    scaled:free()
    return cropped
end

-- Home starts painting its covers.
function Books.nextPaint()
    paint = paint + 1
end

-- Frees the covers; with `keep_shown`, all but the ones Home painted last, which it shows again
-- when a book closes (scaling them anew took most of its first paint).
function Books.clearCovers(keep_shown)
    local freed = false
    for key, bb in pairs(cover_cache) do
        if not (keep_shown and cover_paint[key] == paint) then
            if bb then
                bb:free()
                cover_count = cover_count - 1
                freed = true
            end
            cover_cache[key] = nil
            cover_paint[key] = nil
        end
    end
    if freed then require("lexeme/memory").soon() end
end

local extracting = false
local attempted = {}

-- Extracts metadata and covers for books that have none, then calls on_done.
function Books.extractMissing(list, on_done)
    local manager = infoManager()
    if not manager or extracting then return end
    local files = {}
    for _, book in ipairs(list) do
        if not book.has_meta and not attempted[book.path] then
            attempted[book.path] = true
            table.insert(files, { filepath = book.path, cover_specs = COVER_SPECS })
        end
    end
    if #files == 0 or not manager:extractInBackground(files) then return end
    extracting = true
    local function poll()
        if manager:isExtractingInBackground() then
            UIManager:scheduleIn(1, poll)
            return
        end
        extracting = false
        metadata = {}
        Books.clearCovers()
        on_done()
    end
    UIManager:scheduleIn(1, poll)
end

function Books.lastOpened()
    local entry = ReadHistory.hist[1]
    if entry and util.fileExists(entry.file) then return entry.file end
end

return Books
