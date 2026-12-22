--[[
Telling one book by its titles and authors, where nothing else does.

One book under several names. Amazon's history can list a book twice (as a sample and as the
purchase, or as a personal document and a store book), and a converted copy KOReader has finished
is the Amazon book it came from. Their titles differ in case, accents, punctuation or a subtitle:
"The Lantern" and "The Lantern: Notes on a Harbour", "The Lantern - Ann Example", "La Forêt" and
"La Foret". Two titles are one book when they're the same without case, accents and punctuation, or
when one is the other's main title (before ":", "(", "[" or " - "), and the authors share a name
where both are known. Only a whole title may equal a main title, so a series' books ("Harbour: The
Storm", "Harbour: The Calm") stay apart. Untitled books never match. A converted copy that keeps the
Amazon book's id needs no title.

A book in two languages is two books, each read on its own, so titles in two languages never match
(Titles.sameLanguage).
]]
local Languages = require("lexeme/languages")

local Titles = {}

local UNTITLED = { [""] = true, ["untitled"] = true, ["untitled book"] = true }

-- Punctuation, and the dashes, quotes and ellipsis of U+2010 to U+2027, as spaces; spaces collapsed.
local function plain(text)
    return (text:gsub("\226\128[\144-\167]", " "):gsub("%p", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- The whole title and its main title, folded and plain, kept as every count asks for them.
local title_forms = {}

function Titles.forms(title)
    local known = title_forms[title]
    if known then return known.whole, known.main end
    local folded = Languages.fold(title)
    local cut
    for _, separator in ipairs({ "%s*[:%(%[]", "%s+%-%s" }) do
        -- Not at the start: "[Harbour-1] The Storm (Ann Example)" is cut before its author.
        local at = folded:find(separator, 2)
        if at and (not cut or at < cut) then cut = at end
    end
    local whole = plain(folded)
    local main = cut and plain(folded:sub(1, cut - 1)) or whole
    title_forms[title] = { whole = whole, main = main }
    return whole, main
end

-- The names of three letters or more in an authors line, or nil when there's none ("N/A", "Unknown"); kept too.
local names_of = {}

function Titles.names(authors)
    if type(authors) ~= "string" then return nil end
    if names_of[authors] ~= nil then return names_of[authors] or nil end
    local names, any = {}, false
    for name in plain(Languages.fold(authors)):gmatch("%S+") do
        if #name >= 3 and name ~= "unknown" then names[name], any = true, true end
    end
    names_of[authors] = any and names
    return any and names or nil
end

function Titles.shareAName(a, b)
    if not (a and b) then return true end
    for name in pairs(a) do
        if b[name] then return true end
    end
    return false
end

function Titles.isUntitled(title)
    return UNTITLED[(Titles.forms(title))] or false
end

-- The language of the book under a title, as { code, edition }: its edition's ("(French Edition)"), else what
-- the title's little words say, else `recorded`, the one kept with the book. No code when nothing says.
function Titles.language(title, recorded)
    for name in title:gmatch("(%a+) [Ee]dition") do
        local code = #name > 3 and Languages.code(name)
        if code then return { code = code, edition = true } end
    end
    local code, _, ahead = Languages.detect(title)
    return { code = ahead and code or Languages.code(recorded) }
end

-- Whether two books can be one by their languages: not known to differ, and one named as a language's
-- edition only with a book known to be in it.
function Titles.sameLanguage(a, b)
    if a.code and b.code then return a.code == b.code end
    return not (a.edition or b.edition)
end

-- Books added under their titles, to find the one a title, authors and a recorded language belong to.
function Titles.index()
    local by_whole, by_main, names, languages, added = {}, {}, {}, {}, {}
    local index = {}
    -- Their languages are looked at only once their titles and authors match.
    local function among(list, wanted, title, recorded)
        for _, book in ipairs(list or {}) do
            if Titles.shareAName(wanted, names[book]) then
                local own = languages[book] or Titles.language(added[book].title, added[book].recorded)
                local other = Titles.language(title, recorded)
                languages[book] = own
                if Titles.sameLanguage(own, other) then
                    if not own.code then languages[book] = other end
                    return book
                end
            end
        end
    end
    function index.find(title, authors, recorded)
        local whole, main = Titles.forms(title)
        if UNTITLED[whole] then return nil end
        local wanted = Titles.names(authors)
        local book = among(by_whole[whole], wanted, title, recorded) or among(by_whole[main], wanted, title, recorded)
            or among(by_main[whole], wanted, title, recorded)
        if book then names[book] = names[book] or wanted end
        return book
    end
    function index.add(book, title, authors, recorded)
        local whole, main = Titles.forms(title)
        added[book] = { title = title, recorded = recorded }
        names[book] = Titles.names(authors)
        if UNTITLED[whole] then return end
        by_whole[whole] = by_whole[whole] or {}
        table.insert(by_whole[whole], book)
        by_main[main] = by_main[main] or {}
        table.insert(by_main[main], book)
    end
    return index
end

return Titles
