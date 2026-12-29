--[[
Where the reader is in each book, shared through Lexeme with Readest on a phone and with other Kindles.
Each book's settings keep when its place last changed (READ_AT, in seconds), so opening a book and closing
it again doesn't count as reading it. Lexeme keeps the place read last. When that's another device's, the
Kindle asks once whether to go there: as the book opens, or once a sync brings the place in.
]]
local DataStorage = require("datastorage")
local Device = require("device")
local DocSettings = require("docsettings")
local Event = require("ui/event")
local LuaSettings = require("luasettings")
local ReadHistory = require("readhistory")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

local utcMilliseconds = require("lexeme/utc")

local Positions = {}

local READ_AT = "lexeme_read_at"
-- The other device's reading (its read_at) the reader was last asked about.
local ASKED = "lexeme_place_asked"

-- Per open document: { place = where the reader was last known to be, since = READ_AT when the book was
-- opened or the Kindle woke, moved_at = when a page last turned }.
local sessions = setmetatable({}, { __mode = "k" })

local function store()
    return LuaSettings:open(DataStorage:getSettingsDir() .. "/lexeme_positions.lua")
end

function Positions.deviceId()
    local id = G_reader_settings:readSetting("device_id")
    if id then return id end
    id = require("lexeme/outbox").uuid()
    G_reader_settings:saveSetting("device_id", id)
    return id
end

-- The places read last on other devices, by book key: { position, progress, device, read_at in milliseconds }.
function Positions.places()
    return store():readSetting("places") or {}
end

-- Keeps Lexeme's places, but for those this Kindle sent.
function Positions.adopt(list)
    local places, own = {}, Positions.deviceId()
    for _, place in ipairs(list) do
        local read_at = utcMilliseconds(place.read_at)
        if read_at and place.device_id ~= own and type(place.position) == "string" then
            places[place.book_key] = {
                position = place.position,
                progress = tonumber(place.progress) or 0,
                device = place.device,
                read_at = read_at,
            }
        end
    end
    local settings = store()
    settings:saveSetting("places", places)
    settings:flush()
end

function Positions.forget()
    store():purge()
end

-- The other device's place, if it was read after `read_at` (seconds).
function Positions.newer(place, read_at)
    return place and place.read_at > read_at * 1000 and place or nil
end

-- A closed book's place, from its settings; `opened_at` stands in until a book has been read with READ_AT kept.
function Positions.ofBook(settings, opened_at)
    local last_page = settings:readSetting("last_page")
    return {
        position = settings:readSetting("last_xpointer") or (last_page and tostring(last_page)),
        progress = settings:readSetting("percent_finished"),
        read_at = settings:readSetting(READ_AT) or opened_at or 0,
    }
end

local function here(ui)
    if ui.rolling then return ui.rolling:getLastProgress() end
    return tostring(ui.paging:getLastProgress())
end

-- When a book read before READ_AT was kept was last closed; 0 for one never opened.
local function lastClosed(ui)
    local settings = ui.doc_settings
    if not (settings:readSetting("last_xpointer") or settings:readSetting("last_page")) then return 0 end
    local sidecar = DocSettings:findSidecarFile(ui.document.file)
    return sidecar and lfs.attributes(sidecar, "modification") or 0
end

-- The book is open where it was left.
function Positions.start(ui)
    if not ui.document then return end
    local settings = ui.doc_settings
    if not settings:readSetting(READ_AT) then settings:saveSetting(READ_AT, lastClosed(ui)) end
    sessions[ui.document] = { place = here(ui), since = settings:readSetting(READ_AT) }
    Positions.offer(ui)
end

function Positions.onPageUpdate(ui)
    local session = sessions[ui.document]
    if session then session.moved_at = os.time() end
end

-- Goes with the book's settings as they're saved.
function Positions.record(ui)
    local session = sessions[ui.document]
    if not session then return end
    local place = here(ui)
    if place == session.place then return end
    session.place = place
    ui.doc_settings:saveSetting(READ_AT, session.moved_at or os.time())
end

