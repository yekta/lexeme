-- Looking a word up while its sheet searches, with KOReader stood in for: run with
-- `lua spec/lookup_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

local W, H = 1236, 1648
local function stub(name, m) package.loaded[name] = m end
local log = {}
local function note(s) table.insert(log, s) end

rawset(_G, "G_reader_settings", { readSetting = function() return nil end, isTrue = function() return false end,
    saveSetting = function() end })

local function class(base)
    base = base or {}
    function base:extend(o) o = o or {}; setmetatable(o, { __index = self }); return o end
    function base:new(o) o = o or {}; setmetatable(o, { __index = self }); if o.init then o:init() end; return o end
    return base
end
stub("ui/event", { new = function(_, ...) return { ... } end })
stub("ui/geometry", class({}))
stub("ui/gesturerange", class({}))
stub("ui/widget/htmlboxwidget", class({ page_count = 1, setContent = function() end,
    setPageNumber = function() end, paintTo = function() end, free = function() end }))
stub("device", { screen = { getWidth = function() return W end, getHeight = function() return H end,
    low_pan_rate = true } })
-- KOReader's clock, in seconds here, and the tasks scheduled on it.
local clock, tasks = 0, {}
stub("ui/time", { now = function() return clock end, s = function(n) return n end, to_s = function(t) return t end })
local dirty = {}
local UIManager = {
    show = function(_, w) note("show") ; w.shown = true end,
    close = function(_, w) note("uiclose"); if w then w.shown = false end end,
    setDirty = function(_, widget, mode, region)
        table.insert(dirty, { widget = widget, mode = mode, region = region })
    end,
    nextTick = function(_, f) f() end,
    scheduleIn = function(_, s, f) table.insert(tasks, { s = s, f = f }) end,
    unschedule = function(_, f)
        for i = #tasks, 1, -1 do if tasks[i].f == f then table.remove(tasks, i) end end
    end,
    forceRePaint = function() end,
}
stub("ui/uimanager", UIManager)
stub("util", { cleanupSelectedText = function(t) return (t:gsub("^%s+", ""):gsub("%s+$", "")) end })
stub("lexeme/across", { enabled = function() return false end })
stub("lexeme/button", { paint = function() end })
local D = setmetatable({ s = function(n) return n end, face = function() return {} end,
    text = function() return 100 end, gray = function() return 0 end, around = function() return {} end,
    textCenter = function() end, textRight = function() end, rect = function() end, icon = function() end },
    { __index = function() return function() end end })
stub("lexeme/draw", D)
stub("lexeme/definition", setmetatable({ stylesheet = function() return "" end },
    { __index = function() return function() return "" end end }))
stub("lexeme/headwords", { remember = function() end })
stub("lexeme/languages", {})
stub("lexeme/menu", class({}))
stub("lexeme/toast", { show = function() end })
stub("lexeme/translation", {})
stub("lexeme/words", { fromSelection = function() return { word = "w" } end })
stub("lexeme/memory", { soon = function() end })
stub("lexeme/sync", { isConnected = function() return false end })
-- The rows the marks take: the selection's lines, with room for the handles above and below.
local function rect(x, y, w, h)
    return { x = x, y = y, w = w, h = h, combine = function(a, b)
        local top, bottom = math.min(a.y, b.y), math.max(a.y + a.h, b.y + b.h)
        return rect(0, top, W, bottom - top)
    end }
end
stub("lexeme/marks", { rows = function(ui)
    local selected = ui.highlight.selected_text
    if not (selected and selected.sboxes) then return end
    local top, bottom
    for _, box in ipairs(selected.sboxes) do
        top = math.min(top or box.y, box.y)
        bottom = math.max(bottom or 0, box.y + box.h)
    end
    return rect(0, top - 41, W, bottom - top + 88)
end })

local View = class({})
function View:init() self.hits = {}; self.ges_events = {} end
function View:hit(x, y, w, h, tap) table.insert(self.hits, { x = x, y = y, w = w, h = h, tap = tap }) end
function View:pressable(x, y, w, h, tap) self:hit(x, y, w, h, tap) end
function View:close() self.view_closed = true; note("view.close") end
function View:refresh(kind) UIManager:setDirty(self, kind or "ui") end
function View:tapAt(x, y)
    self.hits = {}
    self:render({}, 0, 0, W, H)
    for i = #self.hits, 1, -1 do
        local t = self.hits[i]
        if x >= t.x and x < t.x + t.w and y >= t.y and y < t.y + t.h then return t.tap() end
    end
end
stub("lexeme/view", View)

local Selection = require("lexeme/selection")

local failures = 0
local function check(name, ok)
    if ok then print("ok   " .. name) else failures = failures + 1; print("FAIL " .. name) end
end

-- A reader with a held word on line 2 (rows 60 px from y 100), a look-up running in KOReader.
local function reader()
    local ui = { rolling = true, view = { view_mode = "page" }, dialog = {} }
    ui.annotation = { annotations = {
        { pos0 = "old0", pos1 = "old1", text = "old" },
    } }
    ui.highlight = {
        selected_text = { text = "word", pos0 = "w0", pos1 = "w1",
            sboxes = { { x = 300, y = 160, w = 120, h = 60 } } },
        clear = function(self) note("highlight.clear"); self.selected_text = nil end,
        deleteHighlight = function(_, i) note("delete " .. i) end,
        saveHighlight = function() note("save"); return 2 end,
        lookupDict = function() note("lookupDict") end,
    }
    ui.dictionary = {}
    ui.document = {
        getTextFromPositions = function(_, a, b)
            -- Same line as the word: one word; further down: several.
            if math.abs(b.y - a.y) < 30 then
                return { text = "other", pos0 = "o0", pos1 = "o1", sboxes = { { x = a.x, y = 160, w = 100, h = 60 } } }
            end
            return { text = "word and more", pos0 = "w0", pos1 = "m1",
                sboxes = { { x = 300, y = 160, w = 700, h = 60 }, { x = 150, y = 220, w = 400, h = 60 } } }
        end,
        getCurrentPage = function() return 3 end, getPageCount = function() return 9 end,
        getVisiblePageCount = function() return 1 end, getPageXPointer = function(_, p) return "p" .. p end,
        getScreenBoxesFromPositions = function(_, a, b)
            -- The held word, on line 2; any other range is the page.
            if a == "<w1" or b == "w0>" then return { { x = 300, y = 160, w = 120, h = 60 } } end
            local boxes = {}
            for i = 0, 9 do table.insert(boxes, { x = 150, y = 100 + i * 60, w = 950, h = 60 }) end
            return boxes
        end,
        -- Positions on different words never overlap here.
        compareXPointers = function(_, a, b) if a == b then return 0 end return a < b and 1 or -1 end,
        getNextVisibleWordEnd = function(_, p) return p .. ">" end,
        getPrevVisibleWordStart = function(_, p) return "<" .. p end,
    }
    return ui
end

-- KOReader's side of a running look-up: the trap's cancel, and what its rest does when cancelled.
local function lookUp(ui, sheet, quick)
    sheet.dismiss_callback = function()
        note("cancel")
        -- The rest of stardictLookup, run at once by the cancel.
        if quick then
            if ui.dictionary.highlight then ui.dictionary.highlight:clear() end
        else
            local searching = ui.dictionary.lookup_progress_msg
            ui.dictionary.lookup_progress_msg = nil
            local dropped = searching and (searching.closed or not searching.searching or searching.lookup_failed)
            if not dropped then note("record") end
            if searching then
                searching:found({ word = "word", results = {}, highlight_index = searching.highlight_index })
            end
        end
    end
    ui.dictionary.highlight = ui.highlight
    ui.dictionary.lookup_progress_msg = sheet
end

-- 1. A tap on the searching sheet cancels; on the definition it does nothing.
do
    log = {}
    local ui = reader()
    local sheet = Selection.showSearching(ui, "word")
    lookUp(ui, sheet, true)
    sheet:tapAt(600, 1400)
    local s = table.concat(log, ",")
    check("a tap on the searching sheet cancels the look-up", s:find("cancel") and sheet.closed and sheet.view_closed)
    check("and clears the selection", s:find("highlight.clear") ~= nil and ui.highlight.selected_text == nil)

    log = {}
    ui = reader()
    sheet = Selection.showSearching(ui, "word")
    lookUp(ui, sheet, false)
    sheet:found({ word = "word", results = { { word = "word", dict = "D", definition = "x" } } })
    sheet:tapAt(600, 1400)
    check("a tap on the definition's empty space does nothing", not sheet.closed and not sheet.view_closed)
    sheet:tapAt(600, 400)
    check("a tap on the page still closes it", sheet.closed == true)
end

-- 2. A highlight tapped, its look-up cancelled at once, then another word held.
do
    log = {}
    local ui = reader()
    ui.highlight.selected_text = { text = "old", pos0 = "old0", pos1 = "old1",
        sboxes = { { x = 300, y = 160, w = 80, h = 60 } } }
    ui.highlight.lexeme_tapped_index = 1
    local sheet = Selection.showSearching(ui, "old")
    check("the tapped highlight goes with its look-up",
        sheet.highlight_index == 1 and ui.highlight.lexeme_tapped_index == nil)
    lookUp(ui, sheet, true)
    sheet:close()
    -- An older build left the index behind; a new word held finds it set.
    ui.highlight.lexeme_tapped_index = 1
    ui.highlight.selected_text = { text = "word", pos0 = "w0", pos1 = "w1",
        sboxes = { { x = 300, y = 160, w = 120, h = 60 } } }
    local next_sheet = Selection.showSearching(ui, "word")
    check("a stale index isn't taken for another word", next_sheet.highlight_index == nil)
    next_sheet:found({ word = "word", results = {}, highlight_index = 1 })
    check("nor when the definition comes", next_sheet.highlight_index == nil)
    log = {}
    next_sheet.highlight_index = 1
    next_sheet:highlight()
    local s = table.concat(log, ",")
    check("the A never deletes a highlight that isn't the selection", not s:find("delete") and s:find("save") ~= nil)
end

-- 3. A handle dragged while the word is looked up, to several words: the look-up is let go.
for _, quick in ipairs({ true, false }) do
    log = {}
    local ui = reader()
    local sheet = Selection.showSearching(ui, "word")
    lookUp(ui, sheet, quick)
    local _, _, _, end_handle = sheet:ends()
    check("the end handle is found", sheet:startDrag({ x = end_handle.x, y = end_handle.y }))
    sheet:dragTo({ x = 500, y = end_handle.y + 70 })
    sheet:endDrag()
    local s = table.concat(log, ",")
    local tag = quick and " (cancelled within 3 s)" or " (cancelled later)"
    check("the look-up is cancelled" .. tag, s:find("cancel") ~= nil and sheet.dismiss_callback == nil)
    local selected = ui.highlight.selected_text
    check("the new selection stays" .. tag, selected and selected.text == "word and more")
    check("no definition lands on it, nothing recorded" .. tag, sheet.results == nil and not s:find("record"))
    check("the sheet is open on the toolbar" .. tag, not sheet.closed and not sheet.searching and not sheet:hasSheet())
    check("KOReader is done with the sheet" .. tag, ui.dictionary.lookup_progress_msg == nil)
end

-- 4. Dragged to another single word while searching: that word is looked up, the selection kept.
do
    log = {}
    local ui = reader()
    local sheet = Selection.showSearching(ui, "word")
    lookUp(ui, sheet, true)
    local _, _, _, end_handle = sheet:ends()
    sheet:startDrag({ x = end_handle.x, y = end_handle.y })
    sheet:dragTo({ x = 700, y = end_handle.y - 50 })
    sheet:endDrag()
    local s = table.concat(log, ",")
    check("the old look-up is cancelled without clearing the selection",
        s:find("cancel") and not s:find("highlight.clear"))
    check("the new word is looked up", s:find("lookupDict") ~= nil and ui.highlight.selected_text ~= nil)
end

-- 5. A handle dragged: the page is drawn again only when the selection changes, and then only the
-- rows of its marks, never the clock at the top or the footer at the bottom.
do
    log = {}
    local ui = reader()
    local sheet = Selection.show(ui, { boxes = ui.highlight.selected_text.sboxes })
    local _, _, _, end_handle = sheet:ends()
    sheet:startDrag({ x = end_handle.x, y = end_handle.y })
    dirty = {}
    for i = 1, 12 do sheet:dragTo({ x = end_handle.x + i % 3, y = end_handle.y + i % 2 }) end
    local first = #dirty
    check("a finger resting on the handle draws the page once, as the toolbar goes", first == 2)
    local whole = dirty[1].widget == ui.dialog and dirty[1].region == nil
    check("that first redraw is the whole screen", whole)
    check("in the fast mode too", dirty[1].mode == "fast" and dirty[2].mode == "fast")
    dirty = {}
    sheet:dragTo({ x = 500, y = end_handle.y + 70 })
    check("a new selection draws the page again, once", #dirty == 1 and dirty[1].widget == ui.dialog)
    local rows = dirty[1].region
    check("only the rows of the marks are refreshed", rows ~= nil and rows.y > 60 and rows.y + rows.h < 1580)
    check("the rows cover where the marks were and are", rows ~= nil and rows.y <= 160 - 41 and rows.y + rows.h >= 280)
    check("in black and white, the screen's fast mode", dirty[1].mode == "fast")
    dirty = {}
    for i = 1, 5 do sheet:dragTo({ x = 500 + i, y = end_handle.y + 70 }) end
    check("moving on the same word draws nothing", #dirty == 0)
    sheet:endDrag()
    local cleanup = dirty[1]
    check("the lift draws the whole screen in full quality, never flashing",
        cleanup ~= nil and cleanup.widget == nil and cleanup.region == nil and cleanup.mode == "[partial]")
    dirty = {}
    sheet:startDrag(select(4, sheet:ends()))
    sheet:endDrag()
    local redrawn = false
    for _, d in ipairs(dirty) do redrawn = redrawn or d.mode == "[partial]" end
    check("a handle held and let go without moving needs no full-quality redraw", not redrawn)
    dirty = {}
    sheet:startDrag(select(4, sheet:ends()))
    sheet:dragTo(select(4, sheet:ends()))
    check("the next drag takes the toolbar away again", #dirty == 2)
end

-- 6. The finger's moves are drawn at most 5 times a second, as KOReader draws its own, the latest
-- one always; letting go draws where the finger is at once.
do
    local ui = reader()
    local sheet = Selection.show(ui, { boxes = ui.highlight.selected_text.sboxes })
    local _, _, _, end_handle = sheet:ends()
    local near, below = { x = end_handle.x, y = end_handle.y }, { x = 500, y = end_handle.y + 70 }
    clock = 10
    sheet:startDrag(near)
    dirty, tasks = {}, {}
    sheet:onLexemeHoldPan(nil, { pos = near })
    check("the first move is drawn at once", #dirty == 2)
    dirty = {}
    clock = 10.05
    sheet:onLexemeHoldPan(nil, { pos = below })
    clock = 10.1
    sheet:onLexemeHoldPan(nil, { pos = near })
    clock = 10.12
    sheet:onLexemeHoldPan(nil, { pos = below })
    check("moves within a fifth of a second wait", #dirty == 0 and #tasks == 1)
    check("until a fifth of a second after the last drawn", tasks[1] ~= nil and math.abs(tasks[1].s - 0.15) < 1e-9)
    clock = 10.2
    table.remove(tasks, 1).f()
    check("then the latest move is drawn", #dirty == 1 and ui.highlight.selected_text.text == "word and more")
    dirty = {}
    clock = 10.25
    sheet:onLexemeHoldPan(nil, { pos = near })
    check("the next one waits again", #dirty == 0 and #tasks == 1)
    -- Well back up on the word's line (half a line past the line below, see lexeme/handle_drag.lua).
    sheet:onLexemeHoldRelease(nil, { pos = { x = near.x, y = near.y - 20 } })
    check("letting go draws where the finger is at once", ui.highlight.selected_text.text == "other")
    check("and leaves nothing waiting", #tasks == 0)
    clock = 0
end

if failures > 0 then print(failures .. " failed"); os.exit(1) end
print("all passed")
