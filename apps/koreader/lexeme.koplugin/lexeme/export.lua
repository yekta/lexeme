--[[
Highlights and notes written to a file with KOReader's exporter: as Markdown, as a web page, or in
Amazon's My Clippings format. A book's go to a file named after it, every book's to one file, in a
folder at the top of the Kindle's storage (seen over USB); each export replaces the last
once it is written.
]]
local DataStorage = require("datastorage")
local Device = require("device")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Toast = require("lexeme/toast")

local Export = {}

Export.FORMATS = {
    { key = "markdown", label = "Markdown" },
    { key = "html", label = "a web page" },
    { key = "my_clippings", label = "My Clippings" },
}
local SUFFIX = { my_clippings = " (My Clippings)" }
local FOLDER = "Exported Notes"

function Export.dir()
    local base = Device:isKindle() and "/mnt/us" or DataStorage:getFullDataDir()
    return base .. "/" .. FOLDER
end

-- A file name for FAT: no characters it forbids, at most 120 bytes, cut between characters.
local function fileName(name)
    name = util.replaceAllInvalidChars(name:gsub("[%c]", " ")) or ""
    if #name > 120 then
        name = name:sub(1, 120):gsub("[\192-\255][\128-\191]*$", "")
    end
    return name ~= "" and name or "Notes"
end

-- KOReader's templates expect each highlight to have a style, a page and text; Amazon's My Clippings
-- gives none of the style. Highlights missing one get the plain highlight's.
local function tidy(books, target)
    local styles = target.settings and target.settings.formatting_options
    for _, book in ipairs(books) do
        for _, chapter in ipairs(book) do
            for _, entry in ipairs(chapter) do
                if not entry.drawer or (styles and not styles[entry.drawer]) then entry.drawer = "lighten" end
                entry.page = entry.page or ""
                entry.text = entry.text or ""
                entry.time = entry.time or 0
            end
        end
    end
end

local function exporter(ui)
    return ui and ui.exporter and ui.exporter.targets and ui.exporter or nil
end

-- Whether the open book has anything to export.
function Export.bookHasNotes(ui)
    return exporter(ui) ~= nil and ui.annotation ~= nil and ui.annotation:hasAnnotations()
end

-- KOReader's exporters don't say when the storage was full. A file cut short by that has filled the
-- last of it, and can't take one more byte.
local function isWhole(path)
    local file = io.open(path, "ab")
    if not file then return false end
    local written = file:write("\n")
    return file:close() and written and true or false
end

-- Writes `clippings` ({ [title] = book notes }, as KOReader's parser gives them) with the format's
-- exporter to `name` in the folder. Returns the file's path, or nil and why not.
local function write(ui, clippings, key, name)
    local books = {}
    for _, notes in pairs(clippings or {}) do
        if #notes > 0 then table.insert(books, notes) end
    end
    if #books == 0 then return nil, "empty" end
    local target = exporter(ui).targets[key]
    if not target then return nil, "failed" end
    local dir = Export.dir()
    if lfs.attributes(dir, "mode") ~= "directory" and not lfs.mkdir(dir) then return nil, "failed" end
    target.filepath = dir .. "/" .. fileName(name) .. (SUFFIX[key] or "")
    target.timestamp = os.time()
    local path = target:getFilePath()
    -- Written beside the last export, which it replaces once it's whole.
    target.filepath = target.filepath .. ".part"
    local part = target:getFilePath()
    -- My Clippings is written by adding to the file: one left by an export cut short would be added to.
    os.remove(part)
    tidy(books, target)
    local ok, done = pcall(target.export, target, books)
    target.filepath, target.timestamp = nil, nil
    if not ok then logger.warn("Lexeme: export:", done) end
    if not (ok and done and isWhole(part) and os.rename(part, path)) then
        os.remove(part)
        return nil, "failed"
    end
    return path
end

local function report(path, why)
    if path then
        Toast.show("Saved to " .. FOLDER .. "/" .. path:match("([^/]+)$"), 4)
    elseif why == "empty" then
        Toast.show("There are no highlights or notes to export.")
    else
        Toast.show("The notes couldn't be exported.")
    end
end

-- The open book's highlights and notes.
function Export.book(ui, key)
    if not exporter(ui) then return report(nil, "failed") end
    ui.annotation:updatePageNumbers(true)
    local parser = ui.exporter.parser
    local clippings = parser:parseCurrentDoc()
    local _, notes = next(clippings)
    report(write(ui, clippings, key, notes and notes.title or "Notes"))
end

-- Every book's: those opened in KOReader, and Amazon's My Clippings for the ones read in its reader.
function Export.all(ui, key)
    if not exporter(ui) then return report(nil, "failed") end
    local close_busy = Toast.busy("Exporting notes…")
    UIManager:nextTick(function()
        local ok, path, why = pcall(function()
            local parser = ui.exporter.parser
            local clippings = parser:parseHistory()
            if Device:isKindle() then
                for title, notes in pairs(parser:parseMyClippings()) do
                    if clippings[title] == nil or #clippings[title] < #notes then clippings[title] = notes end
                end
            end
            return write(ui, clippings, key, "All books")
        end)
        close_busy()
        if not ok then
            logger.warn("Lexeme: export:", path)
            path, why = nil, "failed"
        end
        report(path, why)
    end)
end

-- Menu rows for the formats; `fn(ui, key)` does the export.
function Export.items(ui, fn, prefix)
    local items = {}
    for _, format in ipairs(Export.FORMATS) do
        table.insert(items, { text = (prefix or "Export as ") .. format.label, callback = function()
            fn(ui, format.key)
        end })
    end
    return items
end

return Export
