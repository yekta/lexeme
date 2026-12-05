-- The options both Settings > Reading options and the Aa panel's More tab show, worded alike.
local Footer = require("lexeme/footer")
local Progress = require("lexeme/progress")
local Refresh = require("lexeme/refresh")

local ReaderOptions = {}

local function progressLabel()
    local mode = Footer.mode()
    for _, m in ipairs(Footer.MODES) do
        if m.key == mode then return m.label end
    end
end

-- `changed` runs after an option changes; `progress_page` is what the Reading progress row opens.
function ReaderOptions.rows(changed, progress_page)
    return {
        {
            title = "Reading progress",
            subtitle = "Show your page, location or time left as you read.",
            value = progressLabel(),
            page = progress_page,
        },
        {
            title = "Time left at your reading speed",
            subtitle = "Work out time left from your reading speed in the book, as About this book does. Off, "
                .. "from your average time on a page of it.",
            toggle = Progress.timeLeftBySpeed(),
            tap = function()
                Progress.toggleTimeLeftBySpeed()
                changed()
            end,
        },
        {
            title = "Show clock while reading",
            subtitle = "Show the time at the top of the page.",
            toggle = G_reader_settings:isTrue("lexeme_show_clock"),
            tap = function()
                G_reader_settings:flipNilOrFalse("lexeme_show_clock")
                require("lexeme/footer").startClock()
                changed()
            end,
        },
        {
            title = "Full refresh on every page turn",
            subtitle = "Flash the screen on every page turn to clear ghosting.",
            toggle = Refresh.everyPageTurn(),
            tap = function()
                Refresh.toggleEveryPageTurn()
                changed()
            end,
        },
        {
            title = "Full refresh after panels close",
            subtitle = "Flash the screen when the dictionary, the toolbar or another panel over the "
                .. "page closes, so no part of the page looks different.",
            toggle = Refresh.afterPanels(),
            tap = function()
                Refresh.toggleAfterPanels()
                changed()
            end,
        },
    }
end

return ReaderOptions
