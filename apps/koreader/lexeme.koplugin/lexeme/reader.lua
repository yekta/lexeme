-- Puts the Kindle reading chrome on KOReader's reader.
local UIManager = require("ui/uimanager")
local util = require("util")
local lfs = require("libs/libkoreader-lfs")

local Across = require("lexeme/across")
local Fault = require("lexeme/fault")
local Footer = require("lexeme/footer")
local HighlightPositions = require("lexeme/highlight_positions")
local Layout = require("lexeme/layout")
local Marks = require("lexeme/marks")
local Notes = require("lexeme/notes")
local Quick = require("lexeme/quick")
local ReadMark = require("lexeme/read_mark")
local Reading = require("lexeme/reading")
local Selection = require("lexeme/selection")
local Toolbar = require("lexeme/toolbar")
local Vocabulary = require("lexeme/vocabulary")
local Zones = require("lexeme/zones")

local Reader = {}

local function actions(ui)
    return {
        back = function() ui:onHome() end,
        aa = function() require("lexeme/aa").show(ui) end,
        ["goto"] = function() require("lexeme/goto").show(ui) end,
        notebook = function() require("lexeme/notebook").show(ui) end,
        search = function() require("lexeme/search").showBook(ui) end,
        pages = function() require("lexeme/pagegrid").show(ui) end,
        quick = function()
            Quick:new{ open_settings = function()
                require("lexeme/settings").show()
            end }:show()
        end,
        more_items = function()
            return {
                { text = "Vocabulary Builder", callback = function() require("lexeme/vocabulary_screen").show(ui) end },
                {
                    text = "About this book",
                    callback = function() require("lexeme/about").open(ui.document.file, ui) end,
                },
                {
                    text = "Recent books",
                    enabled = #require("lexeme/recent").paths(ui.document.file, 1) > 0,
                    callback = function() require("lexeme/recent").show(ui) end,
                },
                { text = "Translate page", callback = function() require("lexeme/page_translation").open(ui) end },
                { text = "Settings", callback = function() require("lexeme/settings").show() end },
            }
        end,
    }
end

-- The book's actions in the sheet its cover opens on Home, in place of KOReader's end-of-book dialog.
local function showEndOfBook(ui)
    local LibrarySheets = require("lexeme/library_sheets")
    local book = require("lexeme/books").forPath(ui.document.file)
    book.status = ui.doc_settings:readSetting("summary").status
    book.percent = 1
    local sheet = LibrarySheets.BookSheet:extend{}
    function sheet:items()
        return {
            {
                text = book.status == "complete" and "Mark as unread" or "Mark as read",
                callback = function() ReadMark.set(book, book.status ~= "complete", ui.doc_settings) end,
            },
            { text = "Go to beginning", callback = function() ui.gotopage:onGoToBeginning() end },
            { text = "About this book", callback = function() require("lexeme/about").open(book.path, ui) end },
            { text = "Go to Home", callback = function() ui:onHome() end },
        }
    end
    sheet:new{ book = book }:show()
    return true
end

