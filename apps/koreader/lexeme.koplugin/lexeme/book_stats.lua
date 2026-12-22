--[[
One book's reading, from KOReader's page visits (the imported Amazon history among them): when it
was first opened and started, the time read, the speed and what's left at that speed. Reading time
leaves out short sessions while Home's stats do.
]]
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local ReadHistory = require("readhistory")
local lfs = require("libs/libkoreader-lfs")

local Finishes = require("lexeme/finishes")
local Locations = require("lexeme/locations")
local Reading = require("lexeme/reading")
local Streak = require("lexeme/streak")
local Sync = require("lexeme/sync")

local BookStats = {}

-- A book counts as started once this much of it has been read.
BookStats.STARTED_SECONDS = Finishes.STARTED_SECONDS
-- Less reading than this is too little to tell a speed from.
local MIN_SPEED_SECONDS = 5 * 60
-- Imported Amazon sessions time the same reading a third to a half slower than KOReader does page by page, so
-- once a book has this much reading in KOReader, its speed comes from that reading alone.
local OWN_SPEED_SECONDS = 20 * 60

local function visitsOf(key)
    local path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if not key or lfs.attributes(path, "mode") ~= "file" then return {} end
    local conn = require("lua-ljsqlite3/init").open(path, "ro")
    local quoted = key:gsub("'", "''")
    -- Each visit, and whether it's a session imported from Amazon's reader, which stands at the page it began on.
    local query = [[SELECT p.start_time, p.duration, p.page, p.total_pages, %s
        FROM page_stat_data p JOIN book b ON b.id = p.id_book
        WHERE b.md5 = '%s' ORDER BY p.start_time, p.rowid;]]
    local ok, columns = pcall(conn.exec, conn, string.format(query, [[EXISTS (SELECT 1 FROM lexeme_amazon_page a
        WHERE a.id_book = p.id_book AND a.page = p.page AND a.start_time = p.start_time)]], quoted))
    if not ok then ok, columns = pcall(conn.exec, conn, string.format(query, "0", quoted)) end
    -- Amazon's finishing date, for a book finished in its reader (lexeme/amazon_history).
    local _, finished = pcall(conn.rowexec, conn, string.format([[SELECT max(a.finished_at) FROM lexeme_amazon_book a
        JOIN book b ON b.id = a.id_book WHERE b.md5 = '%s';]], quoted))
    conn:close()
    local visits = {}
    visits.finished_at = tonumber(finished)
    if not ok or not columns then return visits end
    for i = 1, #columns[1] do
        visits[i] = {
            start = tonumber(columns[1][i]) or 0,
            seconds = tonumber(columns[2][i]) or 0,
            page = tonumber(columns[3][i]) or 0,
            total_pages = tonumber(columns[4][i]) or 0,
            imported = tonumber(columns[5][i]) == 1,
        }
    end
    return visits
end

--[[
Where each visit's reading lies in the book, as `from` and `to` pages of its layout: the page itself, or for
an imported session, up to the page the next one began on (the last one's end isn't known).
]]
local function placeVisits(visits)
    local next_imported = {}
    for i = #visits, 1, -1 do
        local visit = visits[i]
        if visit.page >= 1 and visit.total_pages >= 1 then
            if not visit.imported then
                visit.from, visit.to = visit.page, visit.page + 1
            else
                local after = next_imported[visit.total_pages]
                if after and after.page >= visit.page then visit.from, visit.to = visit.page, after.page end
                next_imported[visit.total_pages] = visit
            end
        end
    end
end

-- The length of the union of `spans` ({ from, to } each).
local function covered(spans)
    table.sort(spans, function(a, b) return a[1] < b[1] end)
    local total, from, to = 0, nil, nil
    for _, span in ipairs(spans) do
        if not to or span[1] > to then
            if to then total = total + to - from end
            from, to = span[1], span[2]
        elseif span[2] > to then
            to = span[2]
        end
    end
    return to and total + to - from or total
end

-- Visits with no pause over Streak.SESSION_GAP_SECONDS between them are one session.
local function sessionsOf(visits)
    local sessions, current, reached = {}, nil, nil
    for _, visit in ipairs(visits) do
        if not current or visit.start - reached > Streak.SESSION_GAP_SECONDS then
            current = { visits = {}, seconds = 0 }
            table.insert(sessions, current)
            reached = visit.start
        end
        table.insert(current.visits, visit)
        current.seconds = current.seconds + visit.seconds
        reached = math.max(reached, visit.start + visit.seconds)
    end
    return sessions
