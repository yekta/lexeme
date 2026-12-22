--[[
When a book was finished, and which finishes are one. Hearth counts by the same rules (model.js there).

A book is often marked read long after it was read, so the mark alone doesn't say when:
- the mark's day counts when the book was read on it or in the NEAR_DAYS before it (or the day after:
  Amazon's days are in another time zone);
- else the last day it was read before the mark, once it was read for STARTED_SECONDS or more by then: less
  is a look inside. A book marked with no date counts on the last day it was read the same way;
- else no day is known, as for one read on paper: it's finished, in no year.

One finish can stand under two names: a book is read in one edition while Amazon's list has another as
finished, one never read then. It's the same finish (Finishes.same) when nothing else fits it.

Days are numbers here, counted from 1970 on the local calendar. A book's reading is { [day] = seconds }.
]]
local Languages = require("lexeme/languages")
local Titles = require("lexeme/titles")

local Finishes = {}

-- Finishes with reading at hand have it on the day itself or the day after; a mark made later came months
-- or years after. Two weeks leave room for the last pages read elsewhere.
Finishes.NEAR_DAYS = 14
Finishes.STARTED_SECONDS = 15 * 60
-- How far from the reading's last day Amazon's date of the same finish can be, for the same main title.
Finishes.SAME_TITLE_DAYS = 2

-- Noon of a day falls on the same date in UTC.
function Finishes.day(time)
    local t = os.date("*t", time)
    return math.floor(os.time{ year = t.year, month = t.month, day = t.day, hour = 12 } / 86400)
end

local function noonOf(day)
    return os.time{ year = 1970, month = 1, day = 1 + day, hour = 12 }
end

-- Whether a book was read around the day a mark gives.
function Finishes.wasRead(reading, time)
    local marked = Finishes.day(time)
    for day in pairs(reading) do
        if day <= marked + 1 and day >= marked - Finishes.NEAR_DAYS then return true end
    end
    return false
end

-- The last day of `reading` up to `limit` (nil: of all), if it was started by then.
function Finishes.lastDay(reading, limit)
    local last, total = nil, 0
    for day, seconds in pairs(reading) do
        if not limit or day <= limit then
            last, total = math.max(last or day, day), total + seconds
        end
    end
    return total >= Finishes.STARTED_SECONDS and last or nil
end

-- When a book marked at the times `amazon` and `here` (either may be nil) was finished, nil when nothing
-- tells, and whether one of them is that day. Amazon's goes first: a copy converted from an Amazon book
-- could be marked the day it was converted.
function Finishes.at(amazon, here, reading)
    if amazon and Finishes.wasRead(reading, amazon) then return amazon, true end
    if here and Finishes.wasRead(reading, here) then return here, true end
    local marked = amazon and here and math.max(amazon, here) or amazon or here
    local last = Finishes.lastDay(reading, marked and Finishes.day(marked))
    return last and noonOf(last) or nil, false
end

-- The language a title is in: its edition's ("(French Edition)"), else what its little words say.
local function languageOf(title)
    for name in title:gmatch("(%a+) [Ee]dition") do
        local code = #name > 3 and Languages.code(name)
        if code then return code end
    end
    local language, _, ahead = Languages.detect(title)
    return ahead and language or nil
end

-- A title's first word that says something: a name, mostly, when two languages share it.
local function firstWord(title)
    for word in Titles.forms(title):gmatch("%S+") do
        if #word >= 4 and not Languages.isCommon(word) then return word end
    end
end

-- What a volume's number follows, or is: "Title: Part One" and "Title: Part Two" are two books.
local VOLUMES = {}
for word in ("part book books volume vol tome livre partie cilt kitap libro parte band teil"):gmatch("%S+") do
    VOLUMES[word] = true
end

local function isVolume(whole, main)
    local word = whole:sub(#main + 1):match("%S+")
    return word ~= nil and (VOLUMES[word] or word:find("^%d+$") ~= nil)
end

local function startsWith(text, start)
    return text:sub(1, #start + 1) == start .. " "
end

--[[
Whether an Amazon finish of `listed`, not read then, is `read`'s, whose reading or finish is `apart` days from it:
- the same main title ("Title: A Guide" and "Title (Ann Example)"), within SAME_TITLE_DAYS;
- on the day itself, `read`'s title with its author's name after it ("Title by Example Ann");
- on the day itself, an edition in another language, both titles showing theirs: by the same author, or,
  while one's author isn't known, with the same first word. Titles in one language are two books.
]]
function Finishes.same(listed, read, apart)
    if Titles.isUntitled(listed.title) or Titles.isUntitled(read.title) then return false end
    local listed_names, read_names = Titles.names(listed.authors), Titles.names(read.authors)
    if not Titles.shareAName(listed_names, read_names) then return false end
    local listed_whole, listed_main = Titles.forms(listed.title)
    local read_whole, read_main = Titles.forms(read.title)
    if listed_main == read_main then
        return math.abs(apart) <= Finishes.SAME_TITLE_DAYS and not isVolume(listed_whole, listed_main)
            and not isVolume(read_whole, read_main)
    end
    if apart ~= 0 then return false end
    if read_names and startsWith(listed_whole, read_whole)
        and Titles.shareAName(Titles.names(listed_whole:sub(#read_whole + 1)) or {}, read_names) then
        return true
    end
    local listed_language, read_language = languageOf(listed.title), languageOf(read.title)
    if not (listed_language and read_language) or listed_language == read_language then return false end
    if listed_names and read_names then return true end
    local word = firstWord(listed.title)
    return word ~= nil and word == firstWord(read.title)
end

return Finishes
