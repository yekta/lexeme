--[[
The Kindle's side of scripts/speed-check.sh: KOReader loads it once as a user patch, and with Home up it
opens the book, turns pages, looks words up, goes back, shows the Library, sleeps and wakes, timing each
from what starts it to the screen having drawn it. It takes itself off before it starts, so a crash
can't run it again.
]]
local DIR = "/mnt/us/lexeme-dev"
local JOB, RESULTS = DIR .. "/speed-check.job", DIR .. "/speed-check.txt"
local SETTLE_S, OPENINGS, PAGES, WORDS, LIBRARIES = 20, 3, 20, 5, 3

local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

os.remove(debug.getinfo(1, "S").source:match("^@(.*)$"))
local ok, book = pcall(dofile, JOB)
os.remove(JOB)
if not ok or type(book) ~= "string" then return end

local function write(line)
    local file = io.open(RESULTS, "a")
    if not file then return end
    file:write(line, "\n")
    file:close()
end

local function median(values)
    table.sort(values)
    return values[math.ceil(#values / 2)]
end
local function report(name, values)
    local shown = {}
    for i, value in ipairs(values) do shown[i] = string.format("%d", value) end
    if #values == 0 then return write(name .. "\t-\tnot measured") end
    local all = table.concat(shown, " ")
    write(string.format("%s\t%d\t%s", name, median(values), all))
end

local check
local function resume()
    local fine, err = coroutine.resume(check)
    if not fine then write("STOPPED\t" .. debug.traceback(check, err):gsub("\n", " | ")) end
end
local function pause(seconds)
    UIManager:scheduleIn(seconds, resume)
    coroutine.yield()
end

-- Called after each time KOReader draws.
local on_drawn
local repaint = UIManager._repaint
UIManager._repaint = function(...)
    local result = repaint(...)
    if on_drawn then on_drawn() end
    return result
end

local function since(start) return time.to_ms(time.now() - start) end

-- Watches for the screen showing something drawn once `done()` holds. Returns what waits for that: the
-- milliseconds since `start`, or nil after `limit` seconds.
local function watch(start, done)
    local took
    on_drawn = function()
        if not done() then return end
        on_drawn = nil
        UIManager:waitForVSync()
        took = since(start)
    end
    return function(limit)
        local waited = 0
        while not took and waited < limit do
            pause(0.2)
            waited = waited + 0.2
        end
        on_drawn = nil
        return took
    end
end

-- Milliseconds an action takes that's done once it's drawn.
local function timed(action)
    UIManager:forceRePaint()
    UIManager:waitForVSync()
    local start = time.now()
    action()
    UIManager:forceRePaint()
    UIManager:waitForVSync()
    return since(start)
end

local function top()
    local stack = UIManager._window_stack
    return stack[#stack] and stack[#stack].widget
end
local function reader() return require("apps/reader/readerui").instance end
local function home()
    local files = require("apps/filemanager/filemanager").instance
    return files and files.lexeme, files and files.lexeme and files.lexeme.shell
end
local function atHome()
    local _, shell = home()
    return not reader() and shell ~= nil and top() == shell
end
local function need(state, what)
    if not state then error(what, 0) end
end

local function openBook()
    local start = time.now()
    local shown = watch(start, function() return reader() ~= nil and top() == reader() end)
    home():openBook(book)
    local took = shown(300)
    need(took, "the book didn't open")
    return took
end

local function goHome()
    local start = time.now()
    local shown = watch(start, atHome)
    reader():onHome()
    local took = shown(60)
    need(took, "Home didn't come back")
    return took
end

-- Up to `count` words of six letters or more on the page, with where they are.
local function wordsOnPage(ui, count)
    local Geom = require("ui/geometry")
    local screen = require("device").screen
    local found, seen = {}, {}
    for y = math.floor(screen:getHeight() * 0.15), math.floor(screen:getHeight() * 0.85), 60 do
        local pos = Geom:new{ x = math.floor(screen:getWidth() * 0.4), y = y }
        local word = ui.document:getWordFromPosition(pos)
        local text = word and word.word
        if text and text:match("^%l%l%l%l%l%l+$") and not seen[text] then
            seen[text] = true
            table.insert(found, pos)
            if #found == count then break end
        end
    end
    return found
end

local function lookUp(ui, pos)
    local Selection = require("lexeme/selection")
    local found, show = Selection.found, Selection.show
    local sheet
    Selection.found = function(self, ...) sheet = self return found(self, ...) end
    Selection.show = function(...) sheet = show(...) return sheet end
    local start = time.now()
    ui.highlight:onHold(nil, { ges = "hold", pos = pos, time = start })
    UIManager:forceRePaint()
    ui.highlight:onHoldRelease(nil, { ges = "hold_release", pos = pos, time = time.now() })
    local took = watch(start, function() return sheet ~= nil end)(30)
    Selection.found, Selection.show = found, show
    pause(1)
    if top() ~= ui and top().close then top():close() end
    ui.highlight:clear()
    pause(3)
    return took
end

-- KOReader's own press of the power button, twice; the Kindle only shows its sleep screen in between.
local function wake()
    local handlers = UIManager.event_handlers
    local into, out, asleep, shown = handlers.IntoSS, handlers.OutOfSS, false, nil
    if not (into and out and handlers.Suspend) then return end
    handlers.IntoSS = function(...) asleep = true return into(...) end
    handlers.OutOfSS = function(...)
        shown = watch(time.now(), atHome)
        return out(...)
    end
    handlers.Suspend()
    for _ = 1, 20 do
        if asleep then break end
        pause(1)
    end
    local took
    if asleep then
        pause(5)
        handlers.Suspend()
        for _ = 1, 100 do
            if shown then break end
            pause(0.1)
        end
        took = shown and shown(20)
    end
    handlers.IntoSS, handlers.OutOfSS = into, out
    return took
end

local function memory()
    local file = io.open("/proc/self/status")
    if not file then return end
    local status = file:read("*a")
    file:close()
    write(string.format("memory_peak_mb\t%d", tonumber(status:match("VmHWM:%s*(%d+)") or 0) / 1024))
    write(string.format("memory_end_mb\t%d", tonumber(status:match("VmRSS:%s*(%d+)") or 0) / 1024))
end

local function run()
    pause(SETTLE_S)
    need(G_reader_settings:isTrue("lexeme_dev_mode"), "dev mode is off")
    need(atHome(), "KOReader didn't start at Home")

    local openings, closings, turns, lookups, libraries, homes = {}, {}, {}, {}, {}, {}
    for i = 1, OPENINGS do
        local opened = openBook()
        -- The first may lay the book out; the others read it from its cache, as a book being read is.
        if i == 1 then report("first_open_ms", { opened }) else table.insert(openings, opened) end
        pause(6)
        local ui = reader()
        if i == OPENINGS then
            ui:handleEvent(Event:new("GotoPage", math.max(1, math.floor(ui.document:getPageCount() * 0.3))))
            pause(3)
            for _ = 1, PAGES do
                table.insert(turns, timed(function() ui:handleEvent(Event:new("GotoViewRel", 1)) end))
                pause(1)
            end
            for _, pos in ipairs(wordsOnPage(ui, WORDS)) do table.insert(lookups, lookUp(ui, pos)) end
        end
        table.insert(closings, goHome())
        pause(8)
    end
    report("open_ms", openings)
    report("page_turn_ms", turns)
    report("look_up_ms", lookups)
    report("home_ms", closings)

    local _, shell = home()
    local tab = shell.tab
    for _ = 1, LIBRARIES do
        table.insert(libraries, timed(function() shell:setTab("library") end))
        pause(2)
        table.insert(homes, timed(function() shell:setTab("home") end))
        pause(2)
    end
    shell:setTab(tab)
    report("library_ms", libraries)
    report("home_tab_ms", homes)
    memory()
    report("wake_ms", { wake() })
    write("DONE")
end

check = coroutine.create(run)
UIManager:nextTick(resume)
