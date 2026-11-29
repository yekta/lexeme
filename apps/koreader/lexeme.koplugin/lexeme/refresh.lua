-- When the screen flashes fully: on every page turn, and after a panel over the page closes.
local UIManager = require("ui/uimanager")

local Refresh = {}

Refresh.EVERY_PAGE_TURN = "Full refresh on every page turn"
Refresh.EVERY_PAGE_TURN_NOTE = "Flash the screen on every page turn to clear ghosting."

function Refresh.everyPageTurn()
    return UIManager:getRefreshRate() == 1
end

function Refresh.toggleEveryPageTurn()
    local count = Refresh.everyPageTurn() and 6 or 1
    UIManager:setRefreshRate(count, count)
end

function Refresh.afterPanels()
    return G_reader_settings:isTrue("lexeme_refresh_after_panels")
end

function Refresh.toggleAfterPanels()
    G_reader_settings:flipNilOrFalse("lexeme_refresh_after_panels")
end

return Refresh
