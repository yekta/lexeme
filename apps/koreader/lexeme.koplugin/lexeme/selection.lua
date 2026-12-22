--[[
What a long-press on text shows: the selection toolbar above the selection
and, for a single word, the dictionary sheet at the bottom.
]]
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HtmlBoxWidget = require("ui/widget/htmlboxwidget")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local util = require("util")

local Across = require("lexeme/across")
local Annotations = require("lexeme/annotations")
local Button = require("lexeme/button")
local D = require("lexeme/draw")
local Definition = require("lexeme/definition")
local HandleDrag = require("lexeme/handle_drag")
local Marks = require("lexeme/marks")
local Headwords = require("lexeme/headwords")
local Languages = require("lexeme/languages")
local Menu = require("lexeme/menu")
local Toast = require("lexeme/toast")
local Translation = require("lexeme/translation")
local View = require("lexeme/view")
local Words = require("lexeme/words")

local Selection = View:extend{
    ui = nil,
    word = nil,
    results = nil, -- dictionary results; nil when no lookup was made
    searching = false, -- the dictionary is still looking the word up
    boxes = nil,
    -- Set when an existing highlight was tapped: the toolbar acts on it.
    highlight_index = nil,
    close_cb = nil,
    background = false,
}

-- The dictionary sheet as the Kindle lays it out at the bottom of the screen; it opens at the
-- top instead, in the reverse order, when it would cover the selection.
local SHEET_TOP, SHEET_H, TOP_SHIFT = 938, 758, 1042
local TAB_X = { 27, 227, 413, 589 }
local POPUP_W, POPUP_H, POPUP_GAP = 525, 93, 33
-- Without the Add to Lexeme button (Settings > Dictionaries > Show Add to Lexeme).
local SHORT_POPUP_W, ADD_W = 435, 90
local DICTIONARY, WIKIPEDIA, TRANSLATE = 1, 2, 3

function Selection:init()
    View.init(self)
    self.covers_fullscreen = false
    self.entry = Words.fromSelection(self.ui)
    -- Kept apart from the highlight's selection, which a cancelled lookup clears.
    local selected = self.ui.highlight.selected_text
    self.text = selected and selected.text and util.cleanupSelectedText(selected.text) or nil
    self.index = 1
    self.page = 1
    self.tab = DICTIONARY
    local full = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events.LexemePan = { GestureRange:new{ ges = "pan", range = full } }
    self.ges_events.LexemePanRelease = { GestureRange:new{ ges = "pan_release", range = full } }
    self.ges_events.LexemeHoldPan = { GestureRange:new{ ges = "hold_pan", range = full } }
    self.ges_events.LexemeHoldRelease = { GestureRange:new{ ges = "hold_release", range = full } }
    self.ges_events.LexemeMultiSwipe = { GestureRange:new{ ges = "multiswipe", range = full } }
end

-- A look-up still running is let go, and what it finds is dropped. KOReader clears the selection
-- when a look-up is cancelled within 3 seconds of starting; one kept is taken out of its hands first.
-- The cancel runs the rest of the look-up at once, so by its end KOReader is done with this sheet.
function Selection:dropLookup(keep_selection)
    local cancel = self.dismiss_callback
    self.dismiss_callback = nil
    if not cancel then return end
    local dict = self.ui.dictionary
    if keep_selection then dict.highlight = nil end
    cancel()
    if dict.lookup_progress_msg == self then dict.lookup_progress_msg = nil end
end

-- A lookup still running is cancelled with its sheet.
function Selection:stopSearching(keep_selection)
    self.closed = true
    self:dropLookup(keep_selection)
    self:stopTranslating()
    self:stopWikipedia()
end

-- The highlight tapped, while it is still the one selected. A look-up cancelled before its sheet
-- showed the definition would otherwise hand it to the next word looked up, and the A would
-- delete that highlight instead of making one.
function Selection.tappedHighlight(ui, index)
    local item = index and ui.annotation.annotations[index]
    local selected = ui.highlight.selected_text
    if not selected then return end
    if item and item.pos0 == selected.pos0 and item.pos1 == selected.pos1 then return index end
    -- One put back before it (Undo) has moved it on.
    for i, other in ipairs(index and ui.annotation.annotations or {}) do
        if other.drawer and other.pos0 == selected.pos0 and other.pos1 == selected.pos1 then return i end
    end
end

function Selection:close(refresh)
    if self.html then self.html:free() end
    View.close(self, refresh)
    self:stopSearching()
    self.ui.highlight:clear()
    self.ui.highlight.selected_text = nil
    UIManager:setDirty(self.ui.dialog, "ui")
    if self.close_cb then self.close_cb() end
    -- A look-up's definitions and bitmaps are garbage now.
    require("lexeme/memory").soon()
end

function Selection:onTapOutside()
    self:close()
end

function Selection:sheetAtTop()
    local bottom = 0
    for _, box in ipairs(self.boxes or {}) do bottom = math.max(bottom, box.y + box.h) end
    return bottom + D.s(60) > Screen:getHeight() - D.s(SHEET_H)
end

-- The sheet's top and bottom edges on screen.
function Selection:sheetSpan()
    if self:sheetAtTop() then return 0, D.s(SHEET_H) end
    return Screen:getHeight() - D.s(SHEET_H), Screen:getHeight()
end

function Selection:render(bb, x, y, w, h)
    -- Taps anywhere but the toolbar and the sheet dismiss the selection.
    self:hit(x, y, w, h, function() self:close() end)
    -- While a handle is dragged, the Kindle shows only the marks.
    if self.dragging then return end
    if self:hasSheet() then self:paintSheet(bb, x, w) end
    self:paintPopup(bb, w)
end

-- Selection toolbar ---------------------------------------------------------------

-- Add to Lexeme in the toolbar and under each definition: shown while Lexeme is connected, unless
-- set otherwise in Settings > Dictionaries.
function Selection.showsAddButton()
    local shown = G_reader_settings:readSetting("lexeme_dictionary_add_button")
    if shown == nil then return require("lexeme/sync").isConnected() end
    return shown
end

