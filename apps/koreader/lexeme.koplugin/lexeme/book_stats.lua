--[[
One book's reading, from KOReader's page visits (the imported Amazon history among them): when it
was first opened and started, the time read, the speed and what's left at that speed. Reading time
leaves out short sessions while Home's stats do.
]]
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local ReadHistory = require("readhistory")
local lfs = require("libs/libkoreader-lfs")

local Locations = require("lexeme/locations")
local Reading = require("lexeme/reading")
local Streak = require("lexeme/streak")

local BookStats = {}

-- A book counts as started once this much of it has been read.
BookStats.STARTED_SECONDS = 15 * 60
-- Less reading than this is too little to tell a speed from.
local MIN_SPEED_SECONDS = 5 * 60

local function visitsOf(key)
    local path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if not key or lfs.attributes(path, "mode") ~= "file" then return {} end
    local conn = require("lua-ljsqlite3/init").open(path, "ro")
    local ok, columns = pcall(conn.exec, conn, string.format([[
        SELECT p.start_time, p.duration, p.page, p.total_pages
        FROM page_stat_data p JOIN book b ON b.id = p.id_book
        WHERE b.md5 = '%s' ORDER BY p.start_time, p.rowid;]], key:gsub("'", "''")))
    -- Amazon's finishing date, for a book finished in its reader (lexeme/amazon_history).
    local _, finished = pcall(conn.rowexec, conn, string.format([[SELECT max(a.finished_at) FROM lexeme_amazon_book a
        JOIN book b ON b.id = a.id_book WHERE b.md5 = '%s';]], key:gsub("'", "''")))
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
        }
    end
    return visits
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

-- The day KOReader marked the book read, or else when Amazon's reader finished it.
local function finishedAt(summary, amazon_finished_at)
    local y, m, d = tostring(summary.modified or ""):match("^(%d+)-(%d+)-(%d+)")
    if summary.status == "complete" and y then return os.time{ year = y, month = m, day = d, hour = 12 } end
    return amazon_finished_at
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
    if status == "complete" then stats.finished_at = finishedAt(summary, visits.finished_at) end
    if settings then stats.highlights, stats.notes = annotationCounts(settings) end
    stats.location, stats.locations, stats.location_exact = locationNow(ui, path, stats.locations, stats.percent)

    stats.first_opened = visits[1] and visits[1].start or (settings and lastOpened(path)) or nil
    for _, visit in ipairs(visits) do
        stats.last_read = math.max(stats.last_read or 0, visit.start + visit.seconds)
    end

    local known = { file = path, total = stats.locations,
        pages = settings and settings:readSetting("lexeme_page_locations") }
    local days, located_seconds, located, paged_seconds, paged = {}, 0, 0, 0, 0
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
            if visit.page >= 1 and visit.total_pages >= 1 then
                paged, paged_seconds = paged + 1, paged_seconds + visit.seconds
                local from, to = Locations.ofPageRead(known, visit.page, visit.total_pages)
                if from and to then located, located_seconds = located + to - from, located_seconds + visit.seconds end
            end
        end
    end
    if located_seconds >= MIN_SPEED_SECONDS and located > 0 then
        stats.locations_per_hour = located / located_seconds * 3600
    end
    if paged_seconds >= MIN_SPEED_SECONDS then stats.pages_per_hour = paged / paged_seconds * 3600 end

    if stats.status ~= "complete" then
        if stats.locations_per_hour and stats.location and stats.locations then
            stats.seconds_left = math.max(0, stats.locations - stats.location) / stats.locations_per_hour * 3600
        elseif stats.pages_per_hour and stats.pages and stats.percent then
            stats.seconds_left = stats.pages * (1 - stats.percent) / stats.pages_per_hour * 3600
        end
    end
    return stats
end

return BookStats