-- A saved highlight's boxes on the screen, and its boxes as a selection keeps them (on the screen in
-- a book, on the page in a PDF); nil for one that can't be shown.
local function highlightBoxes(ui, item)
    if not (item and item.pos0 and item.pos1) then return nil end
    if ui.rolling then
        local boxes = ui.document:getScreenBoxesFromPositions(item.pos0, item.pos1, true)
        return boxes, boxes
    end
    local page = ui.paging and item.pos0.page
    local page_boxes = page and ui.document:getPageBoxesFromPositions(page, item.pos0, item.pos1)
    if not (page_boxes and #page_boxes > 0) then return nil end
    local boxes = {}
    for _, box in ipairs(page_boxes) do
        local on_screen = ui.view:pageToScreenTransform(page, box)
        if on_screen then table.insert(boxes, on_screen) end
    end
    if #boxes == 0 then return nil end
    return boxes, page_boxes
end

function Reader.install(ui)
    local footer = ui.view.footer
    footer:disableFooter()
    footer.reclaim_height = true
    ui:unRegisterTouchZones({ { id = "readerfooter_tap" }, { id = "readerfooter_hold" } })
    ui.view:registerViewModule("lexeme_footer", Fault.guarded(Footer:new{ ui = ui }))
    -- The Kindle never marks the corner while it relays out a book.
    ui.view.flipping.paintTo = function() end

    local toolbar_actions = actions(ui)
    Toolbar.actions_for[ui] = toolbar_actions
    local function showToolbar()
        Toolbar.show(ui, toolbar_actions)
        return true
    end
    ui.menu.onTapShowMenu = showToolbar
    ui.menu.onSwipeShowMenu = function(_, ges)
        if ges.direction ~= "south" then return end
        toolbar_actions.quick()
        return true
    end
    ui.config.onTapShowConfigMenu = function() end
    ui.config.onSwipeShowConfigMenu = function() end

    -- Selections and highlights look like the Kindle's: no fill on selected text, marks
    -- around it instead, and highlights in the Kindle's grey.
    ui.view:registerViewModule("lexeme_marks", Fault.guarded(Marks:new{ ui = ui }))
    ui.view:registerViewModule("lexeme_vocab_marks", require("lexeme/vocab_marks"):new{ ui = ui })
    ui.view.drawTempHighlight = function() end
    ui.view.highlight.lighten_factor = 71 / 255
    local draw_highlight_rect = ui.view.drawHighlightRect
    -- crengine's word boxes reach a pixel past the Kindle's on either side.
    ui.view.drawHighlightRect = function(view, bb, x, y, rect, drawer, color, draw_note_mark)
        if drawer == "lighten" then color = nil end
        rect = { x = rect.x + 1, y = rect.y, w = math.max(1, rect.w - 2), h = rect.h }
        return draw_highlight_rect(view, bb, x, y, rect, drawer, color, draw_note_mark)
    end
    HighlightPositions.install(ui)
    require("lexeme/note_marks").install(ui)
    if ui.rolling then
        -- crengine never draws the selection, so these use the class's own functions: KOReader's
        -- copies on the document throw away the page bitmap it keeps, and the page is drawn again.
        local CreDocument = require("document/credocument")
        local document = ui.document
        document.getTextFromPositions = function(doc, pos0, pos1)
            return CreDocument.getTextFromPositions(doc, pos0, pos1, true)
        end
        document.getWordFromPosition = function(doc, pos)
            return CreDocument.getWordFromPosition(doc, pos, true)
        end
        document.getTextFromXPointers = function(doc, pos0, pos1)
            return CreDocument.getTextFromXPointers(doc, pos0, pos1, false)
        end
        -- Only marks crengine draws itself (a link's target, KOReader's search) need the page drawn again.
        local crengine_marks = false
        local highlight_xpointer, find_text = document.highlightXPointer, document.findText
        document.highlightXPointer = function(doc, xp)
            if xp then crengine_marks = true end
            return highlight_xpointer(doc, xp)
        end
        document.findText = function(...)
            crengine_marks = true
            return find_text(...)
        end
        local clear_selection = document.clearSelection
        document.clearSelection = function(doc)
            if not crengine_marks then return CreDocument.clearSelection(doc) end
            crengine_marks = false
            return clear_selection(doc)
        end
        -- A hold opens the image viewer only for a picture under the finger.
        require("lexeme/held_image").install(ui)
    end

    -- As on a Kindle: a held word is only underlined, and its handles come with the release.
    local on_hold, on_hold_release = ui.highlight.onHold, ui.highlight.onHoldRelease
    ui.highlight.onHold = function(self, arg, ges)
        self.lexeme_holding = true
        local handled = on_hold(self, arg, ges)
        -- Nothing held (a picture opened instead): no release comes here to end the hold.
        if not self.hold_pos then self.lexeme_holding = nil end
        -- KOReader gives a held word one box around all of it, which for a word hyphenated
        -- across two lines covers both lines whole; it gets one box per line instead.
        local selected = self.selected_text
        if ui.rolling and selected and selected.pos0 and selected.pos1 then
            local boxes = ui.document:getScreenBoxesFromPositions(selected.pos0, selected.pos1, true)
            if #boxes > 1 then selected.sboxes = boxes end
        end
        Marks.refresh(ui)
        return handled
    end
    ui.highlight.onHoldRelease = function(self)
        -- A word held long is still looked up, as on a Kindle: KOReader would show the toolbar.
        if self.is_word_selection and self.long_hold_reached then
            self.long_hold_reached = false
            -- KOReader's long-hold mark in the corner goes, as it would have.
            UIManager:setDirty(self.dialog, "ui", self.view.flipping:getRefreshRegion())
        end
        if self.lexeme_holding then
            self.lexeme_holding = nil
            Marks.refresh(ui)
            UIManager:forceRePaint()
        end
        return on_hold_release(self)
    end

    -- Selecting across pages as Amazon's reader does, when set so.
    Across.install(ui)

    -- The sheet opens saying it's searching, and is the lookup's cancel target meanwhile.
    ui.dictionary.showLookupInfo = function(dict, word)
        dict.lookup_progress_msg = Selection.showSearching(ui, word)
    end
    -- The sentence the word was read in, and where.
    local function context(word)
        local ok, sentence, pos = pcall(function()
            local before, after = ui.highlight:getSelectedWordContext(15)
            local selected = ui.highlight.selected_text
            return before and Reading.sentence(before, word, after) or nil, selected and selected.pos0
        end)
        if not ok then return nil, nil end
        return sentence, pos
    end
    -- Vocabulary Builder keeps the word with the sentence it was read in, once the sheet is up.
    local function showResults(dict, word, results, boxes, close_cb, sentence, pos)
        local searching = dict.lookup_progress_msg
        dict.lookup_progress_msg = nil
        -- A look-up cancelled, let go for another selection, or that couldn't run isn't a word read.
        local dropped = searching and (searching.closed or not searching.searching or searching.lookup_failed)
        if not dropped then
            UIManager:nextTick(function() Vocabulary.record(ui, word, results, sentence, pos) end)
        end
        local index = ui.highlight.lexeme_tapped_index
        if searching then index = searching.highlight_index end
        ui.highlight.lexeme_tapped_index = nil
        local opts = { word = word, results = results, boxes = boxes, close_cb = close_cb,
            highlight_index = index }
        if searching then return searching:found(opts) end
        Selection.show(ui, opts)
    end
    -- The dictionary of the language being read comes first (the sentence's, else the book's).
    ui.dictionary.showDict = function(dict, word, results, boxes, _, close_cb)
        local sentence, pos = context(word)
        local lang = require("lexeme/languages").reading(sentence, ui.doc_props and ui.doc_props.language)
        results = require("lexeme/definition").closestFirst(word, results or {}, lang)
        showResults(dict, word, results, boxes, close_cb, sentence, pos)
    end
    ui.dictionary.showNoResultsDialog = function(dict, word, _, _, boxes, _, close_cb)
        local sentence, pos = context(word)
        showResults(dict, word, {}, boxes, close_cb, sentence, pos)
        return true
    end
    -- The dictionary runs as a process of its own. One that can't be started (the Kindle short of
    -- memory) came back as if the reader had cancelled the look-up at once: KOReader cleared the
    -- selection and the sheet went on searching for good. Or it came back with nothing at all, not
    -- even the empty list the dictionary gives for a word it doesn't have, and the sheet said no
    -- definition was found. It's tried again once KOReader has given its spare memory back, and
    -- then the sheet says what happened.
    local raw_sdcv = ui.dictionary.rawSdcv
    local function ask(dict, words, dict_names, fuzzy_search, sheet)
        local cancelled, results = raw_sdcv(dict, words, dict_names, fuzzy_search, sheet)
        local function failed()
            if not (type(sheet) == "table" and sheet.searching and not sheet.closed) then return false end
            -- No list at all is KOReader's word for no dictionaries installed.
            return cancelled or (type(results) == "table" and #results == 0)
        end
        if not failed() then return cancelled, results end
        require("lexeme/memory").giveBack(true)
        cancelled, results = raw_sdcv(dict, words, dict_names, fuzzy_search, sheet)
        if not failed() then return cancelled, results end
        require("logger").warn("Lexeme: the dictionary couldn't be started")
        sheet.lookup_failed = true
        return false, {}
    end
    -- In Turkish, with a Turkish dictionary there, a word is looked up by the words it can be a form of too.
    ui.dictionary.rawSdcv = function(dict, words, dict_names, fuzzy_search, sheet)
        local Languages = require("lexeme/languages")
        if #Languages.dictionaries("tr", dict_names) > 0
            and Languages.reading(context(words[1]), ui.doc_props and ui.doc_props.language) == "tr" then
            local cancelled, results = require("lexeme/turkish").lookUp(words[1], function(candidates)
                return ask(dict, candidates, dict_names, false, sheet)
            end)
            if cancelled or results or (type(sheet) == "table" and sheet.lookup_failed) then
                return cancelled, results or {}
            end
        end
        return ask(dict, words, dict_names, fuzzy_search, sheet)
    end
    local show_highlight_menu = ui.highlight.onShowHighlightMenu
    ui.highlight.onShowHighlightMenu = function(highlight, index)
        if index then return show_highlight_menu(highlight, index) end
        local selected = highlight.selected_text
        if not selected then return end
        Selection.show(ui, { boxes = selected.sboxes })
        return true
    end
    -- Tapping a highlight selects all of it, with the toolbar acting on that highlight;
    -- a highlighted word also opens the dictionary, as on a Kindle. In a PDF too.
    local choose_highlight = ui.highlight.showChooseHighlightDialog
    ui.highlight.showChooseHighlightDialog = function(highlight, indices)
        local index = indices[#indices]
        local item = ui.annotation.annotations[index]
        local boxes, selected_boxes = highlightBoxes(ui, item)
        if not boxes then return choose_highlight(highlight, indices) end
        highlight.selected_text = { text = item.text, pos0 = item.pos0, pos1 = item.pos1, sboxes = selected_boxes }
        local word = util.cleanupSelectedText(item.text)
        if word ~= "" and not word:find("%s") then
            highlight.lexeme_tapped_index = index
            UIManager:setDirty(ui.dialog, "ui")
            ui.dictionary:onLookupWord(word, false, boxes)
            return true
        end
        UIManager:setDirty(ui.dialog, "ui")
        Selection.show(ui, { boxes = boxes, highlight_index = index })
        return true
    end
    -- Footnotes in a sheet, links with a bar to go back, note numbers that can't be selected.
    Notes.install(ui)
    ui.status.onEndOfBook = function() showEndOfBook(ui) end
end

-- The reading settings go in before the book loads too, after KOReader's own: crengine styles the
-- book as it loads it, and anything that differs by the time it's laid out (the stylesheet, a
-- margin a pixel off from KOReader's rounding) has it style the whole book again.
function Reader.beforeLoad(ui)
    -- crengine reads its cache once the read started as the cover was tapped is done.
    require("lexeme/engine").awaitReadAhead()
    if not ui.rolling then return end
    Layout.applyPublisherStyles(ui)
    -- A book laid out before loads its styles with it from crengine's cache: nothing to gain, and
    -- reading the stylesheets out of the EPUB would only slow its opening down.
    local cache = ui.doc_settings:readSetting("cache_file_path")
    if cache and lfs.attributes(cache, "mode") == "file" then
        -- crengine parses the stylesheet set as the book loads, though a book read from its cache
        -- keeps its styles, and Lexeme sets the one it's laid out with before the layout: no
        -- stylesheet now saves parsing KOReader's for nothing.
        ui.document:setStyleSheet()
        return
    end
    Layout.applyBeforeRender(ui)
end

function Reader.beforeRender(ui)
    if ui.rolling then Layout.applyBeforeRender(ui) end
end

function Reader.onReaderReady(ui)
    -- KOReader's gesture shortcuts (page flipping on the top-left, the light on the
    -- bottom-left, 10-page jumps...) aren't the Kindle's; the Kindle's own are in Zones.
    if ui.gestures then ui.gestures.gestures = {} end
    -- After the reader modules' own zones, which are set up as the reader gets ready.
    Zones.install(ui)
    -- Vocabulary Builder is set up after the reader modules, so it's replaced here.
    -- It keeps every look-up, without stopping to say a word is already in it.
    local vocabulary = package.loaded["db"]
    if ui.vocabbuilder and vocabulary and vocabulary.insertOrUpdate then
        ui.vocabbuilder.onWordLookedUp = function(_, word, title)
            local prev_context, next_context = ui.highlight:getSelectedWordContext(15)
            local selected = ui.highlight.selected_text
            local text = selected and selected.text and util.cleanupSelectedText(selected.text)
            vocabulary:insertOrUpdate({
                book_title = title,
                time = os.time(),
                word = word,
                prev_context = prev_context,
                next_context = next_context,
                highlight = text ~= word and text or nil,
            })
            return true
        end
    end
    if not ui.rolling then return end
    -- KOReader asks in its own dialog before reloading a book whose styles changed; a Kindle just does.
    ui.rolling.showSuggestReloadConfirmBox = function() ui:reloadDocument(nil, true) end
    -- Each book also remembers this setting; turn it off for books opened before.
    ui.rolling.partial_rerendering = false
    UIManager:nextTick(function()
        if ui.document then ui.document:enablePartialRerendering(false) end
    end)
    require("lexeme/locations").setup(ui)
    require("lexeme/locations").openWhereAmazonLeftOff(ui)
    -- A converted book opened for the first time takes the Kindle reader's highlights and position.
    require("lexeme/amazon_import").apply(ui)
    -- Where the book opened is its reading spot, for "Back to loc …" (lexeme/backstack.lua); after
    -- the tick on which it may move to where Amazon's reader left the book.
    UIManager:nextTick(function()
        UIManager:nextTick(function() require("lexeme/backstack").start(ui) end)
    end)
end

return Reader