-- What Look up opens: Translate, unless set to Dictionary in Settings > Dictionaries.
function Selection.lookUpTranslates()
    return G_reader_settings:readSetting("lexeme_look_up_opens") ~= "dictionary"
end

local function popupWidth()
    return D.s(Selection.showsAddButton() and POPUP_W or SHORT_POPUP_W)
end

-- Centred on the selection, above it while the dictionary takes the bottom of the screen and
-- below it otherwise, as on a Kindle; on the other side when it doesn't fit.
function Selection:popupPosition(screen_w)
    local w, h, gap = popupWidth(), D.s(POPUP_H), D.s(POPUP_GAP)
    local boxes = self.boxes or {}
    if #boxes == 0 then return math.floor((screen_w - w) / 2), D.s(400) end
    local left, right, top, bottom = math.huge, -math.huge, math.huge, -math.huge
    for _, box in ipairs(boxes) do
        left, right = math.min(left, box.x), math.max(right, box.x + box.w)
        top, bottom = math.min(top, box.y), math.max(bottom, box.y + box.h)
    end
    local px = math.floor((left + right - w) / 2)
    px = math.max(D.s(20), math.min(screen_w - w - D.s(20), px))
    local floor, limit = 0, Screen:getHeight()
    local sheet = self:hasSheet()
    if sheet then
        local sheet_top, sheet_bottom = self:sheetSpan()
        if sheet_top == 0 then floor = sheet_bottom else limit = sheet_top end
    end
    local above, below = top - h - gap, bottom + gap
    local fits_above, fits_below = above >= floor + D.s(20), below + h <= limit - D.s(20)
    local py
    if sheet then
        py = (fits_above or not fits_below) and above or below
    else
        py = (fits_below or not fits_above) and below or above
    end
    -- A selection that fills the page, as one made across pages often does, has it over its text.
    return px, math.max(floor + D.s(20), math.min(limit - h - D.s(20), py))
end

function Selection:paintPopup(bb, screen_w)
    local px, py = self:popupPosition(screen_w)
    local w, h = popupWidth(), D.s(POPUP_H)
    local add = Selection.showsAddButton()
    self:hit(px, py, w, h, function() end)
    -- A highlight already: the A sits on black, and tapping it removes the highlight.
    local highlighted = self.highlight_index ~= nil
    local frame = add and "selection-toolbar" or "selection-toolbar-short"
    D.icon(bb, highlighted and frame .. "-highlighted" or frame, px, py, w, h)
    if highlighted then D.rect(bb, px + D.s(26), py + D.s(26), D.s(43), D.s(43), D.WHITE) end
    D.rect(bb, px + D.s(30), py + D.s(30), D.s(35), D.s(35), D.gray(221))
    D.textCenter(bb, px + D.s(47), py + D.s(59), D.face("medium", 34), "A")
    self:pressable(px, py, D.s(92), h, function() self:highlight() end)

    D.icon(bb, "kindle-note", px + D.s(115), py + D.s(29), D.s(37), D.s(37))
    self:pressable(px + D.s(92), py, D.s(86), h, function() self:note() end)

    local lookup_enabled = not self:hasSheet()
    D.text(bb, px + D.s(206), py + D.s(58), D.face("regular", 32), "Look up",
        lookup_enabled and D.BLACK or D.gray(119))
    if lookup_enabled then
        self:pressable(px + D.s(178), py, D.s(170), h, function()
            self:showTab(Selection.lookUpTranslates() and TRANSLATE or DICTIONARY)
        end)
    end

    local more_x = 438
    if add then
        D.icon(bb, "book-plus", px + D.s(376), py + D.s(30), D.s(34), D.s(34))
        self:pressable(px + D.s(348), py, D.s(ADD_W), h, function() self:addToLexeme() end)
    else
        more_x = more_x - ADD_W
    end

    D.icon(bb, "ellipsis-vertical", px + D.s(more_x + 20), py + D.s(25), D.s(45), D.s(45))
    self:pressable(px + D.s(more_x), py, w - D.s(more_x), h, function() self:openMore(px + w, py + h + D.s(8)) end)
end

function Selection:closeKeepingSelection()
    if self.html then self.html:free() end
    View.close(self, "ui")
    self:stopSearching(true)
end

-- The selected text, or the word looked up.
function Selection:selectedText()
    local selected = self.ui.highlight.selected_text
    local text = selected and selected.text and util.cleanupSelectedText(selected.text)
    if text and text ~= "" then return text end
    if self.text and self.text ~= "" then return self.text end
    return self.word
end

-- Lexeme's search screen, on the results for the word or selection.
function Selection:searchInBook()
    local text = self:selectedText()
    self:close()
    if text then require("lexeme/search").showBook(self.ui, text) end
end

--[[
Highlighting over existing highlights joins them into one, as on a Kindle: they
are removed and the selection grows to cover them, keeping their notes. In a book whose file was
replaced, a highlight can have an end that is no longer in it. crengine compares nothing with such a
place, so whether it overlaps isn't known, and it's left alone.
]]
local function absorbOverlapping(ui)
    local selected = ui.highlight.selected_text
    if not (ui.rolling and selected and selected.pos0 and selected.pos1) then return end
    local document = ui.document
    local function before(a, b) return document:compareXPointers(a, b) == 1 end
    local function reaches(a, b)
        local order = document:compareXPointers(b, a)
        return order ~= nil and order ~= -1
    end
    local pos0, pos1, notes, overlapping = selected.pos0, selected.pos1, {}, {}
    for i, item in ipairs(ui.annotation.annotations) do
        local overlaps = item.pos0 and item.pos1
            and reaches(item.pos1, selected.pos0) and reaches(selected.pos1, item.pos0)
        if overlaps then
            table.insert(overlapping, i)
            if before(item.pos0, pos0) then pos0 = item.pos0 end
            if before(pos1, item.pos1) then pos1 = item.pos1 end
            if item.note then table.insert(notes, item.note) end
        end
    end
    if #overlapping == 0 then return end
    local text = document:getTextFromXPointers(pos0, pos1)
    if not text or text == "" then return end
    for i = #overlapping, 1, -1 do ui.highlight:deleteHighlight(overlapping[i]) end
    selected.pos0, selected.pos1 = pos0, pos1
    selected.text = text
    if #notes > 0 then selected.note = table.concat(notes, "\n\n") end
