--[[
KOReader writes settings, highlights and positions over the old file without checking that the new
one arrived: on a full disk a save leaves an empty file, and the next one, a minute later, moves that
over the good backup (.old). Here, as Android's AtomicFile does it, a save goes to `<file>.new`, every
step is checked, and only a whole file takes the old one's place. The backup is made then too, and
only from a whole file.
]]
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Storage = require("lexeme/storage")

local SafeSave = {}

local ENOSPC, EIO = 28, 5
-- KOReader's rule: a file saved less than this ago isn't backed up, as it may not be on the disk yet.
local BACKUP_AFTER = 60
local TELL_AGAIN = 3600

local told_at
local function tell(full)
    if told_at and os.time() - told_at < TELL_AGAIN then return end
    told_at = os.time()
    UIManager:nextTick(function()
        require("lexeme/toast").show((full and "Storage is full. " or "")
            .. "New highlights and changes aren't being saved.", 6)
    end)
end

-- The sizes of the files written here, known to be whole.
local written = {}

-- Whether the settings file holds all it should: a write cut short, or lost with the power, has no end.
local function isWhole(path, size)
    if size == 0 then return false end
    if written[path] == size then return true end
    local file = io.open(path, "rb")
    if not file then return false end
    file:seek("end", -math.min(size, 16))
    local tail = file:read("*a")
    file:close()
    return tail ~= nil and tail:find("}%s*$") ~= nil
end

-- KOReader's fsync also fails where a file system has none, which is no reason not to save.
local function syncFailure(file)
    local ok, err = ffiUtil.fsyncOpenedFile(file)
    if ok or type(err) ~= "string" then return end
    if err:find("No space left", 1, true) then return ENOSPC end
    if err:find("Input/output error", 1, true) then return EIO end
end

-- The Kindle's storage goes through a layer of Amazon's, which may give another error when it's full.
local function isFull(code, size)
    return code == ENOSPC or (Storage.freeBytes() or math.huge) < size + 65536
end

-- Whether all of `data` is on the disk at `path`; if not, the error's number, and whether the file opened.
local function put(path, data)
    local file, _, code = io.open(path, "wb")
    if not file then return false, code, false end
    local ok
    ok, _, code = file:write(data)
    if ok then ok, _, code = file:flush() end
    if ok then
        code = syncFailure(file)
        ok = not code
    end
    local closed, _, close_code = file:close()
    if ok and not closed then ok, code = false, close_code end
    if ok and lfs.attributes(path, "size") ~= #data then ok, code = false, EIO end
    return ok and true or false, code, true
end

function SafeSave.install()
    if util.lexeme_safe_save then return end
    local writeToFile, backup = util.writeToFile, LuaSettings.backup
    if type(writeToFile) ~= "function" or type(backup) ~= "function" then
        logger.warn("Lexeme: KOReader saves files another way now; left as it is")
        return
    end

    -- The files whose backup waits for their next version to be on the disk.
    local due = {}

    local function save(data, path, force_flush, lua_dofile_ready, directory_updated, ...)
        -- KOReader asks for the flush for everything it must not lose. Anything else, or a call it
        -- doesn't make today, is written its own way.
        if not force_flush or type(data) ~= "string" or type(path) ~= "string" or select("#", ...) > 0 then
            return writeToFile(data, path, force_flush, lua_dofile_ready, directory_updated, ...)
        end
        local text = lua_dofile_ready and table.concat{ "-- ", path, "\nreturn ", data, "\n" } or data
        local new, old = path .. ".new", path .. ".old"
        local back_up = due[path]
        due[path] = nil

        local ok, code, opened = put(new, text)
        local full = not ok and isFull(code, #text)
        if full and (back_up or isWhole(path, lfs.attributes(path, "size") or 0))
            and os.remove(old) then
            -- The old backup makes room for the new version, and the file, which is whole, is the backup.
            back_up = true
            ok, code, opened = put(new, text)
        end
        if not ok and (opened or full) then
            os.remove(new)
            logger.err("Lexeme: couldn't save", path, "error", code)
            tell(full)
            return nil, "not saved"
        end
        if back_up and os.rename(path, old) then directory_updated = true end -- for KOReader's own way, below
        if not (ok and os.rename(new, path)) then
            os.remove(new)
            written[path] = nil
            return writeToFile(data, path, force_flush, lua_dofile_ready, directory_updated)
        end
        written[path] = #text
        -- The new name too must be on the disk, or losing power now would bring the last version back.
        ffiUtil.fsyncDirectory(path)
        return true
    end

    util.writeToFile = save
    LuaSettings.backup = function(self, file)
        if util.writeToFile ~= save then return backup(self, file) end
        file = file or self.file
        due[file] = nil
        local attributes = lfs.attributes(file)
        if not attributes or attributes.mode ~= "file" or attributes.modification >= os.time() - BACKUP_AFTER
            or not isWhole(file, attributes.size) then return end
        due[file] = true
        return true
    end
    util.lexeme_safe_save = true
end

return SafeSave
