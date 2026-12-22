-- Home and Library: the screens shown instead of KOReader's file browser.
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local Books = require("lexeme/books")
local CoverMarks = require("lexeme/cover_marks")
local D = require("lexeme/draw")
local LibrarySheets = require("lexeme/library_sheets")
local Menu = require("lexeme/menu")
local Quick = require("lexeme/quick")
local ReadMark = require("lexeme/read_mark")
local Scrollbar = require("lexeme/scrollbar")
local Status = require("lexeme/status")
local Streak = require("lexeme/streak")
local Study = require("lexeme/study")
local Sync = require("lexeme/sync")
local View = require("lexeme/view")

local Shell = View:extend{
    tab = "home",
    stays_open = true,
    -- Called with a book path to open it.
    open_book = nil,
    -- Items of the ⋮ menu, built by main.lua.
    menu_items = nil,
    open_settings = nil,
    exit = nil,
}

local GRID = { x = 109, pitch_x = 357, top = 361, pitch_y = 632, cover_w = 310, cover_h = 512, cols = 3 }
-- The library grid where it was measured (D.measuredHere), in the Kindle's pixels: each cover fitted whole
-- into a 330 x 511 box, on the box's bottom, with how far it's read on the cover itself; the first box
-- 30 px under the rule, and a third row peeking in under the second.
local MEASURED_GRID = { x = 60, pitch_x = 363, top = 30, pitch_y = 544, cover_w = 330, cover_h = 511, cols = 3 }
-- Home's "From Your Library" row there: 293 x 453 boxes 325.5 px apart, the row clipped 115 px from
-- the right edge; the title's baseline 59 px under the row's top, the boxes 88 px under it.
local MEASURED_ROW = { x = 37, pitch = 325.5, cover_w = 293, cover_h = 453, top = 88, title = 59, clip = 115 }
local LIST = { top = 345, pitch = 265 }
local DECKS = { top = 345, pitch = 206, per_page = 6 }
-- Seconds after a book closes before the library is scanned again.
local RESCAN_AFTER = 2
-- That scan goes a slice at a time, taps and swipes handled in between: it takes half a second
-- to two seconds on a Kindle, too long to hold the screen still.
local RESCAN_SLICE, RESCAN_PAUSE = 0.03, 0.001

local FILTERS = {
    { key = "in_progress", label = "In progress" },
    { key = "unread", label = "Unread" },
    { key = "read", label = "Read" },
}

-- The content types picked in Filters are kept, so a library shown without documents stays that way.
local function savedKinds()
    local kinds = {}
    for _, key in ipairs(G_reader_settings:readSetting("lexeme_library_kinds") or {}) do kinds[key] = true end
    return kinds
end

local function saveKinds(kinds)
    local list = {}
    for key in pairs(kinds) do table.insert(list, key) end
    table.sort(list)
    if #list == 0 then
        G_reader_settings:delSetting("lexeme_library_kinds")
    else
        G_reader_settings:saveSetting("lexeme_library_kinds", list)
    end
end

-- The Library's page, kept as the Kindle's library keeps its place: back from a book, from another tab
-- or after a restart, the Library shows the page it was left on. Only the whole library's place is kept
-- in the settings (as sorted, with any kind filter). The status and language filters, and the place in the
-- list they leave, last while KOReader is open: every book closed makes a new Home.
local LIBRARY_PAGE = "lexeme_library_page"
local narrowed = { status = {}, language = {}, page = 1 }

function Shell:init()
    View.init(self)
    self.tab = G_reader_settings:readSetting("lexeme_tab") or "home"
    self.filters = { status = narrowed.status, kind = savedKinds(), language = narrowed.language }
    self.page = self.tab == "library" and self:keptPage() or 1
    self.sort = G_reader_settings:readSetting("lexeme_library_sort") or "recent"
    self.descending = G_reader_settings:nilOrTrue("lexeme_library_descending")
    self.layout = G_reader_settings:readSetting("lexeme_library_layout") or "grid"
    -- Back from a book, the library shows as it was, and is scanned again once Home is up.
    self:reload(Books.scanned())
    if self.tab == "lexeme" then UIManager:nextTick(function() self:refreshDecks() end) end
end

-- Whether a status or language filter is on.
function Shell:isNarrowed()
    return next(self.filters.status) ~= nil or next(self.filters.language) ~= nil
end

-- The page the Library was left on, in the whole library or in the list the filters leave.
function Shell:keptPage()
    return self:isNarrowed() and narrowed.page or G_reader_settings:readSetting(LIBRARY_PAGE) or 1
end

-- A search's results (lexeme/search.lua) aren't the library: they leave its place alone.
function Shell:keepPage()
    if self.search_results then return end
    if self:isNarrowed() then
        narrowed.page = self.page
    else
        G_reader_settings:saveSetting(LIBRARY_PAGE, self.page)
    end
end

-- The Lexeme tab: studying the decks, while connected to Lexeme and unless turned off in Settings.
function Shell:showsLexeme()
    return Sync.isConnected() and G_reader_settings:nilOrTrue("lexeme_study_tab")
end

function Shell:currentTab()
    if self.tab == "lexeme" and not self:showsLexeme() then return "home" end
    return self.tab
end

function Shell:refreshDecks()
    if self:currentTab() ~= "lexeme" then return end
    Study.refreshInBackground()
end

-- Home and Lexeme show a warning while the last sync failed; a sync can set or clear it.
function Shell:onLexemeSyncFinished()
    if (Sync.lastFailure() ~= nil) == self.shows_sync_warning then return end
    local tab = self:currentTab()
    if tab == "home" or tab == "lexeme" then self:refresh() end
end

function Shell:onLexemeDecksChanged()
    if self:currentTab() == "lexeme" then self:refresh() end
end

-- `quick`: back from a book, show the last scan at once and scan again once Home is up.
-- quick: the last scan, scanned again shortly. scanned: a scan just done.
function Shell:reload(quick, scanned)
    -- A scan under way would end with the books as they were before what changed.
    self:cancelRescan()
    self.carousel_first, self.carousel_h = {}, {}
    self.storage_warning = require("lexeme/storage").warning()
    if scanned then
        self.all = scanned
    else
        self.all = quick and Books.lastScan() or Books.scan()
    end
    self:query()
    if quick then
        self.rescan = function()
            local step = Books.scanInSteps()
            self.rescan_step = function()
                local list = step(RESCAN_SLICE)
                if not list then
                    UIManager:scheduleIn(RESCAN_PAUSE, self.rescan_step)
                    return
                end
                self.rescan_step = nil
                local shown = Books.signature(self.all)
                self:reload(false, list)
                if Books.signature(self.all) ~= shown then self:refresh() end
            end
            self.rescan_step()
        end
        UIManager:scheduleIn(RESCAN_AFTER, self.rescan)
        return
    end
    Books.extractMissing(self.all, function()
        self:cancelRescan()
        self.all = Books.scan()
        self:query()
        self:refresh()
    end)
