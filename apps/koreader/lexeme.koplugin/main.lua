local plugin_root = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")
-- KOReader only adds a plugin's folder to package.path while main.lua loads;
-- our modules are required later too.
package.path = plugin_root .. "/?.lua;" .. package.path

local DocSettings = require("docsettings")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")

local D = require("lexeme/draw")
local Layout = require("lexeme/layout")
local Lockscreen = require("lexeme/lockscreen")
local Reader = require("lexeme/reader")
local Shell = require("lexeme/shell")

D.setIconDir(plugin_root .. "/icons")
Layout.setStylesheet(plugin_root .. "/kindle.css")
require("lexeme/safe_save").install()
Lockscreen.setup()
require("lexeme/wifi").setup()
require("lexeme/screenshot").setup()
local DEFAULT_SETTINGS = {
    -- KOReader would otherwise ask in its own dialog before turning Wi-Fi on or off. Lexeme asks
    -- itself, in Amazon's words, before leaving Airplane mode (lexeme/wifi.lua).
    wifi_enable_action = "turn_on",
    wifi_disable_action = "leave_on",
    -- A hold selects a word a little sooner than KOReader's 500 ms.
    ges_hold_interval_ms = 400,
}
for key, value in pairs(DEFAULT_SETTINGS) do
    if G_reader_settings:hasNot(key) then G_reader_settings:saveSetting(key, value) end
end
-- The gesture detector read its hold interval before plugins load.
require("device/gesturedetector").ges_hold_interval =
    require("ui/time").ms(G_reader_settings:readSetting("ges_hold_interval_ms"))