end

-- Saves the selection as one highlight, joining any it overlaps; returns its index.
local function saveSelection(ui)
    -- One just removed, put back now, could end up under the new one.
    Annotations.forgetUndo()
    absorbOverlapping(ui)
    return ui.highlight:saveHighlight()
end

function Selection:highlight()
    local index = Selection.tappedHighlight(self.ui, self.highlight_index)
    local item = index and self.ui.annotation.annotations[index]
    if not item then saveSelection(self.ui) end
    self:close()
    if item then Annotations.remove(self.ui, item, Annotations.removedMessage(item)) end
end

-- A new highlight made only for the note goes again if the note is left empty; one that took in
-- highlights already there stays, as they would be lost with it.
function Selection:note()
    local annotations = self.ui.annotation.annotations
    local before = #annotations
    local tapped = Selection.tappedHighlight(self.ui, self.highlight_index)
    local index = tapped or saveSelection(self.ui)
    local item = index and annotations[index]
    self:close("ui")
    if not item then return end
    local created = not tapped and #annotations == before + 1
    require("lexeme/note_editor").show(self.ui, index, created)
end

-- Adds the headword the dictionary shows: "absorb" for "absorbed".
function Selection:addToLexeme()
    local entry = self.entry or (self.word and { word = self.word })
    local shown = self.results and self.results[self.index]
    self:close()
    if not entry then return end
    if shown and shown.word and shown.word ~= "" then
        Headwords.remember(self.word, shown.word)
        entry.word = shown.word
    end
    if Words.add(entry) then
        require("lexeme/sync").soon()
        Toast.show("Added to Lexeme")
    else
        Toast.show("Already in Lexeme")
    end
end

function Selection:openMore(right, top)
    local hl = self.ui.highlight
    local items = {
        {
            text = "Copy",
            callback = function()
                local Device = require("device")
                if hl.selected_text then
                    Device.input.setClipboardText(util.cleanupSelectedText(hl.selected_text.text))
                end
                self:close()
            end,
        },
        { text = "Translate", callback = function() self:showTab(TRANSLATE) end },
        { text = "Wikipedia", callback = function() self:showTab(WIKIPEDIA) end },
        { text = "Search in book", callback = function() self:searchInBook() end },
    }
    -- Add to Lexeme only does something once the Kindle is connected to Lexeme (or the toolbar
    -- shows it, set so in Settings > Dictionaries); otherwise the word would wait for a sync that
    -- never comes.
    if require("lexeme/sync").isConnected() or Selection.showsAddButton() then
        table.insert(items, 1, { text = "Add to Lexeme", callback = function() self:addToLexeme() end })
    end
    Menu:new{ items = items, right = math.min(right, Screen:getWidth() - D.s(20)), top = top }:show()
end

-- Dictionary sheet ------------------------------------------------------------------

local TABS = { "Dictionary", "Wikipedia", "Translate", "Search" }

-- Every entry the shown dictionary has for the word, one under the other.
function Selection:entriesHtml()
    return Definition.entries(self.word, self.results, self.results[self.index].dict)
end

function Selection:htmlWidget(w, h)
    if self.html and self.html_index == self.index then return self.html end
    if self.html then self.html:free() end
    local result = self.results[self.index]
    self.html = HtmlBoxWidget:new{ dimen = Geom:new{ w = w, h = h } }
    self.html:setContent(self:entriesHtml(), Definition.stylesheet(result.css), D.s(30), false, nil,
        result.dictionary_resource_directory)
    self.html_index = self.index
    return self.html
end

function Selection:paintSheet(bb, x, w)
    local at_top = self:sheetAtTop()
    local sheet_top, sheet_bottom = self:sheetSpan()
    -- Everything from the tabs to the footer sits at the same place relative to this.
    local block = at_top and D.s(SHEET_TOP - TOP_SHIFT) or sheet_top
    -- The sheet keeps taps from the page under it. While it is still searching, a tap on it lets the
    -- look-up go, as a tap on the page does: a word held by mistake needn't be waited out.
    self:hit(x, sheet_top, w, sheet_bottom - sheet_top, function()
        if self.searching and self.tab == DICTIONARY then self:close() end
    end)
    D.rect(bb, x, sheet_top, w, sheet_bottom - sheet_top, D.WHITE)
    local edge_y = at_top and sheet_bottom - D.s(9) or sheet_top
    local handle_y = at_top and sheet_bottom - D.s(52) or sheet_top + D.s(52)
    D.rect(bb, x, edge_y, w, D.s(9))
    D.icon(bb, "sheet-handle", x + math.floor((w - D.s(111)) / 2) + D.s(1), handle_y, D.s(111), D.s(7))

    for i, label in ipairs(TABS) do
        local active = i == self.tab
        local tx = x + D.s(TAB_X[i])
        local tw = D.text(bb, tx, block + D.s(172), D.face(active and "bold" or "regular", 32), label)
        if active then
            -- The underline sits under the active tab.
            local ux, uw = tx - D.s(15), tw + D.s(30)
            if i == 1 then ux, uw = x + D.s(5), D.s(200) end
            D.rect(bb, ux, block + D.s(210), uw, D.s(9))
        else
            self:pressable(tx - D.s(20), block + D.s(122), tw + D.s(40), D.s(90), function()
                if label == "Search" then self:searchInBook() else self:showTab(i) end
            end, { x = tx - D.s(15), w = tw + D.s(30) })
        end
    end
    D.rect(bb, x + D.s(5), block + D.s(219), w - D.s(11), D.s(4))

    local content_top, content_h, content_w = block + D.s(257), D.s(350), D.s(1096)
    if self.tab == TRANSLATE then
        return self:paintTranslation(bb, x, w, block, content_top, content_w, content_h, at_top)
    end
    if self.tab == WIKIPEDIA then
        return self:paintWikipedia(bb, x, w, block, content_top, content_w, content_h, at_top)
    end
    self.shown_html, self.page_count = nil, nil
    if self.searching then
        D.text(bb, x + D.s(40), content_top + D.s(36), D.face("regular", 32), "Searching dictionary…")
    elseif #self.results == 0 and self.lookup_failed then
        local face = D.face("regular", 32)
        D.text(bb, x + D.s(40), content_top + D.s(40), face,
            "The dictionary couldn't open: the Kindle is short of memory.", D.BLACK, content_w)
        D.text(bb, x + D.s(40), content_top + D.s(92), face, "Try again in a moment.", D.BLACK, content_w)
    elseif #self.results == 0 then
        D.text(bb, x + D.s(40), content_top + D.s(40), D.face("regular", 32), "No definition found for “" ..
            (self.word or "") .. "”.", D.BLACK, content_w)
    else
        local html = self:htmlWidget(content_w, content_h)
        html:setPageNumber(self.page)
        html:paintTo(bb, x + D.s(40), content_top)
        self.shown_html, self.page_count = html, html.page_count
        self:paintScroll(bb, x + D.s(1192), block, html.page_count)
    end

    local footer = block + D.s(702)
    local link_face = D.face("regular", 30)
    if Selection.showsAddButton() then
        Button.paint(self, bb, x + D.s(40), footer - D.s(55),
            { label = "Add to Lexeme", size = 30, baseline = 55, pad = 72, h = 86, border = 2 },
            function() self:addToLexeme() end)
    end
    if self.searching then
        D.icon(bb, "ellipsis-vertical-gray", x + D.s(1201), footer - D.s(31), D.s(45), D.s(45))
        return
    end
    local dict = self.results[self.index] and self.results[self.index].dict
    if not dict then return end
    D.textRight(bb, x + D.s(1183), footer, link_face, dict, D.BLACK)
    D.icon(bb, "ellipsis-vertical", x + D.s(1201), footer - D.s(31), D.s(45), D.s(45))
    self:pressable(x + w - D.s(500), footer - D.s(50), D.s(500), D.s(80), function()
        self:openDictionaryMenu(x + w - D.s(7), footer, at_top)
    end, D.around(x + D.s(1224), footer - D.s(8), D.s(86), D.s(86)))