end

-- Books on their way from Lexeme, shown first, as the Kindle shows a download.
local function deliveries()
    local list = {}
    for _, book in ipairs(require("lexeme/delivery").pending) do
        table.insert(list, {
            path = "lexeme-delivery:" .. book.id,
            title = book.title,
            delivery = book,
            added = os.time(),
            last_read = 0,
        })
    end
    return list
end

function Shell:query()
    self.search_results = nil
    self.books = Books.query(self.all, self.filters, self.sort, self.descending)
    for i, book in ipairs(deliveries()) do table.insert(self.books, i, book) end
end

function Shell:onLexemeLibraryChanged()
    self:reload()
    self:refresh()
end

function Shell:onLexemeStreakChanged()
    if self:currentTab() == "home" then self:refresh() end
end

function Shell:setSort(sort, descending)
    self.sort, self.descending = sort, descending
    G_reader_settings:saveSetting("lexeme_library_sort", sort)
    G_reader_settings:saveSetting("lexeme_library_descending", descending)
    G_reader_settings:saveSetting(LIBRARY_PAGE, 1)
    self.page = 1
    self:query()
    self:refresh()
end

function Shell:toggleFilter(group, key)
    local set = self.filters[group]
    set[key] = not set[key] or nil
    if group == "kind" then saveKinds(set) end
    -- The last status or language filter taken off, the whole library is back where it was left.
    self.page = group ~= "kind" and not self:isNarrowed() and self:keptPage() or 1
    self:query()
    self:refresh()
end

function Shell:clearFilters()
    local had_kinds = next(self.filters.kind) ~= nil
    narrowed = { status = {}, language = {}, page = 1 }
    self.filters = { status = narrowed.status, kind = {}, language = narrowed.language }
    saveKinds(self.filters.kind)
    self.page = had_kinds and 1 or self:keptPage()
    self:query()
    self:refresh()
end

function Shell:hasFilters()
    return self:isNarrowed() or next(self.filters.kind) ~= nil
end

function Shell:toggleRead(book)
    ReadMark.set(book, book.status ~= "complete")
    self:reload(true)
    self:refresh()
end

function Shell:deleteBook(book)
    local settings = require("docsettings"):open(book.path)
    local key = settings:readSetting("partial_md5_checksum")
    if key then
        Sync.queueReading{ removed_book_keys = { key } }
        Sync.soon()
    end
    -- Settings can be beside the book or in KOReader's folder; purge clears every copy.
    settings:purge()
    os.remove(book.path)
    require("readhistory"):removeItemByPath(book.path)
    ReadMark.forget(book.path)
    self:reload()
    self:refresh()
end

-- A tab opens where it was left (the Library) or at its top; tapping the tab on show goes to the top.
function Shell:setTab(tab)
    local again = tab == self:currentTab()
    self.tab = tab
    G_reader_settings:saveSetting("lexeme_tab", tab)
    self.page = tab == "library" and not again and self:keptPage() or 1
    self:refresh("flashui")
    if tab == "lexeme" then UIManager:nextTick(function() self:refreshDecks() end) end
end

function Shell:onShowingReader()
    UIManager:close(self, "fast")
end

function Shell:cancelRescan()
    UIManager:unschedule(self.rescan)
    if self.rescan_step then UIManager:unschedule(self.rescan_step) end
    self.rescan_step = nil
end

function Shell:onCloseWidget()
    self:cancelRescan()
    Books.clearCovers(true)
end

-- What Home's plain page offers when Home can't be drawn (lexeme/fault.lua).
function Shell:waysOut()
    local other = self:currentTab() == "home" and "library" or "home"
    return {
        { text = other == "home" and "Go to Home" or "Go to Library", callback = function() self:setTab(other) end },
        { text = "Exit KOReader", callback = self.exit },
    }
end

function Shell:render(bb, x, y, w, h)
    self.scrollbar = nil
    self.cover_boxes = {}
    Books.nextPaint()
    Status.paint(self, bb, x, y, w, function() self:openQuick() end)
    self:paintSearchRow(bb, x, y, w)
    local tab = self:currentTab()
    if tab == "library" then
        self:paintLibrary(bb, x, y, w, h)
    elseif tab == "lexeme" then
        self:paintLexeme(bb, x, y, w, h)
    else
        self:paintHome(bb, x, y, w, h)
    end
    self:paintTabs(bb, x, y, w, h)
end

function Shell:paintSearchRow(bb, x, y, w)
    local S = D.shell
    local pill_w = w - S(36 + 122)
    D.border(bb, x + S(36), y + S(108), pill_w, S(101), S(2), D.BLACK, S(50))
    D.icon(bb, "search", x + S(86), y + S(136), S(42), S(42))
    D.text(bb, x + S(164), y + S(170), D.shellFace("medium", 35), "Search Kindle")
    self:hit(x + S(36), y + S(108), pill_w, S(101), function() self:openSearch() end)

    local more_x = x + w - S(77)
    D.icon(bb, "ellipsis-vertical", more_x, y + S(139), S(38), S(38))
    self:pressable(more_x - S(20), y + S(108), S(78), S(101), function()
        Menu:new{ items = self.menu_items(), right = x + w - S(37), top = y + S(215) }:show()
    end, D.around(more_x + S(19), y + S(158), S(101), S(101)))
end

-- Library -------------------------------------------------------------------

