--[[
KOReader as far as the library and the stats need it, for the specs: books on a pretend Kindle, their
settings, the reading history, the reader's settings and the clock. `require` it before the plugin's
own modules; whatever else they ask of KOReader is a stand-in that answers with itself.
]]
package.path = "lexeme.koplugin/?.lua;" .. package.path

local Kindle = {}

-- Anything not stood in for below.
local function anything()
    local m = {}
    return setmetatable(m, {
        __index = function(t, k) local v = anything(); rawset(t, k, v); return v end,
        __call = function() return anything() end,
    })
end
Kindle.anything = anything
table.insert(package.searchers or package.loaders, function() -- luacheck: ignore
    return function() return anything() end
end)
local function stub(name, m) package.loaded[name] = m; return m end
Kindle.stub = stub

function Kindle.class(base)
    base = base or {}
    function base:extend(o) o = o or {}; return setmetatable(o, { __index = self }) end
    function base:new(o)
        o = setmetatable(o or {}, { __index = self })
        if o.init then o:init() end
        return o
    end
    return base
end

-- The reader's settings.
Kindle.settings = {}
local settings = Kindle.settings
rawset(_G, "G_reader_settings", {
    readSetting = function(_, k) return settings[k] end,
    saveSetting = function(_, k, v) settings[k] = v end,
    delSetting = function(_, k) settings[k] = nil end,
    isTrue = function(_, k) return settings[k] == true end,
    isFalse = function(_, k) return settings[k] == false end,
    nilOrTrue = function(_, k) return settings[k] ~= false end,
})
settings.home_dir = "/books"

-- Files by path, as { mode, modification, change, size }, a folder's names found among them.
Kindle.files = { ["/books"] = { mode = "directory" } }
local files = Kindle.files
stub("libs/libkoreader-lfs", {
    attributes = function(path, key)
        local file = files[path]
        if key then return file and file[key] end
        return file
    end,
    dir = function(dir)
        local names = {}
        for path in pairs(files) do
            local name = path:match("^" .. dir:gsub("%p", "%%%0") .. "/([^/]+)$")
            if name then table.insert(names, name) end
        end
        table.sort(names)
        local i = 0
        return function() i = i + 1; return names[i] end
    end,
})

-- Books' settings files, by the book's path. `opened` counts how often each was read.
local sidecars, ticks = {}, 0
Kindle.sidecars, Kindle.opened = sidecars, {}
local function sidecarPath(path) return "/sidecars" .. path .. ".sdr/metadata.lua" end
local function copy(value)
    if type(value) ~= "table" then return value end
    local t = {}
    for k, v in pairs(value) do t[k] = copy(v) end
    return t
end
function Kindle.writeSidecar(path, data)
    ticks = ticks + 1
    sidecars[path] = copy(data)
    files[sidecarPath(path)] = { mode = "file", modification = 1000 + ticks, size = 10 }
end
local DocSettings = stub("docsettings", {
    hasSidecarFile = function(_, path) return sidecars[path] ~= nil end,
    findSidecarFile = function(_, path) return sidecars[path] and sidecarPath(path) or nil end,
    findCustomMetadataFile = function() end,
    getSidecarDir = function(_, path) return "/sidecars" .. path .. ".sdr" end,
    getSidecarFilename = function() return "metadata.lua" end,
})
function DocSettings.open(_, path)
    Kindle.opened[path] = (Kindle.opened[path] or 0) + 1
    local data = copy(sidecars[path] or {})
    return {
        readSetting = function(_, k) return data[k] end,
        saveSetting = function(_, k, v) data[k] = v end,
        delSetting = function(_, k) data[k] = nil end,
        flush = function() Kindle.writeSidecar(path, data) end,
        purge = function() sidecars[path] = nil; files[sidecarPath(path)] = nil end,
    }
end

-- KOReader's booklist.lua, as far as the reading state goes.
local BookList = stub("ui/widget/booklist", { book_info_cache = {} })
function BookList.hasBookInfoCache(file)
    local info = BookList.book_info_cache[file]
    return info ~= nil and (info.been_opened == false or info.status ~= nil)
end
function BookList.getBookInfo(file)
    if not BookList.hasBookInfoCache(file) then
        local data = sidecars[file]
        BookList.book_info_cache[file] = data and {
            been_opened = true,
            status = data.summary and data.summary.status or "reading",
            percent_finished = data.percent_finished,
        } or { been_opened = false }
    end
    return BookList.book_info_cache[file]