end

-- Wikipedia tab ------------------------------------------------------------------

-- The Wikipedia to look in: the language of the dictionary that has the word, else the book's.
function Selection:wikipediaLanguages()
    local result = self.results and self.results[self.index]
    local found = result and not result.no_result and Languages.ofDictionary(result.dict)
    local props = self.ui.doc_props
    local book = Languages.code(props and props.language)
    local list, seen = {}, {}
    for _, code in ipairs({ found or false, book or false, "en" }) do
        if code and not seen[code] then
            seen[code] = true
            table.insert(list, code)
        end
    end
    return list
end

-- The best match's title and introduction (plain text), asked in a subprocess like Translate; closing
-- the sheet cancels it. KOReader's Wikipedia client asks for thirty results with their images; the
-- subprocess, which has its own copy of it, asks for three and no images.
function Selection:fetchWikipedia()
    local text = self:selectedText()
    self.wikipedia, self.wikipedia_error, self.wikipedia_pages = nil, nil, nil
    if not text or text == "" then
        self.wikipedia_error = "failed"
        return
    end
    local NetworkMgr = require("ui/network/manager")
    if NetworkMgr:willRerunWhenOnline(function()
        if self.closed or self.tab ~= WIKIPEDIA then return end
        self:fetchWikipedia()
        self:refresh()
    end) then
        self.wikipedia_error = "offline"
        return
    end
    local lang = self.wikipedia_lang or self:wikipediaLanguages()[1]
    self.wikipedia_lang = lang
    self.wikipedia_busy = true
    local trap = {}
    self.wikipedia_trap = trap
    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local completed, result = Trapper:dismissableRunInSubprocess(function()
            local Wikipedia = require("ui/wikipedia")
            Wikipedia.wiki_search_params.gsrlimit = 3
            -- 1: KOReader's search for articles with their introductions (WIKIPEDIA_INTRO).
            local ok, found = pcall(Wikipedia.loadPage, Wikipedia, text, lang, 1, true)
            if not ok then return { error = "failed" } end
            local best
            for _, page in pairs(found and found.query and found.query.pages or {}) do
                if not best or (page.index or math.huge) < (best.index or math.huge) then best = page end
            end
            if not best then return { error = "none" } end
            return { title = best.title, extract = best.extract or "" }
        end, trap)
        trap.dismiss_callback = nil
        if self.wikipedia_trap ~= trap or self.closed then return end
        self.wikipedia_trap = nil
        self.wikipedia_busy = false
        if not completed then return end
        if type(result) == "table" and result.title then
            self.wikipedia = result
        else
            self.wikipedia_error = type(result) == "table" and result.error or "failed"
        end
        self.wikipedia_pages = nil
        self:refresh()
    end)
end

function Selection:stopWikipedia()
    local trap = self.wikipedia_trap
    self.wikipedia_trap = nil
    self.wikipedia_busy = false
    if trap and trap.dismiss_callback then trap.dismiss_callback() end
end

local function wikipediaName(lang)
    return Languages.name(lang) .. " Wikipedia"
end

function Selection:wikipediaPages(w, h)
    if not self.wikipedia_pages then
        local page = self.wikipedia
        local paragraphs = {
            { runs = { { kind = "bold", text = page.title, em = 36 } }, indent = 0, gap = 0 },
        }
        for line in page.extract:gmatch("[^\n]+") do
            local text = util.trim(line)
            if text ~= "" then
                table.insert(paragraphs,
                    { runs = { { kind = "regular", text = text, em = 30 } }, indent = 0, gap = 12 })
            end
        end
        self.wikipedia_pages = Translation.pages(paragraphs, w, h)
    end
    return self.wikipedia_pages
end

