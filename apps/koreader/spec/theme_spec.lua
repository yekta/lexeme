-- The Aa panel's themes: run with `lua spec/theme_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

local function stub(name, module) package.loaded[name] = module end
local settings = {}
rawset(_G, "G_reader_settings", {
    readSetting = function(_, key) return settings[key] end,
    saveSetting = function(_, key, value) settings[key] = value end,
})
stub("ui/event", { new = function(_, name) return { name = name } end })
stub("fontlist", { fontinfo = {} })
stub("device", { screen = { scaleBySize = function(_, n) return n end } })
stub("lexeme/draw", { s = function(n) return n end })
stub("lexeme/typography", { css = function(values) return tostring(values.line_height) end })

local Layout = require("lexeme/layout")

-- A book as KOReader and crengine handle it: any change asks for a layout, and UpdatePos makes it,
-- unless an update is being batched.
local function book()
    local document = { configurable = {}, layouts = 0, pages = 0, applied = {} }
    local function setter(name)
        document[name] = function(_, ...)
            document.applied[name] = { ... }
            document.stale = true
        end
    end
    for name in ("FontFace FontSize FontBaseWeight PageMargins StyleSheet"):gmatch("%a+") do
        setter("set" .. name)
    end
    function document:getCurrentPos()
        if not self.stale then return end
        self.stale, self.layouts, self.pages = false, self.layouts + 1, self.pages + 100
    end
    local ui = { document = document, font = { font_face = "Bookerly" }, rolling = { batched_update_count = 0 } }
    ui.doc_settings = { readSetting = function() return nil end }
    function ui.font:onSetFont(face)
        if self.font_face == face then return end
        self.font_face = face
        document:setFontFace(face)
        ui:handleEvent({ name = "UpdatePos" })
    end
    function ui:handleEvent(event)
        if event.name == "ApplyStyleSheet" then
            document:setStyleSheet("kindle.css", Layout.css(ui))
            self:handleEvent({ name = "UpdatePos" })
        elseif event.name == "UpdatePos" and self.rolling.batched_update_count == 0 then
            document:getCurrentPos()
        end
    end
    return ui
end

local failures = 0
local function it(name, test)
    for key in pairs(settings) do settings[key] = nil end
    local ok, err = pcall(test)
    if not ok then failures = failures + 1 end
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
end

local function equal(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what, tostring(expected), tostring(actual)), 2)
    end
end

local THEME = { font = "Palatino", bold = 2, size = 6, line_spacing = 2, margins = 3 }

it("a theme that changes everything lays the book out once, and is whole when it returns", function()
    local ui = book()
    Layout.applyTheme(ui, THEME)
    local document = ui.document
    equal(document.layouts, 1, "layouts")
    equal(document.pages, 100, "the page count read right after")
    equal(document.stale, false, "a layout still to come")
    equal(ui.rolling.batched_update_count, 0, "updates held back")
    equal(document.applied.setFontFace[1], "Palatino", "font")
    equal(document.applied.setFontBaseWeight[1], Layout.WEIGHTS[2], "boldness")
    equal(document.applied.setPageMargins[1], Layout.MARGINS[3], "margins")
    equal(document.applied.setStyleSheet[2], tostring(Layout.LINE_SPACINGS[2]), "line spacing")
    equal(Layout.currentTheme(ui), nil, "a built-in theme")
end)

it("after a theme that failed half way, the next change still lays the book out", function()
    local ui = book()
    local set_margins = ui.document.setPageMargins
    ui.document.setPageMargins = function() error("no") end
    equal(pcall(Layout.applyTheme, ui, THEME), false, "the theme that fails")
    ui.document.setPageMargins = set_margins
    Layout.setSize(ui, 4)
    equal(ui.document.layouts, 1, "layouts")
end)

local function shown()
    local names = {}
    for _, theme in ipairs(Layout.allThemes()) do
        if theme.saved and not Layout.isHidden(theme) then table.insert(names, theme.label .. theme.size) end
    end
    return table.concat(names, " ")
end

local function save(ui, label, size)
    settings.lexeme_size = size
    Layout.saveTheme(label, ui)
end

it("hiding one of two themes of the same name leaves the other", function()
    local ui = book()
    save(ui, "Night", 3)
    save(ui, "Night", 5)
    equal(shown(), "Night5 Night3", "shown")
    Layout.setHidden(Layout.allThemes()[2], true)
    equal(shown(), "Night5", "shown, with the older one hidden")
end)

it("a hidden theme stays hidden when renamed, and one saved after it's deleted isn't hidden", function()
    local ui = book()
    save(ui, "Night", 3)
    Layout.setHidden(Layout.allThemes()[1], true)
    Layout.renameTheme(1, "Evening")
    equal(shown(), "", "shown, after renaming")
    Layout.deleteTheme(1)
    save(ui, "Evening", 4)
    equal(shown(), "Evening4", "shown, after saving another")
end)

it("themes saved before they had an identity stay shown or hidden, and part from then on", function()
    settings.lexeme_saved_themes = { { label = "Night", size = 3 }, { label = "Day", size = 4 },
        { label = "Night", size = 5 } }
    settings.lexeme_hidden_themes = { ["saved:Night"] = true, compact = true }
    equal(shown(), "Day4", "shown")
    Layout.setHidden(Layout.allThemes()[3], false)
    equal(shown(), "Day4 Night5", "shown, with one of them back")
    equal(Layout.isHidden({ key = "compact" }), true, "Compact hidden")
end)

if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
