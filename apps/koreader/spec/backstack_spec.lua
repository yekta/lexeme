-- "Back to" after jumps: run with `lua spec/backstack_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

local shown = {}
local function stub(name, module) package.loaded[name] = module end
local View = {}
function View:extend(fields) return setmetatable(fields or {}, { __index = self }) end
stub("device", {})
stub("ui/event", { new = function(_, name, ...) return { name = name, args = { ... } } end })
stub("ui/uimanager", {})
stub("libs/libkoreader-lfs", {})
stub("lexeme/draw", {})
stub("lexeme/menu", {})
stub("lexeme/numberentry", {})
stub("lexeme/progress", {})
stub("lexeme/scrollbar", { extend = function() end })
stub("lexeme/titlebar", {})
stub("lexeme/view", View)
stub("lexeme/toolbar", { actions_for = {}, show = function(ui) table.insert(shown, ui) end })

local Back = require("lexeme/backstack")
local Notebook = require("lexeme/notebook")

-- A book where position n is on page floor(n / 10) + 1, its xpointer "n".
local PAGE = 10

local function book(start)
    local ui = { rolling = {}, link = { addCurrentLocationToStack = function() end } }
    local at = start
    ui.document = {
        getXPointer = function() return tostring(at) end,
        getPageFromXPointer = function(_, xp) return math.floor(tonumber(xp) / PAGE) + 1 end,
    }
    function ui:handleEvent(event)
        if event.name ~= "GotoXPointer" then return end
        at = tonumber(event.args[1])
        Back.onPageUpdate(ui)
    end
    ui.bookmark = {
        gotoBookmark = function(_, xp, marker) ui:handleEvent({ name = "GotoXPointer", args = { xp, marker } }) end,
    }
    function ui.turnPage()
        at = at + PAGE
        Back.onPageUpdate(ui)
    end
    function ui.at() return at end
    Back.start(ui)
    return ui
end

local function openNote(ui, position)
    local notebook = setmetatable({ ui = ui, close = function() end }, { __index = Notebook })
    notebook:goTo({ page = tostring(position), pos0 = tostring(position) })
end

local failures = 0
local function it(name, test)
    shown = {}
    local ok, err = pcall(test)
    if not ok then failures = failures + 1 end
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
end

local function equal(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what, tostring(expected), tostring(actual)), 2)
    end
end

it("a note opened from the notebook keeps the place left and brings the toolbar back", function()
    local ui = book(5)
    openNote(ui, 105)
    equal(ui.at(), 105, "position after the jump")
    equal(Back.target(ui), "5", "Back to")
    equal(shown[1], ui, "toolbar shown over the note")
end)

it("jumping from note to note from the reading spot goes back to the reading spot in one press", function()
    local ui = book(5)
    openNote(ui, 105)
    openNote(ui, 305)
    openNote(ui, 505)
    equal(Back.target(ui), "5", "Back to")
    Back.go(ui)
    equal(ui.at(), 5, "position after Back")
    equal(Back.target(ui), nil, "Back to, on the reading spot")
end)

it("jumping from note to note from a page read to goes back to that page", function()
    local ui = book(5)
    ui.turnPage()
    ui.turnPage()
    openNote(ui, 105)
    openNote(ui, 305)
    equal(Back.target(ui), "25", "Back to")
    Back.go(ui)
    equal(ui.at(), 25, "position after Back")
end)

it("reading on at a note before jumping on still goes back to where the reader was", function()
    local ui = book(5)
    openNote(ui, 105)
    ui.turnPage()
    openNote(ui, 305)
    equal(Back.target(ui), "5", "Back to")
    Back.go(ui)
    equal(ui.at(), 5, "position after Back")
    equal(Back.target(ui), nil, "Back to, after leaving a note only jumped to")
end)

it("going back from a note the reader settled on keeps that note's page to return to", function()
    local ui = book(5)
    openNote(ui, 105)
    openNote(ui, 305)
    ui.turnPage()
    Back.go(ui)
    equal(ui.at(), 5, "position after Back")
    equal(Back.target(ui), "315", "Back to the settled page")
    openNote(ui, 505)
    equal(Back.target(ui), "5", "Back to, after jumping on from the reading spot")
end)

if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
