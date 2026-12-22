--[[
The reading Home shows: the last year of days, the streak, all the time read and the
books finished. `summary` is Lexeme's count across every reader, fetched at each sync,
and `fetchHours` its reading by hour; `localSummary` and `hours` count this Kindle alone
and need no account.
]]
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")

local Api = require("lexeme/api")
local Finishes = require("lexeme/finishes")
local Titles = require("lexeme/titles")

local Streak = {}

local DAYS = 365
-- Lexeme's default daily goal.
local DEFAULT_GOAL_MINUTES = 15

local function store()
    return LuaSettings:open(DataStorage:getSettingsDir() .. "/lexeme_streak.lua")
end

local function utcOffsetMinutes()
    local now = os.time()
    local utc = os.date("!*t", now)
    utc.isdst = false
    return math.floor(os.difftime(now, os.time(utc)) / 60 + 0.5)
end

-- Fetches the days from Lexeme and keeps them. Returns whether it got them.
function Streak.refresh()
    local ok, body = Api.get("/api/v1/reading/days?days=" .. DAYS .. "&utc_offset_minutes=" .. utcOffsetMinutes())
    if not ok or type(body) ~= "table" or type(body.days) ~= "table" or type(body.goal) ~= "table" then
        return false
    end
    local seconds = {}
    for i, day in ipairs(body.days) do seconds[i] = tonumber(day.seconds) or 0 end
    local settings = store()
    settings:saveSetting("streak", {
        fetched_at = os.time(),
        first_day = body.days[1] and body.days[1].day,
        seconds = seconds,
        daily_minutes = tonumber(body.goal.daily_minutes) or DEFAULT_GOAL_MINUTES,
        day_starts_at = tonumber(body.goal.day_starts_at) or 0,
        streak = tonumber(body.streak) or 0,
        total_seconds = tonumber(body.total_seconds) or 0,
        finished_books = tonumber(body.finished_books) or 0,
        finished_this_year = tonumber(body.finished_this_year) or 0,
        year = body.days[#body.days] and body.days[#body.days].day:sub(1, 4),
    })
    settings:flush()
    return true
end

local function hoursKey(days)
    return tostring(days or "all")
end

-- Lexeme's reading by hour over the last `days` days, or all time when nil, in `Streak.hours`'
-- shape, kept for when it can't be fetched. Nil when Lexeme didn't answer.
function Streak.fetchHours(days)
    local ok, body = Api.get("/api/v1/reading/hours?utc_offset_minutes=" .. utcOffsetMinutes()
        .. (days and ("&days=" .. days) or ""))
    if not ok or type(body) ~= "table" or type(body.hours) ~= "table" or #body.hours ~= 24 then return nil end
    local result = { hours = {}, total = tonumber(body.total_seconds) or 0, days = tonumber(body.reading_days) or 0 }
    for h = 1, 24 do result.hours[h] = tonumber(body.hours[h]) or 0 end
    local settings = store()
    local kept = settings:readSetting("hours") or {}
    kept[hoursKey(days)] = result
    settings:saveSetting("hours", kept)
    settings:flush()
    return result
end

-- What `fetchHours` last got for `days`, or nil.
function Streak.keptHours(days)
    local kept = store():readSetting("hours")
    return kept and kept[hoursKey(days)]
end

local function dayKey(time, day_starts_at)
    return os.date("%Y-%m-%d", time - day_starts_at * 60)
end

local function noonOf(key)
    local y, m, d = key:match("^(%d+)-(%d+)-(%d+)$")
    return os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }
end

Streak.SHORT_SESSION_SECONDS = 2 * 60
Streak.SESSION_GAP_SECONDS = 10 * 60

-- Whether sessions under SHORT_SESSION_SECONDS are left out of reading time, as chosen here or in Lexeme.
function Streak.hidesShortSessions()
    return G_reader_settings:nilOrTrue("lexeme_hide_short_sessions")
end