-- Each book's progress lives in KOReader's own folder: a .sdr folder beside the
-- book is claimed (and emptied) by Amazon's indexer when the book is a PDF.
G_reader_settings:saveSetting("document_metadata_folder", "dir")
-- Lay a book out fully on every change; KOReader's partial relayouts reload the book
-- later, when it's idle, and can land back on an older page.
G_reader_settings:saveSetting("cre_partial_rerendering", false)
-- Vocabulary Builder keeps the sentence each looked-up word was read in, which Lexeme shows.
G_reader_settings:saveSetting("vocabulary_builder", { enabled = true, with_context = true })
-- A Kindle can't take a keyboard; KOReader's External Keyboard plugin mistakes one of its input
-- devices for one, says "Keyboard connected" and switches KOReader to keyboard input.
local plugins_disabled = G_reader_settings:readSetting("plugins_disabled") or {}
plugins_disabled.externalkeyboard = true
G_reader_settings:saveSetting("plugins_disabled", plugins_disabled)
require("lexeme/engine").install()
-- KOReader writes its settings to disk only when a book closes, the Kindle sleeps or it exits, so a
-- crash or a kill lost every change since. Each change is written on the next tick instead; only
-- where Home was left (its tab, the Library's page) waits for KOReader's writes or another change.
local HOME_PLACE = { lexeme_tab = true, lexeme_library_page = true }
local function saveSettingsAtOnce(settings)
    local function flush() settings:flush() end
    local function changed()
        UIManager:unschedule(flush)
        UIManager:nextTick(flush)
    end
    local save, delete = settings.saveSetting, settings.delSetting
    function settings:saveSetting(key, value)
        if not HOME_PLACE[key] and (type(value) == "table" or self.data[key] ~= value) then
            changed()
        end
        return save(self, key, value)
    end
    function settings:delSetting(key)
        if self.data[key] ~= nil then changed() end
        return delete(self, key)
    end
end
saveSettingsAtOnce(G_reader_settings)
-- Home always covers KOReader's file browser (Lexeme:init paints Home in its place), so the
-- browser needn't list the home folder each time it's built, as every book closes: for a
-- Kindle's 500 entries through its FUSE layer that took 0.15 s. Other file choosers still list.
local FileChooser = require("ui/widget/filechooser")
local listFolder = FileChooser.genItemTableFromPath
FileChooser.genItemTableFromPath = function(chooser, path)
    if chooser.name == "filemanager" then return {} end
    return listFolder(chooser, path)
end
-- Home shows in the same pass as the file browser it covers, rather than a tick later: a tick
-- later, the browser had painted Home already, and Home was painted all over again (0.35 s).
local FileManager = require("apps/filemanager/filemanager")
local showFiles = FileManager.showFiles
FileManager.showFiles = function(...)
    showFiles(...)
    local lexeme = FileManager.instance and FileManager.instance.lexeme
    if lexeme and lexeme.showShell then lexeme:showShell() end
end
-- KOReader's gesture shortcuts aren't Lexeme's: Reader.onReaderReady emptied them in every book,
-- once the gestures plugin had set them all up, 30 ms each time a book opened. The plugin isn't
-- started in a book now (KOReader works as when it's turned off); Home keeps it.
local PluginLoader = require("pluginloader")
local createPluginInstance = PluginLoader.createPluginInstance
PluginLoader.createPluginInstance = function(loader, plugin, attr)
    if plugin.name == "gestures" and attr and attr.document then return nil, "not used in a book" end
    return createPluginInstance(loader, plugin, attr)
end
-- The vocabulary's database stays open while the Kindle is awake, and the library cache is written
-- as it goes to sleep; quitting does both.
local function writeLibraryCache()
    local ok, err = pcall(require("lexeme/library_cache").flush)
    if not ok then require("logger").warn("Lexeme: library cache", err) end
end
local quit = UIManager.quit
UIManager.quit = function(...)
    require("lexeme/vocabulary").close()
    writeLibraryCache()
    return quit(...)
end
-- A book file this big opens without the spinner turning (see Lexeme:openBook).
local BIG_BOOK_BYTES = 8 * 1024 * 1024
-- The Kindle's FreeType never kerns, and errors when asked before a font has drawn a glyph,
-- which KOReader's text drawing treats as fatal. Its UI text isn't kerned anyway.
local RenderText = require("ui/rendertext")
local getSubTextByWidth, sizeUtf8Text, renderUtf8Text =
    RenderText.getSubTextByWidth, RenderText.sizeUtf8Text, RenderText.renderUtf8Text
RenderText.getSubTextByWidth = function(self, text, face, width, _, ...)
    return getSubTextByWidth(self, text, face, width, false, ...)
end
RenderText.sizeUtf8Text = function(self, x, width, face, text, _, ...)
    return sizeUtf8Text(self, x, width, face, text, false, ...)
end
RenderText.renderUtf8Text = function(self, dest_bb, x, baseline, face, text, _, ...)
    return renderUtf8Text(self, dest_bb, x, baseline, face, text, false, ...)
end

local Lexeme = WidgetContainer:extend{
    name = "lexeme",
}

-- KOReader takes the screen over as the Kindle's reader left it, and inverts it in hardware only to
-- match its own dark mode, never back: started in light mode after the Kindle's dark mode, it showed
-- everything dark and the covers, drawn for light mode, inverted. It goes back to the Kindle's own
-- setting when KOReader quits.
local screen_checked = false
local function matchScreenToDarkMode()
    if screen_checked then return end
    screen_checked = true
    local Device = require("device")
    local screen = Device.screen
    if Device:canHWInvert() and not screen.night_mode and screen:getHWNightmode() then
        screen:setHWNightmode(false)
    end
end

-- KOReader works out a new book's checksum on the ReaderUI class (showReader) and clears it only on the reader
-- opened, so a later book with settings but no checksum yet (a converted book, or one marked as read before it
-- was opened) took it as its own. Plugins start before the reader looks, so it reads the book's file instead.
local function forgetLastChecksum()
    require("apps/reader/readerui").md5_checksum = nil
end

function Lexeme:init()
    matchScreenToDarkMode()
    require("lexeme/devrestart").watch()
    require("lexeme/memory").install()
    require("lexeme/powerevents").install()
    require("lexeme/opening_sleep").install()
    require("lexeme/status").startClock()
    require("lexeme/amazon_interface").keep()
    if self.ui.document then
        forgetLastChecksum()
        Reader.install(self.ui)
        return
    end
    self:useClassicFileBrowser()
    self:createShell()
    -- Home goes up with the file browser, as FileManager:showFiles shows it (see showShell), and
    -- covers all of it: the browser itself is never painted, and Home is painted once. Should the
    -- browser show before Home does, it paints Home in its place, so its own screen never shows.
    self.ui.paintTo = function(_, bb, x, y)
        if not self.shell or self.shell_shown then return end
        self.shell:paintTo(bb, x, y)
        self.shell_painted = true
    end
    UIManager:nextTick(function() self:showShell() end)
    -- The spinner's frames and the engine's start-up, done while Home sits idle rather than as a
    -- book opens.
    UIManager:scheduleIn(3, function()
        if not self.shell then return end
        require("lexeme/loading").prepare()
        require("lexeme/engine").whileIdle()
    end)
end

-- Plugins read their settings after KOReader's own reader modules, and before the book loads.
function Lexeme:onReadSettings()
    if not self.ui.document then return end
    require("lexeme/opening_sleep").watch(self.ui)
    Reader.beforeLoad(self.ui)
end

function Lexeme:onPreRenderDocument()
    Reader.beforeRender(self.ui)
end

function Lexeme:onReaderReady()
    self.forgetOpening()
    Reader.onReaderReady(self.ui)
    require("lexeme/loading").close()
    require("lexeme/cachesave").start(self.ui)
    require("lexeme/footer").startClock(self.ui)
    -- After the ticks on which a converted book may move to where Amazon's reader left it.
    UIManager:tickAfterNext(function()
        UIManager:nextTick(function()
            if not self.ui.document then return end
            require("lexeme/positions").start(self.ui)
            require("lexeme/sync").checkPlace(self.ui)
        end)
    end)
end

-- A book laid out again (a font change) has its cache written again while it's read.
function Lexeme:onDocumentRerendered()
    if self.ui.document then require("lexeme/cachesave").start(self.ui) end
end

-- Lexeme gets what's new whenever the Kindle comes online, a book is put down,
-- the Kindle goes to sleep or wakes up, or Sync is tapped in Quick Actions.
function Lexeme:onNetworkConnected()
    require("lexeme/sync").soon()
    require("lexeme/status").repaintSoon()
end

function Lexeme:onNetworkDisconnected()
    require("lexeme/status").repaintSoon()
end

-- The status line's charging bolt follows the cable at once, as on the Kindle; a cable to a computer also says
-- to exit KOReader to use the Kindle as a USB drive.
function Lexeme:onCharging()
    require("lexeme/status").repaintSoon()
    require("lexeme/usb").charging()
end

function Lexeme:onNotCharging()
    require("lexeme/status").repaintSoon()
    require("lexeme/usb").notCharging()
end

-- A highlight or note added, changed or removed goes to Lexeme without waiting for the book to close.
function Lexeme:onAnnotationsModified()
    if not self.ui.document then return end
    require("lexeme/toolbar").forgetThumbnails()
    self.ui:saveSettings()
    require("lexeme/sync").soon()
end

function Lexeme:onCloseDocument()
    -- A note being written in the card is kept, as closing the card would.
    local NoteEditor = package.loaded["lexeme/note_editor"]
    if NoteEditor then NoteEditor.keepOpen() end
    require("lexeme/annotations").forgetUndo()
    require("lexeme/memory").soon()
    require("lexeme/cachesave").stop()
    require("lexeme/footer").stopClock()
    require("lexeme/toolbar").forgetThumbnails()
    require("lexeme/highlight_positions").save(self.ui)
    -- The settings are saved once the book is gone, too late for onSaveSettings to ask where it is.
    require("lexeme/positions").record(self.ui)
    require("lexeme/sync").soon()
end

-- Each page read reaches Lexeme with the locations it covered, and the reader has settled there,
-- for "Back to loc …" (lexeme/backstack.lua).
function Lexeme:onPageUpdate(page)
    if not self.ui.document then return end
    require("lexeme/locations").notePage(self.ui, page)
    require("lexeme/backstack").onPageUpdate(self.ui)
    require("lexeme/positions").onPageUpdate(self.ui)
end

-- Saved with the book's settings, so highlights and pages read reach Lexeme with their Kindle locations.
function Lexeme:onSaveSettings()
    if not self.ui.document then return end
    require("lexeme/locations").record(self.ui)
    require("lexeme/positions").record(self.ui)
end

function Lexeme:onSuspend()
    -- The note being written, should the battery run out before the Kindle wakes.
    local NoteEditor = package.loaded["lexeme/note_editor"]
    if NoteEditor then NoteEditor.storeOpen() end
    require("lexeme/vocabulary").close()
    -- Once the sleep cover is drawn.
    UIManager:tickAfterNext(writeLibraryCache)
    require("lexeme/footer").stopClock()
    require("lexeme/status").stopClock()
    require("lexeme/network").beforeSleep()
    require("lexeme/timer").sleep()
    require("lexeme/sync").beforeSleep()
end

function Lexeme:onResume()
    require("lexeme/network").afterWake()
    require("lexeme/timer").wake()
    if self.ui.document then require("lexeme/positions").afterWake(self.ui) end
    require("lexeme/sync").afterWake()
    require("lexeme/footer").startClock()
    require("lexeme/status").startClock()
end

function Lexeme:onLexemeSync()
    local Sync = require("lexeme/sync")
    local Toast = require("lexeme/toast")
    if not Sync.isConnected() then return Toast.show("Connect to Lexeme in Settings first.") end
    local done = Toast.busy("Syncing with Lexeme…")
    UIManager:nextTick(function()
        Sync.run(function(_, message)
            done()
            Toast.show(message)
        end)
    end)
end

-- The file browser under Home is never seen, but in coverbrowser's cover views it loads covers
-- each time Home opens and forces two garbage collections as a book opens.
function Lexeme:useClassicFileBrowser()
    local coverbrowser = self.ui.coverbrowser
    local ok, manager = pcall(require, "bookinfomanager")
    if not (coverbrowser and coverbrowser.setupFileManagerDisplayMode and ok) then return end
    if manager:getSetting("filemanager_display_mode") == nil then return end
    coverbrowser:setupFileManagerDisplayMode(nil)
end

-- Home over the file browser. Once the browser has put Home on the screen, no second refresh.
-- Home flashes up, as on a Kindle, and takes taps as soon as the flash starts (see lexeme/flash).
function Lexeme:showShell()
    if not self.shell or self.shell_shown then return end
    self.shell_shown = true
    UIManager:show(self.shell, not self.shell_painted and "flashui" or nil)
    require("lexeme/flash").nextRepaint()
end

function Lexeme:createShell()
    self.shell = Shell:new{
        open_book = function(path) self:openBook(path) end,
        menu_items = function() return self:homeMenuItems() end,
        open_settings = function() self:openSettings() end,
        exit = function() self:exitKOReader() end,
    }
end

-- Home lives in its own window over the file browser; it has to go with it,
-- or KOReader keeps running when the file browser exits.
function Lexeme:onLexemeShowTab(tab)
    if self.shell then self.shell:setTab(tab) end
end

function Lexeme:onCloseWidget()
    if not self.shell then return end
    local search = self.shell.search
    if search then
        search.quiet = true
        UIManager:close(search)
    end
    UIManager:close(self.shell)
    self.shell = nil
end

function Lexeme:openSettings()
    require("lexeme/settings").show()
end

-- KOReader reads a book's settings twice more as it opens it, for the document handler and for the
-- reader. With many highlights the file is big (264 of them: 150 KB, 20-30 ms a read on a Kindle),
-- so the copy read as the cover is tapped serves both, as long as the file hasn't changed since.
local opening
local openSettings = DocSettings.open
DocSettings.open = function(self, path)
    if opening and opening.path == path then
        local file = lfs.attributes(opening.file)
        if file and file.modification == opening.modification and file.size == opening.size then
            return opening.settings
        end
        opening = nil
    end
    return openSettings(self, path)
end

-- The book's layout cache from last time, if it's there.
local function layoutCache(path)
    opening = nil
    local settings = DocSettings:open(path)
    local file = settings.source_candidate and lfs.attributes(settings.source_candidate)
    if file then
        opening = {
            path = path, settings = settings, file = settings.source_candidate,
            modification = file.modification, size = file.size,
        }
    end
    local cache = settings:readSetting("cache_file_path")
    if cache ~= nil and lfs.attributes(cache, "mode") == "file" then return cache end
end

-- Once the reader has the book's settings, they're its own.
function Lexeme.forgetOpening()
    opening = nil
end

-- Like the Kindle: the cover says "Opening" until the book shows. A book that takes longer, being
-- laid out, gets the loading screen, a spinner holding the screen until the book is ready.
function Lexeme:openBook(path)
    if path:find("^lexeme%-delivery:") then return end
    local cache = layoutCache(path)
    -- The cache starts coming into memory now, while the cover and the reader are drawn and set up.
    require("lexeme/engine").readAhead(cache)
    if self.shell then
        G_reader_settings:saveSetting("lexeme_tab", self.shell.tab)
        self.shell:showOpening(path)
    end
    -- Whether the book opens in about a second: it isn't big and its layout is cached.
    local quick = cache ~= nil and (lfs.attributes(path, "size") or 0) <= BIG_BOOK_BYTES
    -- Turning the spinner keeps a copy of KOReader's memory while the book is laid out; a book
    -- this big needs it more than the spinner does.
    local still = (lfs.attributes(path, "size") or 0) > BIG_BOOK_BYTES
    UIManager:nextTick(function()
        if not quick then require("lexeme/loading").show(nil, still, path) end
        UIManager:nextTick(function()
            require("apps/reader/readerui"):showReader(path, nil, true)
        end)
    end)
end

function Lexeme:exitKOReader()
    require("lexeme/leaving").exiting()
    self.ui.menu:exitOrRestart()
end

function Lexeme:homeMenuItems()
    return {
        { text = "Vocabulary Builder", callback = function() require("lexeme/vocabulary_screen").show(self.ui) end },
        { text = "Settings", callback = function() self:openSettings() end },
        {
            text = "Export all notes",
            callback = function()
                local Export = require("lexeme/export")
                local Menu = require("lexeme/menu")
                local Screen = require("device").screen
                Menu:new{ items = Export.items(self.ui, Export.all, "Export all notes as "),
                    right = Screen:getWidth() - D.px(37), top = D.px(223) }:show()
            end,
        },
        "-",
        {
            text = "Restart KOReader",
            callback = function() self.ui.menu:exitOrRestart(require("lexeme/amazon_interface").restart) end,
        },
        { text = "Exit KOReader", callback = function() self:exitKOReader() end },
    }
end

return Lexeme