function Selection:paintWikipedia(bb, x, w, block, content_top, content_w, content_h, at_top)
    local face = D.face("regular", 32)
    self.shown_html, self.page_count = nil, nil
    local word = self:selectedText() or ""
    if self.wikipedia_busy then
        D.text(bb, x + D.s(40), content_top + D.s(36), face, "Searching Wikipedia…")
    elseif self.wikipedia then
        self:paintPages(bb, x, block, content_top, content_w, self:wikipediaPages(content_w, content_h))
    else
        local message = self.wikipedia_error == "offline" and "Wikipedia needs a Wi-Fi connection."
            or self.wikipedia_error == "none" and "No Wikipedia article found for “" .. word .. "”."
            or "Wikipedia isn't available right now. Try again later."
        D.text(bb, x + D.s(40), content_top + D.s(36), face, message, D.BLACK, content_w)
    end

    local footer = block + D.s(702)
    local lang = self.wikipedia_lang or self:wikipediaLanguages()[1]
    D.textRight(bb, x + D.s(1183), footer, D.face("regular", 30), wikipediaName(lang), D.BLACK)
    D.icon(bb, "ellipsis-vertical", x + D.s(1201), footer - D.s(31), D.s(45), D.s(45))
    self:pressable(x + w - D.s(500), footer - D.s(50), D.s(500), D.s(80), function()
        self:openWikipediaMenu(x + w - D.s(7), footer, at_top)
    end, D.around(x + D.s(1224), footer - D.s(8), D.s(86), D.s(86)))
end

-- The word in another of the Wikipedias it could be in.
function Selection:openWikipediaMenu(right, footer, below)
    local items = {}
    for _, lang in ipairs(self:wikipediaLanguages()) do
        if lang ~= self.wikipedia_lang then
            table.insert(items, { text = "Look up in " .. wikipediaName(lang), callback = function()
                self:stopWikipedia()
                self.wikipedia, self.wikipedia_error, self.wikipedia_pages = nil, nil, nil
                self.wikipedia_lang = lang
                self.page = 1
                self:fetchWikipedia()
                self:refresh()
            end })
        end
    end
    if #items == 0 then return end
    if below then
        Menu:new{ items = items, right = right, top = footer + D.s(34) }:show()
    else
        Menu:new{ items = items, right = right, bottom = footer - D.s(60) }:show()
    end
end

-- Translate tab ------------------------------------------------------------------

function Selection:hasSheet()
    return self.results ~= nil or self.searching or self.tab == TRANSLATE or self.tab == WIKIPEDIA
end

function Selection:showTab(i)
    if i == DICTIONARY and not self.results and not self.searching then
        -- Nothing looked up yet: the Dictionary tab looks the selection up.
        local text = self:selectedText()
        local boxes = self.boxes
        self:closeKeepingSelection()
        if self.ui.highlight.selected_text then
            self.ui.highlight:lookupDict()
        elseif text then
            self.ui.dictionary:onLookupWord(text, false, boxes)
        end
        return
    end
    self.tab = i
    self.page = 1
    if i == TRANSLATE and not self.translation and not self.translating then self:translate() end
    if i == WIKIPEDIA and not self.wikipedia and not self.wikipedia_busy then self:fetchWikipedia() end
    UIManager:setDirty(self.ui.dialog, "ui")
    self:refresh()
end

function Selection:stopTranslating()
    local trap = self.translation_trap
    self.translation_trap = nil
    self.translating = false
    if trap and trap.dismiss_callback then trap.dismiss_callback() end
end

-- Forgets what Translate and Wikipedia found, for a new selection.
function Selection:resetTranslation()
    self:stopTranslating()
    self.translation, self.translation_error, self.translation_pages = nil, nil, nil
    self:stopWikipedia()
    self.wikipedia, self.wikipedia_error, self.wikipedia_pages, self.wikipedia_lang = nil, nil, nil, nil
    self.tab = DICTIONARY
end

-- Asks the translation service in a subprocess, so the sheet stays responsive; closing the
-- sheet cancels it.
function Selection:translate()
    local text = self:selectedText()
    self.translation, self.translation_error = nil, nil
    if not text or text == "" then
        self.translation_error = "failed"
        return
    end
    local NetworkMgr = require("ui/network/manager")
    local rerun = function()
        if self.closed or self.tab ~= TRANSLATE then return end
        self:translate()
        self:refresh()
    end
    if NetworkMgr:willRerunWhenOnline(rerun) then
        self.translation_error = "offline"
        return
    end
    local source, target = Translation.languages()
    self.translation_source, self.translation_target = source, target
    self.translating = true
    local trap = {}
    self.translation_trap = trap
    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local completed, result = Trapper:dismissableRunInSubprocess(function()
            return Translation.fetch(text, source, target)
        end, trap)
        trap.dismiss_callback = nil
        if self.translation_trap ~= trap or self.closed then return end
        self.translation_trap = nil
        self.translating = false
        if not completed then return end
        if type(result) == "table" and not result.error then
            self.translation = result
        else
            self.translation_error = type(result) == "table" and result.error or "failed"
        end
        self.translation_pages = nil
        self:refresh()
    end)
end

function Selection:translationPages(w, h)
    if not self.translation_pages then
        local paragraphs = Translation.paragraphs(self.translation, self.translation_source, self.translation_target)
        self.translation_pages = Translation.pages(paragraphs, w, h)
    end
    return self.translation_pages
end

