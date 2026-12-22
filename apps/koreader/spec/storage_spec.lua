-- The line about storage on Home: run with `lua spec/storage_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

-- A disk of 4 KB blocks (`f_bsize` is the size to write in, not what the blocks are counted in).
local free, answers = 0, true
package.loaded["ffi"] = {
    new = function() return {} end,
    C = { statvfs = function(_, info)
        info.f_bsize, info.f_frsize, info.f_bavail = 131072, 4096, free / 4096
        return answers and 0 or -1
    end },
}
local Storage = require("lexeme/storage")

free = 42 * 1000 * 1000
S.check("the room left", free, Storage.freeBytes())
S.check("nearly full, Home says so", "Storage is almost full: 42 MB left", Storage.warning())
free = 0
S.check("full", "Storage is almost full: 0 MB left", Storage.warning())
free = 100 * 1000 * 1000
S.check("with room, it says nothing", nil, Storage.warning())
free, answers = 0, false
S.check("not known, it says nothing", nil, Storage.warning())
S.done()
