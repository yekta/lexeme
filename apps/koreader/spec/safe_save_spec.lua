-- Saving on a disk that fills up, fails or loses power: run with `lua spec/safe_save_spec.lua` from
-- apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

-- A disk in memory, holding `room` bytes. `fails` makes a step fail: "flush", "close", "short" (a write
-- that loses its end without a word), "rename". `dies_at` stops everything at that rename.
local files, clock, disk = {}, 1000, {}
local function used()
    local sum = 0
    for _, f in pairs(files) do sum = sum + #f.data end
    return sum
end
local NO_SPACE = "No space left on device"
local real_open = io.open
io.open = function(path, mode) -- luacheck: ignore
    if not path:match("^/disk/") then return real_open(path, mode) end
    if mode == "rb" or mode == "r" then
        local f = files[path]
        if not f then return nil, "No such file", 2 end
        local at = 0
        return {
            seek = function(_, whence, offset) at = (whence == "end" and #f.data or 0) + offset return at end,
            read = function() return f.data:sub(at + 1) end,
            close = function() return true end,
        }
    end
    if disk.read_only then return nil, "Read-only file system", 30 end
    if disk.no_new_names and path:match("%.new$") then return nil, "File name too long", 36 end
    files[path] = { data = "", time = clock }
    disk.opened = (disk.opened or 0) + 1
    local file = {}
    local pending = ""
    function file:write(data) pending = pending .. data return self end
    function file:flush()
        if disk.fails == "flush" then return nil, "Input/output error", 5 end
        local room = (disk.room or math.huge) - used()
        local fits = pending:sub(1, math.max(0, math.min(#pending, room)))
        if disk.fails == "short" then fits = fits:sub(1, -5) end
        files[path].data = files[path].data .. fits
        local whole = #fits == #pending or disk.fails == "short"
        pending = ""
        if not whole then return nil, NO_SPACE, 28 end
        return true
    end
    function file:close()
        local ok, err, code = self:flush()
        if disk.fails == "close" then return nil, "Input/output error", 5 end
        return ok, err, code
    end
    return file
end
os.time = function() return clock end -- luacheck: ignore
os.remove = function(path) -- luacheck: ignore
    if disk.read_only or not files[path] then return nil, "No such file", 2 end
    files[path] = nil
    return true
end
os.rename = function(from, to) -- luacheck: ignore
    disk.renames = (disk.renames or 0) + 1
    if disk.dies_at == disk.renames then error("power lost") end
    if disk.fails == "rename" and from:match("%.new$") then return nil, "Not supported", 95 end
    if disk.read_only or not files[from] then return nil, "No such file", 2 end
    files[to], files[from] = files[from], nil
    return true
end
local lfs = {}
function lfs.attributes(path, what)
    disk.stats = (disk.stats or 0) + 1
    local f = files[path]
    if not f then return nil end
    local all = { mode = "file", modification = f.time, size = #f.data }
    return what and all[what] or not what and all or nil
end
local ffiUtil = {
    fsyncOpenedFile = function(file)
        file:flush()
        if disk.no_sync then return false, "Invalid argument" end
        return true
    end,
    fsyncDirectory = function() disk.directory_syncs = (disk.directory_syncs or 0) + 1 end,
}

-- KOReader v2026.07.1's util.writeToFile and LuaSettings:backup.
local util, LuaSettings = {}, {}
local function koreaderWrites(data, filepath, force_flush, lua_dofile_ready, directory_updated)
    if not filepath then return end
    if lua_dofile_ready then
        local t = { "-- ", filepath, "\nreturn ", data, "\n" }
        data = table.concat(t)
    end
    local file, err = io.open(filepath, "wb")
    if not file then
        return nil, err
    end
    file:write(data)
    if force_flush then
        ffiUtil.fsyncOpenedFile(file)
    end
    file:close()
    if directory_updated then
        ffiUtil.fsyncDirectory(filepath)
    end
    return true
end
local function koreaderBacksUp(self, file)
    file = file or self.file
    local directory_updated
    if lfs.attributes(file, "mode") == "file" then
        local mtime = lfs.attributes(file, "modification")
        if mtime < os.time() - 60 then
            os.rename(file, file .. ".old")
            directory_updated = true
        end
    end
    return directory_updated
end

local toasts = {}
package.loaded["ffi/util"] = ffiUtil
package.loaded["libs/libkoreader-lfs"] = lfs
package.loaded["util"] = util
package.loaded["luasettings"] = LuaSettings
package.loaded["ui/uimanager"] = { nextTick = function(_, run) run() end }
package.loaded["lexeme/toast"] = { show = function(text) table.insert(toasts, text) end }
package.loaded["lexeme/storage"] = {
    freeBytes = function() return disk.room and disk.room - used() end,
}
local SafeSave = require("lexeme/safe_save")

local PATH = "/disk/metadata.epub.lua"
local settings = setmetatable({ file = PATH }, { __index = LuaSettings })
local function save(data)
    local updated = settings:backup()
    return util.writeToFile(data, PATH, true, true, updated)
end
local function fresh(koreader)
    files, disk, toasts, clock = {}, {}, {}, clock + 10000
    util.writeToFile, LuaSettings.backup, util.lexeme_safe_save = koreaderWrites, koreaderBacksUp, nil
    if not koreader then SafeSave.install() end
end
-- What a book opened now would have: the file, or its backup.
local function held(path)
    local f = files[path or PATH]
    return f and f.data:match("^%-%- [^\n]*\nreturn ({.*})\n$")
end
local function opened() return held() or held(PATH .. ".old") end
local function state()
    local names = {}
    for name in pairs(files) do table.insert(names, name:match("%.lua(.*)$") .. "=" .. tostring(held(name))) end
    table.sort(names)
    return table.concat(names, " ")
end

-- The disk as KOReader itself leaves it, to know the fault is there and to compare the ordinary save.
local function severalSaves()
    local seen = {}
    for i, wait in ipairs{ 0, 10, 61, 30, 200 } do
        clock = clock + wait
        save("{" .. i .. "}")
        table.insert(seen, files[PATH].data .. "|" .. (files[PATH .. ".old"] and files[PATH .. ".old"].data or "none"))
    end
    return table.concat(seen, "\n")
end
fresh(true)
local by_koreader = severalSaves()
local koreader_renames, koreader_stats = disk.renames, disk.stats
fresh()
S.check("ordinary saves leave the same bytes, backup included", by_koreader, severalSaves())
S.check("with a rename more each", koreader_renames + 5, disk.renames)
S.check("and at most a stat more each", true, disk.stats <= koreader_stats + 5)
S.check("and nothing else beside the file", ".old={4} ={5}", state())

local function fillUp()
    save("{40 highlights}")
    clock = clock + 300
    disk.room = 0 -- another program took the rest
    save("{41 highlights}")
    clock = clock + 120
    save("{42 highlights}")
end
fresh(true)
fillUp()
S.check("KOReader alone loses everything on a full disk", nil, opened())
fresh()
fillUp()
S.check("on a full disk what was saved stays", "={40 highlights}", state())
S.check("the reader is told once", 1, #toasts)
disk.room = nil
S.check("once there's room, it saves again", true, save("{43 highlights}"))
S.check("with the last good file as the backup", ".old={40 highlights} ={43 highlights}", state())

fresh()
save("{1}")
clock = clock + 100
save("{2}")
disk.room = used() + 3
S.check("on a full disk the old backup makes room for the new version", true, save("{3}"))
S.check("and the file it replaces is the backup", ".old={2} ={3}", state())

for _, step in ipairs{ "flush", "close", "short" } do
    fresh()
    save("{1}")
    clock = clock + 100
    disk.fails = step
    S.check("a failing " .. step .. " says so", nil, (save("{2}")))
    S.check("and the reader is told, not of full storage", "1 nil", #toasts .. " " .. tostring(toasts[1]:find("full")))
    S.check("and keeps the file", "={1}", state())
end

for at = 1, 2 do
    fresh()
    save("{1}")
    clock = clock + 100
    save("{2}")
    clock = clock + 100
    disk.dies_at = disk.renames + at
    pcall(save, "{3}")
    S.check("power lost at rename " .. at .. " leaves the last save", "{2}", opened())
end

for _, damaged in ipairs{ "", "-- x\nreturn {[1] = ", ("\0"):rep(40) } do
    fresh()
    save("{1}")
    clock = clock + 100
    save("{2}")
    clock = clock + 100
    -- As a new KOReader finds it: nothing here wrote it.
    files[PATH].data = damaged .. ("\0"):rep(damaged == "" and 0 or 1)
    save("{3}")
    S.check("a damaged file never replaces the backup", ".old={1} ={3}", state())
end

fresh()
save("{1}")
clock = clock + 100
disk.read_only = true
S.check("in a read-only place it fails as KOReader's does", nil, (save("{2}")))
S.check("and keeps the file", "={1}", state())

for _, odd in ipairs{ "no_new_names", "rename" } do
    fresh()
    save("{1}")
    clock = clock + 100
    if odd == "rename" then disk.fails = odd else disk[odd] = true end
    S.check("where a new file can't take its place it's saved KOReader's way", true, save("{2}"))
    S.check("backup and all", ".old={1} ={2}", state())
end

fresh()
save("{1}")
clock = clock + 10
save("{2}")
S.check("each save's new name is put on the disk, the ones without a backup too", 2, disk.directory_syncs)

fresh()
disk.no_sync = true
S.check("a file system without fsync still saves", true, save("{1}"))
S.check("the file is there", "={1}", state())

fresh()
local installed = util.writeToFile
SafeSave.install()
S.check("it isn't put on twice", installed, util.writeToFile)

fresh()
util.writeToFile("notes", "/disk/notes.txt")
S.check("a file KOReader doesn't flush is written its way", 0, disk.renames or 0)

fresh()
save("{1}")
clock = clock + 100
util.writeToFile = koreaderWrites
save("{2}")
S.check("with KOReader's own writer back, so is its backup", ".old={1} ={2}", state())
S.done()
