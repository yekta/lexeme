--[[
A screenshot (KOReader's gesture: a swipe or two-finger tap from corner to corner) the way Amazon
takes one: the screen flashes and that's all. KOReader also opens a "Screenshot saved to:" dialog
(Delete, Set as book cover, View, Set as wallpaper); Lexeme keeps it from showing. The picture goes
where KOReader puts it, koreader/screenshots unless set otherwise.
]]
local UIManager = require("ui/uimanager")

local Screenshot = {}

local installed = false

function Screenshot.setup()
    if installed then return end
    installed = true
    local Screenshoter = require("ui/widget/screenshoter")
    local shoot = Screenshoter.onScreenshot
    -- KOReader saves the picture, shows its dialog and asks for a full refresh, the flash.
    local function quietShoot(self, screenshot_name, caller_callback)
        local show = UIManager.show
        UIManager.show = function() end
        local ok, err = pcall(shoot, self, screenshot_name)
        UIManager.show = show
        if not ok then error(err, 0) end
        if type(caller_callback) == "function" then caller_callback() end
        return true
    end
    Screenshoter.onScreenshot = quietShoot
    Screenshoter.onKeyPressShoot = quietShoot
    Screenshoter.onTapDiagonal = quietShoot
    Screenshoter.onSwipeDiagonal = quietShoot
end

return Screenshot
