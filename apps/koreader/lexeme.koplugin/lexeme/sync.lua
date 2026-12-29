--[[
Sends what's waiting to Lexeme: queued words first, then the reading done since
the last sync. Everything goes through the outbox, so a sync cut short by the
network picks up where it stopped.
]]
local Event = require("ui/event")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Api = require("lexeme/api")
local Background = require("lexeme/background")
local Locations = require("lexeme/locations")
local Network = require("lexeme/network")
local Outbox = require("lexeme/outbox")
local Positions = require("lexeme/positions")
local Reading = require("lexeme/reading")
local Sent = require("lexeme/sent")
local Status = require("lexeme/status")
local Streak = require("lexeme/streak")
local utcMilliseconds = require("lexeme/utc")

local Sync = {}

-- Bumped when a sync starts sending something new, so the next one sends it all.
local SYNC_VERSION = 10

local CHUNK = {
    books = 200, page_reads = 2000, highlights = 500, lookups = 500,
    book_page_reads = 1, removed_highlight_ids = 1000, removed_lookup_ids = 1000, removed_book_keys = 500,
}
local POSITIONS_CHUNK = 500
local KINDS = {
    "books", "page_reads", "highlights", "lookups",
    "book_page_reads", "removed_highlight_ids", "removed_lookup_ids", "removed_book_keys",
}

function Sync.isConnected()
    return Api.token() ~= nil
end

-- Dev mode (scripts/dev-mode.sh) keeps everything from the owner's Lexeme; a dev server is fair game.
function Sync.isPaused()
    return G_reader_settings:isTrue("lexeme_dev_mode") and Api.isDefaultServer()
end

-- Remembers the account's email, which Settings shows; returns it.
function Sync.fetchAccount()
    local ok, body = Api.get("/api/v1/me")
    local email = ok and type(body.user) == "table" and body.user.email
    if email then G_reader_settings:saveSetting("lexeme_user_email", email) end
    return email
end

function Sync.lastSyncedAt()
    return G_reader_settings:readSetting("lexeme_synced_at")
end

-- Highlights, notes, bookmarks and book reviews go to Lexeme unless turned off in Settings.
function Sync.sendsHighlights()
    return G_reader_settings:nilOrTrue("lexeme_sync_highlights")
end

local function withoutHighlights(snapshot)
    if Sync.sendsHighlights() then return snapshot end
    local stripped = {}
    for kind, rows in pairs(snapshot) do stripped[kind] = rows end
    stripped.books = {}
    for i, book in ipairs(snapshot.books or {}) do
        local copy = {}
        for field, value in pairs(book) do copy[field] = value end
        copy.review = nil
        stripped.books[i] = copy
    end
    stripped.highlights = {}
    stripped.removed_highlight_ids = {}
    return stripped
end