end
function BookList.resetBookInfoCache(file) BookList.book_info_cache[file] = nil end
function BookList.setBookInfoCacheProperty(file, name, value)
    BookList.book_info_cache[file] = BookList.book_info_cache[file] or {}
    BookList.book_info_cache[file][name] = value
    BookList.book_info_cache[file].been_opened = true
end

Kindle.history = {}
stub("readhistory", { hist = Kindle.history, removeItemByPath = function(_, path)
    for i = #Kindle.history, 1, -1 do
        if Kindle.history[i].file == path then table.remove(Kindle.history, i) end
    end
end })
stub("document/documentregistry", { hasProvider = function() return true end })
stub("apps/filemanager/filemanagerbookinfo", { extendProps = function(props) return props or {} end })
stub("device", { screen = { getWidth = function() return 1236 end, getHeight = function() return 1648 end } })
stub("util", { partialMD5 = function(path) return "md5 of " .. path end })
stub("ffi/util", {})
stub("datastorage", { getSettingsDir = function() return "/settings" end,
    getDataDir = function() return "/koreader" end })

-- The titles, authors and languages coverbrowser has, by path.
Kindle.meta = {}
stub("bookinfomanager", {
    getBookInfo = function(_, path) return Kindle.meta[path] end,
    extractInBackground = function() return false end,
})

-- What the Kindle's own reader knows, by path.
Kindle.amazon = {}
stub("lexeme/amazon_library", {
    forPath = function(path) return Kindle.amazon[path] end,
    lastOpened = function(entry) return entry.last_access or 0 end,
})

-- The clock, in seconds, and what's scheduled on it.
Kindle.now, Kindle.tasks = 0, {}
stub("ui/time", { now = function() return Kindle.now end, s = function(n) return n end })
stub("ui/uimanager", {
    scheduleIn = function(_, seconds, f) table.insert(Kindle.tasks, { at = seconds, f = f }) end,
    unschedule = function(_, f)
        for i = #Kindle.tasks, 1, -1 do
            if Kindle.tasks[i].f == f then table.remove(Kindle.tasks, i) end
        end
    end,
    nextTick = function(_, f) f() end,
    setDirty = function() end, show = function() end, close = function() end,
})
-- Runs the tasks waiting, those they schedule too while `again`.
function Kindle.runTasks(again)
    repeat
        local waiting = Kindle.tasks
        Kindle.tasks = {}
        for _, task in ipairs(waiting) do task.f() end
    until not again or #Kindle.tasks == 0
end

-- KOReader's utf8proc for the letters the specs use.
local UPPER = { ["É"] = "é", ["È"] = "è", ["Ç"] = "ç", ["Ö"] = "ö", ["Ü"] = "ü", ["Ş"] = "ş", ["Ğ"] = "ğ",
    ["İ"] = "i\204\135", ["Œ"] = "œ", ["À"] = "à", ["Č"] = "č" }
local COMPOSED = { ["e\204\129"] = "é", ["E\204\129"] = "É", ["u\204\136"] = "ü", ["c\204\167"] = "ç" }
stub("ffi/utf8proc", {
    lowercase = function(text)
        for from, to in pairs(UPPER) do text = text:gsub(from, to) end
        return text:lower()
    end,
    normalize_NFC = function(text)
        for from, to in pairs(COMPOSED) do text = text:gsub(from, to) end
        return text
    end,
})

-- A book on the Kindle: `sidecar` its settings, `read_at` when the history has it.
function Kindle.addBook(path, title, sidecar, read_at, authors)
    files[path] = { mode = "file", modification = 100, change = 100, size = 5 }
    Kindle.meta[path] = { title = title, authors = authors or "Ann Example" }
    if sidecar then
        sidecar.doc_props = { title = title, authors = authors or "Ann Example", identifiers = sidecar.identifiers }
        Kindle.writeSidecar(path, sidecar)
    end
    if read_at then table.insert(Kindle.history, { file = path, time = read_at }) end
end

function Kindle.reset()
    for _, t in ipairs({ sidecars, files, Kindle.history, Kindle.amazon, Kindle.meta, Kindle.opened,
        BookList.book_info_cache }) do
        for k in pairs(t) do t[k] = nil end
    end
    files["/books"] = { mode = "directory" }
    Kindle.tasks = {}
end

local failures = 0
function Kindle.check(what, got, expected)
    if expected == nil then expected = true end
    if got == expected then
        print("ok   " .. what)
    else
        failures = failures + 1
        print(string.format("FAIL %s: expected %s, got %s", what, tostring(expected), tostring(got)))
    end
end
function Kindle.finish()
    print(failures == 0 and "all passed" or failures .. " failed")
    os.exit(failures == 0)
end

return Kindle
