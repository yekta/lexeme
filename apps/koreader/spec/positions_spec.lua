-- Continuing a book where it was read last, on whichever device: run with
-- `lua spec/positions_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local Kindle = require("standin")
local check, settings = Kindle.check, Kindle.settings
settings.device_id = "this-kindle"

local stores = {}
Kindle.stub("luasettings", { open = function(_, path)
    stores[path] = stores[path] or {}
    local data = stores[path]
    return {
        readSetting = function(_, k) return data[k] end,
        saveSetting = function(_, k, v) data[k] = v end,
        flush = function() end,
        purge = function() stores[path] = nil end,
    }
end })
local device = require("device")
Kindle.stub("ffi/sha2", { md5 = function() return function(text) return not text and ("0"):rep(32) or nil end end })
Kindle.stub("ui/event", { new = function(_, name, value) return { name = name, value = value } end })
Kindle.stub("apps/reader/readerui", {})
Kindle.stub("lexeme/amazon_history", { books = function() return {} end })
Kindle.stub("lexeme/backstack", {
    page = function(_, xp) return tonumber(xp:match("%d+")) end,
    label = function(_, xp) return "loc " .. xp:match("%d+") end,
    jump = function(_, go) go() end,
})
local asked
Kindle.stub("lexeme/dialog", { new = function(_, o) asked = o; return o end })
local marked = {}
Kindle.stub("lexeme/read_mark", {
    unread = function() return {} end,
    set = function(book, read) marked[book.path] = read end,
})
local clock = 0
os.time = function() return clock end -- luacheck: ignore

local Positions = require("lexeme/positions")
local Reading = require("lexeme/reading")

local KEY = "md5 of /books/a.epub"
local function iso(seconds) return os.date("!%Y-%m-%dT%H:%M:%S.000Z", seconds) end
local function elsewhere(o)
    return { book_key = o.key or KEY, position = o.position or "/p40", progress = o.progress or 0.4,
        device = "iPhone", device_id = o.device_id or "phone", read_at = iso(o.read_at) }
end

-- The book open at `place`, its settings as they were left.
local function open(place, saved)
    local ui = { document = { file = "/books/a.epub" }, rolling = {}, place = place }
    ui.doc_settings = {
        readSetting = function(_, k) return saved[k] end,
        saveSetting = function(_, k, v) saved[k] = v end,
    }
    ui.document.isXPointerInDocument = function(_, xp) return xp:match("^/p%d+$") ~= nil end
    ui.document.getPageCount = function() return 100 end
    ui.rolling.getLastProgress = function() return ui.place end
    ui.getCurrentPage = function() return tonumber(ui.place:match("%d+")) end
    ui.handleEvent = function(_, event)
        ui.place = event.name == "GotoPercent" and string.format("/p%d", event.value) or event.value
        Positions.onPageUpdate(ui)
    end
    asked = nil
    Positions.start(ui)
    return ui
end
local function turnTo(ui, place, at)
    clock, ui.place = at, place
    Positions.onPageUpdate(ui)
end
local function reset()
    Kindle.reset()
    stores, marked, clock, device.screen_saver_mode = {}, {}, 10000, false
end

reset()
local saved = { last_xpointer = "/p10", lexeme_read_at = 1000 }
local ui = open("/p10", saved)
Positions.record(ui)
check("opening a book isn't reading it", saved.lexeme_read_at, 1000)
turnTo(ui, "/p11", 2000)
clock = 2600
Positions.record(ui)
check("a book is read when its page turned, not when it's saved", saved.lexeme_read_at, 2000)

reset()
saved = {}
open("/p1", saved)
check("a book never read has no reading to send", saved.lexeme_read_at, 0)

reset()
Positions.adopt{ elsewhere{ read_at = 2000 } }
saved = { last_xpointer = "/p10", lexeme_read_at = 1000 }
ui = open("/p10", saved)
check("a place read later on another device is offered", asked and asked.ok_text, "Go to loc 40")
asked.on_ok()
check("accepting goes there", ui.place, "/p40")
Positions.record(ui)
check("and stays the other device's reading", saved.lexeme_read_at, 2000)
open("/p40", saved)
check("it's offered once", asked == nil)

reset()
Positions.adopt{ elsewhere{ read_at = 500 } }
open("/p10", { last_xpointer = "/p10", lexeme_read_at = 1000 })
check("a place read earlier isn't offered", asked == nil)

reset()
Positions.adopt{ elsewhere{ read_at = 2000, device_id = "this-kindle" } }
open("/p10", { last_xpointer = "/p10", lexeme_read_at = 1000 })
check("nor one this Kindle sent", asked == nil)

reset()
Positions.adopt{ elsewhere{ read_at = 2000, position = "/p10" } }
open("/p10", { last_xpointer = "/p10", lexeme_read_at = 1000 })
check("nor the page the book is on", asked == nil)

reset()
Positions.adopt{ elsewhere{ read_at = 2000, position = "epubcfi(/6/4)" } }
ui = open("/p10", { last_xpointer = "/p10", lexeme_read_at = 1000 })
check("a place this book doesn't have is found by percentage", asked and asked.ok_text, "Go to 40%")
asked.on_ok()
check("and gone to by it", ui.place, "/p40")

reset()
saved = { last_xpointer = "/p10", lexeme_read_at = 1000 }
ui = open("/p10", saved)
Positions.afterWake(ui)
turnTo(ui, "/p11", 3000)
Positions.record(ui)
device.screen_saver_mode = true
Positions.adopt{ elsewhere{ read_at = 2000 } }
Positions.offer(ui)
check("nothing is asked over the lock screen", asked == nil)
device.screen_saver_mode = false
Positions.offer(ui)
check("a page turned after waking doesn't hide what was read elsewhere meanwhile", asked ~= nil)
asked.on_ok()
check("and going there counts after that page", saved.lexeme_read_at, 3001)

reset()
Kindle.addBook("/books/a.epub", "A", { last_xpointer = "/p10", percent_finished = 0.1, lexeme_read_at = 1000 }, 1500)
local books, _, _, _, _, positions = Reading.books()
check("a book's own place is sent as read when its page turned", positions[1].read_at, 1000000)
check("with its progress", books[1].progress, 0.1)
Positions.adopt{ elsewhere{ read_at = 2000 } }
books, _, _, _, _, positions = Reading.books()
check("a book read further elsewhere keeps that progress", books[1].progress, 0.4)
check("and when it was read", books[1].last_read_at, 2000000)
check("but sends its own place", positions[1].position, "/p10")

Positions.markFinished()
check("a book partly read elsewhere isn't marked", next(marked) == nil)
Positions.adopt{ elsewhere{ read_at = 3000, progress = 1 } }
Positions.markFinished()
check("a book finished elsewhere is marked as read", marked["/books/a.epub"])
marked = {}
Positions.markFinished()
check("once, so it can be marked unread here", next(marked) == nil)

Kindle.finish()