function Shell:paintLibrary(bb, x, y, w, h)
    local S = D.shell
    local measured = D.measuredHere()
    -- The right-hand icons, measured on a 1272 px screen: kept as far from the right edge where measured.
    local function right(n) return measured and x + w - D.px(1272 - n) or x + D.s(n) end
    D.icon(bb, "settings-2", x + S(25), y + S(253), S(52), S(52))
    self:pressable(x, y + S(240), S(90), S(80), function()
        LibrarySheets.FilterSheet:new{ shell = self }:show()
    end, D.around(x + S(50), y + S(279), S(86), S(86)))
    local chip_x = x + S(93)
    local face = D.shellFace("regular", 32)
    for _, filter in ipairs(FILTERS) do
        local chip_w = D.width(face, filter.label) + S(66)
        local selected = self.filters.status[filter.key] == true
        if selected then
            D.roundRect(bb, chip_x, y + S(241), chip_w, S(78), D.BLACK, S(39))
        else
            D.border(bb, chip_x, y + S(241), chip_w, S(78), S(2), D.BLACK, S(39))
        end
        D.text(bb, chip_x + S(33), y + S(291), face, filter.label, selected and D.WHITE or D.BLACK)
        self:hit(chip_x, y + S(241), chip_w, S(78), function() self:toggleFilter("status", filter.key) end)
        chip_x = chip_x + chip_w + S(15)
    end

    local layout_icon = self.layout == "grid" and "list" or "layout-grid"
    D.icon(bb, layout_icon, right(1112), y + S(257), S(47), S(47))
    self:pressable(right(1095), y + S(240), S(80), S(80), function()
        self.layout = self.layout == "grid" and "list" or "grid"
        G_reader_settings:saveSetting("lexeme_library_layout", self.layout)
        self.page = 1
        self:refresh("flashui")
    end, D.around(right(1135), y + S(279), S(86), S(86)))
    D.icon(bb, "arrow-down-up", right(1193), y + S(253), S(55), S(55))
    self:pressable(right(1180), y + S(240), S(85), S(80), function()
        LibrarySheets.SortSheet:new{ shell = self }:show()
    end, D.around(right(1220), y + S(279), S(86), S(86)))

    -- The rule under the header: 4 px where measured, 3 as measured on a Paperwhite 12.
    D.rect(bb, x, y + S(342), w, measured and D.px(4) or D.s(3), D.gray(119))

    local area_top, area_bottom = y + (measured and D.px(346) or D.s(345)), y + h - D.s(111)
    local area = bb:viewport(x, area_top, w, area_bottom - area_top)
    local per_page, pages
    if self.layout == "grid" then
        per_page = GRID.cols * 2
        pages = math.max(1, math.ceil(#self.books / per_page))
        self.page = math.min(self.page, pages)
        self:paintGrid(area, x, area_top, (self.page - 1) * per_page)
    else
        per_page = 4
        pages = math.max(1, math.ceil(#self.books / per_page))
        self.page = math.min(self.page, pages)
        self:paintList(area, x, area_top, w, (self.page - 1) * per_page)
    end
    self:keepPage()
    self:paintScrollbar(bb, x + w, area_top, area_bottom, pages)

    if #self.books == 0 then
        D.textCenter(bb, x + w / 2, y + D.s(800), D.face("regular", 36),
            self:hasFilters() and "No books match these filters." or "No books found in " .. Books.homeDir())
    end
end

-- Covers are painted into `area`, a viewport whose origin is (ox, oy) on screen.
-- The band across a cover's foot saying "Opening", as the Kindle shows while a book opens: the
-- cover at dx, dy, dw, dh on the screen, drawn into area, whose top left is at ox, oy.
local function openingBand(dx, dy, dw, dh)
    local band = math.min(D.s(70), dh)
    return dx - D.s(2), dy + dh + D.s(2) - band, dw + D.s(4), band
end

local function paintOpening(area, ox, oy, dx, dy, dw, dh, label)
    local bx, by, bw, bh = openingBand(dx, dy, dw, dh)
    D.rect(area, bx - ox, by - oy, bw, bh)
    D.textCenter(area, dx - ox + math.floor(dw / 2), by - oy + D.s(44), D.face("regular", 29), label or "Opening",
        D.WHITE, label and dw - D.s(16) or nil)
end

-- "Opening" on a cover just tapped. Drawn straight onto the screen, with only that band refreshed,
-- when Home is on top and the cover was drawn: Home as a whole takes a tenth of a second to draw.
function Shell:showOpening(path)
    self.opening = path
    local box = self.cover_boxes and self.cover_boxes[path]
    local stack = UIManager._window_stack
    local top = stack and stack[#stack] and stack[#stack].widget
    if not box or top ~= self then
        UIManager:setDirty(self, "fast")
        UIManager:forceRePaint()
        return
    end
    -- Whatever was waiting to be drawn goes first, or it would draw over the band.
    UIManager:forceRePaint()
    local a = box.area
    paintOpening(Screen.bb:viewport(a.x, a.y, a.w, a.h), a.x, a.y, box.x, box.y, box.w, box.h)
    local bx, by, bw, bh = openingBand(box.x, box.y, box.w, box.h)
    local region = Geom:new{ x = bx, y = by, w = bw, h = bh }:intersect(Geom:new{ x = a.x, y = a.y, w = a.w, h = a.h })
    UIManager:setDirty(nil, "fast", region)
    UIManager:forceRePaint()
end

-- `marked`: drawn as the Kindle's library grid draws a cover, fitted whole into the box, with how far
-- it's read on it (lexeme/cover_marks.lua) rather than beside it.
function Shell:paintCover(area, ox, oy, book, cx, cy, cw, ch, with_menu, marked)
    -- The Kindle's cover for a book without one is as tall as its grid's boxes, elsewhere 2:3.
    local generic_h = math.min(ch, math.floor(cw * (marked and MEASURED_GRID.cover_h / MEASURED_GRID.cover_w or 1.5)
        + 0.5))
    if book.delivery then
        local dh = generic_h
        local dy = cy + ch - dh
        D.rect(area, cx - ox, dy - oy, cw, dh, D.gray(102))
        local icon = math.floor(cw * 0.17)
        D.icon(area, "book", cx - ox + math.floor((cw - icon) / 2), dy - oy + math.floor((dh - icon) / 2), icon, icon)
        D.border(area, cx - ox - D.s(2), dy - oy - D.s(2), cw + D.s(4), dh + D.s(4), D.s(2), D.gray(102))
        if marked then
            local percent = book.delivery.percent
            paintOpening(area, ox, oy, cx, dy, cw, dh, percent and ("Downloading - " .. percent .. "%") or "Queued")
        end
        return cx, dy, cw, dh
    end
    local cover = Books.cover(book, cw, ch, marked)
    local dx, dy, dw, dh
    if cover then
        dw, dh = cover:getWidth(), cover:getHeight()
        dx, dy = cx + math.floor((cw - dw) / 2), cy + ch - dh
        D.picture(area, cover, dx - ox, dy - oy)
    else
        -- The Kindle's cover for a book without one: 2:3, a white band with a
        -- book icon, then the title and author on grey. Scaled from its
        -- 287 px wide version.
        local k = cw / D.s(287)
        dw = cw
        dh = generic_h
        dx, dy = cx, cy + ch - dh
        local band = math.floor(dh * 0.195)
        D.rect(area, dx - ox, dy - oy, dw, dh, D.WHITE)
        D.rect(area, dx - ox, dy - oy + band, dw, dh - band, D.gray(204))
        local icon = math.floor(D.s(48) * k)
        D.icon(area, "book", dx - ox + math.floor(D.s(12) * k), dy - oy + math.floor(D.s(14) * k), icon, icon)
        local title_face = D.face("bold", math.max(12, math.floor(31 * k)))
        local author_face = D.face("regular", math.max(12, math.floor(31 * k)))
        local inset = math.floor(D.s(21) * k)
        local pitch = math.floor(D.s(42) * k)
        local line_y = dy - oy + band + math.floor(D.s(47) * k)
        for _, line in ipairs(D.wrap(title_face, book.title, dw - 2 * inset, 4)) do
            D.text(area, dx - ox + inset, line_y, title_face, line)
            line_y = line_y + pitch
        end
        if book.authors then
            D.text(area, dx - ox + inset, line_y - math.floor(D.s(2) * k), author_face, book.authors, D.BLACK,
                dw - 2 * inset)
        end
    end
    D.border(area, dx - ox - D.s(2), dy - oy - D.s(2), dw + D.s(4), dh + D.s(4), D.s(2), D.gray(102))
    self.cover_boxes[book.path] = { x = dx, y = dy, w = dw, h = dh,
        area = { x = ox, y = oy, w = area:getWidth(), h = area:getHeight() } }
    if marked then
        if book.status == "new" then
            CoverMarks.band(area, dx - ox, dy - oy, dw, dh, "New")
        elseif book.status == "complete" then
            CoverMarks.band(area, dx - ox, dy - oy, dw, dh, "Read")
        elseif book.percent then
            CoverMarks.ribbon(area, dx - ox, dy - oy, dw, math.floor(book.percent * 100 + 0.5) .. "%")
        end
        CoverMarks.check(area, dx - ox, dy - oy, dh)
    end
    if self.opening == book.path then
        paintOpening(area, ox, oy, dx, dy, dw, dh)
        return dx, dy, dw, dh
    end
    if with_menu then
        local mx, my, mw, mh = CoverMarks.menuBox(dx, dy, dw, dh)
        D.icon(area, "cover-menu", mx - ox, my - oy, mw, mh)
    end
    return dx, dy, dw, dh
end

function Shell:paintBadge(area, ox, oy, book, bx, baseline)
    local face = D.face("medium", 29)
    if book.delivery then
        local percent = book.delivery.percent
        local label = percent and ("Downloading - " .. percent .. "%") or "Queued"
        D.text(area, bx - ox, baseline - oy, D.face("regular", 30), label)
    elseif book.status == "new" then
        local bw = D.width(face, "New") + D.s(16)
        D.roundRect(area, bx - ox, baseline - oy - D.s(31), bw, D.s(44), D.BLACK, D.s(6))
        D.text(area, bx - ox + D.s(8), baseline - oy, face, "New", D.WHITE)
    elseif book.status == "complete" then
        local bw = D.width(face, "Read") + D.s(16)
        D.border(area, bx - ox, baseline - oy - D.s(31), bw, D.s(44), D.s(2), D.BLACK, D.s(8))
        D.text(area, bx - ox + D.s(8), baseline - oy, face, "Read")
    elseif book.percent then
        D.text(area, bx - ox, baseline - oy, D.face("regular", 30), math.floor(book.percent * 100 + 0.5) .. "%")
    end
end

-- A cover's ⋮ pressed: its three dots filled in.
local function pressedCoverMenu(dx, dy, dw, dh)
    local x, y, w, h = CoverMarks.menuBox(dx, dy, dw, dh)
    return { x = x, y = y, w = w, h = h, paint = function(bb) D.icon(bb, "cover-menu-pressed", x, y, w, h) end }
end

-- Where the library was measured (D.measuredHere): covers with how far they're read on them.
function Shell:paintMeasuredGrid(area, ox, oy, first)
    local grid = MEASURED_GRID
    local cw, ch = D.px(grid.cover_w), D.px(grid.cover_h)
    for i = 0, grid.cols * 3 - 1 do
        local book = self.books[first + i + 1]
        if not book then break end
        local col, row = i % grid.cols, math.floor(i / grid.cols)
        local cx = ox + D.px(grid.x + col * grid.pitch_x)
        local cy = oy + D.px(grid.top + row * grid.pitch_y)
        local dx, dy, dw, dh = self:paintCover(area, ox, oy, book, cx, cy, cw, ch, true, true)
        if row < 2 then
            local function menu() self:openBookMenu(book, dx + dw, dy + dh) end
            self:hit(dx, dy, dw, dh, function() self.open_book(book.path) end, menu)
            self:pressable(dx + dw - D.px(50), dy + dh - D.px(80), D.px(50), D.px(80), menu,
                pressedCoverMenu(dx, dy, dw, dh))
        end
    end
end

function Shell:paintGrid(area, ox, oy, first)
    if D.measuredHere() then return self:paintMeasuredGrid(area, ox, oy, first) end
    for i = 0, GRID.cols * 3 - 1 do
        local book = self.books[first + i + 1]
        if not book then break end
        local col, row = i % GRID.cols, math.floor(i / GRID.cols)
        local cx = ox + D.s(GRID.x + col * GRID.pitch_x)
        local cy = oy + D.s(GRID.top - 345 + row * GRID.pitch_y)
        local dx, dy, dw, dh = self:paintCover(area, ox, oy, book, cx, cy, D.s(GRID.cover_w), D.s(GRID.cover_h), true)
        self:paintBadge(area, ox, oy, book, cx, cy + D.s(GRID.cover_h + 41))
        if row < 2 then
            self:hit(cx, cy, D.s(GRID.cover_w), D.s(GRID.cover_h + 60),
                function() self.open_book(book.path) end,
                function() self:openBookMenu(book, cx + D.s(GRID.cover_w), cy + D.s(GRID.cover_h)) end)
            local menu_x = cx + D.s(GRID.cover_w - 50)
            self:pressable(menu_x, cy + D.s(GRID.cover_h - 80), D.s(60), D.s(80),
                function() self:openBookMenu(book, cx + D.s(GRID.cover_w), cy + D.s(GRID.cover_h)) end,
                pressedCoverMenu(dx, dy, dw, dh))
        end
    end
end

function Shell:paintList(area, ox, oy, w, first)
    local title_face, author_face = D.face("bold", 32), D.face("regular", 30)
    for i = 0, 4 do
        local book = self.books[first + i + 1]
        if not book then break end
        local top = oy + D.s(i * LIST.pitch)
        local cx, cy, cw, ch = ox + D.s(36), top + D.s(31), D.s(150), D.s(220)
        self:paintCover(area, ox, oy, book, cx, cy, cw, ch, false)
        local tx = ox + D.s(225)
        local baseline = top + D.s(75)
        -- Up to the ⋮, less a gap.
        for _, line in ipairs(D.wrap(title_face, book.title, w - D.s(225 + 177 + 24), 2)) do
            D.text(area, tx - ox, baseline - oy, title_face, line)
            baseline = baseline + D.s(40)
        end
        if book.authors then
            D.text(area, tx - ox, baseline - oy, author_face, book.authors, D.BLACK, w - D.s(225 + 130))
            baseline = baseline + D.s(40)
        end
        self:paintBadge(area, ox, oy, book, tx, baseline + D.s(4))
        D.icon(area, "ellipsis-vertical", ox + w - D.s(177) - ox, top - oy + D.s(36), D.s(38), D.s(38))
        D.rect(area, D.s(36), top - oy + D.s(LIST.pitch) - D.s(2), w - D.s(36 + 122), D.s(2))
        if i < 4 then
            self:hit(ox, top, w - D.s(120), D.s(LIST.pitch),
                function() self.open_book(book.path) end,
                function() self:openBookMenu(book, ox + w - D.s(120), top + D.s(120)) end)
            self:pressable(ox + w - D.s(200), top, D.s(80), D.s(120),
                function() self:openBookMenu(book, ox + w - D.s(120), top + D.s(120)) end,
                D.around(ox + w - D.s(158), top + D.s(55), D.s(86), D.s(86)))
        end
    end
end

function Shell:paintScrollbar(bb, right, top, bottom, pages)
    Scrollbar.paint(self, bb, right, top, bottom, { at = self.page, last = self.page, count = pages,
        go = function(page) self:turnPage(page - self.page, pages) end })
end

function Shell:turnPage(delta, pages)
    local page = math.max(1, math.min(pages or math.huge, self.page + delta))
    if page == self.page then return end
    self.page = page
    self:refresh()
end

function Shell:openQuick()
    Quick:new{ open_settings = self.open_settings }:show()
end

-- Swiped left or right on a row of covers: the next or previous screenful, as on the Kindle.
function Shell:scrollCarousel(direction, y)
    if direction ~= "west" and direction ~= "east" then return end
    for _, row in ipairs(self.carousels or {}) do
        if y >= row.top and y <= row.bottom then
            local first = self.carousel_first[row.title] or 1
            local last_first = math.max(1, row.count - row.step + 1)
            local moved = direction == "west" and math.min(first + row.step, last_first)
                or math.max(1, first - row.step)
            if moved ~= first then
                self.carousel_first[row.title] = moved
                self:refresh()
            end
            return true
        end
    end
end

function Shell:onSwipe(direction, ges)
    if Scrollbar.onSwipe(self, ges) then return true end
    if direction == "south" and ges.pos.y < D.s(200) then
        self:openQuick()
        return true
    end
    local tab = self:currentTab()
    if tab == "home" then return self:scrollCarousel(direction, ges.pos.y) end
    if direction == "north" or direction == "west" then
        self:turnPage(1, self:pageCount())
    elseif direction == "south" or direction == "east" then
        self:turnPage(-1)
    end
    return true
end

function Shell:pageCount()
    if self:currentTab() == "lexeme" then
        return math.max(1, math.ceil(#(Study.decks() or {}) / DECKS.per_page))
    end
    local per_page = self.layout == "grid" and GRID.cols * 2 or 4
    return math.max(1, math.ceil(#self.books / per_page))
end

-- Lexeme --------------------------------------------------------------------------

local SYNC_WARNING_GAP = 14

-- Room a sync warning takes after text, so the text can be cut short to leave it.
local function syncWarningWidth(size)
    return D.s(SYNC_WARNING_GAP) + size
end

-- Marks a figure from Lexeme as possibly out of date: drawn after text ending at `x`.
local function paintSyncWarning(bb, x, baseline, size)
    D.icon(bb, "triangle-alert", x + D.s(SYNC_WARNING_GAP), baseline - math.floor(size * 0.85), size, size)
end

-- Text parts in a row, with the dots between them muted, as on Lexeme's deck cards.
local function paintDotted(bb, x, baseline, face, parts)
    local dot = " · "
    for i, part in ipairs(parts) do
        if i > 1 then x = x + D.text(bb, x, baseline, face, dot, D.gray(119)) end
        x = x + D.text(bb, x, baseline, face, part)
    end
end

local function deckLines(deck)
    local totals = { deck.card_count == 1 and "1 card" or deck.card_count .. " cards" }
    if deck.retention then table.insert(totals, math.floor(deck.retention * 100 + 0.5) .. "% retention") end
    local new, learning, review = Study.counts(deck.cards)
    return totals, { new .. " new", learning .. " learn", review .. " due" }
end

function Shell:paintLexeme(bb, x, y, w, h)
    D.text(bb, x + D.s(57), y + D.s(301), D.face("display", 55), "Study")
    local sync_failed = Sync.lastFailure() ~= nil
    self.shows_sync_warning = sync_failed
    local decks = Study.decks()
    if not decks or #decks == 0 then
        local message = decks and "No decks yet. Make one in Lexeme." or "Connect to Wi-Fi to get your decks."
        D.textCenter(bb, x + w / 2, y + D.s(800), D.face("regular", 36), message)
        return
    end
    local pages = self:pageCount()
    self.page = math.min(self.page, pages)
    local right = pages > 1 and w - D.s(122) or w - D.s(36)
    local first = (self.page - 1) * DECKS.per_page
    for i = 1, DECKS.per_page do
        local deck = decks[first + i]
        if not deck then break end
        local top = y + D.s(DECKS.top + (i - 1) * DECKS.pitch)
        local text_w = right - D.s(57 + 100)
        local warning = D.s(36)
        local name_w = D.text(bb, x + D.s(57), top + D.s(72), D.face("bold", 36), deck.name, D.BLACK,
            sync_failed and text_w - syncWarningWidth(warning) or text_w)
        if sync_failed then paintSyncWarning(bb, x + D.s(57) + name_w, top + D.s(72), warning) end
        local totals, counts = deckLines(deck)
        paintDotted(bb, x + D.s(57), top + D.s(120), D.face("regular", 30), totals)
        paintDotted(bb, x + D.s(57), top + D.s(164), D.face("regular", 30), counts)
        D.icon(bb, "chevron-right", x + right - D.s(64), top + D.s(81), D.s(44), D.s(44))
        D.rect(bb, x + D.s(36), top + D.s(DECKS.pitch) - D.s(2), right - D.s(36), D.s(2), D.gray(200))
        self:pressable(x, top, right, D.s(DECKS.pitch), function()
            require("lexeme/study_screen").open(deck, function() self:refresh() end)
        end, { x = x + D.s(36), y = top + D.s(7), w = right - D.s(36), h = D.s(DECKS.pitch - 16) })
    end
    if pages > 1 then self:paintScrollbar(bb, x + w, y + D.s(DECKS.top), y + h - D.s(111), pages) end
end

-- Home ------------------------------------------------------------------------

-- A titled row of covers. As on the Kindle, covers share a bottom edge and the
-- row is as tall as its tallest cover, and it scrolls sideways when swiped.
-- Returns the y where the row ends.
-- Home's row where it was measured (D.measuredHere): fixed boxes, the covers fitted whole into them
-- with how far they're read on them, nothing underneath.
local function paintMeasuredCarousel(self, bb, x, top, w, title, books, on_more)
    local row = MEASURED_ROW
    local first = math.min(self.carousel_first[title] or 1, math.max(1, #books))
    D.text(bb, x + D.px(57), top + D.px(row.title), D.nface("display", 55), title)
    if on_more then
        D.icon(bb, "chevron-right-thin", x + w - D.px(161), top + D.px(1), D.px(70), D.px(70))
        self:pressable(x, top - D.px(30), w, D.px(110), on_more,
            { x = x + D.px(36), y = top - D.px(8), w = w - D.px(36 + row.clip), h = D.px(88) })
    end
    local cell_w, cell_h = D.px(row.cover_w), D.px(row.cover_h)
    local clip = x + w - D.px(row.clip)
    local visible, whole = {}, 0
    for i = first, #books do
        local cx = x + D.px(math.floor(row.x + (i - first) * row.pitch + 0.5))
        if cx > clip then break end
        if cx + cell_w <= clip then whole = whole + 1 end
        table.insert(visible, { book = books[i], cx = cx })
    end
    local cover_top = top + D.px(row.top)
    table.insert(self.carousels, {
        title = title, top = top - D.px(30), bottom = cover_top + cell_h + D.px(2),
        count = #books, step = math.max(1, whole),
    })
    local area = bb:viewport(x, cover_top - D.px(10), clip - x, cell_h + D.px(14))
    local ox, oy = x, cover_top - D.px(10)
    for _, item in ipairs(visible) do
        local book = item.book
        local dx, dy, dw, dh = self:paintCover(area, ox, oy, book, item.cx, cover_top, cell_w, cell_h, true, true)
        local function menu() self:openBookMenu(book) end
        self:hit(dx, dy, math.min(dw, clip - dx), dh, function() self.open_book(book.path) end, menu)
        if dx + dw <= clip then
            self:pressable(dx + dw - D.px(50), dy + dh - D.px(80), D.px(50), D.px(80), menu,
                pressedCoverMenu(dx, dy, dw, dh))
        end
    end
    -- The next heading's baseline 107 px under the boxes, as on the Kindle.
    return cover_top + cell_h + D.px(12)
end

local function paintCarousel(self, bb, x, top, w, title, books, on_more)
    if D.measuredHere() then return paintMeasuredCarousel(self, bb, x, top, w, title, books, on_more) end
    local first = math.min(self.carousel_first[title] or 1, math.max(1, #books))
    D.text(bb, x + D.s(57), top + D.s(58), D.face("display", 55), title)
    if on_more then
        D.icon(bb, "chevron-right-thin", x + D.s(1105), top - D.s(7), D.s(80), D.s(80))
        self:pressable(x, top - D.s(30), w, D.s(110), on_more,
            { x = x + D.s(36), y = top - D.s(8), w = D.s(1121), h = D.s(88) })
    end
    local cell_w, max_h = D.s(287), D.s(480)
    local visible, whole = {}, 0
    for i = first, #books do
        local cx = x + D.s(36) + (i - first) * D.s(316)
        if cx > x + w - D.s(116) then break end
        if cx + cell_w <= x + w - D.s(116) then whole = whole + 1 end
        table.insert(visible, { book = books[i], cx = cx })
    end
    -- Swiping to shorter covers keeps the row's height, so what's below doesn't move.
    local row_h = self.carousel_h[title] or 0
    for _, item in ipairs(visible) do
        local cover = Books.cover(item.book, cell_w, max_h)
        row_h = math.max(row_h, cover and cover:getHeight() or max_h)
    end
    self.carousel_h[title] = row_h
    local cover_top = top + D.s(100)
    table.insert(self.carousels, {
        title = title, top = top - D.s(30), bottom = cover_top + row_h + D.s(60),
        count = #books, step = math.max(1, whole),
    })
    local area = bb:viewport(x, cover_top - D.s(10), w - D.s(116), row_h + D.s(90))
    local ox, oy = x, cover_top - D.s(10)
    for _, item in ipairs(visible) do
        local book, cx = item.book, item.cx
        local dx, dy, dw, dh = self:paintCover(area, ox, oy, book, cx, cover_top, cell_w, row_h, true)
        self:paintBadge(area, ox, oy, book, cx, cover_top + row_h + D.s(41))
        self:hit(cx, cover_top, cell_w, row_h + D.s(60),
            function() self.open_book(book.path) end,
            function() self:openBookMenu(book) end)
        self:pressable(dx + dw - D.s(60), dy + dh - D.s(80), D.s(60), D.s(80), function() self:openBookMenu(book) end,
            pressedCoverMenu(dx, dy, dw, dh))
    end
    return cover_top + row_h + D.s(54)
end

local readingTime = Streak.readingTime

local function count(n, one, many)
    return string.format("%d %s", n, n == 1 and one or many)
end

-- The reading below the covers lines up with the first cover's left edge, the same in from the right.
local HOME_MARGIN = 34

-- The gray the covers and tiles are edged with.
local EDGE_GRAY = 102

-- The reading goal calendar's grays for days that met and fell short of the goal.
local GOAL_DAY_GRAY, SHORT_DAY_GRAY = 32, 192

-- The heatmap's grays: a day without reading, then darker the longer a day's reading.
local NO_READING_GRAY = 208
local HEAT = { { minutes = 60, gray = 16 }, { minutes = 30, gray = 64 }, { minutes = 15, gray = 112 },
    { minutes = 0, gray = 160 } }

local function showsHeatmap()
    return G_reader_settings:readSetting("lexeme_calendar_style") ~= "goal"
end

local function dayGray(seconds, goal_minutes)
    if not showsHeatmap() then return seconds >= goal_minutes * 60 and GOAL_DAY_GRAY or SHORT_DAY_GRAY end
    if seconds <= 0 then return NO_READING_GRAY end
    for _, level in ipairs(HEAT) do
        if seconds >= level.minutes * 60 then return level.gray end
    end
end

-- Where a tile's label and value sit, from its top-left corner.
local TILE = { inset = 24, label = 52, value = 99, gap = 18, height = 128, per_row = 3, count = 6 }
function TILE.rows_height()
    local rows = math.ceil(TILE.count / TILE.per_row)
    return rows * D.s(TILE.height) + (rows - 1) * D.s(TILE.gap)
end

local function openStreak() require("lexeme/streak_screen").open() end

-- The same six figures as Lexeme's reading page, three to a row, each opening its own screen.
-- Returns the y where they end.
local function paintTiles(view, bb, x, top, w, reading, sync_failed)
    local tiles = {
        { "Today", readingTime(reading.today), function() require("lexeme/stats_screen").open() end },
        { "This week", readingTime(reading.week), function() require("lexeme/days_screen").open() end },
        { "Total", readingTime(reading.total), function() require("lexeme/books_screen").open("time") end },
        { "Streak", count(reading.streak, "day", "days"), openStreak },
        { "Finished (this year)", count(reading.finished_this_year, "book", "books"),
            function() require("lexeme/books_screen").open("finished", 1) end },
        { "Finished (all time)", count(reading.finished, "book", "books"),
            function() require("lexeme/books_screen").open("finished", 2) end },
    }
    local per_row, gap, h = TILE.per_row, D.s(TILE.gap), D.s(TILE.height)
    local left, right = x + D.s(HOME_MARGIN), x + w - D.s(HOME_MARGIN)
    -- Whole-pixel widths leave pixels over; they go between tiles so the last ends at `right`.
    local function tileX(column) return left + math.floor(column * (right - left + gap) / per_row + 0.5) end
    for i, tile in ipairs(tiles) do
        local column, row = (i - 1) % per_row, math.floor((i - 1) / per_row)
        local tx, ty = tileX(column), top + row * (h + gap)
        local tile_w = tileX(column + 1) - gap - tx
        -- Edged like the covers.
        D.border(bb, tx, ty, tile_w, h, D.s(2), D.gray(EDGE_GRAY))
        local text_w = tile_w - 2 * D.s(TILE.inset)
        D.text(bb, tx + D.s(TILE.inset), ty + D.s(TILE.label), D.face("regular", 28), tile[1], D.BLACK, text_w)
        local warning = D.s(38)
        local value_w = D.text(bb, tx + D.s(TILE.inset), ty + D.s(TILE.value), D.face("bold", 36), tile[2], D.BLACK,
            sync_failed and text_w - syncWarningWidth(warning) or text_w)
        if sync_failed then paintSyncWarning(bb, tx + D.s(TILE.inset) + value_w, ty + D.s(TILE.value), warning) end
        view:hit(tx, ty, tile_w, h, tile[3])
    end
    return top + TILE.rows_height()
end

-- The calendar's grid: a week to a column, as wide as the tiles, with square days.
local function calendarGrid(x, w, days)
    local y, m, d = days[1].day:match("^(%d+)-(%d+)-(%d+)$")
    local first = os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }
    local lead = (os.date("*t", first).wday + 5) % 7
    local columns = math.ceil((lead + #days) / 7)
    local gap = D.s(4)
    local left, right = x + D.s(HOME_MARGIN), x + w - D.s(HOME_MARGIN)
    local cell = math.floor((right - left + gap) / columns) - gap
    -- Whole-pixel days leave pixels over; they go between columns so the grid ends where the tiles do.
    local function columnX(column)
        return left + math.floor(column * (right - left - cell) / (columns - 1) + 0.5)
    end
    return { lead = lead, cell = cell, pitch = cell + gap, columnX = columnX, height = 7 * (cell + gap) - gap }
end

local function calendarLabelFace() return D.face("regular", 28) end
local CALENDAR_LABEL_TO_GRID = 20

local function calendarLabel(days, goal_minutes)
    local heatmap = showsHeatmap()
    local least = heatmap and 1 or goal_minutes * 60
    local read = 0
    for _, day in ipairs(days) do
        if day.seconds >= least then read = read + 1 end
    end
    if heatmap then return count(read, "reading day", "reading days") .. " in the last year" end
    return string.format("%s with %dm+ of reading", count(read, "day", "days"), goal_minutes)
end

-- How tall the calendar is, from the top of its label's ink to the bottom of its days.
local function calendarHeight(x, w, label, days)
    local face = calendarLabelFace()
    return D.inkTop(face, label) + D.s(CALENDAR_LABEL_TO_GRID) + calendarGrid(x, w, days).height
end

-- "Less", the calendar's grays, "More", ending at `right` on the label's baseline.
local function paintHeatLegend(bb, right, baseline, cell, gap)
    local face = calendarLabelFace()
    local grays = { NO_READING_GRAY }
    for i = #HEAT, 1, -1 do table.insert(grays, HEAT[i].gray) end
    local more_x = right - D.width(face, "More")
    D.text(bb, more_x, baseline, face, "More")
    local first_x = more_x - D.s(12) - #grays * (cell + gap) + gap
    for i, gray in ipairs(grays) do
        D.rect(bb, first_x + (i - 1) * (cell + gap), baseline - cell, cell, cell, D.gray(gray))
    end
    D.textRight(bb, first_x - D.s(12), baseline, face, "Less")
end

-- The last year of days, by how long each was read or whether it met the goal, under a label lined up
-- with the tiles' text. `top` is where the label's ink starts.
local function paintCalendar(bb, x, top, w, label, reading, sync_failed)
    local days = reading.days
    local face = calendarLabelFace()
    local baseline = top + D.inkTop(face, label)
    local label_w = D.text(bb, x + D.s(HOME_MARGIN + TILE.inset), baseline, face, label)
    if sync_failed then paintSyncWarning(bb, x + D.s(HOME_MARGIN + TILE.inset) + label_w, baseline, D.s(32)) end
    local grid = calendarGrid(x, w, days)
    if showsHeatmap() then
        paintHeatLegend(bb, x + w - D.s(HOME_MARGIN), baseline, grid.cell, grid.pitch - grid.cell)
    end
    local grid_top = baseline + D.s(CALENDAR_LABEL_TO_GRID)
    for i, day in ipairs(days) do
        local slot = grid.lead + i - 1
        D.rect(bb, grid.columnX(math.floor(slot / 7)), grid_top + (slot % 7) * grid.pitch, grid.cell, grid.cell,
            D.gray(dayGray(day.seconds, reading.goal_minutes)))
    end
end

-- Home's calendar with its label, from `top`, for the streak screen. Returns its height.
function Shell.paintReadingCalendar(bb, x, top, w, reading)
    local label = calendarLabel(reading.days, reading.goal_minutes)
    paintCalendar(bb, x, top, w, label, reading, false)
    return calendarHeight(x, w, label, reading.days)
end

function Shell:paintHome(bb, x, y, w, h)
    self.carousels = {}
    local recent = Books.query(self.all, nil, "recent", true)
    if #recent == 0 then
        D.textCenter(bb, x + w / 2, y + D.s(800), D.face("regular", 36), "No books found in " .. Books.homeDir())
        return
    end
    local bottom = paintCarousel(self, bb, x, y + D.shell(243), w, "From Your Library", recent,
        function() self:setTab("library") end)
    if self.storage_warning then
        local baseline, size = bottom + D.s(56), D.s(36)
        D.icon(bb, "triangle-alert", x + D.s(HOME_MARGIN), baseline - D.s(30), size, size)
        D.text(bb, x + D.s(HOME_MARGIN) + size + D.s(12), baseline, D.face("regular", 30), self.storage_warning)
        bottom = bottom + D.s(60)
    end
    local connected = Sync.isConnected()
    local reading = G_reader_settings:nilOrTrue("lexeme_home_stats") and (require("lexeme/stats_page").summary())
    local sync_failed = connected and Sync.lastFailure() ~= nil
    self.shows_sync_warning = sync_failed
    if reading then
        -- The badges, tiles, calendar and the cover of the book being read (standing over the tab
        -- bar) are spaced evenly.
        local space_top, space_bottom = bottom, y + h - D.s(111) - D.s(42 + 2)
        local label = calendarLabel(reading.days, reading.goal_minutes)
        local calendar_h = calendarHeight(x, w, label, reading.days)
        local gap = math.max(D.s(40), math.floor((space_bottom - space_top - TILE.rows_height() - calendar_h) / 3))
        local tiles_top = space_top + gap
        local tiles_bottom = paintTiles(self, bb, x, tiles_top, w, reading, sync_failed)
        paintCalendar(bb, x, tiles_bottom + gap, w, label, reading, sync_failed)
        self:hit(x, tiles_bottom + gap, w, calendar_h, openStreak)
        return
    end
    -- The next heading's baseline sits 94 px under the badges, as on the Kindle.
    local next_top = bottom + D.s(94 - 58)
    paintCarousel(self, bb, x, next_top, w, "Recently Added", Books.query(self.all, nil, "added", true), nil)
end

-- Bottom tabs -------------------------------------------------------------------

function Shell:paintTabs(bb, x, y, w, h)
    local line_y = y + h - D.s(111)
    D.rect(bb, x, line_y, w, D.s(5))
    local face = D.face("bold", 36)
    -- Amazon's two tabs sit either side of the book being read; with Lexeme's, the book moves to the end.
    local tabs = {
        { key = "home", label = "Home", center = 300 },
        { key = "library", label = "Library", center = 974 },
    }
    local book_x = math.floor((w - D.s(95)) / 2)
    if self:showsLexeme() then
        book_x = w - D.s(48 + 95)
        local slot = math.floor((w - D.s(190)) / 3)
        tabs = {
            { key = "home", label = "Home", center = math.floor(slot / 2) },
            { key = "library", label = "Library", center = slot + math.floor(slot / 2) },
            { key = "lexeme", label = "Lexeme", center = 2 * slot + math.floor(slot / 2) },
        }
    else
        for _, tab in ipairs(tabs) do tab.center = D.s(tab.center) end
    end
    local current = self:currentTab()
    for _, tab in ipairs(tabs) do
        local cx = x + tab.center
        D.textCenter(bb, cx, line_y + D.s(65), face, tab.label)
        if current == tab.key then
            D.rect(bb, cx - D.s(43), line_y + D.s(80), D.s(86), D.s(5))
        end
        self:hit(cx - D.s(170), line_y, D.s(340), D.s(111), function() self:setTab(tab.key) end)
    end

    local last = Books.lastOpened()
    if last then
        local book
        for _, b in ipairs(self.all) do
            if b.path == last then book = b break end
        end
        if book then
            local mw, mh = D.s(95), D.s(130)
            local mx, my = x + book_x, line_y - D.s(42)
            D.rect(bb, mx - D.s(2), my - D.s(2), mw + D.s(4), mh + D.s(4), D.WHITE)
            local cover = Books.cover(book, mw, mh)
            if cover then
                D.picture(bb, cover, mx + math.floor((mw - cover:getWidth()) / 2), my + mh - cover:getHeight())
            end
            D.border(bb, mx - D.s(2), my - D.s(2), mw + D.s(4), mh + D.s(4), D.s(2))
            self:pressable(mx, my, mw, mh + D.s(40), function() self.open_book(book.path) end,
                { x = mx - D.s(5), y = my - D.s(5), w = mw + D.s(10), h = mh + D.s(10), outline = D.s(5) })
        end
    end
end

-- Menus ---------------------------------------------------------------------------

function Shell:openBookMenu(book)
    if book.delivery then return end
    LibrarySheets.BookSheet:new{ shell = self, book = book }:show()
end

function Shell:openSearch()
    require("lexeme/search").showLibrary(self)
end

Scrollbar.extend(Shell)

return Shell
