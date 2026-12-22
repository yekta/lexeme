-- Marking books read and unread, and what Home counts of it: run with
-- `lua spec/finished_books_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local Kindle = require("standin")
local check, settings = Kindle.check, Kindle.settings

-- Books finished in the imported Amazon history, and the days read on this Kindle.
local imported, account_goal = {}, nil
Kindle.stub("lexeme/amazon_history", { books = function() return imported end })
Kindle.stub("luasettings", { open = function()
    return { readSetting = function() return account_goal and { daily_minutes = account_goal } end }
end })
Kindle.stub("lexeme/api", { token = function() return settings.lexeme_token end })
-- KOReader's statistics: the books it knows, as { title, authors, seconds read, { [day] = seconds },
-- language }, the days as "2026-01-31".
-- `changes` counts the times they changed, `visits` the page visits as KOReader numbers them.
local statistics, asked, changes, visits = {}, 0, 0, 0
-- The keys of the finishes the reader said were read in print; nil while there's no table of them.
local in_print
local function noon(day)
    local y, m, d = day:match("(%d+)-(%d+)-(%d+)")
    return os.time{ year = y, month = m, day = d, hour = 12 }
end
-- The books `ids` by day, as streak.lua asks for them.
local function byDay(ids)
    local rows = { {}, {}, {} }
    for id in ids:gmatch("%d+") do
        for day, seconds in pairs(statistics[tonumber(id)][4] or {}) do
            table.insert(rows[1], tonumber(id))
            table.insert(rows[2], math.floor(noon(day) / 86400))
            table.insert(rows[3], seconds)
        end
    end
    return rows
end
-- The books read in the spans of time `sql` asks for.
local function openedIn(sql)
    local ids = {}
    for id, book in ipairs(statistics) do
        for day in pairs(book[4] or {}) do
            for first, last in sql:gmatch("BETWEEN (%d+) AND (%d+)") do
                if noon(day) >= tonumber(first) and noon(day) <= tonumber(last) then ids[id] = true end
            end
        end
    end
    local list = {}
    for id in pairs(ids) do table.insert(list, id) end
    table.sort(list)
    return { list }
end
local function column(f)
    local values = {}
    for i, book in ipairs(statistics) do values[i] = f(i, book) end
    return values
end
Kindle.stub("lua-ljsqlite3/init", { open = function()
    return { close = function() end, exec = function(_, sql)
        if sql:find("lexeme_amazon", 1, true) then error("no such table") end
        if sql:find("lexeme_print_book", 1, true) then
            if not in_print then error("no such table") end
            return { in_print }
        end
        if sql:find("^SELECT id, title, authors") then
            return { column(function(i) return i end), column(function(_, b) return b[1] end),
                column(function(_, b) return b[2] end), column(function(_, b) return b[5] end) }
        elseif sql:find("^SELECT id_book, total") then
            return { column(function(i) return i end), column(function(_, b) return b[3] end) }
        elseif sql:find("strftime", 1, true) then
            asked = asked + 1
            return byDay(sql:match("id_book IN %((.-)%)"))
        elseif sql:find("DISTINCT id_book", 1, true) then
            return openedIn(sql)
        elseif sql:find("FROM book;", 1, true) then
            return { { #statistics }, { changes } }
        elseif sql:find("max(rowid), 0) FROM page_stat_data", 1, true) and sql:find("^SELECT coalesce") then
            return { { visits } }
        elseif sql:find("^SELECT date") then
            return nil
        end
        return { { 0 }, { 0 }, { 0 }, { 0 } }
    end }
end })
-- reading.lua only has to load.
for _, name in ipairs({ "locations", "headwords" }) do Kindle.stub("lexeme/" .. name, {}) end
Kindle.stub("ffi/sha2", { md5 = function() return function() return ("0"):rep(32) end end })

local Books = require("lexeme/books")
local BookList = require("ui/widget/booklist")
local ReadMark = require("lexeme/read_mark")
local Reading = require("lexeme/reading")
local Streak = require("lexeme/streak")

local TODAY, YEAR = os.date("%Y-%m-%d"), os.date("%Y")
local LONG_AGO = os.time{ year = 2020, month = 3, day = 1, hour = 12 }

local function listed(path)
    for _, book in ipairs(Books.lastScan()) do
        if book.path == path then return book end
    end
end
local function finished()
    local summary = Streak.localSummary()
    return summary.finished .. " (" .. summary.finished_this_year .. " this year)"
end
local function start(...)
    Kindle.reset()
    settings.lexeme_marked_unread = nil
    imported = {}
    for _, book in ipairs({ ... }) do Kindle.addBook(table.unpack(book)) end -- luacheck: ignore
    Books.scan()
    Streak.forget()
end

-- The books KOReader's statistics have, and Home counting from them.
local function written()
    changes = changes + 1
    Kindle.files["/settings/statistics.sqlite3"] = { mode = "file", modification = changes, size = 1 }
end
local function read(books)
    statistics = books
    written()
    Streak.forget()
end
local function dayOf(title)
    for _, book in ipairs(Streak.localBooks()) do
        if book.title == title then
            if not book.finished then return "unfinished" end
            return book.finished_at and os.date("%Y-%m-%d", book.finished_at) or "no day"
        end
    end
    return "not there"
end
local HOUR = 3600

-- Counting -------------------------------------------------------------------------------
start(
    { "/books/a.epub", "Alpha", { percent_finished = 0.9, summary = { status = "complete", modified = "2024-05-01" } },
        LONG_AGO },
    { "/books/b.epub", "Beta", { summary = { status = "complete", modified = YEAR .. "-01-02" } } },
    { "/books/c.epub", "Gamma", { summary = { status = "complete" } } },
    { "/books/d.epub", "Delta", { percent_finished = 1, summary = { status = "reading" } }, LONG_AGO },
    { "/books/e.epub", "Epsilon", { percent_finished = 1 } },
    { "/books/f.epub", "Zeta" })
read({ { "Alpha", "Ann Example", HOUR, { ["2024-04-30"] = HOUR } },
    { "Beta", "Ann Example", HOUR, { [YEAR .. "-01-02"] = HOUR } } })
check("books marked read outside the history count, the last page alone doesn't", finished(), "3 (1 this year)")
local dated = {}
for _, book in ipairs(Streak.localBooks()) do
    if book.finished then dated[book.title] = book.finished_at and os.date("%Y-%m-%d", book.finished_at) or "none" end
end
check("in Finished Books with the day marked", dated.Alpha, "2024-05-01")
check("outside the history too", dated.Beta, YEAR .. "-01-02")
check("one with no day has none", dated.Gamma, "none")
check("their settings are read once", Kindle.opened["/books/b.epub"], 1)
Books.scan()
Streak.forget()
Streak.localSummary()
check("not again at the next scan", Kindle.opened["/books/b.epub"], 1)

start(
    { "/books/a.epub", "Alpha", { summary = { status = "complete", modified = "2024-05-01" } }, LONG_AGO },
    { "/books/b.epub", "Beta: A Story", { summary = { status = "complete", modified = "2024-05-01" } } },
    { "/books/Converted/b.epub", "Beta", { summary = { status = "complete" } } })
Kindle.files["/books/Converted"] = { mode = "directory" }
imported = { { key = "x", title = "Beta", authors = "Ann Example", finished_at = os.time() },
    { key = "y", title = "Omega", finished_at = LONG_AGO } }
Books.scan()
Streak.forget()
read({ { "Beta", "Ann Example", HOUR, { ["2024-05-01"] = HOUR, [TODAY] = HOUR } } })
check("a book in several places counts once, at Amazon's date", finished(), "3 (1 this year)")

start({ "/books/a.epub", "Alpha" })
Kindle.amazon["/books/a.epub"] = { percent = 0.98, read = true }
Books.scan()
Streak.forget()
check("one the Kindle's own reader has as read counts, as the Library shows it", finished(), "1 (0 this year)")

-- A converted copy's title and Amazon's differ, and only the plain title KOReader's statistics have ties them.
start({ "/books/a.epub", "Alpha (Classics - Example", { percent_finished = 0.9,
    summary = { status = "complete", modified = "2024-05-01" } }, LONG_AGO })
imported = { { key = "x", title = "Alpha: On Beginnings", authors = "Ann Example", finished_at = LONG_AGO } }
read({ { "Alpha", "Ann Example", 60 }, { "Beta", "Ann Example", 30 }, { "Alpha: On Beginnings", nil, 5 } })
local function finishedList()
    local n = 0
    for _, book in ipairs(Streak.localBooks()) do if book.finished then n = n + 1 end end
    return n
end
check("Home counts one book known by two titles once", finished(), "1 (0 this year)")
check("as Finished Books lists it", finishedList(), 1)
local alpha = Streak.localBooks()[1]
check("with the time read under each", alpha.title .. " " .. alpha.seconds, "Alpha 65")
statistics = { { "Alpha", "Ann Example", 60 }, { "Beta", "Ann Example", 30 },
    { "Alpha: On Beginnings", "Ann Example", 5 }, { "Gamma", "Bo Example", 7 } }
written()
check("a book read since is there", #Streak.localBooks(), 3)
statistics = {}

-- A converted copy whose title shares only its start with Amazon's: the Amazon id it keeps ties them.
start({ "/books/copy1.epub", "Alpha (Classics)", { lexeme_amazon_import = { cde_key = "B000000001" },
    summary = { status = "complete", modified = "2024-05-01" } } },
    { "/books/copy2.epub", "Beta (Classics)", { identifiers = "urn:asin:B000000002",
        summary = { status = "complete", modified = "2024-05-02" } }, LONG_AGO },
    { "/books/copy3.epub", "Gamma (Classics)", { summary = { status = "complete", modified = "2024-05-03" } } })
imported = { { key = "kindle:B000000001", title = "Alpha: On Beginnings", finished_at = os.time() },
    { key = "kindle:B000000002", title = "Beta: On Seconds", finished_at = os.time() },
    { key = "kindle:B000000003", title = "Gamma: On Thirds", finished_at = os.time() } }
Books.scan()
read({ { "Alpha (Classics)", "Ann Example", 60, { [TODAY] = 60 } }, { "Alpha: On Beginnings", "Ann Example", 5 },
    { "Delta", "Ann Example", 7 }, { "Beta: On Seconds", nil, 9, { [TODAY] = 9 } } })
check("a converted copy and its Amazon book are one by the id, at Amazon's date", finished(), "4 (2 this year)")
check("as Finished Books lists them", finishedList(), 4)
local times = {}
for _, book in ipairs(Streak.localBooks()) do table.insert(times, book.title .. " " .. (book.seconds or 0)) end
table.sort(times)
check("with the time read under both names in one", table.concat(times, ", "),
    "Alpha (Classics) 65, Beta (Classics) 9, Delta 7, Gamma (Classics) 0, Gamma: On Thirds 0")
statistics = {}

-- The day a book was finished --------------------------------------------------------------
local function markedOn(day) return { summary = { status = "complete", modified = day } } end
start(
    { "/books/a.epub", "Alpha", markedOn("2026-03-20") }, { "/books/b.epub", "Beta", markedOn("2026-03-20") },
    { "/books/c.epub", "Gamma", markedOn("2026-03-20") }, { "/books/d.epub", "Delta", markedOn("2026-03-20") },
    { "/books/e.epub", "Epsilon", markedOn("2026-03-20") }, { "/books/f.epub", "Zeta", markedOn("2026-03-20") },
    { "/books/g.epub", "Eta", { summary = { status = "complete" } } })
read({
    { "Alpha", "Ann Example", HOUR, { ["2026-03-06"] = HOUR } },
    { "Beta", "Ann Example", HOUR, { ["2019-05-04"] = HOUR, ["2019-05-06"] = 200, ["2026-08-01"] = HOUR } },
    { "Gamma", "Ann Example", HOUR, { ["2019-05-04"] = 200 } },
    { "Delta", "Ann Example", HOUR, { ["2026-03-21"] = 200 } },
    { "Epsilon", "Ann Example", HOUR, { ["2026-05-01"] = HOUR } },
    { "Eta", "Ann Example", HOUR, { ["2021-02-01"] = HOUR, ["2021-02-03"] = HOUR } } })
check("a book read in the two weeks before its mark is finished on the mark's day", dayOf("Alpha"), "2026-03-20")
check("one read long before it, on the last day it was read then", dayOf("Beta"), "2019-05-06")
check("a look inside long before doesn't say when", dayOf("Gamma"), "no day")
check("nor does reading begun after the mark", dayOf("Epsilon"), "no day")
check("the day after is the same day in another time zone", dayOf("Delta"), "2026-03-20")
check("one never read here has no day", dayOf("Zeta"), "no day")
check("one marked with no day has the last it was read", dayOf("Eta"), "2021-02-03")
check("all of them count", (finished():match("^%d+")), "7")
check("About this book says the same", os.date("%Y-%m-%d", Streak.finishedAt({ "no key", "/books/b.epub" })),
    "2019-05-06")
check("and none where there's none", Streak.finishedAt({ "/books/f.epub" }) == nil)
local before = asked
table.insert(statistics, { "Theta", "Ann Example", HOUR, { [TODAY] = HOUR } })
written()
check("a book begun since is there", dayOf("Theta"), "unfinished")
check("and the finished ones' reading isn't looked through again", asked, before)

-- A mark made as the book closes, before KOReader has written its reading.
start({ "/books/a.epub", "Alpha", markedOn(TODAY) })
read({ { "Alpha", "Ann Example", 0 } })
check("a book just marked has no day yet", finished(), "1 (0 this year)")
statistics[1][4] = { [TODAY] = HOUR }
visits = 5
written()
check("and today once its reading is written", finished(), "1 (1 this year)")
visits = 0

-- One finish under two names ----------------------------------------------------------------
local function listedAs(...)
    imported = {}
    for i, book in ipairs({ ... }) do
        imported[i] = { key = "kindle:" .. i, title = book[1], authors = book[2], finished_at = noon(book[3]) }
    end
end
local OLGA, OLGA_TR = "Olga au pays des lunes (French Edition)", "Olga Aylar Ülkesinde (Turkish Edition)"
start({ "/books/olga.epub", OLGA, markedOn("2026-06-05"), nil, "Bo Example" })
local olga = { OLGA, "Bo Example", HOUR, { ["2026-06-01"] = HOUR, ["2026-06-05"] = HOUR, ["2026-07-01"] = 200 } }
listedAs({ OLGA_TR, "Bo Example", "2026-06-05" })
read({ olga, { OLGA_TR, "Bo Example", 0 } })
check("a book in two languages is two books, finished on one day or not", finishedList(), 2)
check("each with its own day", dayOf(OLGA) .. ", " .. dayOf(OLGA_TR), "2026-06-05, no day")
read({ olga, { OLGA_TR, "Bo Example", HOUR, { ["2018-02-09"] = HOUR } } })
check("read years before, the other was finished then", dayOf(OLGA) .. ", " .. dayOf(OLGA_TR), "2026-06-05, 2018-02-09")

-- A finish listed under another name of the book, its author after the title.
start({ "/books/olga.epub", "Olga au pays des lunes", markedOn("2026-06-05"), nil, "Bo Example" })
listedAs({ "Olga au pays des lunes By Example Bo", nil, "2026-06-05" })
read({ { "Olga au pays des lunes", "Bo Example", HOUR, olga[4] },
    { "Olga au pays des lunes By Example Bo", nil, 0 } })
check("a copy in the same language not read itself is the same finish", finishedList(), 1)
settings.lexeme_marked_unread = { ["/books/olga.epub"] = { title = "Olga au pays des lunes", authors = "Bo Example" } }
Kindle.sidecars["/books/olga.epub"].summary.status = "reading"
Kindle.writeSidecar("/books/olga.epub", Kindle.sidecars["/books/olga.epub"])
require("ui/widget/booklist").resetBookInfoCache("/books/olga.epub")
Books.scan()
Streak.forget()
check("marked unread, the book isn't finished by its other copy", finishedList(), 0)

-- Only books read on a Kindle count. Amazon's list has printed ones too, under their ISBN.
local function printed(title, day, key)
    return { key = key or "kindle:123456789X", title = title, authors = "Ann Example", finished_at = noon(day) }
end
start()
imported = { printed("Alpha", "2026-03-20"), printed("Beta", "2026-03-20", "kindle:B00EXAMPLE") }
read({ { "Alpha", "Ann Example", 0 }, { "Beta", "Ann Example", 0 } })
check("a book read in print doesn't count", dayOf("Alpha"), "not there")
check("one on the Kindle does, read here or not", dayOf("Beta"), "no day")
read({ { "Alpha", "Ann Example", HOUR, { ["2026-03-19"] = HOUR } } })
imported = { printed("Alpha", "2026-03-20") }
Streak.forget()
check("the printed edition's mark is the Kindle copy's, once that was read", dayOf("Alpha"), "2026-03-20")
imported = { printed("Untitled book", "2026-03-20", "kindle:B00EXAMPLE") }
imported[1].authors = nil
read({ { "Untitled book", nil, 0 } })
check("nor does a mark on a book with no title and no reading", finishedList(), 0)
start({ "/books/a.epub", "Alpha", markedOn("2026-03-20") })
imported = { printed("Alpha", "2026-03-20") }
read({ { "Alpha", "Ann Example", 0 } })
check("a book on this Kindle marked read counts, with no reading of it", dayOf("Alpha"), "no day")

start()
imported = { printed("Alpha", "2026-03-20", "kindle:B00EXAMPLE"), printed("Beta", "2026-03-20", "kindle:B00EXAMPL2") }
in_print = { "kindle:B00EXAMPLE" }
read({ { "Alpha", "Ann Example", 300, { ["2026-03-20"] = 300 } },
    { "Beta", "Ann Example", 300, { ["2026-03-20"] = 300 } } })
check("a finish the reader said was in print never counts", dayOf("Alpha") .. ", " .. dayOf("Beta"),
    "unfinished, 2026-03-20")
in_print = nil

-- One title in two languages: told apart by the edition, or by the language kept with each.
start()
listedAs({ "Umbra (French Edition)", "Bo Example", "2026-06-05" })
read({ { "Umbra", "Bo Example", HOUR, { ["2026-06-05"] = HOUR }, "en" } })
check("an edition in another language than the book's is another book",
    dayOf("Umbra") .. ", " .. dayOf("Umbra (French Edition)"), "unfinished, no day")
read({ { "Umbra", "Bo Example", HOUR, { ["2026-06-05"] = HOUR } } })
check("so is one while the book's language isn't known", dayOf("Umbra"), "unfinished")
read({ { "Umbra", "Bo Example", HOUR, { ["2026-06-05"] = HOUR }, "fr-FR" } })
check("in the same language it's the book", finishedList() .. " " .. dayOf("Umbra"), "1 2026-06-05")
read({ { "Umbra", "Bo Example", HOUR, { ["2026-06-05"] = HOUR }, "fr" },
    { "Umbra", "Bo Example", HOUR, { ["2020-03-02"] = HOUR }, "tr" } })
local umbras = 0
for _, book in ipairs(Streak.localBooks()) do if book.title:find("^Umbra") then umbras = umbras + 1 end end
check("the same title kept in two languages is two books", umbras, 2)

start()
listedAs({ "Harbours: A Guide for Sailors", nil, "2026-01-31" },
    { "1950 By Example Ann Sample Cy", nil, "2026-02-10" },
    { "Lights: Part One", nil, "2026-03-10" })
read({ { "Harbours: A Primer (2008) (Ann Example)", nil, HOUR, { ["2026-02-01"] = HOUR } },
    { "1950", "Example, Ann", HOUR, { ["2026-02-10"] = HOUR } },
    { "Lights: Part Two", nil, HOUR, { ["2026-03-10"] = HOUR } } })
check("a listed title with another subtitle is the book read that day",
    dayOf("Harbours: A Primer (2008) (Ann Example)"), "2026-01-31")
check("so is one with the author after it", dayOf("1950"), "2026-02-10")
check("two volumes are two books", dayOf("Lights: Part Two") .. ", " .. dayOf("Lights: Part One"),
    "unfinished, no day")
listedAs({ "Harbours: Or, a Guide", "Example, Ann", "2026-02-01" })
read({ { "Harbours (Sample Press)", "Unknown", HOUR, { ["2026-02-01"] = HOUR } } })
check("an unknown author is no author", finishedList() .. " " .. dayOf("Harbours (Sample Press)"), "1 2026-02-01")
statistics = {}

-- Marking --------------------------------------------------------------------------------
start({ "/books/new.epub", "Alpha" })
check("a book never opened is new", listed("/books/new.epub").status, "new")
check("nothing finished yet", finished(), "0 (0 this year)")
ReadMark.set(listed("/books/new.epub"), true)
check("marked read, it's read at once", listed("/books/new.epub").status, "complete")
check("on the day it was marked", Kindle.sidecars["/books/new.epub"].summary.modified, TODAY)
check("and counted at once, in no year as it wasn't read here", finished(), "1 (0 this year)")
ReadMark.set(listed("/books/new.epub"), false)
check("marked unread, it's new again", listed("/books/new.epub").status, "new")
check("and counts no more", finished(), "0 (0 this year)")
Books.scan()
check("still new at the next scan", listed("/books/new.epub").status, "new")

start({ "/books/a.epub", "Alpha", { percent_finished = 0.4, summary = { status = "reading",
    modified = "2024-05-01" } }, LONG_AGO })
ReadMark.set(listed("/books/a.epub"), true)
check("a book opened weeks ago is finished the day it's marked, not then",
    Kindle.sidecars["/books/a.epub"].summary.modified, TODAY)
ReadMark.set(listed("/books/a.epub"), false)
check("unread, it's back in progress", listed("/books/a.epub").status, "reading")
check("where it was", listed("/books/a.epub").percent, 0.4)

start({ "/books/a.epub", "Alpha", { percent_finished = 0.4, summary = { status = "abandoned" } }, LONG_AGO })
ReadMark.set(listed("/books/a.epub"), true)
ReadMark.set(listed("/books/a.epub"), false)
check("a book on hold goes back to on hold", listed("/books/a.epub").status, "abandoned")

start({ "/books/a.epub", "Alpha" }, { "/books/b.epub", "Beta" })
Kindle.amazon["/books/a.epub"] = { percent = 0.35, read = false }
Kindle.amazon["/books/b.epub"] = { percent = 0.99, read = true }
Books.scan()
ReadMark.set(listed("/books/a.epub"), true)
ReadMark.set(listed("/books/a.epub"), false)
check("a book read in Amazon's reader is in progress again", listed("/books/a.epub").status, "reading")
check("with the percentage it had there", listed("/books/a.epub").percent, 0.35)
ReadMark.set(listed("/books/b.epub"), false)
check("one marked read there can be marked unread here", listed("/books/b.epub").status, "reading")
check("with its percentage", listed("/books/b.epub").percent, 0.99)

start({ "/books/a.epub", "Alpha", { percent_finished = 0.97 } })
imported = { { key = "x", title = "Alpha", authors = "Ann Example", finished_at = LONG_AGO } }
Streak.forget()
check("a book Amazon's history finished counts", finished(), "1 (0 this year)")
ReadMark.set(listed("/books/a.epub"), false)
check("not once it's marked unread", finished(), "0 (0 this year)")
ReadMark.set(listed("/books/a.epub"), true)
check("and again marked read", finished(), "1 (0 this year)")
ReadMark.set(listed("/books/a.epub"), false)
ReadMark.forget("/books/a.epub")
check("nothing is kept of a deleted book", settings.lexeme_marked_unread == nil)

-- From the end of the open book: its settings are the reader's, saved as it closes.
start({ "/books/a.epub", "Alpha", { percent_finished = 1, partial_md5_checksum = "k",
    summary = { status = "reading", modified = "2024-05-01" } }, LONG_AGO })
local open_settings = require("docsettings"):open("/books/a.epub")
BookList.getBookInfo("/books/a.epub")
local function finishedForLexeme()
    open_settings:flush()
    return (Reading.books())[1].status
end
check("Lexeme still takes the last page as finished", finishedForLexeme(), "finished")
ReadMark.set(Books.forPath("/books/a.epub"), true, open_settings)
check("the open book's settings are marked", open_settings:readSetting("summary").status, "complete")
check("and dated", open_settings:readSetting("summary").modified, TODAY)
check("the library shows it read", listed("/books/a.epub").status, "complete")
ReadMark.set(Books.forPath("/books/a.epub"), false, open_settings)
check("a book marked unread isn't finished at 100% either", finishedForLexeme(), "reading")
check("nor here", finished(), "0 (0 this year)")

-- The daily goal -------------------------------------------------------------------------
check("the goal is 15 minutes until one is chosen", Streak.localSummary().goal_minutes, 15)
Streak.setGoalMinutes(30)
check("then the one chosen, at once", Streak.localSummary().goal_minutes, 30)
settings.lexeme_token, account_goal = "token", 45
Streak.forget()
check("a Lexeme account's goal wins", Streak.localSummary().goal_minutes, 45)
settings.lexeme_token = nil
Streak.forget()
check("until it's disconnected", Streak.localSummary().goal_minutes, 30)

Kindle.finish()
