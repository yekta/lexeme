-- When a book was last opened in the Kindle's own reader, for the library's "recent" order: run with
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

if failures > 0 then print(failures .. " failed"); os.exit(1) end
print("all passed")
