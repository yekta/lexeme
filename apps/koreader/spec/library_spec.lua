-- The Library's order, filters, place and scans: run with `lua spec/library_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local Kindle = require("standin")
local check, settings = Kindle.check, Kindle.settings

for _, name in ipairs({ "cover_marks", "draw", "library_sheets", "menu", "quick", "scrollbar", "status", "study" }) do
    Kindle.stub("lexeme/" .. name, Kindle.anything())
end
package.loaded["lexeme/scrollbar"].extend = function() end
Kindle.stub("lexeme/view", Kindle.class({ init = function() end, refresh = function() end }))
Kindle.stub("lexeme/sync", { isConnected = function() return false end })
Kindle.stub("lexeme/delivery", { pending = {} })
Kindle.stub("lexeme/streak", { forget = function() end })
local Books = require("lexeme/books")
local Shell = require("lexeme/shell")

local function titles(list)
    local names = {}
    for i, book in ipairs(list) do names[i] = book.title end
    return table.concat(names, ", ")
end
local function library(...)
    Kindle.reset()
    for _, title in ipairs({ ... }) do
        Kindle.addBook("/books/" .. title .. ".epub", title, nil, nil, "Ann " .. title)
    end
    Books.scan()
end

-- Order ----------------------------------------------------------------------------------
library("Zola", "École", "Eco", "Çalıkuşu", "Istanbul", "İstanbul", "Öteki", "Persuasion", "The Iris", "iris", "Ilık",
    "Čapek", "Cz")
local sorted = "Çalıkuşu, Čapek, Cz, Eco, École, Ilık, iris, Istanbul, İstanbul, Öteki, Persuasion, The Iris, Zola"
check("titles with accents sort beside their plain letters, The as written",
    titles(Books.query(Books.lastScan(), nil, "title")), sorted)
check("authors too", titles(Books.query(Books.lastScan(), nil, "author")), sorted:gsub("The Iris, ", "")
    :gsub("iris, ", "iris, The Iris, "))
check("and books of the same time, newest first", titles(Books.query(Books.lastScan(), nil, "recent", true)), sorted)

-- Filters and the place ------------------------------------------------------------------
library("A", "B", "C")
Kindle.meta["/books/A.epub"].language, Kindle.meta["/books/B.epub"].language = "fr", "en"
settings.lexeme_tab, settings.lexeme_library_page = "library", 7
local shell = Shell:new{}
check("the Library opens where it was left", shell.page, 7)
shell:toggleFilter("language", "fr")
check("a filtered list starts at its top", shell.page, 1)
shell.page = 3
shell:keepPage()
check("paging through it leaves the whole library's place alone", settings.lexeme_library_page, 7)
shell = Shell:new{}
check("after a book the filter is still on", shell.filters.language.fr)
check("at the same place", shell.page, 3)
shell:toggleFilter("language", "fr")
check("turned off, the whole library is where it was", shell.page, 7)
shell:toggleFilter("status", "unread")
shell:clearFilters()
check("cleared too", shell.page, 7)
check("and nothing is kept", Shell:new{}:hasFilters(), false)
shell.search_results, shell.page = true, 2
shell:keepPage()
check("a search's results keep no place", settings.lexeme_library_page, 7)

-- Scans ----------------------------------------------------------------------------------
library("A", "B", "C")
shell = Shell:new{}
check("back from a book, the last scan shows", titles(Books.query(shell.all, nil, "title")), "A, B, C")
-- The scan that follows works in slices: it has seen the books when one is deleted.
local scanInSteps = Books.scanInSteps
function Books.scanInSteps()
    local step, list = scanInSteps(), nil
    return function(seconds)
        if not seconds then return step() end
        if not list then list = step() return nil end
        return list
    end
end
Kindle.runTasks()
check("the scan is half way", #Kindle.tasks, 1)
local remove = os.remove
os.remove = function(path) Kindle.files[path] = nil end -- luacheck: ignore
shell:deleteBook(Books.forPath("/books/B.epub"))
os.remove = remove -- luacheck: ignore
Kindle.runTasks(true)
check("a deleted book stays gone when a scan was under way", titles(Books.query(shell.all, nil, "title")), "A, C")
shell:reload(true)
Kindle.runTasks()
shell:toggleRead(Books.forPath("/books/A.epub"))
Kindle.runTasks(true)
check("a book marked read stays read", shell.all[1].status, "complete")

-- The list's rows -------------------------------------------------------------------------
library("A")
local D = require("lexeme/draw")
local title_width, dots_x
D.s = function(n) return n end
D.wrap = function(_, title, width) title_width = width return { title } end
D.icon = function(_, name, x) if name == "ellipsis-vertical" then dots_x = x end end
shell = Shell:new{}
shell.books = Books.lastScan()
for _, name in ipairs({ "paintCover", "paintBadge", "hit", "pressable" }) do shell[name] = function() end end
shell:paintList({}, 0, 0, 1236, 0)
check("a long title is cut before the row's dots", 225 + title_width < dots_x)

Kindle.finish()
