-- What the Kindle's own reader knows of a book, and when it was last opened there: run with
-- `lua spec/amazon_library_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path
for _, name in ipairs({ "docsettings", "json", "libs/libkoreader-lfs", "logger", "ffi/utf8proc", "util" }) do
    package.loaded[name] = {}
end
local AmazonLibrary = require("lexeme/amazon_library")

local failures = 0
local function check(name, ok)
    if ok then print("ok   " .. name) else failures = failures + 1; print("FAIL " .. name) end
end

local DAY = 86400
local arrived = 1765300000 -- put on the Kindle
local function entry(percent, last_access, read)
    return { percent = percent, last_access = last_access, read = read }
end

check("a book read there counts however late it was marked",
    AmazonLibrary.lastOpened(entry(0.3, arrived + 12 * DAY), arrived) == arrived + 12 * DAY)
check("so does one marked read",
    AmazonLibrary.lastOpened(entry(0, arrived + 12 * DAY, true), arrived) == arrived + 12 * DAY)
check("a book found as it arrived keeps that time",
    AmazonLibrary.lastOpened(entry(0, arrived + 90), arrived) == arrived + 90)
check("a book never read there, found at a restart days after it arrived, wasn't opened then",
    AmazonLibrary.lastOpened(entry(0, arrived + 12 * DAY), arrived) == 0)
check("without the file's arrival the catalog's time stands",
    AmazonLibrary.lastOpened(entry(0, arrived + 12 * DAY), nil) == arrived + 12 * DAY)

-- The catalog names a file with its accents apart; the converted copy has them in the letters.
local paths = {
    "/mnt/us/documents/Une De\204\129couverte_B0EXAMPLE1.kfx",
    "/mnt/us/documents/ Plain Name_B0EXAMPLE2.azw",
    "/mnt/us/documents/De ́but_B0EXAMPLE3.azw",
}
package.loaded["libs/libkoreader-lfs"].attributes = function() return 1 end
package.loaded["ffi/utf8proc"].normalize_NFC = function(text) return (text:gsub("e\204\129", "é")) end
package.loaded["lua-ljsqlite3/init"] = { open = function()
    return { close = function() end, exec = function()
        local n = {}
        for i = 1, #paths do n[i] = 10 * i end
        return { paths, n, n, n, {} }
    end }
end }
local function percentOf(path)
    local known = AmazonLibrary.forPath(path)
    return known and known.percent
end
check("a converted copy with an accent in its name takes its original's state",
    percentOf("/mnt/us/documents/Converted/Une Découverte.epub") == 0.1)
check("so does one without", percentOf("/mnt/us/documents/Converted/Plain Name.epub") == 0.2)
check("and one whose original has the accent after a space",
    percentOf("/mnt/us/documents/Converted/Début.epub") == 0.3)
check("the original is found by its own path", percentOf(paths[1]) == 0.1)

if failures > 0 then print(failures .. " failed"); os.exit(1) end
print("all passed")