-- Reading done elsewhere while the Kindle slept is newer than what was read here before, whatever is
-- read here until a sync brings it in.
function Positions.afterWake(ui)
    local session = sessions[ui.document]
    if not session then return end
    Positions.record(ui)
    session.since = ui.doc_settings:readSetting(READ_AT)
    -- Once the lock screen is gone.
    UIManager:scheduleIn(1, function() Positions.offer(ui) end)
end

-- Where `place` is in the open book: how to get there, the page it's on, and what to call it.
local function target(ui, place)
    local Back = require("lexeme/backstack")
    local document = ui.document
    if ui.rolling and document:isXPointerInDocument(place.position) then
        return {
            event = Event:new("GotoXPointer", place.position),
            page = Back.page(ui, place.position),
            label = Back.label(ui, place.position),
        }
    end
    local page = ui.paging and tonumber(place.position)
    if page and page >= 1 and page <= document:getPageCount() then
        return { event = Event:new("GotoPage", page), page = page, label = "page " .. page }
    end
    return {
        event = Event:new("GotoPercent", place.progress * 100),
        page = math.max(1, math.ceil(place.progress * document:getPageCount())),
        label = math.floor(place.progress * 100) .. "%",
    }
end

local function goTo(ui, place, to)
    if not ui.document then return end
    require("lexeme/backstack").jump(ui, function() ui:handleEvent(to.event) end)
    -- The place is the other device's reading, not one read here just now.
    local session = sessions[ui.document]
    if session then session.place = here(ui) end
    local read_at = math.floor(place.read_at / 1000)
    local before = ui.doc_settings:readSetting(READ_AT) or 0
    -- Unless pages turned before going there may have reached Lexeme: then it has to hear of this place after them.
    if before > read_at then read_at = before + 1 end
    ui.doc_settings:saveSetting(READ_AT, read_at)
end

-- Asks whether to go to where the book was read last, if that was on another device.
function Positions.offer(ui)
    local session = ui.document and sessions[ui.document]
    if not session or Device.screen_saver_mode then return end
    local key = require("lexeme/reading").bookKey(ui.document.file, ui.doc_settings)
    local place = Positions.newer(Positions.places()[key], session.since)
    if not place or ui.doc_settings:readSetting(ASKED) == place.read_at then return end
    ui.doc_settings:saveSetting(ASKED, place.read_at)
    local to = target(ui, place)
    if to.page == ui:getCurrentPage() then return end
    UIManager:show(require("lexeme/dialog"):new{
        title = "Continue where you left off?",
        message = string.format("You last read this book on %s, up to %s.", place.device or "another device", to.label),
        ok_text = "Go to " .. to.label,
        cancel_text = "Stay here",
        on_ok = function() goTo(ui, place, to) end,
    })
end

-- Marks the books read to the end on another device as read here, once for each time they were.
function Positions.markFinished()
    local settings = store()
    local marked, waiting = settings:readSetting("finished") or {}, {}
    for key, place in pairs(Positions.places()) do
        if place.progress >= 1 and marked[key] ~= place.read_at then waiting[key] = place end
    end
    if not next(waiting) then return end
    local Reading = require("lexeme/reading")
    local reader = require("apps/reader/readerui").instance
    for _, entry in ipairs(ReadHistory.hist) do
        local file = entry.file
        if file and lfs.attributes(file, "mode") == "file" and DocSettings:hasSidecarFile(file) then
            local open_settings = reader and reader.document and reader.document.file == file and reader.doc_settings
            local book_settings = open_settings or DocSettings:open(file)
            local place = waiting[Reading.bookKey(file, book_settings)]
            local summary = book_settings:readSetting("summary") or {}
            local read_at = Positions.ofBook(book_settings, entry.time).read_at
            if Positions.newer(place, read_at) and summary.status ~= "complete" then
                require("lexeme/read_mark").set(require("lexeme/books").forPath(file), true, open_settings or nil)
            end
        end
    end
    for key, place in pairs(waiting) do marked[key] = place.read_at end
    settings:saveSetting("finished", marked)
    settings:flush()
end

return Positions