--[[
Queues `snapshot` as sync-reading bodies of at most CHUNK rows of one kind,
books first. Each body carries only its own kind: an empty Lua table would be
sent as a JSON object, which the server refuses.
]]
function Sync.queueReading(snapshot)
    snapshot = withoutHighlights(snapshot)
    local queued = false
    for _, kind in ipairs(KINDS) do
        local rows = snapshot[kind] or {}
        for first = 1, #rows, CHUNK[kind] do
            local body = { [kind] = {} }
            for i = first, math.min(#rows, first + CHUNK[kind] - 1) do table.insert(body[kind], rows[i]) end
            Outbox.push("reading", body)
            queued = true
        end
    end
    return queued
end

-- Queues where the reader is in each book, for their other devices.
function Sync.queuePositions(positions)
    local device, device_id = Status.deviceName(), Positions.deviceId()
    for first = 1, #positions, POSITIONS_CHUNK do
        local rows = {}
        for i = first, math.min(#positions, first + POSITIONS_CHUNK - 1) do
            local place = positions[i]
            table.insert(rows, {
                book_key = place.book_key, position = place.position, progress = place.progress,
                read_at = place.read_at, device = device, device_id = device_id,
            })
        end
        Outbox.push("positions", { positions = rows })
    end
end

local function changedSince(snapshot, since)
    if since == 0 then return snapshot end
    local books, changed = {}, {}
    for _, book in ipairs(snapshot.books) do
        -- Opened since the last sync, or changed since: a highlight made after a sync mid-book.
        if (book.last_read_at or 0) >= since * 1000 or (snapshot.changed_at[book.key] or 0) >= since then
            table.insert(books, book)
            changed[book.key] = true
        end
    end
    local highlights = {}
    for _, highlight in ipairs(snapshot.highlights) do
        if changed[highlight.book_key] then table.insert(highlights, highlight) end
    end
    local positions = {}
    for _, place in ipairs(snapshot.positions) do
        if changed[place.book_key] then table.insert(positions, place) end
    end
    return {
        books = books,
        positions = positions,
        page_reads = snapshot.page_reads,
        highlights = highlights,
        lookups = snapshot.lookups,
        removed = snapshot.removed,
        removed_book_keys = snapshot.removed_book_keys,
    }
end

-- DNS can answer from the router before the Kindle routes anything past it.
local function isOnline()
    return Network.hasRoute() and Background.await(function() return NetworkMgr:isOnline() end)
end

local OFFLINE = "No internet connection."

-- Why the last sync failed, as { message, detail, at }, until one succeeds.
function Sync.lastFailure()
    return G_reader_settings:readSetting("lexeme_sync_failure")
end

local function remember(ok, message, detail)
    if ok then return G_reader_settings:delSetting("lexeme_sync_failure") end
    if message == OFFLINE then return end
    logger.warn("Lexeme: sync failed:", detail)
    G_reader_settings:saveSetting("lexeme_sync_failure", { message = message, detail = detail, at = os.time() })
end

-- Queues a progress units choice made in Settings that Lexeme hasn't had yet; returns when it was made.
local function queuePositionUnit(since)
    local changed_at = G_reader_settings:readSetting("lexeme_position_unit_changed_at")
    if not changed_at then return end
    if since ~= 0 and changed_at == G_reader_settings:readSetting("lexeme_position_unit_sent_at") then return end
    local unit = G_reader_settings:readSetting("lexeme_position_unit") == "page" and "page" or "location"
    Outbox.push("reading", { position_unit = unit, position_unit_changed_at = changed_at })
    return changed_at
end

-- Queues Hide short sessions when it was changed here since Lexeme last had it; returns when.
local function queueHideShortSessions(since)
    local changed_at = G_reader_settings:readSetting("lexeme_hide_short_sessions_changed_at")
    if not changed_at then return end
    if since ~= 0 and changed_at == G_reader_settings:readSetting("lexeme_hide_short_sessions_sent_at") then return end
    Outbox.push("reading", {
        hide_short_sessions = G_reader_settings:nilOrTrue("lexeme_hide_short_sessions"),
        hide_short_sessions_changed_at = changed_at,
    })
    return changed_at
end

-- Takes Lexeme's Hide short sessions when it was chosen there after this Kindle's last choice.
local function adoptHideShortSessions(settings)
    local changed_at, hide = utcMilliseconds(settings.hide_short_sessions_changed_at), settings.hide_short_sessions
    if not changed_at or type(hide) ~= "boolean" then return end
    if changed_at <= (G_reader_settings:readSetting("lexeme_hide_short_sessions_changed_at") or 0) then return end
    G_reader_settings:saveSetting("lexeme_hide_short_sessions", hide)
    G_reader_settings:saveSetting("lexeme_hide_short_sessions_changed_at", changed_at)
    G_reader_settings:saveSetting("lexeme_hide_short_sessions_sent_at", changed_at)
end

-- Takes Lexeme's progress units when they were chosen there after this Kindle's last choice.
local function adoptPositionUnit(settings)
    local unit, changed_at = settings.position_unit, utcMilliseconds(settings.position_unit_changed_at)
    if (unit ~= "location" and unit ~= "page") or not changed_at then return end
    if changed_at <= (G_reader_settings:readSetting("lexeme_position_unit_changed_at") or 0) then return end
    G_reader_settings:saveSetting("lexeme_position_unit", unit)
    G_reader_settings:saveSetting("lexeme_position_unit_changed_at", changed_at)
    G_reader_settings:saveSetting("lexeme_position_unit_sent_at", changed_at)
end

-- Takes the reading settings chosen in Lexeme since they were last chosen here.
local function adoptReadingSettings()
    local ok, settings = Api.get("/api/v1/reading/settings")
    if not ok or type(settings) ~= "table" then return end
    adoptPositionUnit(settings)
    adoptHideShortSessions(settings)
end

-- Takes the places read on the user's other devices. An older Lexeme has none.
local function fetchPlaces()
    local ok, body = Api.get("/api/v1/reading/positions")
    if not ok or type(body) ~= "table" or type(body.positions) ~= "table" then return false end
    Positions.adopt(body.positions)
    return true
end

-- Asks Lexeme where the book just opened was read last.
function Sync.checkPlace(ui)
    if not Sync.isConnected() or Sync.isPaused() or not Network.hasRoute() then return end
    Background.run(function()
        if fetchPlaces() then Positions.offer(ui) end
    end, "place")
end

local function syncAll()
    if not isOnline() then return false, OFFLINE end
    local started = os.time()
    if not G_reader_settings:readSetting("lexeme_user_email") then Sync.fetchAccount() end
    local since = G_reader_settings:readSetting("lexeme_sync_version") == SYNC_VERSION
        and Sync.lastSyncedAt() or 0
    local reader = require("apps/reader/readerui").instance
    -- Before this Kindle's own places are sent, which may be read later than another device's by a page.
    if fetchPlaces() then
        Positions.markFinished()
        if reader then Positions.offer(reader) end
    end
    Locations.recordClosedBooks(reader and reader.document and reader.document.file)
    local everything = Reading.snapshot(since)
    local snapshot = changedSince(everything, since)
    local now = Sent.addDeleted(everything, snapshot)
    local unit_sent_at = queuePositionUnit(since)
    local short_sessions_sent_at = queueHideShortSessions(since)
    Sync.queueReading(snapshot)
    Sync.queuePositions(snapshot.positions)
    Reading.forget(snapshot.removed)
    local _, failure = Outbox.flush()
    if failure then return false, failure end
    if unit_sent_at then G_reader_settings:saveSetting("lexeme_position_unit_sent_at", unit_sent_at) end
    if short_sessions_sent_at then
        G_reader_settings:saveSetting("lexeme_hide_short_sessions_sent_at", short_sessions_sent_at)
    end
    adoptReadingSettings()
    Sent.remember(now)
    -- With this Kindle's reading in, the streak Home shows is up to date.
    if Streak.refresh() then
        UIManager:broadcastEvent(Event:new("LexemeStreakChanged"))
    end
    require("lexeme/study").refresh()
    local _, delivery_failure = require("lexeme/delivery").run()
    if delivery_failure then return false, delivery_failure end
    G_reader_settings:saveSetting("lexeme_synced_at", started)
    G_reader_settings:saveSetting("lexeme_sync_version", SYNC_VERSION)
    return true, "Synced with Lexeme."
end

--[[
Syncs in the background. Does nothing without a connection to Lexeme or the
network; `on_done(ok, message)` is called either way. Without `on_done`, a
failure shows in a toast.
]]
function Sync.run(on_done)
    local done = on_done or function() end
    if not Sync.isConnected() then return done(false, "Connect to Lexeme first.") end
    if Sync.isPaused() then return done(false, "Syncing is paused in dev mode.") end
    local started = Background.run(function()
        local ok, synced, message = pcall(syncAll)
        local detail = message
        if not ok then
            synced, message, detail = false, "Couldn't sync with Lexeme.", tostring(synced)
        end
        remember(synced, message, detail)
        if not on_done and not synced and message ~= OFFLINE then require("lexeme/toast").show(message) end
        UIManager:broadcastEvent(Event:new("LexemeSyncFinished"))
        done(synced, message)
    end, "sync")
    if not started then done(false, "A sync is already running.") end
end

local scheduled = false

-- Syncs a few seconds from now, quietly; repeated calls in the meantime are folded into one.
function Sync.soon()
    if scheduled or not Sync.isConnected() or Sync.isPaused() then return end
    scheduled = true
    UIManager:scheduleIn(3, function()
        scheduled = false
        Sync.run()
    end)
end

-- Syncs once the lock screen is drawn; the Kindle stays on Wi-Fi for a minute before it sleeps.
function Sync.beforeSleep()
    if not Sync.isConnected() or Sync.isPaused() then return end
    UIManager:tickAfterNext(function() Sync.run(function() end) end)
end

-- Waking, the Kindle rejoins Wi-Fi on its own a few seconds later, without KOReader hearing of it.
local WAKE_CHECKS, WAKE_INTERVAL = 20, 3
local wake_checks = 0

local function syncOnceOnline()
    wake_checks = wake_checks + 1
    Background.run(function()
        if NetworkMgr:isConnected() and isOnline() then return Sync.run() end
        if wake_checks < WAKE_CHECKS then UIManager:scheduleIn(WAKE_INTERVAL, syncOnceOnline) end
    end, "wake_check")
end

-- Syncs once the Kindle is back online after waking, picking up books sent to it while it slept.
function Sync.afterWake()
    if not Sync.isConnected() or Sync.isPaused() then return end
    UIManager:unschedule(syncOnceOnline)
    wake_checks = 0
    UIManager:scheduleIn(WAKE_INTERVAL, syncOnceOnline)
end

function Sync.disconnect()
    G_reader_settings:delSetting("lexeme_token")
    G_reader_settings:delSetting("lexeme_user_name")
    G_reader_settings:delSetting("lexeme_user_email")
    G_reader_settings:delSetting("lexeme_synced_at")
    G_reader_settings:delSetting("lexeme_sync_failure")
    G_reader_settings:delSetting("lexeme_deck_id")
    G_reader_settings:delSetting("lexeme_deck_name")
    Positions.forget()
    require("lexeme/study").forget()
end

return Sync
