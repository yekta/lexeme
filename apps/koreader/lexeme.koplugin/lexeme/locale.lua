--[[
The Kindle's language, as set in Amazon's Settings (Language and Dictionaries). Amazon has two
Englishes: US English, and British English, which spells "Aeroplane mode" and puts the day before
the month ("27 Nov 2026"). Lexeme follows whichever the Kindle is set to.
]]
local Locale = {}

-- Where Amazon keeps the setting ("LANG=en_GB.utf8").
local LOCALE_FILE = "/var/local/system/locale"

local british

function Locale.british()
    if british == nil then
        british = false
        local file = io.open(LOCALE_FILE, "r")
        if file then
            british = (file:read("*a") or ""):match("LANG=en_GB") ~= nil
            file:close()
        end
    end
    return british
end

-- "Nov 27, 2026" or "27 Nov 2026", for `time` (epoch seconds) or now; without the year, "Nov 27" or
-- "27 Nov".
function Locale.date(time, with_year)
    local month, day = os.date("%b", time), tonumber(os.date("%d", time))
    if Locale.british() then
        return with_year and string.format("%d %s %s", day, month, os.date("%Y", time))
            or string.format("%d %s", day, month)
    end
    return with_year and string.format("%s %d, %s", month, day, os.date("%Y", time))
        or string.format("%s %d", month, day)
end

-- "Airplane mode" or "Aeroplane mode".
function Locale.airplaneMode()
    return Locale.british() and "Aeroplane mode" or "Airplane mode"
end

return Locale
