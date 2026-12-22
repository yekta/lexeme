-- Exporting notes over the last export: run with `lua spec/export_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

local function stub(name, module) package.loaded[name] = module end
local folder = os.tmpname()
os.remove(folder)
os.execute("mkdir '" .. folder .. "' '" .. folder .. "/Exported Notes'")
local said
stub("datastorage", { getFullDataDir = function() return folder end })
stub("device", { isKindle = function() return false end })
stub("ui/uimanager", {})
stub("libs/libkoreader-lfs", { attributes = function() return "directory" end })
stub("logger", { warn = function() end })
stub("util", { replaceAllInvalidChars = function(name) return name end })
stub("lexeme/toast", { show = function(text) said = text end })

local Export = require("lexeme/export")
local PATH = folder .. "/Exported Notes/A Book.txt"

local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local text = file:read("a")
    file:close()
    return text
end

local function export(write)
    local target = {}
    function target:getFilePath() return self.filepath .. ".txt" end
    function target:export() return write(self:getFilePath()) end
    Export.book({
        exporter = { targets = { markdown = target }, parser = { parseCurrentDoc = function()
            return { ["A Book"] = { title = "A Book", { { text = "a line" } } } }
        end } },
        annotation = { updatePageNumbers = function() end },
    }, "markdown")
end

-- Adds to the file, as the My Clippings exporter does.
local function writing(text, result)
    return function(path)
        local file = io.open(path, "a")
        file:write(text)
        file:close()
        if result == "error" then error("no") end
        return result
    end
end

local failures = 0
local function it(name, test)
    os.remove(PATH)
    local ok, err = pcall(test)
    if not ok then failures = failures + 1 end
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
end

local function equal(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what, tostring(expected), tostring(actual)), 2)
    end
end

local FAILED = "The notes couldn't be exported."

it("an export replaces the last one", function()
    export(writing("old", true))
    export(writing("new", true))
    equal(read(PATH), "new\n", "the file")
    equal(said, "Saved to Exported Notes/A Book.txt", "said")
    equal(read(folder .. "/Exported Notes/A Book.part.txt"), nil, "a file left beside it")
end)

it("one that fails leaves the last one as it was", function()
    export(writing("old", true))
    export(writing("half", "error"))
    equal(read(PATH), "old\n", "the file after an error")
    export(writing("half", false))
    equal(read(PATH), "old\n", "the file after a failure")
    equal(said, FAILED, "said")
    equal(read(folder .. "/Exported Notes/A Book.part.txt"), nil, "a file left beside it")
end)

it("one cut short by full storage, which the exporter doesn't notice, leaves the last one", function()
    export(writing("old", true))
    local open = io.open
    export(function(path)
        writing("half")(path)
        io.open = function() -- luacheck: ignore
            return { write = function(self) return self end, close = function() return nil, "No space left" end }
        end
        return true
    end)
    io.open = open -- luacheck: ignore
    equal(read(PATH), "old\n", "the file")
    equal(said, FAILED, "said")
end)

os.remove(PATH)
os.remove(folder .. "/Exported Notes")
os.remove(folder)

if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
