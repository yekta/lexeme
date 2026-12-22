-- How much room is left where KOReader keeps its settings: the Kindle's own storage.
local DataStorage = require("datastorage")
local ffi = require("ffi")

local Storage = {}

local LOW_BYTES = 100 * 1000 * 1000

-- Asked of the system itself; KOReader's own way (util.diskUsage) runs `df`.
function Storage.freeBytes()
    local ok, free = pcall(function()
        require("ffi/posix_h")
        local info = ffi.new("struct statvfs")
        if ffi.C.statvfs(DataStorage:getSettingsDir(), info) ~= 0 then return nil end
        return tonumber(info.f_bavail) * tonumber(info.f_frsize)
    end)
    return ok and free or nil
end

-- "Storage is almost full: 42 MB left" when it is, for Home.
function Storage.warning()
    local free = Storage.freeBytes()
    if not free or free >= LOW_BYTES then return end
    return string.format("Storage is almost full: %d MB left", math.floor(free / 1000000))
end

return Storage
