-- The streak screen's longest run: run with `lua spec/streak_screen_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local Kindle = require("standin")
local check = Kindle.check

local shown
local D = Kindle.stub("lexeme/draw", Kindle.anything())
D.s = function(n) return n end
D.text = function(_, _, _, _, text) table.insert(shown, text) end
local summary, is_lexeme
local StatsPage = Kindle.class({ paintHeader = function() end, paintNote = function() end })
StatsPage.summary = function() return summary, is_lexeme end
Kindle.stub("lexeme/stats_page", StatsPage)
Kindle.stub("lexeme/streak", { readingTime = function(seconds) return math.floor(seconds / 60) .. "m" end })
Kindle.stub("lexeme/shell", { paintReadingCalendar = function() end })
local StreakScreen = require("lexeme/streak_screen")

-- The longest run shown for days of so many minutes each, the last of them today.
local function longest(minutes, streak, lexeme)
    local days = {}
    for i, m in ipairs(minutes) do days[i] = { seconds = m * 60 } end
    summary, is_lexeme, shown = { days = days, goal_minutes = 15, streak = streak }, lexeme, {}
    StreakScreen:new{}:render(nil, 0, 0, 1236, 1648)
    for _, text in ipairs(shown) do
        local run = text:match("^Longest in the last year: (.+)$")
        if run then return run end
    end
end

local days = { 20, 5, 30, 1, 20, 0, 0, 40, 3 }
check("days under the goal don't cut a run here, as they don't cut the streak", longest(days, 2, false), "5 days")
check("in Lexeme they do, as they cut its streak", longest(days, 2, true), "2 days")
check("a year without reading", longest({ 0, 0 }, 0, false), "0 days")

Kindle.finish()