--[[
SQL for the page visits since `since` that count toward reading time, as (id_book, start_time,
duration): all of them, or, while short sessions are hidden, those in a book's sessions (visits with
no pause over Streak.SESSION_GAP_SECONDS) of SHORT_SESSION_SECONDS or more, as Lexeme counts them. Sessions
are worked out from a day before `since`, so one under way then isn't cut short. Only those of the
books `ids` when given.
]]
local function countedVisits(since, ids)
    local of_books = ids and " AND id_book IN (" .. table.concat(ids, ",") .. ")" or ""
    if not Streak.hidesShortSessions() then
        return string.format("SELECT id_book, start_time, duration FROM page_stat_data WHERE start_time >= %d%s",
            since, of_books)
    end
    return string.format([[
        WITH visits AS (
            SELECT rowid AS visit, id_book, start_time, duration, max(start_time + duration) OVER (PARTITION BY id_book
                ORDER BY start_time, rowid ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS before_end
            FROM page_stat_data WHERE start_time >= %d%s),
        sessions AS (
            SELECT id_book, start_time, duration, sum(before_end IS NULL OR start_time - before_end > %d)
                OVER (PARTITION BY id_book ORDER BY start_time, visit ROWS UNBOUNDED PRECEDING) AS session
            FROM visits),
        long AS (SELECT id_book, session FROM sessions GROUP BY 1, 2 HAVING total(duration) >= %d)
        SELECT id_book, start_time, duration FROM sessions JOIN long USING (id_book, session)
        WHERE start_time >= %d]],
        math.max(0, since - 86400), of_books, Streak.SESSION_GAP_SECONDS, Streak.SHORT_SESSION_SECONDS, since)
end

-- Seconds read on this Kindle per day since `since`, from KOReader's statistics.
local function readHere(since, day_starts_at)
    local path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    local totals = {}
    if lfs.attributes(path, "mode") ~= "file" then return totals end
    local conn = require("lua-ljsqlite3/init").open(path)
    local ok, columns = pcall(conn.exec, conn, string.format(
        "SELECT start_time, duration FROM (%s);", countedVisits(since)))
    conn:close()
    if not ok or not columns then return totals end
    for i = 1, #columns[1] do
        local key = dayKey(tonumber(columns[1][i]), day_starts_at)
        totals[key] = (totals[key] or 0) + (tonumber(columns[2][i]) or 0)
    end
    return totals
end

-- Consecutive days that reached the goal, back from today; today unread yet doesn't break it.
local function streakOf(days, goal)
    local i = #days
    if days[i].seconds < goal then i = i - 1 end
    local streak = 0
    while i >= 1 and days[i].seconds >= goal do
        streak = streak + 1
        i = i - 1
    end
    return streak, i < 1
end

--[[
What Home shows, or nil until Lexeme has sent it once: `days`, the year ending today,
oldest first, as { day = "YYYY-MM-DD", seconds = n }; `goal_minutes`; `today`, `week`
and `total` in seconds; `streak` in days; `finished` books, and `finished_this_year`
of them this year.
]]
local kept_summary

function Streak.summary()
    -- Home paints it after every book: kept while what it's counted from is unchanged, a minute at most.
    local now = os.time()
    local stamp = table.concat({ dayKey(now, 0),
        lfs.attributes(DataStorage:getSettingsDir() .. "/lexeme_streak.lua", "modification") or 0,
        lfs.attributes(DataStorage:getSettingsDir() .. "/statistics.sqlite3", "modification") or 0,
        tostring(Streak.hidesShortSessions()) }, "/")
    if kept_summary and kept_summary.stamp == stamp and now - kept_summary.at < 60 then return kept_summary.summary end
    local summary = Streak.summaryNow()
    kept_summary = { stamp = stamp, at = now, summary = summary }
    return summary
end

function Streak.summaryNow()
    local saved = store():readSetting("streak")
    if not (saved and saved.first_day and saved.seconds) then return nil end
    local here = readHere(saved.fetched_at, saved.day_starts_at)
    local totals, total = {}, saved.total_seconds or 0
    for key, seconds in pairs(here) do
        totals[key] = seconds
        total = total + seconds
    end
    local first = noonOf(saved.first_day)
    for i, seconds in ipairs(saved.seconds) do
        local key = os.date("%Y-%m-%d", first + (i - 1) * 86400)
        totals[key] = (totals[key] or 0) + seconds
    end
    local today = noonOf(dayKey(os.time(), saved.day_starts_at))
    local days = {}
    for i = DAYS - 1, 0, -1 do
        local key = os.date("%Y-%m-%d", today - i * 86400)
        table.insert(days, { day = key, seconds = totals[key] or 0 })
    end
    local goal_minutes = saved.daily_minutes
    local streak, whole_year = streakOf(days, goal_minutes * 60)
    -- A streak longer than the year shown is Lexeme's to count.
    if whole_year then streak = math.max(streak, saved.streak or 0) end
    local week = 0
    for i = #days - 6, #days do week = week + days[i].seconds end
    local year = days[#days].day:sub(1, 4)
    return {
        days = days,
        goal_minutes = goal_minutes,
        today = days[#days].seconds,
        week = week,
        total = total,
        streak = streak,
        finished = saved.finished_books or 0,
        -- Counted for the year it was fetched in; a new year starts at none.
        finished_this_year = saved.year == year and saved.finished_this_year or 0,
    }
end

-- "1h 20m", "2h", "45m", as Lexeme writes reading time.
function Streak.readingTime(seconds)
    local minutes = math.floor(seconds / 60 + 0.5)
    local hours, rest = math.floor(minutes / 60), minutes % 60
    if hours == 0 then return string.format("%dm", minutes) end
    if rest == 0 then return string.format("%dh", hours) end
    return string.format("%dh %dm", hours, rest)
end

-- Local stats ------------------------------------------------------------------
-- KOReader's page visits, the imported Amazon history among them (lexeme/amazon_history), without
-- short sessions while those are hidden, so opening a book to try a font isn't reading.

local function statisticsPath()
    return DataStorage:getSettingsDir() .. "/statistics.sqlite3"
end

local function columnsOf(sql)
    local path = statisticsPath()
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    local conn = require("lua-ljsqlite3/init").open(path, "ro")
    local ok, columns = pcall(conn.exec, conn, sql)
    conn:close()
    return ok and columns or nil
end

-- A file's modification time and size, which change whenever it's written.
local function fileStamp(path)
    local attr = lfs.attributes(path)
    return attr and (attr.modification .. ":" .. attr.size) or "-"
end

--[[
Seconds read on each day, from KOReader's page visits. Adding up tens of thousands of visits takes a
while on a Kindle, so the days are kept, though nothing is taken to stay as it was: visits are
deleted and changed as well as added (a statistics reset or sync, an import replaced, days cleared).
- Every day is counted afresh each time KOReader starts, and when the time zone or the short-session
  setting changes.
- When the statistics file changes, the days from the one before the first visit added since
  (KOReader gives each a higher rowid) are counted again, which keeps Home quick after a book.
- A moment later, while the Kindle is idle, the kept days are checked against every visit: their
  number, total time and start times. If they differ, every day is counted again and Home repaints.
]]
local counted

-- The statistics file and its write-ahead log, as they last changed.
local function statisticsStamp()
    local path = statisticsPath()
    return fileStamp(path) .. "/" .. fileStamp(path .. "-wal")
end

-- Runs `f` on the statistics in one snapshot, so a visit KOReader writes meanwhile isn't counted twice.
local function withStatistics(f)
    local conn = require("lua-ljsqlite3/init").open(statisticsPath(), "ro")
    local ok, result, more = pcall(function()
        conn:exec("BEGIN;")
        return f(conn)
    end)
    pcall(conn.exec, conn, "COMMIT;")
    conn:close()
    return ok, result, more
end

local function numberOf(conn, sql)
    local columns = conn:exec(sql)
    return columns and tonumber(columns[1][1]) or 0
end

-- The newest visit counted, as "start:duration", or nil once it's gone.
local function visitAt(conn, rowid)
    local columns = conn:exec("SELECT start_time || ':' || duration FROM page_stat_data WHERE rowid = "
        .. rowid .. ";")
    return columns and columns[1][1] or nil
end

-- The imported Amazon books as they stand, to tell when finishedBooks must read them again.
local function importedStamp(conn)
    local ok, columns = pcall(conn.exec, conn, [[SELECT count(*), coalesce(max(rowid), 0), total(finished_at),
        total(last_read_at), (SELECT count(*) FROM book), (SELECT coalesce(max(id), 0) FROM book)
        FROM lexeme_amazon_book;]])
    if not ok or not columns then return nil end
    local parts = {}
    for c = 1, #columns do parts[c] = tostring(tonumber(columns[c][1])) end
    return table.concat(parts, ":")
end

-- KOReader's list of books as it stands: a book is added when it's first read.
local function booksStamp(conn)
    local columns = conn:exec("SELECT count(*), coalesce(max(id), 0) FROM book;")
    return tostring(tonumber(columns[1][1])) .. ":" .. tostring(tonumber(columns[2][1]))
end

-- Counts the days from `since` on into `seconds`.
local function countDays(conn, since, seconds)
    local columns = conn:exec(string.format(
        "SELECT date(start_time, 'unixepoch', 'localtime'), total(duration) FROM (%s) GROUP BY 1;",
        countedVisits(since)))
    for i = 1, columns and #columns[1] or 0 do seconds[columns[1][i]] = tonumber(columns[2][i]) or 0 end
end

-- The visits' number, time and start times, which the check compares, from those matching `where`.
local function addTotals(conn, kept, where)
    local columns = conn:exec("SELECT count(*), total(duration), total(start_time), min(start_time) "
        .. "FROM page_stat_data " .. where .. ";")
    kept.rows = kept.rows + (tonumber(columns[1][1]) or 0)
    kept.time = kept.time + (tonumber(columns[2][1]) or 0)
    kept.starts = kept.starts + (tonumber(columns[3][1]) or 0)
    return tonumber(columns[4][1])
end

-- Every day counted afresh, with what the check compares.
local function countAll(conn, version)
    local fresh = { zone = utcOffsetMinutes(), hide = Streak.hidesShortSessions(), seconds = {}, rows = 0,
        time = 0, starts = 0, version = version }
    countDays(conn, 0, fresh.seconds)
    addTotals(conn, fresh, "")
    fresh.last = numberOf(conn, "SELECT coalesce(max(rowid), 0) FROM page_stat_data;")
    fresh.newest = visitAt(conn, fresh.last)
    fresh.imported, fresh.books = importedStamp(conn), booksStamp(conn)
    return fresh
end

-- Counts the visits added since `kept` was counted into it; false when its newest visit is gone.
local function addNew(conn, kept)
    local last = numberOf(conn, "SELECT coalesce(max(rowid), 0) FROM page_stat_data;")
    if last < kept.last or visitAt(conn, kept.last) ~= kept.newest then return false end
    if last > kept.last then
        local first = addTotals(conn, kept, "WHERE rowid > " .. kept.last)
        if first then
            -- A new visit can make a session long enough to count, one that began the day before too.
            local t = os.date("*t", first)
            local since = os.time{ year = t.year, month = t.month, day = t.day - 1, hour = 0 }
            local from = os.date("%Y-%m-%d", since)
            for key in pairs(kept.seconds) do
                if key >= from then kept.seconds[key] = nil end
            end
            countDays(conn, since, kept.seconds)
        end
        kept.last, kept.newest = last, visitAt(conn, last)
        kept.version = kept.version + 1
    end
    kept.imported, kept.books = importedStamp(conn), booksStamp(conn)
    return true
end

-- Whether the kept days still add up to every visit.
local function matches(conn, kept)
    local columns = conn:exec(
        "SELECT count(*), total(duration), total(start_time), coalesce(max(rowid), 0) FROM page_stat_data;")
    return tonumber(columns[1][1]) == kept.rows and tonumber(columns[2][1]) == kept.time
        and tonumber(columns[3][1]) == kept.starts and tonumber(columns[4][1]) == kept.last
end

-- Whether kept days were counted on the clock and with the short-session setting there are now.
local function isCurrent(kept)
    return kept.zone == utcOffsetMinutes() and kept.hide == Streak.hidesShortSessions()
end

local function checkDays()
    local kept = counted
    if not kept or lfs.attributes(statisticsPath(), "mode") ~= "file" then return end
    local version = kept.version
    local ok, fresh = withStatistics(function(conn)
        if isCurrent(kept) and addNew(conn, kept) and matches(conn, kept) then return kept end
        return countAll(conn, version + 1)
    end)
    if not ok or counted ~= kept then return end
    fresh.stamp, fresh.checked = statisticsStamp(), os.time()
    counted = fresh
    if fresh.version ~= version then
        local Event = require("ui/event")
        require("ui/uimanager"):broadcastEvent(Event:new("LexemeStreakChanged"))
    end
end

-- The kept days, brought up to date with KOReader's statistics.
local function daysCounted()
    if lfs.attributes(statisticsPath(), "mode") ~= "file" then
        counted = nil
        return { seconds = {}, version = 0 }
    end
    local stamp, now, kept = statisticsStamp(), os.time(), counted
    if kept and isCurrent(kept) and kept.stamp == stamp and now - kept.checked < 60 then return kept end
    local ok, result, quick = withStatistics(function(conn)
        if kept and isCurrent(kept) and addNew(conn, kept) then return kept, true end
        return countAll(conn, (kept and kept.version or 0) + 1), false
    end)
    if not ok then
        counted = nil
        return { seconds = {}, version = 0 }
    end
    local changed = not kept or kept.stamp ~= stamp
    result.stamp, result.checked = stamp, now
    counted = result
    if quick and changed then
        local UIManager = require("ui/uimanager")
        UIManager:unschedule(checkDays)
        UIManager:scheduleIn(2, checkDays)
    end
    return result
end

-- Seconds read on each day ("YYYY-MM-DD"), only the days read.
local function readingDays()
    local days = {}
    for key, seconds in pairs(daysCounted().seconds) do
        if seconds > 0 then days[key] = seconds end
    end
    return days
end

-- What the books marked read here depend on: the books in the history and their sidecars, and the
-- library's other read books.
local function finishedStamp()
    local DocSettings = require("docsettings")
    local parts = {}
    for _, entry in ipairs(require("readhistory").hist) do
        local sidecar = entry.file and DocSettings:findSidecarFile(entry.file)
        parts[#parts + 1] = string.format("%s@%s:%s", tostring(entry.file), tostring(entry.time),
            sidecar and fileStamp(sidecar) or "-")
    end
    for _, book in ipairs(require("lexeme/books").markedRead()) do
        parts[#parts + 1] = book.path .. "@" .. (book.read_on or "-")
    end
    return table.concat(parts, "|")
end

local kept_finished

-- The books marked read here, by key, as { title, authors, language, at, amazon_id } in epoch seconds, `at` nil
-- when the day isn't known. Kept until one of them changes; then only the sidecars that changed are read.
local function finishedInKOReader()
    local stamp = finishedStamp()
    if kept_finished and kept_finished.stamp == stamp then return kept_finished.books end
    local books = {}
    for key, book in pairs(require("lexeme/reading").finished()) do
        local at = book.finished_at and math.floor(book.finished_at / 1000)
        books[key] = { title = book.title, authors = book.authors, language = book.language, at = at,
            amazon_id = book.amazon_id }
    end
    kept_finished = { stamp = stamp, books = books }
    return books
end

local kept_imported

-- The imported Amazon books, read again only once they've changed (as the kept days last saw them).
local function importedBooks()
    local stamp = counted and counted.imported
    if stamp and kept_imported and kept_imported.stamp == stamp then return kept_imported.books end
    local books = require("lexeme/amazon_history").books()
    kept_imported = stamp and { stamp = stamp, books = books } or nil
    return books
end

local function stringOr(value, fallback)
    return type(value) == "string" and value ~= "" and value or fallback
end

local function later(a, b)
    if a and b then return math.max(a, b) end
    return a or b
end

-- What the queries below last gave, by what each is for: asked again only for other books or days, so
-- that starting another book doesn't look through the finished ones' reading once more.
local kept_columns = {}

local function keptColumns(purpose, sql)
    local kept = kept_columns[purpose]
    if not (kept and kept.sql == sql) then
        kept = { sql = sql, columns = columnsOf(sql) }
        kept_columns[purpose] = kept
    end
    return kept.columns
end

-- The keys of the finishes the reader said were read in print (lexeme/finishes).
local function printBooks()
    local columns, print_books = keptColumns("print", "SELECT md5 FROM lexeme_print_book;"), {}
    for i = 1, columns and #columns[1] or 0 do print_books[columns[1][i]] = true end
    return print_books
end

--[[
The finished books, each once, as { title, authors, here, amazon, keys, also }: those marked read here
(`here`: when) and those the imported history finished (`amazon`: when), each nil when unknown. One
finished twice in the same reader has the later date, the read again. One marked unread here doesn't
count for having been finished in Amazon's. `keys` are those it has in Reading.finished, `also` the other
names it has.
]]
local function finishedBooks()
    local list, by_key, index = {}, {}, Titles.index()
    -- `id`: the key the Amazon book a converted copy was made from has in the imported history.
    local function add(key, title, authors, at, source, id, language)
        local book = by_key[key] or id and by_key[id] or index.find(title, authors, language)
        if not book then
            book = { title = title, authors = authors, language = language, also = {}, keys = {} }
            table.insert(list, book)
            index.add(book, title, authors, language)
            by_key[key] = book
        elseif title ~= book.title then
            table.insert(book.also, { title = title, authors = authors, language = language })
        end
        if id then by_key[id] = by_key[id] or book end
        book[source] = later(book[source], at)
        if source == "here" then
            book.marked = true
            table.insert(book.keys, key)
        end
        return book
    end
    local here, keys = finishedInKOReader(), {}
    for key in pairs(here) do table.insert(keys, key) end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local book = here[key]
        add(key, book.title, book.authors, book.at, "here", book.amazon_id and "kindle:" .. book.amazon_id,
            book.language)
    end
    local print_books = printBooks()
    for _, book in ipairs(importedBooks()) do
        if book.finished_at and not print_books[book.key] then
            local one = add(book.key, book.title, book.authors, book.finished_at, "amazon")
            one.on_kindle = one.on_kindle or not Finishes.isPrinted(book.key)
        end
    end
    local unread = {}
    for _, book in pairs(require("lexeme/read_mark").unread()) do
        local same = index.find(book.title, book.authors)
        if same and not same.marked then unread[same] = true end
    end
    local finished = {}
    for _, book in ipairs(list) do
        if not unread[book] then table.insert(finished, book) end
    end
    return finished
end

local kept_titles, kept_books

-- The books in KOReader's statistics, as { id, title, authors, language }, read again once there's another.
local function statisticsBooks(stamp)
    if stamp and kept_titles and kept_titles.stamp == stamp then return kept_titles.books end
    local columns = columnsOf("SELECT id, title, authors, language FROM book ORDER BY title, authors, id;")
    local books = {}
    for i = 1, columns and #columns[1] or 0 do
        books[i] = { id = tonumber(columns[1][i]), title = columns[2][i], authors = columns[3][i],
            language = columns[4][i] }
    end
    kept_titles = stamp and { stamp = stamp, books = books } or nil
    return books
end

-- The reading of the books `ids` in the statistics, by id, as { [day] = seconds } (days as Finishes has them).
local function readingOf(purpose, ids)
    local reading = {}
    if #ids == 0 then return reading end
    table.sort(ids)
    local columns = keptColumns(purpose, string.format([[
        SELECT id_book, CAST(strftime('%%s', start_time, 'unixepoch', 'localtime') AS INTEGER) / 86400,
            total(duration) FROM (%s) GROUP BY 1, 2;]], countedVisits(0, ids)))
    for i = 1, columns and #columns[1] or 0 do
        local id, day = tonumber(columns[1][i]), tonumber(columns[2][i])
        reading[id] = reading[id] or {}
        reading[id][day] = tonumber(columns[3][i]) or 0
    end
    return reading
end

-- The ids of the books opened on `days` or Finishes.SAME_TITLE_DAYS either side.
local function openedAround(days)
    local spans, ids = {}, {}
    for i, day in ipairs(days) do
        local first = os.time{ year = 1970, month = 1, day = 1 + day - Finishes.SAME_TITLE_DAYS, hour = 0 }
        local last = os.time{ year = 1970, month = 1, day = 2 + day + Finishes.SAME_TITLE_DAYS, hour = 0 } - 1
        spans[i] = string.format("start_time BETWEEN %d AND %d", first, last)
    end
    if #spans == 0 then return ids end
    local columns = keptColumns("around", string.format("SELECT DISTINCT id_book FROM page_stat_data WHERE %s;",
        table.concat(spans, " OR ")))
    for i = 1, columns and #columns[1] or 0 do ids[i] = tonumber(columns[1][i]) end
    return ids
end

--[[
Gives each finished book the day it was finished, `at` (lexeme/finishes), and makes a finish listed under a
book not read then one with that of the book it belongs to. Takes out those read in print. Returns whether a
mark of the last day still waits for its reading: KOReader writes that as the book closes.
]]
local function dateFinishes(books)
    local book_of, finished_ids = {}, {}
    for _, book in ipairs(books) do
        for _, id in ipairs(book.ids) do
            book_of[id] = book
            if book.finished then table.insert(finished_ids, id) end
        end
    end
    local by_id = readingOf("finished", finished_ids)
    local function readingIn(book)
        if #book.ids == 1 then return by_id[book.ids[1]] or {} end
        local all = {}
        for _, id in ipairs(book.ids) do
            for day, seconds in pairs(by_id[id] or {}) do all[day] = (all[day] or 0) + seconds end
        end
        return all
    end
    local today, waits, unread, days = Finishes.day(os.time()), false, {}, {}
    for _, book in ipairs(books) do
        if book.finished then
            local near
            book.at, near = Finishes.at(book.amazon, book.here, readingIn(book))
            if not near and book.here and Finishes.day(book.here) >= today - 1 then waits = true end
            if not near and book.amazon and not book.marked then
                table.insert(unread, book)
                table.insert(days, Finishes.day(book.amazon))
            end
        end
    end
    local around, others = openedAround(days), {}
    for _, id in ipairs(around) do
        if book_of[id] and not book_of[id].finished then
            for _, other in ipairs(book_of[id].ids) do table.insert(others, other) end
        end
    end
    for id, reading in pairs(readingOf("others", others)) do by_id[id] = reading end
    -- The day `book` was finished or read to, for a finish listed on `day`. One marked unread was finished
    -- all the same: its reading up to then tells.
    local function endOf(book, day)
        if book.finished and book.at then return Finishes.day(book.at) end
        return Finishes.lastDay(readingIn(book), book.unread and day or nil)
    end
    for i, listed in ipairs(unread) do
        local found, several
        for _, id in ipairs(around) do
            local read = book_of[id]
            local last = read and read ~= listed and read ~= found and endOf(read, days[i])
            if last and Finishes.same(listed, read, last - days[i]) then
                several = found ~= nil
                found = read
            end
        end
        if found and not several then
            if not found.finished and not found.unread then found.finished, found.at = true, listed.amazon end
            listed.finished, listed.at = false, nil
            -- Nothing but that finish was known of it.
            listed.gone = next(readingIn(listed)) == nil
            if listed.gone then
                for _, id in ipairs(listed.ids) do table.insert(found.ids, id) end
            end
        end
    end
    for i = #books, 1, -1 do
        local book = books[i]
        -- Read in print, as far as anyone can tell.
        if book.finished and not book.marked and (not book.on_kindle or Titles.isUntitled(book.title))
            and next(readingIn(book)) == nil then book.gone = true end
        if book.gone then table.remove(books, i) end
    end
    return waits
end

--[[
This Kindle's books, each once, as { title, authors, ids in the statistics, finished, at }: those in
KOReader's statistics, the imported Amazon history's among them, and the finished ones. A book in both
is one book, found as finishedBooks finds them. Reading in untitled books is one entry, as there's no
telling those books apart; each untitled finished book is its own. Home's Finished and the lists of
books both come from here. Also returns the finished ones by their keys in Reading.finished.
]]
local function booksHere()
    local days, here = daysCounted(), finishedInKOReader()
    local stamp = days.books and table.concat({ days.books, tostring(days.imported), tostring(days.hide),
        tostring(days.zone) }, "/")
    local kept = kept_books
    local waited = kept and kept.waits and kept.version ~= days.version
    if stamp and kept and kept.stamp == stamp and kept.here == here and not waited then
        return kept.books, kept.by_key
    end
    -- The imported history or the way reading is counted changed, or a new finish's reading came in.
    -- (Of importedStamp, not its count of all the books: another one changes nothing of these.)
    local counted_as = stamp and tostring(days.imported):gsub(":%d+:%d+$", "") .. "/" .. tostring(days.zone)
    if waited or not counted_as or kept_columns.counted_as ~= counted_as then
        kept_columns = { counted_as = counted_as }
    end
    local books, index, untitled = {}, Titles.index(), nil
    local function add(title, authors, finished, language)
        title = stringOr(title, "Untitled")
        local reading_untitled = not finished and Titles.isUntitled(title)
        local book = index.find(title, authors, language) or (reading_untitled and untitled or nil)
        if not book then
            book = { title = title, ids = {}, finished = false }
            index.add(book, title, authors, language)
            if reading_untitled then untitled = book end
            table.insert(books, book)
        end
        book.authors = book.authors or stringOr(authors, nil)
        book.language = book.language or stringOr(language, nil)
        return book
    end
    for _, row in ipairs(statisticsBooks(days.books)) do
        table.insert(add(row.title, row.authors, false, stringOr(row.language, nil)).ids, row.id)
    end
    local by_key = {}
    for _, finished in ipairs(finishedBooks()) do
        local book = add(finished.title, finished.authors, true, finished.language)
        book.finished = true
        book.marked = book.marked or finished.marked
        book.on_kindle = book.on_kindle or finished.on_kindle
        book.here, book.amazon = later(book.here, finished.here), later(book.amazon, finished.amazon)
        for _, key in ipairs(finished.keys) do by_key[key] = book end
        -- What was read under its other names is the same book's.
        for _, name in ipairs(finished.also) do
            local other = index.find(stringOr(name.title, "Untitled"), name.authors, name.language)
            if other and other ~= book and not other.finished then
                for _, id in ipairs(other.ids) do table.insert(book.ids, id) end
                other.ids, other.gone = {}, true
            end
        end
    end
    for i = #books, 1, -1 do
        if books[i].gone then table.remove(books, i) end
    end
    for _, book in pairs(require("lexeme/read_mark").unread()) do
        local same = index.find(stringOr(book.title, "Untitled"), book.authors)
        if same and not same.marked then same.unread = true end
    end
    local waits = dateFinishes(books)
    kept_books = { stamp = stamp, here = here, books = books, by_key = by_key, waits = waits, version = days.version }
    return books, by_key
end

-- When Finished Books says the book was finished that Reading.finished knows by one of `keys`: nil when
-- it has no day or isn't there.
function Streak.finishedAt(keys)
    local _, by_key = booksHere()
    for _, key in ipairs(keys) do
        if by_key[key] then return by_key[key].at end
    end
end

-- The daily goal in minutes: the Lexeme account's, else the one chosen in Settings.
function Streak.goalMinutes()
    local saved = store():readSetting("streak")
    if Api.token() and saved and saved.daily_minutes then return saved.daily_minutes end
    return G_reader_settings:readSetting("lexeme_daily_goal") or saved and saved.daily_minutes or DEFAULT_GOAL_MINUTES
end

function Streak.setGoalMinutes(minutes)
    G_reader_settings:saveSetting("lexeme_daily_goal", minutes)
    Streak.forget()
end

local cached

-- Counts afresh the next time: a book was marked read or unread, or the goal changed.
function Streak.forget()
    cached, kept_finished, kept_columns = nil, nil, {}
end

-- Streak.summary's fields, counted on this Kindle; `streak` is the days read in a row up to today.
function Streak.localSummary()
    local now = os.time()
    local stamp = table.concat({ dayKey(now, 0), lfs.attributes(statisticsPath(), "modification") or 0,
        counted and counted.version or 0, tostring(Streak.hidesShortSessions()) }, "/")
    if cached and cached.stamp == stamp and now - cached.at < 60 then return cached.summary end
    local read = readingDays()
    local total = 0
    for _, seconds in pairs(read) do total = total + seconds end
    local today = noonOf(dayKey(now, 0))
    local days = {}
    for i = DAYS - 1, 0, -1 do
        local key = os.date("%Y-%m-%d", today - i * 86400)
        table.insert(days, { day = key, seconds = read[key] or 0 })
    end
    local week = 0
    for i = #days - 6, #days do week = week + days[i].seconds end
    local year, finished, finished_this_year = os.date("%Y", now), 0, 0
    for _, book in ipairs(booksHere()) do
        if book.finished then
            finished = finished + 1
            if book.at and os.date("%Y", book.at) == year then finished_this_year = finished_this_year + 1 end
        end
    end
    local summary = {
        days = days,
        goal_minutes = Streak.goalMinutes(),
        today = days[#days].seconds,
        week = week,
        total = total,
        streak = (streakOf(days, 1)),
        finished = finished,
        finished_this_year = finished_this_year,
    }
    cached = { stamp = stamp, at = now, summary = summary }
    return summary
end

--[[
Reading by hour of the day over the last `days` days, or all time when nil: `hours[1]`
is midnight to 1 AM, in seconds; `total` and `days` are the time and the reading days in
the range. A stretch running past the hour is split between the hours, and short sessions are left
out while they're hidden, as on Home.
]]
local kept_hours = {}

function Streak.hours(days)
    local since = 0
    if days then since = noonOf(dayKey(os.time(), 0)) - (days - 1) * 86400 - 12 * 3600 end
    local read = readingDays()
    -- Kept until the days change, or the range moves on with a new day.
    local stamp = daysCounted().version .. "/" .. since
    local kept = kept_hours[days or "all"]
    if kept and kept.stamp == stamp then return kept.result end
    local result = { hours = {}, total = 0, days = 0 }
    for h = 1, 24 do result.hours[h] = 0 end
    -- Day names sort as dates: no clock lookup for each.
    local first = since > 0 and os.date("%Y-%m-%d", since + 12 * 3600) or ""
    for key, seconds in pairs(read) do
        if key >= first then
            result.total = result.total + seconds
            result.days = result.days + 1
        end
    end
    local columns = columnsOf(string.format(
        "SELECT start_time, duration FROM (%s) ORDER BY start_time;", countedVisits(since)))
    -- Within a day of 24 hours, a visit's hour comes from the day's start: only a new day asks the clock.
    local key, start, stop, regular
    for i = 1, columns and #columns[1] or 0 do
        local at, left = tonumber(columns[1][i]), tonumber(columns[2][i]) or 0
        if at then
            if not key or at < start or at >= stop then
                local t = os.date("*t", at)
                key = string.format("%04d-%02d-%02d", t.year, t.month, t.day)
                start = os.time{ year = t.year, month = t.month, day = t.day, hour = 0 }
                stop = os.time{ year = t.year, month = t.month, day = t.day + 1, hour = 0 }
                regular = stop - start == 86400
            end
            while left > 0 do
                local hour, part
                if regular and at < stop then
                    hour = math.floor((at - start) / 3600)
                    part = math.min(left, start + (hour + 1) * 3600 - at)
                else
                    local t = os.date("*t", at)
                    hour, part = t.hour, math.min(left, 3600 - t.min * 60 - t.sec)
                end
                result.hours[hour + 1] = result.hours[hour + 1] + part
                at, left = at + part, left - part
            end
        end
    end
    kept_hours[days or "all"] = { stamp = stamp, result = result }
    return result
end

-- Books ------------------------------------------------------------------------
-- Each book as { title, authors, seconds read, finished, finished_at in epoch seconds or nil }.

-- "2026-11-12T18:20:00.000Z" as epoch seconds.
local function isoTime(text)
    if type(text) ~= "string" then return nil end
    local y, mo, d, h, mi, s = text:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
    if not y then return nil end
    return os.time{ year = y, month = mo, day = d, hour = h, min = mi, sec = s } + utcOffsetMinutes() * 60
end

-- Lexeme's books, kept for when they can't be fetched. Nil when Lexeme didn't answer.
function Streak.fetchBooks()
    local ok, body = Api.get("/api/v1/books")
    if not ok or type(body) ~= "table" or type(body.books) ~= "table" then return nil end
    local books = {}
    for _, book in ipairs(body.books) do
        table.insert(books, {
            title = stringOr(book.title, "Untitled"),
            authors = stringOr(book.authors, nil),
            seconds = tonumber(book.seconds_read) or 0,
            finished = book.status == "finished",
            finished_at = isoTime(book.finished_at),
        })
    end
    local settings = store()
    settings:saveSetting("books", books)
    settings:flush()
    return books
end

-- What `fetchBooks` last got, or nil.
function Streak.keptBooks()
    return store():readSetting("books")
end

-- This Kindle's books, with the time read in each.
function Streak.localBooks()
    local seconds = {}
    local columns = columnsOf(string.format("SELECT id_book, total(duration) FROM (%s) GROUP BY id_book;",
        countedVisits(0)))
    for i = 1, columns and #columns[1] or 0 do seconds[tonumber(columns[1][i])] = tonumber(columns[2][i]) end
    local list = {}
    for _, book in ipairs(booksHere()) do
        local read = 0
        for _, id in ipairs(book.ids) do read = read + (seconds[id] or 0) end
        table.insert(list, { title = book.title, authors = book.authors, seconds = read, finished = book.finished,
            finished_at = book.at })
    end
    return list
end

return Streak
