--[[
"Back to loc 2,147", as the Kindle's reader offers it in the toolbar after a jump: from the table of
contents, the location slider, Go to, a search result or a note.

- The reading spot is where the book opened. It has a dot on the slider; nothing else does (Amazon's
  reader adds none for the places a jump visits).
- The first jump keeps the place it left to go back to, unless that's the reading spot. Later jumps
  keep that same place, however many places they visit and however far the reader reads at them:
  skimming through the book never loses where the reader was.
- The button goes back to that place, or to the reading spot when there is none and the page isn't it.
- Going back keeps the place left, to go back to in turn, if the reader had settled there (turned a
  page to it, or got to it by a link) rather than only jumped to it. A jump from where they went back
  to keeps that place instead.

Places are kept as xpointers, so a font change keeps them.
]]
local Event = require("ui/event")

local Back = {}

-- Per book being read: { home = xp, back = xp, swap = bool, settled = bool, jumping = bool }. `back` is
-- where the button goes; `swap` says it's the place left by going back, which the next jump replaces.
local states = setmetatable({}, { __mode = "k" })

local function state(ui)
    local document = ui and ui.document
    if not (document and ui.rolling) then return nil end
    local s = states[document]
    if not s then
        s = { settled = true }
        states[document] = s
    end
    return s
end

local function here(ui)
    return ui.document:getXPointer()
end

function Back.page(ui, xp)
    return ui.document:getPageFromXPointer(xp)
end

local function samePage(ui, a, b)
    return a and b and Back.page(ui, a) == Back.page(ui, b)
end

-- The book opened here: its reading spot.
function Back.start(ui)
    local s = state(ui)
    if not s then return end
    s.home, s.back, s.swap, s.settled = here(ui), nil, false, true
end

-- A page turned (or anything else that moved the page) that isn't one of our jumps: the reader
-- has settled where it is.
function Back.onPageUpdate(ui)
    local s = state(ui)
    if s and not s.jumping then s.settled = true end
end

-- Moves without the move counting as a page turned.
local function move(ui, s, go)
    s.jumping = true
    local ok, err = pcall(go)
    s.jumping = false
    if not ok then error(err) end
end

-- Runs `go`, a jump away from here (the table of contents, the slider, Go to, a search result).
function Back.jump(ui, go)
    local s = state(ui)
    if not s then return go() end
    if not s.home then s.home = here(ui) end
    if not s.back or s.swap then
        local left = here(ui)
        s.back = not samePage(ui, left, s.home) and left or nil
        s.swap = false
    end
    move(ui, s, go)
    s.settled = false
end

-- Where the button goes: the place kept, else the reading spot if the page isn't it.
function Back.target(ui)
    local s = state(ui)
    if not s then return nil end
    if s.back then return s.back, true end
    if s.home and not samePage(ui, s.home, here(ui)) then return s.home, false end
end

function Back.go(ui)
    local s = state(ui)
    local target = Back.target(ui)
    if not target then return end
    local left = here(ui)
    s.back, s.swap = nil, false
    if s.settled and not samePage(ui, left, target) and not samePage(ui, left, s.home) then
        s.back, s.swap = left, true
    end
    move(ui, s, function() ui:handleEvent(Event:new("GotoXPointer", target)) end)
    s.settled = true
end

-- The places with a dot on the slider: the reading spot.
function Back.marks(ui)
    local s = state(ui)
    if not (s and s.home) then return {} end
    return { s.home }
end

-- Settles the reader where a link took them, or where they went back to from one.
function Back.settle(ui)
    local s = state(ui)
    if s then s.settled = true end
end

-- Moves to xp as a link would (or back from one): not a jump, so the stack stays as it is.
function Back.follow(ui, xp)
    local s = state(ui)
    if not s then return ui:handleEvent(Event:new("GotoXPointer", xp)) end
    move(ui, s, function() ui:handleEvent(Event:new("GotoXPointer", xp)) end)
    s.settled = true
end

-- "loc 2,147" (the toolbar's button) or "loc 2147" (the bar after a link), or "page 12" when the
-- progress under the page shows pages.
function Back.label(ui, xp, grouped)
    local Locations = require("lexeme/locations")
    local location = require("lexeme/footer").mode() == "location" and Locations.at(ui, xp)
    if location then
        return "loc " .. (grouped and Locations.format(location) or tostring(location))
    end
    local page = Back.page(ui, xp)
    local pagemap = ui.pagemap
    if pagemap and pagemap.has_pagemap and pagemap.getXPointerPageLabel then
        local label = pagemap:getXPointerPageLabel(xp, true)
        if label and label ~= "" then return "page " .. label end
    end
    return "page " .. (grouped and Locations.format(page) or tostring(page))
end

return Back
