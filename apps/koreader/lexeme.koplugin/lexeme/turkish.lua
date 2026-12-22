--[[
The words a Turkish word can be a form of, as a dictionary lists them: "gitmek" for "gidiyordu",
"burun" for "burnunu". A Turkish verb has hundreds of forms, too many to list in a dictionary's .syn,
which is read into memory at every look-up.

The way is the usual one for Turkish (Kut's longest match, Zemberek): every beginning of the word is a
possible stem, kept when the rest of the word can be read as Turkish endings in an order they can come
in, each with the vowels and consonants the letters before it ask for. The dictionary then says which of
the stems exist.
]]
local Utf8Proc = require("ffi/utf8proc")

local Languages = require("lexeme/languages")

local Turkish = {}

local PLAIN = { ["â"] = "a", ["î"] = "i", ["û"] = "u" }

local function plain(word)
    return (word:gsub("\195[\162\174\187]", PLAIN))
end

local FRONT = { e = true, i = true, ["ö"] = true, ["ü"] = true }
local VOWEL = { a = true, e = true, ["ı"] = true, i = true, o = true, ["ö"] = true, u = true, ["ü"] = true }
local HIGH = { a = "ı", ["ı"] = "ı", e = "i", i = "i", o = "u", u = "u", ["ö"] = "ü", ["ü"] = "ü" }
local OPPOSITE = { a = "e", e = "a", ["ı"] = "i", i = "ı", u = "ü", ["ü"] = "u" }
local HARD = { f = true, s = true, t = true, k = true, ["ç"] = true, ["ş"] = true, h = true, p = true }

-- Lowercase as Turkish has it: "I" is "ı" and "İ" is "i".
function Turkish.lowercase(text)
    return Utf8Proc.lowercase((text:gsub("I", "ı"):gsub("İ", "i")))
end

local function letters(text)
    local list = {}
    for letter in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do list[#list + 1] = letter end
    return list
end

--[[
The endings, by what they can follow. A is a or e, I is ı, i, u or ü, D is d or t, C is c or ç, and K is
a k that turns into ğ before a vowel. A letter in brackets is there after a vowel only, or for "(I)" after a
consonant only. Each is followed by the state it leads to and what it counts for: a reading with fewer and commoner
endings is likelier.
]]
local PERSONS = { "(y)Im END 0", "sIn END 1", "(y)Iz END 0", "sInIz END 0", "lAr END 0" }
local STATES = {
    -- A noun or an adjective.
    noun = { "=plural", "=owner", "lAr plural 0", "lArI his 0",
        "lI noun 1", "sIz noun 1", "lIK noun 1", "CI noun 1.5", "CIK noun 1.5", "CAğIz noun 1.5", "CA END 1",
        "ki ki 0.5", "kü ki 0.5", "CAsInA END 1", "(I)ncI noun 1.5", "lAş verb 1.5", "lAn verb 2", "lA verb 2" },
    owner = { "(I)m mine 0.5", "(I)n mine 2", "(s)I his 0", "(I)mIz mine 0", "(I)nIz mine 0" },
    plural = { "=case", "Im mine 0", "In mine 1", "I his 0", "ImIz mine 0", "InIz mine 0", "CA END 1" },
    mine = { "=case" },
    his = { "nI END 0", "nA END 0", "nDA at 0", "nDAn copula 0", "nIn of 0", "(y)lA copula 0", "ncA END 0.5",
        "=copula" },
    case = { "(y)I END 0", "(y)A copula 0", "DA at 0", "DAn copula 0", "(n)In of 0", "(y)lA copula 0", "=copula" },
    at = { "ki ki 0", "=copula" },
    of = { "ki ki 0", "=copula" },
    ki = { "lAr plural 0", "=his" },
    pronoun = { "I END 0", "A copula 0", "DA at 0", "DAn copula 0", "In of 0", "InlA copula 0", "CA END 0",
        "lAr plural 0" },
    -- "is", "was", "if it is", "while it is"
    copula = { "END", "dIr END 0", "tIr END 0", "dIrlAr END 0", "tIrlAr END 0", "(y)DI past 0", "(y)mIş reported 0",
        "(y)sA past 0", "(y)ken END 0", "=persons" },
    past = { "END", "m END 0", "n END 0", "K END 0", "nIz END 0", "lAr END 0" },
    reported = { "END", "CAsInA END 0", "=persons" },
    persons = PERSONS,
    -- A verb, then one that has said "not" or "can".
    verb = { "=tense", "mA not 0", "(y)AmA not 0", "mIyor tensed 0", "(y)AmIyor tensed 0", "(y)Abil able 0",
        "(y)Iver able 0.5", "(y)Adur able 1", "(y)Akal able 1", "(y)Agel able 1",
        "(I)yor tensed 0", "Ir aorist 0", "Ar aorist 0", "r aorist 0",
        "Il verb 1", "In verb 1.5", "n verb 1.5", "nIl verb 1", "DIr verb 1", "t verb 1.5", "It verb 1.5",
        "Ir verb 2", "Ar verb 2", "(I)ş verb 1.5", "(y)IcI noun 1" },
    able = { "=tense", "mA not 0", "mIyor tensed 0", "(I)yor tensed 0", "Ir aorist 0" },
    ["not"] = { "=tense", "z aorist 0", "m END 0", "(y)Iz END 0", "zlIK plural 0", "zdAn END 0" },
    tense = { "END 2", "DI done 0", "mIş tensed 0", "(y)AcAK tensed 0", "mAlI tensed 0", "sA wished 0",
        "mAktA tensed 0",
        "(y)A open 0.5", "(y)AsIyA END 0", "(y)AyIm END 0", "(y)AsIn END 0", "(y)AlIm END 0", "(y)AlAr END 0",
        "sIn END 0", "sInlAr END 0", "(y)In END 0.5", "(y)InIz END 0", "sAnA END 0", "sAnIzA END 0",
        "(y)Ip END 0", "(y)ArAk END 0", "(y)IncA END 0", "(y)IncAyA END 0", "(y)AlI END 0", "mAdAn END 0",
        "mAksIzIn END 0", "DIkçA END 0", "mAktAnsA END 0",
        "mA verbal 0", "mAK verbal 0", "mAzlIK verbal 0", "(y)Iş verbal 0.5", "DIK verbal 0", "(y)An verbal 0",
        "(y)AcAK verbal 0", "mIş verbal 0", "(y)AsI his 0.5" },
    done = { "=past", "(y)DI past 0", "(y)sA past 0", "lArdI END 0", "lArsA END 0" },
    wished = { "=past", "(y)DI past 0", "(y)mIş reported 0", "lArdI END 0", "lArmIş END 0" },
    open = { "END", "(y)DI past 0", "(y)mIş reported 0", "lArdI END 0", "lArmIş END 0" },
    tensed = { "=copula", "lArdI END 0", "lArmIş END 0", "lArsA END 0", "CAsInA END 0" },
    aorist = { "=tensed" },
    verbal = { "lAr plural 0", "lArI his 0", "=owner", "=case", "lIK plural 1", "CA END 0.5" },
}

-- "(y)AcAK tensed 0" as { letters = { { "y", after vowels }, "A", "c", "A", "K" }, next, cost }.
local compiled = {}
for name, endings in pairs(STATES) do
    local state = { list = {} }
    for _, line in ipairs(endings) do
        local jump = line:match("^=(%S+)")
        if jump then
            table.insert(state.list, { next = jump, cost = 0 })
        elseif line:match("^END") then
            state.final = tonumber(line:match("%d.*")) or 0
        else
            local shape, following, cost = line:match("^(%S+) (%S+) (%S+)$")
            local optional, rest = shape:match("^%((.)%)(.*)$")
            table.insert(state.list, { optional = optional, letters = letters(rest or shape), next = following,
                cost = tonumber(cost) })
        end
    end
    compiled[name] = state
end
compiled.END = { list = {}, final = 0 }

-- Reads the rest of a word from each state and place in it, once each.
local Reading = {}
Reading.__index = Reading

local function reading(list)
    local self = setmetatable({ letters = list, vowels = {}, syllables = {}, known = {} }, Reading)
    local vowel
    local count = 0
    for i, letter in ipairs(list) do
        if VOWEL[letter] then vowel, count = letter, count + 1 end
        self.vowels[i], self.syllables[i] = vowel or false, count
    end
    return self
end

-- Whether "yor" after a vowel is among the first `last` letters.
function Reading:hasYor(last)
    local list = self.letters
    for i = 4, last do
        if list[i] == "r" and list[i - 1] == "o" and list[i - 2] == "y" and VOWEL[list[i - 3]] then return true end
    end
    return false
end

-- Whether the letter at `pos` is the one `shape` stands for there. `against` turns the vowel round, for the
-- words whose endings don't follow their last vowel ("saatler").
function Reading:isLetter(pos, shape, against)
    local letter = self.letters[pos]
    if not letter then return false end
    if shape == "A" or shape == "I" then
        local before = self.vowels[pos - 1]
        if not before then return false end
        local expected
        if shape == "A" then expected = FRONT[before] and "e" or "a" else expected = HIGH[before] end
        if against then expected = OPPOSITE[expected] end
        return letter == expected
    elseif shape == "D" then
        return letter == (HARD[self.letters[pos - 1]] and "t" or "d")
    elseif shape == "C" then
        return letter == (HARD[self.letters[pos - 1]] and "ç" or "c")
    elseif shape == "K" then
        return letter == (VOWEL[self.letters[pos + 1]] and "ğ" or "k")
    end
    return letter == shape
end

-- Where an ending that starts at `pos` stops, or nil when it isn't there.
function Reading:ending(ending, pos, against)
    local after_vowel = VOWEL[self.letters[pos - 1]] or false
    if ending.optional then
        if (ending.optional == "I") ~= after_vowel then
            if not self:isLetter(pos, ending.optional, against) then return nil end
            if ending.optional == "I" then against = false end
            pos = pos + 1
        end
    elseif after_vowel and VOWEL[self.letters[pos]] then
        return nil
    end
    for _, shape in ipairs(ending.letters) do
        if not self:isLetter(pos, shape, against) then return nil end
        if shape == "A" or shape == "I" then against = false end
        pos = pos + 1
    end
    return pos
end

-- What reading the word from `pos` as endings that can follow `state` counts for, or nil when it can't be.
function Reading:cost(state, pos, against)
    local key = state .. pos .. (against and "!" or "")
    local cost = self.known[key]
    if cost ~= nil then return cost or nil end
    self.known[key] = false
    local spec = compiled[state]
    local best = pos > #self.letters and spec.final or nil
    for _, ending in ipairs(spec.list) do
        local rest
        if not ending.letters then
            rest = self:cost(ending.next, pos, against)
        elseif pos <= #self.letters then
            local after = self:ending(ending, pos, against)
            rest = after and self:cost(ending.next, after)
        end
        if rest and (not best or rest + ending.cost < best) then best = rest + ending.cost end
    end
    self.known[key] = best or false
    return best
end

-- Pronouns that change before an ending, and words that end as "his" does.
local PRONOUNS = { bun = "bu", ["şun"] = "şu", on = "o", ben = "ben", sen = "sen", biz = "biz", siz = "siz",
    kim = "kim", ney = "ne" }
local OWNED = { kendi = "kendi", hepsi = "hepsi", birbiri = "birbiri", birbirleri = "birbiri", biri = "biri",
    ["üzeri"] = "üzeri", ["üzerleri"] = "üzeri", ["çoğu"] = "çoğu" }
-- The consonants a stem's last one stands for before a vowel: "kitabı" is "kitap", "rengi" is "renk".
local HARDENED = { b = { "p" }, c = { "ç" }, d = { "t" }, ["ğ"] = { "k", "g" }, g = { "k" } }
-- The vowels a stem has lost before one: "burnu" is "burun", "vakti" is "vakit", "lütfu" is "lütuf".
local LOST = { ["ı"] = { "ı", "i" }, i = { "i" }, u = { "u" }, ["ü"] = { "ü", "u" } }

local LIQUID = { r = true, l = true, n = true }
local AFTER_LIQUID = { t = true, k = true, p = true, ["ç"] = true, s = true }

local LETTER_COST = 0.5 -- of each letter taken for an ending, so that a longer stem comes first
local MAX_STEMS = 24

local function infinitive(stem, vowel)
    return stem .. (FRONT[vowel] and "mek" or "mak")
end

-- The nouns `list`'s first `i` letters can stand for before the ending `rest` reads, by `add`.
local function addNouns(list, i, read, add)
    -- No noun has "-iyor" in it; without this a long verb's forms fill the list with them.
    if read:hasYor(i) then return end
    local last, previous, vowel = list[i], list[i - 1], read.vowels[i]
    local cost = read:cost("noun", i + 1)
    if not cost and not VOWEL[last] then
        cost = read:cost("noun", i + 1, true)
        cost = cost and cost + 1.5
    end
    if not cost then return end
    local stem, start = table.concat(list, "", 1, i), table.concat(list, "", 1, i - 1)
    add(stem, cost)
    if VOWEL[last] then return end
    -- "gözyaşları" is "gözyaşı", a word that ends as "his" does already.
    if list[i + 1] == "l" and VOWEL[list[i + 4]] then add(stem .. HIGH[vowel], cost + 1) end
    if not VOWEL[list[i + 1]] then return end
    local lasts = { last }
    for _, hard in ipairs(HARDENED[last] or {}) do
        add(start .. hard, cost + 0.6)
        table.insert(lasts, hard)
    end
    -- What follows is for the stems of a syllable that Arabic words have.
    if read.syllables[i] > 1 then return end
    if last == previous then
        -- "hakkı" is "hak", "reddi" is "ret".
        for _, single in ipairs(lasts) do add(table.concat(list, "", 1, i - 2) .. single, cost + 0.8) end
    elseif not VOWEL[previous] then
        for _, lost in ipairs(LOST[HIGH[vowel]]) do
            for _, single in ipairs(lasts) do add(start .. lost .. single, cost + 0.8) end
        end
    end
end

-- The verbs they can stand for.
local function addVerbs(list, i, read, add)
    local cost = read:cost("verb", i + 1)
    if not cost then return end
    local vowel, last, following = read.vowels[i], list[i], list[i + 1]
    local stem, start = table.concat(list, "", 1, i), table.concat(list, "", 1, i - 1)
    -- Two consonants end a verb's stem only as in "kork", "ört" and "sars".
    local previous = list[i - 1]
    local is_stem = VOWEL[last] or VOWEL[previous] or AFTER_LIQUID[last] and LIQUID[previous]
    if is_stem then add(infinitive(stem, vowel), cost) end
    if VOWEL[last] then
        -- "diyor" is "demek", "yiyecek" "yemek".
        if (stem == "di" or stem == "yi") and following == "y" then add(start .. "emek", cost - 1) end
        return
    end
    if not VOWEL[following] then return end
    if last == "d" and VOWEL[previous] then add(infinitive(start .. "t", vowel), cost) end
    -- "çevrilmek" comes from "çevirmek".
    if last == "r" and not VOWEL[previous] then add(infinitive(start .. HIGH[vowel] .. "r", vowel), cost + 0.6) end
    -- "başlıyor" is "başlamak".
    if list[i + 2] == "y" and list[i + 3] == "o" then
        local open = FRONT[vowel] and "e" or "a"
        add(infinitive(stem .. open, open), cost - 1)
    end
end

--[[
The dictionary words `word` (lowercase) can be a form of, likeliest first, without their circumflexes:
{ word =, cost =, is_verb = }. The word itself isn't one of them.
]]
function Turkish.stems(word)
    local list = letters(plain(word))
    local read = reading(list)
    local by_word, found = {}, {}
    for i = 1, #list do
        local rest = #list - i
        local function add(stem, cost, is_verb)
            cost = cost + rest * LETTER_COST
            local known = by_word[stem]
            if not known then
                known = { word = stem, cost = cost, is_verb = is_verb }
                by_word[stem] = known
                found[#found + 1] = known
            end
            known.cost = math.min(known.cost, cost)
            known.is_verb = known.is_verb and is_verb
        end
        local function addVerb(stem, cost) add(stem, cost, true) end
        if read.vowels[i] then
            if i > 1 and rest > 0 then addNouns(list, i, read, add) end
            if i > 1 then addVerbs(list, i, read, addVerb) end
        end
        local stem = rest > 0 and table.concat(list, "", 1, i)
        for state, lemma in pairs({ pronoun = PRONOUNS[stem], his = OWNED[stem] }) do
            local cost = read:cost(state, i + 1)
            if cost then add(lemma, cost - 2) end
        end
    end
    table.sort(found, function(a, b)
        if a.cost ~= b.cost then return a.cost < b.cost end
        return a.word < b.word
    end)
    for i = #found, MAX_STEMS + 1, -1 do found[i] = nil end
    return found
end

--[[
What to ask the dictionaries for a word: `words`, the first `own` of which are the word itself, as it's
written and as they list it, and `stems`, what it can be a form of. nil for more than one word.
]]
function Turkish.query(word)
    if word:find("%s") then return nil end
    word = word:gsub("’", "'")
    local lower = Turkish.lowercase(word)
    local query = { words = {}, stems = {}, is_lower = word == lower }
    local listed = {}
    local function add(candidate, stem)
        if listed[candidate] then return end
        listed[candidate] = true
        table.insert(query.words, candidate)
        query.stems[#query.words] = stem
    end
    local function addSpellings(text, stem)
        add(text, stem)
        add(Turkish.lowercase(text), stem)
        add(plain(Turkish.lowercase(text)), stem)
    end
    addSpellings(word)
    query.own = #query.words
    -- A name's endings follow an apostrophe: "Ankara'da".
    local name = word:match("^(.+)'")
    if name then
        addSpellings(name, { word = name, cost = 0, is_name = true })
        lower = Turkish.lowercase(name)
    end
    for _, stem in ipairs(Turkish.stems(lower)) do add(stem.word, stem) end
    return query
end

local function isTurkish(result) return Languages.ofDictionary(result.dict) == "tr" end

local RARE = "<!--rare-->" -- what scripts/turkish_dictionary.py marks old and regional words with
local NEAR = 2.5 -- how much more than the likeliest another stem may count for

--[[
The entries worth showing among the `results` the dictionaries gave for a query, a list for each of its
words: the word's own, and the likeliest word it can also be a form of; or else the two likeliest. Other
languages' dictionaries only count for the word itself.
]]
function Turkish.choose(query, results)
    local chosen, seen = {}, {}
    -- Whether any of them is new.
    local function addAll(list)
        local added = false
        for _, result in ipairs(list) do
            local id = result.dict .. "\0" .. result.word
            if not seen[id] then
                seen[id], added = true, true
                table.insert(chosen, result)
            end
        end
        return added
    end
    -- The Turkish entries for the word at `i`: those of that very word, or else those its spelling leads
    -- to; and whether they're only to be shown when there's nothing else.
    local function entries(i)
        local stem = query.stems[i]
        local same, names, others = {}, {}, {}
        for _, result in ipairs(results[i] or {}) do
            local is_verb = result.definition:find("<h4>Verb<", 1, true)
            if isTurkish(result) and (is_verb or not (stem and stem.is_verb)) then
                result.is_stem = true
                local lower = Turkish.lowercase(result.word)
                if plain(lower) ~= plain(Turkish.lowercase(query.words[i])) then
                    table.insert(others, result)
                elseif query.is_lower and lower ~= result.word then
                    table.insert(names, result) -- "Su" for "su"
                else
                    table.insert(same, result)
                end
            end
        end
        local list = same[1] and same or names[1] and names or others
        return list, list == names or stem and list == others
            or list[1] and list[1].definition:find(RARE, 1, true)
    end
    local last_resort, own, count, best = nil, false, 0, nil
    for i, word in ipairs(query.words) do
        local list, is_last = entries(i)
        local stem = query.stems[i]
        if not stem then
            for _, result in ipairs(results[i] or {}) do
                if not isTurkish(result) then addAll({ result }) end
            end
        end
        if is_last or not list[1] then
            last_resort = last_resort or list[1] and list
        elseif not stem then
            own = addAll(list) or own
        elseif stem.is_name then
            if not own then
                addAll(list)
                count = 2
            end
        elseif count < (own and 1 or 2) and stem.cost <= (best or stem.cost) + NEAR
            and not (own and #letters(word) < 3) then
            best = best or stem.cost
            if addAll(list) then count = count + 1 end
        end
    end
    if last_resort and not own and count == 0 then addAll(last_resort) end
    return chosen
end

--[[
The entries for a word read in Turkish. `ask(words)` is KOReader's look-up of several words at once by their
exact spelling: whether it was cancelled, and the entries of each. Returns the same for the one word, or no
list when there's none, as for a phrase: KOReader's own search is next.
]]
function Turkish.lookUp(word, ask)
    local query = Turkish.query(word)
    if not query then return false end
    local cancelled, results = ask(query.words)
    if cancelled then return true, results end
    local chosen = Turkish.choose(query, results or {})
    return false, #chosen > 0 and { chosen } or nil
end

return Turkish
