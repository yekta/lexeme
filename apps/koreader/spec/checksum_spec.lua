-- Each book keeps its own file's checksum: run with `lua spec/checksum_spec.lua` from apps/koreader.

-- main.lua only has to load: whatever it asks of KOReader is a stand-in that answers with itself.
local anything = {}
setmetatable(anything, { __index = function() return anything end, __call = function() return anything end })
local function standIn() return setmetatable({}, getmetatable(anything)) end
G_reader_settings = standIn() -- luacheck: ignore
table.insert(package.searchers or package.loaders, 2, function(name) -- luacheck: ignore
    return function()
        if name == "ui/widget/container/widgetcontainer" then
            return { extend = function(_, class) return class end }
        end
        return standIn()
    end
end)

local ReaderUI = {}
ReaderUI.__index = ReaderUI
package.loaded["apps/reader/readerui"] = ReaderUI
local Lexeme = dofile("lexeme.koplugin/main.lua")

-- Books by file name, each with the settings kept for it; nil for one never opened.
local sidecars
local function partialMD5(file) return "checksum of " .. file end

-- KOReader v2026.07.1's readerui.lua, as far as the checksum goes.
function ReaderUI:showReader(file)
    if not sidecars[file] then self.md5_checksum = partialMD5(file) end
    local reader = setmetatable({ document = { file = file } }, ReaderUI)
    reader:init()
    return reader
end

function ReaderUI:init()
    local file = self.document.file
    sidecars[file] = sidecars[file] or {}
    setmetatable({ ui = self }, { __index = Lexeme }):init()
    local settings = sidecars[file]
    if settings.partial_md5_checksum == nil then
        settings.partial_md5_checksum = self.md5_checksum or partialMD5(file)
    end
    self.md5_checksum = nil
end

local failures = 0
local function check(file, expected, what)
    local got = sidecars[file].partial_md5_checksum
    if got == expected then
        print("ok   " .. what)
    else
        failures = failures + 1
        print(string.format("FAIL %s: expected %s, got %s", what, expected, got))
    end
end

sidecars = { converted = {}, marked = { summary = { status = "complete" } } }
ReaderUI:showReader("new")
ReaderUI:showReader("converted")
ReaderUI:showReader("marked")
check("new", "checksum of new", "a book opened for the first time")
check("converted", "checksum of converted", "then a converted book, its settings without a checksum")
check("marked", "checksum of marked", "then one marked as read before it was opened")

sidecars = {}
local reader = ReaderUI:showReader("first")
reader:showReader("second")
check("second", "checksum of second", "a new book switched to from the one open")

sidecars = { known = { partial_md5_checksum = "kept" } }
ReaderUI:showReader("new")
ReaderUI:showReader("known")
check("known", "kept", "a book that has its checksum")

os.exit(failures == 0 and 0 or 1)