end

local function countedSessions(visits)
    local sessions = sessionsOf(visits)
    if not Streak.hidesShortSessions() then return sessions end
    local counted = {}
    for _, session in ipairs(sessions) do
        if session.seconds >= Streak.SHORT_SESSION_SECONDS then table.insert(counted, session) end
    end
    return counted
end

-- What's known of where the pages read in the book at `path`, of `total` locations, lie, for Locations.ofPageRead.
local function knownPlaces(path, settings, total)
    return { file = path, total = total, pages = settings and settings:readSetting("lexeme_page_locations") }
end

local function newReading()
    return { fractions = {}, locations = {}, placed_seconds = 0, located_seconds = 0 }
end

local function addVisit(reading, visit, start, stop)
    local pages = visit.total_pages
    reading.placed_seconds = reading.placed_seconds + visit.seconds
    table.insert(reading.fractions, { (visit.from - 1) / pages, (visit.to - 1) / pages })
    if start and stop then
        reading.located_seconds = reading.located_seconds + visit.seconds
        table.insert(reading.locations, { start, stop })
    end
end

-- How far `reading` took the book in an hour, in locations and in pages of `pages`: a page read again adds
-- time, not progress.
local function speedOf(reading, pages)
    local locations_per_hour, pages_per_hour
    local located = covered(reading.locations)
    if reading.located_seconds >= MIN_SPEED_SECONDS and located > 0 then
        locations_per_hour = located / reading.located_seconds * 3600
    end
    local fraction = covered(reading.fractions)
    if reading.placed_seconds >= MIN_SPEED_SECONDS and fraction > 0 and pages then
        pages_per_hour = fraction * pages / reading.placed_seconds * 3600
    end
    return locations_per_hour, pages_per_hour
end

-- The speed of the reading in `sessions`: the reading done here once there's OWN_SPEED_SECONDS of it, else all.
local function speedIn(sessions, known, pages)
    local all, own = newReading(), newReading()
    for _, session in ipairs(sessions) do
        for _, visit in ipairs(session.visits) do
            if visit.from then
                local start, stop = Locations.ofPageRead(known, visit.from, visit.total_pages)
                if start and visit.imported then stop = Locations.ofPageRead(known, visit.to, visit.total_pages) end
                addVisit(all, visit, start, stop)
                if not visit.imported then addVisit(own, visit, start, stop) end
            end
        end
    end
    local all_locations, all_pages = speedOf(all, pages)
    local own_locations, own_pages = speedOf(own, pages)
    local own_located = own.located_seconds >= OWN_SPEED_SECONDS
    return own_located and own_locations or all_locations,
        own.placed_seconds >= OWN_SPEED_SECONDS and own_pages or all_pages
end

-- When Home's Finished Books says it was; in Lexeme, the day it was marked read here.
local function finishedAt(path, settings, summary, amazon_finished_at)
    local y, m, d = tostring(summary.modified or ""):match("^(%d+)-(%d+)-(%d+)")
    local marked_at = summary.status == "complete" and y and os.time{ year = y, month = m, day = d, hour = 12 } or nil
    if Sync.isConnected() then return marked_at or amazon_finished_at end
    return Streak.finishedAt({ Reading.bookKey(path, settings), path })
end

local function annotationCounts(settings)
    local highlights, notes = 0, 0
    for _, item in ipairs(settings:readSetting("annotations") or {}) do
        if item.drawer then
            highlights = highlights + 1
            if item.note and item.note ~= "" then notes = notes + 1 end
        end
    end
    return highlights, notes
end

-- Where the reader is in locations, how many the book has, and whether that's exact (the book is open)
-- or worked out from its percent.
local function locationNow(ui, path, total, percent)
    if ui and ui.document and ui.document.file == path then
        local location, count = Locations.current(ui)
        if location and count then return location, count, true end
    end
    if total and percent then return math.floor(percent * total + 0.5), total, false end
    return nil, total, false
end

local function lastOpened(path)
    for _, entry in ipairs(ReadHistory.hist) do
        if entry.file == path then return entry.time end
    end