-- One page of Translation.pages, with its scroll arrows.
function Selection:paintPages(bb, x, block, content_top, content_w, pages)
    self.page = math.min(self.page, #pages)
    local left = x + D.s(40)
    for _, line in ipairs(pages[self.page]) do
        local top = content_top + line.y
        if line.rule then
            D.rect(bb, left, top + D.s(6), content_w, D.s(2), D.gray(153))
        else
            local baseline = top + math.floor(line.h * 0.75)
            for _, word in ipairs(line.words) do
                if word.style ~= "hidden" then
                    D.text(bb, left + word.x, baseline, word.face, word.text,
                        word.style == "gray" and D.gray(85) or D.BLACK)
                end
            end
        end
    end
    self.page_count = #pages
    self:paintScroll(bb, x + D.s(1192), block, #pages)
end

local TRANSLATION_MESSAGES = {
    offline = "Translation needs a Wi-Fi connection.",
    failed = "Translation isn't available right now. Try again later.",
}

function Selection:paintTranslation(bb, x, w, block, content_top, content_w, content_h, at_top)
    local face = D.face("regular", 32)
    self.shown_html, self.page_count = nil, nil
    if self.translating then
        D.text(bb, x + D.s(40), content_top + D.s(36), face, "Translating…")
    elseif not self.translation then
        D.text(bb, x + D.s(40), content_top + D.s(36), face,
            TRANSLATION_MESSAGES[self.translation_error] or TRANSLATION_MESSAGES.failed, D.BLACK, content_w)
    else
        self:paintPages(bb, x, block, content_top, content_w, self:translationPages(content_w, content_h))
    end

    local footer = block + D.s(702)
    D.textRight(bb, x + D.s(1183), footer, D.face("regular", 30), "Google Translate", D.BLACK)
    D.icon(bb, "ellipsis-vertical", x + D.s(1201), footer - D.s(31), D.s(45), D.s(45))
    self:pressable(x + w - D.s(500), footer - D.s(50), D.s(500), D.s(80), function()
        self:openTranslationMenu(x + w - D.s(7), footer, at_top)
    end, D.around(x + D.s(1224), footer - D.s(8), D.s(86), D.s(86)))
end

function Selection:openTranslationMenu(right, footer, below)
    local current = self.translation_target or Translation.languages()
    local items = {}
    for _, lang in ipairs(Translation.TARGETS) do
        if lang ~= current then
            table.insert(items, { text = "Translate into " .. Translation.languageName(lang), callback = function()
                G_reader_settings:saveSetting("translator_to_language", lang)
                self:resetTranslation()
                self:showTab(TRANSLATE)
            end })
        end
    end
    if below then
        Menu:new{ items = items, right = right, top = footer + D.s(34) }:show()
    else
        Menu:new{ items = items, right = right, bottom = footer - D.s(60) }:show()
    end
end

-- The arrows and the Kindle's hatched scrollbar beside the definition.
function Selection:paintScroll(bb, left, block, pages)
    local up, down = self.page > 1, self.page < pages
    local arrow_w, arrow_h = D.s(35), D.s(21)
    D.icon(bb, up and "triangle-up" or "triangle-up-gray", left, block + D.s(263), arrow_w, arrow_h)
    D.icon(bb, down and "triangle-down" or "triangle-down-gray", left, block + D.s(582), arrow_w, arrow_h)
    self:pressable(left - D.s(40), block + D.s(233), D.s(110), D.s(90), function() self:turn(-1) end,
        D.around(left + D.s(17), block + D.s(273), D.s(101), D.s(101)))
    self:pressable(left - D.s(40), block + D.s(552), D.s(110), D.s(90), function() self:turn(1) end,
        D.around(left + D.s(17), block + D.s(592), D.s(101), D.s(101)))
    if pages <= 1 then return end
    local track_x, track_top, track_bottom = left + D.s(12), block + D.s(326), block + D.s(538)
    for ty = track_top, track_bottom do
        local dx = 4 - (ty - track_top + 1) % 5
        bb:setPixel(track_x + dx, ty, D.BLACK)
        bb:setPixel(track_x + dx + 5, ty, D.BLACK)
    end
    local span = track_bottom - track_top + 1
    local thumb_h = math.max(D.s(20), math.floor(span / pages))
    local thumb_y = track_top + math.floor((span - thumb_h) * (self.page - 1) / (pages - 1))
    D.roundRect(bb, track_x + D.s(1), thumb_y, D.s(9), thumb_h, D.BLACK, D.s(4))
end

function Selection:turn(delta)
    if not self.page_count then return end
    local page = math.max(1, math.min(self.page_count, self.page + delta))
    if page == self.page then return end
    self.page = page
    if self.shown_html then self.shown_html:freeBb() end
    self:refresh()
end

-- Dragging a handle moves that end of the selection, as on a Kindle --------------------

-- The ends of the selection on screen, and the handles' centres.
function Selection:ends()
    local boxes = self.boxes or {}
    if #boxes == 0 then return end
    local first, last = boxes[1], boxes[1]
    for _, box in ipairs(boxes) do
        if box.y < first.y or (box.y == first.y and box.x < first.x) then first = box end
        if box.y > last.y or (box.y == last.y and box.x > last.x) then last = box end
    end
    local start_pos = { x = first.x + 2, y = first.y + math.floor(first.h / 2) }
    local end_pos = { x = last.x + last.w - 3, y = last.y + math.floor(last.h / 2) }
    local start_handle = { x = first.x, y = first.y - D.s(14) }
    local end_handle = { x = last.x + last.w - 2, y = last.y + last.h + D.s(20) }
    return start_pos, end_pos, start_handle, end_handle
end

-- The ends of the selection that are on this page: one made across pages (lexeme/across.lua) has
-- no handle where it goes on over the page.
function Selection:shownEnds()
    if not Across.enabled() then return true, true end
    local before, after = Across.spans(self.ui, self.ui.highlight.selected_text)
    return not before, not after
end

function Selection:handleAt(pos)
    if not self.ui.rolling then return end
    local _, _, start_handle, end_handle = self:ends()
    if not start_handle then return end
    local has_start, has_end = self:shownEnds()
    local reach = D.s(50)
    local function near(p) return math.abs(pos.x - p.x) <= reach and math.abs(pos.y - p.y) <= reach end
    if has_end and near(end_handle) then return "end" end
    if has_start and near(start_handle) then return "start" end
end

function Selection:dragTo(pos)
    local hl = self.ui.highlight
    if self.handle_drag then pos = HandleDrag.target(self.handle_drag, pos) end
    local selected
    if self.drag_anchor then
        -- The other end is on another page: the selection is made from it.
        selected = Across.selectTo(self.ui.document, self.drag_anchor, pos)
    else
        local start_pos, end_pos = self.drag_start, self.drag_end
        if self.dragging == "end" then end_pos = pos else start_pos = pos end
        selected = self.ui.document:getTextFromPositions(start_pos, end_pos)
    end
    if not (selected and selected.sboxes and #selected.sboxes > 0) then return end
    --[[
    Every touch report comes here, dozens a second. The page is drawn again only when the selection
    changes, as KOReader does for its own drags, and only the rows the marks were and are on are
    refreshed. A redraw paints the page, then the marks, the clock and the footer over it; redrawn
    and refreshed whole at every report, faster than the screen could show it, the screen kept
    showing the page between the two: underlines, clock and footer blinked.

    The screen is refreshed in black and white ("fast"), as KOReader does while a page is panned.
    The handle hangs over the next line, so where it moves letters' grey edges change too, and in
    "ui" the screen then picks its slow greyscale mode: about 350 ms a change on a Paperwhite 5,
    against 213 ms in the fast one, and KOReader waited for each before reading the finger again. A first selection
    changes only black lines on white, which the screen draws in its fast mode by itself.
    endDrag() draws the page in full quality once the finger lifts.
    ]]
    local was = hl.selected_text
    local same = was and selected.pos0 and was.pos0 == selected.pos0 and was.pos1 == selected.pos1
    if self.drag_painted and same then return end
    local before = Marks.rows(self.ui)
    hl.selected_text = selected
    self.boxes = selected.sboxes
    self.highlight_index = nil
    if self.drag_painted then
        local after = Marks.rows(self.ui)
        local rows = before and after and before:combine(after) or after or before
        UIManager:setDirty(self.ui.dialog, "fast", rows)
    else
        -- The first takes the toolbar and the sheet away, until the finger lifts.
        self.drag_painted = true
        UIManager:setDirty(self.ui.dialog, "fast")
        self:refresh("fast")
    end
end

-- How often a dragged handle moves the selection: as often as KOReader moves its own under the
-- finger (ReaderHighlight's hold_pan rate), 5 times a second on e-ink, about as often as the screen
-- can draw a change (213 ms on a Paperwhite 5). Drawn more often, changes queued up behind the one
-- being drawn and the selection trailed the finger further.
local function dragInterval()
    local rate = G_reader_settings:readSetting("hold_pan_rate") or (Screen.low_pan_rate and 5.0 or 30.0)
    return time.s(1 / rate)
end

-- The finger's moves while a handle is dragged: the first at once, then the latest at most once
-- each dragInterval(). KOReader drops the moves in between; here the last one is always drawn, or
-- a finger that stopped would leave the selection short of it.
function Selection:dragSoon(pos)
    self.drag_next = pos
    if self.drag_waiting then return end
    local wait = self.drag_at and self.drag_at + dragInterval() - time.now() or 0
    if wait > 0 then
        self.drag_waiting = true
        UIManager:scheduleIn(time.to_s(wait), self.drag_later)
    else
        self:dragNext()
    end
end

function Selection:dragNext()
    self.drag_waiting = nil
    local pos = self.drag_next
    self.drag_next = nil
    if pos and self.dragging and not self.closed then
        self.drag_at = time.now()
        self:dragTo(pos)
    end
end

function Selection:endDrag()
    -- The drag drew in black and white (see dragTo()): the whole screen is drawn again in full
    -- quality, greys included. "[partial]" is the page turn's refresh, kept out of KOReader's count
    -- of them, so it never becomes a flashing one.
    if self.drag_painted then UIManager:setDirty(nil, "[partial]") end
    if self.drag_waiting then UIManager:unschedule(self.drag_later) end
    self.drag_waiting, self.drag_next, self.drag_at = nil, nil, nil
    self.dragging = nil
    self.handle_drag = nil
    self.drag_painted = nil
    local selected = self.ui.highlight.selected_text
    if not (selected and selected.text) then return end
    local text = util.cleanupSelectedText(selected.text)
    -- A word still being looked up isn't the selection any more: its definition would come in for it.
    if self.searching then
        self.searching = false
        self:dropLookup(true)
    end
    -- On the Translate tab the new selection is translated in its place.
    if (self.tab == TRANSLATE or self.tab == WIKIPEDIA) and text ~= "" then
        local tab = self.tab
        self.text = text
        self:resetTranslation()
        self:showTab(tab)
        return
    end
    if text ~= "" and not text:find("%s") then
        self:closeKeepingSelection()
        self.ui.highlight:lookupDict()
        return
    end
    if self.html then self.html:free() end
    self.html = nil
    self.results = nil
    self.word = nil
    self.text = text
    self:resetTranslation()
    self.entry = Words.fromSelection(self.ui)
    self:refresh()
end

function Selection:startDrag(pos)
    local which = self:handleAt(pos)
    if not which then return false end
    self.dragging = which
    self.drag_painted = nil
    self.drag_waiting, self.drag_next, self.drag_at = nil, nil, nil
    self.drag_later = self.drag_later or function() self:dragNext() end
    self.drag_start, self.drag_end = self:ends()
    -- The end keeps its offset from the finger, and its line until the finger is well past it.
    local selected_now = self.ui.highlight.selected_text or {}
    local at = HandleDrag.wordMiddle(self.ui.document, selected_now.pos0, selected_now.pos1, which == "end")
        or (which == "end" and self.drag_end or self.drag_start)
    -- In scroll view the screen isn't a page: the end goes where the finger points, as before.
    local rows = {}
    if self.ui.view.view_mode == "page" then
        local ok, page_rows = pcall(HandleDrag.pageRows, self.ui.document)
        if ok then rows = page_rows end
    end
    self.handle_drag = HandleDrag.start(rows, at, pos)
    local has_start, has_end = self:shownEnds()
    local selected = self.ui.highlight.selected_text
    self.drag_anchor = nil
    if not (has_start and has_end) and selected then
        self.drag_anchor = which == "end" and selected.pos0 or selected.pos1
    end
    return true
end

-- A drag up or down the definition turns its page, as a quick swipe does, however it was made:
-- slowly (KOReader makes that a pan), after the finger rested (a hold), or bending on the way.
function Selection:swipeSheet(from, to)
    if not (from and to and self:hasSheet()) then return false end
    local sheet_top, sheet_bottom = self:sheetSpan()
    if from.y < sheet_top or from.y > sheet_bottom then return false end
    local dx, dy = to.x - from.x, to.y - from.y
    if math.abs(dy) < D.s(40) or math.abs(dy) <= math.abs(dx) then return false end
    self:turn(dy < 0 and 1 or -1)
    return true
end

function Selection:onLexemePan(_, ges)
    if not self.dragging and not self:startDrag(ges.start_pos or ges.pos) then
        self.swipe_from = ges.start_pos or ges.pos
        return true
    end
    self:dragSoon(ges.pos)
    return true
end

function Selection:onLexemePanRelease(_, ges)
    if not self.dragging then
        local from = self.swipe_from
        self.swipe_from = nil
        self:swipeSheet(from, ges.pos)
        return true
    end
    self:dragTo(ges.pos)
    self:endDrag()
    return true
end

-- A finger that rests on a handle before moving it makes a hold.
function Selection:onLexemeHold(arg, ges)
    self.swipe_from = nil
    if self:startDrag(ges.pos) then return true end
    self.swipe_from = ges.pos
    return View.onLexemeHold(self, arg, ges)
end

function Selection:onLexemeHoldPan(_, ges)
    if self.dragging then self:dragSoon(ges.pos) end
    return true
end

function Selection:onLexemeHoldRelease(_, ges)
    return self:onLexemePanRelease(_, ges)
end

-- A handle dragged quickly along a bent path, or a bent swipe on the definition.
function Selection:onLexemeMultiSwipe(_, ges)
    if self.dragging then
        self:dragTo(ges.end_pos or ges.pos)
        self:endDrag()
        return true
    end
    if self:swipeSheet(ges.pos, ges.end_pos) then return true end
end

function Selection:onSwipe(direction, ges)
    if self.dragging or self:startDrag(ges.pos) then
        self:dragTo(ges.end_pos)
        self:endDrag()
        return true
    end
    local sheet_top, sheet_bottom = self:sheetSpan()
    -- On a highlight, the toolbar goes and the page turns, as in Amazon's reader. KOReader doesn't
    -- pass on a gesture the view on top had, so it goes to the reader from here.
    if not self:hasSheet() and self.highlight_index and Across.enabled() then
        self:close()
        self.ui:handleEvent(Event:new("Gesture", ges))
        return true
    end
    if not self:hasSheet() or ges.pos.y < sheet_top or ges.pos.y > sheet_bottom then return end
    if direction == "north" then self:turn(1) elseif direction == "south" then self:turn(-1) end
    return true
end

-- Below the ⋮ on a sheet at the top, above it on one at the bottom.
-- Each dictionary with an entry for the word, and where its entries start in the results.
function Selection:dictionaries()
    local seen, list = {}, {}
    for i, result in ipairs(self.results) do
        if result.dict and not seen[result.dict] then
            seen[result.dict] = true
            table.insert(list, { name = result.dict, index = i })
        end
    end
    return list
end

-- A menu that opens from the footer: below it on a sheet at the top, above it on one at the bottom.
local function footerMenu(items, right, footer, below)
    if below then
        Menu:new{ items = items, right = right, top = footer + D.s(34) }:show()
    else
        Menu:new{ items = items, right = right, bottom = footer - D.s(60) }:show()
    end
end

function Selection:openDictionaryMenu(right, footer, below)
    footerMenu({
        {
            text = "Change dictionary",
            enabled = #self:dictionaries() > 1,
            callback = function() self:chooseDictionary(right, footer, below) end,
        },
    }, right, footer, below)
end

-- A dictionary picked for a word stays the book's first from then on, as on a Kindle.
local function preferDictionary(ui, name)
    local dictionary = ui.dictionary
    if not (dictionary and dictionary.preferred_dictionaries and name) then return end
    local preferred = dictionary.preferred_dictionaries
    for i = #preferred, 1, -1 do
        if preferred[i] == name then table.remove(preferred, i) end
    end
    table.insert(preferred, 1, name)
    dictionary:updateSdcvDictNamesOptions()
end

function Selection:chooseDictionary(right, footer, below)
    local items = {}
    for _, dict in ipairs(self:dictionaries()) do
        table.insert(items, { text = dict.name, callback = function()
            self.index = dict.index
            self.page = 1
            preferDictionary(self.ui, dict.name)
            require("lexeme/vocabulary").relabel(self.word, dict.name)
            self:refresh()
        end })
    end
    footerMenu(items, right, footer, below)
end

-- The selection's boxes on screen, from the highlight still being made.
local function selectedBoxes(ui)
    local selected = ui.highlight.selected_text
    if not (selected and selected.sboxes) then return {} end
    if not ui.paging then return selected.sboxes end
    local page = selected.pos0 and selected.pos0.page or ui.view.state.page
    local boxes = {}
    for i, box in ipairs(selected.sboxes) do boxes[i] = ui.view:pageToScreenTransform(page, box) end
    return boxes
end

-- The sheet as the Kindle opens it while it looks the word up; `found` fills it in.
function Selection.showSearching(ui, word)
    -- The highlight tapped goes with this look-up only, cancelled or not.
    local tapped = ui.highlight.lexeme_tapped_index
    ui.highlight.lexeme_tapped_index = nil
    local selection = Selection:new{
        ui = ui,
        word = word,
        searching = true,
        boxes = selectedBoxes(ui),
        highlight_index = Selection.tappedHighlight(ui, tapped),
    }
    UIManager:show(selection, "ui")
    return selection
end

function Selection:found(opts)
    -- Closed, or let go for a new selection.
    if self.closed or not self.searching then return end
    self.dismiss_callback = nil
    self.searching = false
    self.word, self.results, self.close_cb = opts.word, opts.results, opts.close_cb
    self.boxes = opts.boxes or self.boxes
    self.highlight_index = Selection.tappedHighlight(self.ui, opts.highlight_index)
    if self.results[1] then Headwords.remember(self.word, self.results[1].word) end
    UIManager:setDirty(self.ui.dialog, "ui")
    self:refresh()
end

function Selection.show(ui, opts)
    local selection = Selection:new{
        ui = ui,
        word = opts.word,
        results = opts.results,
        boxes = opts.boxes,
        highlight_index = Selection.tappedHighlight(ui, opts.highlight_index),
        close_cb = opts.close_cb,
    }
    if opts.results and opts.results[1] then Headwords.remember(opts.word, opts.results[1].word) end
    UIManager:show(selection, "ui")
    return selection
end

return Selection