end

--[[
The figures for `book`, as the library describes it (lexeme/books: path, status, percent); `ui` is the
reader when the book is open in it. Times are epoch seconds, nil when there's none yet.
]]
function BookStats.of(book, ui)
    local path, status = book.path, book.status
    local settings = DocSettings:hasSidecarFile(path) and DocSettings:open(path) or nil
    local summary = settings and settings:readSetting("summary") or {}
    local visits = visitsOf(Reading.bookKey(path, settings))
    local stats = {
        visits = #visits,
        seconds = 0,
        sessions = 0,
        days = 0,
        locations = settings and tonumber(settings:readSetting("lexeme_locations")) or nil,
        pages = settings and tonumber(settings:readSetting("doc_pages")) or nil,
        percent = tonumber(book.percent),
        status = status,
        highlights = 0,
        notes = 0,
    }
    if status == "complete" then stats.finished_at = finishedAt(path, settings, summary, visits.finished_at) end
    if settings then stats.highlights, stats.notes = annotationCounts(settings) end
    stats.location, stats.locations, stats.location_exact = locationNow(ui, path, stats.locations, stats.percent)

    stats.first_opened = visits[1] and visits[1].start or (settings and lastOpened(path)) or nil
    for _, visit in ipairs(visits) do
        stats.last_read = math.max(stats.last_read or 0, visit.start + visit.seconds)
    end

    local days = {}
    placeVisits(visits)
    local sessions = countedSessions(visits)
    stats.sessions = #sessions
    for _, session in ipairs(sessions) do
        for _, visit in ipairs(session.visits) do
            stats.seconds = stats.seconds + visit.seconds
            if not stats.started and stats.seconds >= BookStats.STARTED_SECONDS then stats.started = visit.start end
            local day = os.date("%Y-%m-%d", visit.start)
            if not days[day] then
                days[day] = true
                stats.days = stats.days + 1
            end
        end
    end
    stats.locations_per_hour, stats.pages_per_hour = speedIn(sessions, knownPlaces(path, settings, stats.locations),
        stats.pages)

    if stats.status ~= "complete" then
        if stats.locations_per_hour and stats.location and stats.locations then
            stats.seconds_left = math.max(0, stats.locations - stats.location) / stats.locations_per_hour * 3600
        elseif stats.pages_per_hour and stats.pages and stats.percent then
            stats.seconds_left = stats.pages * (1 - stats.percent) / stats.pages_per_hour * 3600
        end
    end
    return stats
end

-- The open book's speed, by document: worked out as the book opens, then again a moment after KOReader's
-- statistics save the pages read since (every 50 page turns, and at sleep), off the page turn's way.
local open_speeds = setmetatable({}, { __mode = "k" })
local REFRESH_DELAY_SECONDS = 1

local function speedNow(ui)
    local path, settings = ui.document.file, ui.doc_settings
    local visits = visitsOf(Reading.bookKey(path, settings))
    placeVisits(visits)
    local total = select(2, Locations.current(ui))
    return speedIn(countedSessions(visits), knownPlaces(path, settings, total)) or false
end

local function refreshOnSave(ui)
    local statistics = ui.statistics
    if not statistics or statistics.lexeme_refreshes_speed then return end
    statistics.lexeme_refreshes_speed = true
    local insertDB = statistics.insertDB
    statistics.insertDB = function(this, ...)
        insertDB(this, ...)
        local document = ui.document
        local kept = document and open_speeds[document]
        if not kept or kept.refreshing then return end
        kept.refreshing = true
        require("ui/uimanager"):scheduleIn(REFRESH_DELAY_SECONDS, function()
            if ui.document ~= document then return end
            local ok, per_hour = pcall(speedNow, ui)
            open_speeds[document] = { per_hour = ok and per_hour or kept.per_hour }
        end)
    end
end

-- The reader's speed in the book open in `ui`, in locations an hour; nil while there's too little reading.
function BookStats.openSpeed(ui)
    local document = ui.document
    if not open_speeds[document] then
        refreshOnSave(ui)
        local ok, per_hour = pcall(speedNow, ui)
        open_speeds[document] = { per_hour = ok and per_hour }
    end
    return open_speeds[document].per_hour or nil
end

return BookStats
