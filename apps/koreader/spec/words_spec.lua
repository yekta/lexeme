-- Looked-up words: the sentence kept, the language filed under, and the definitions on the cards. Run with
-- `lua spec/words_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local Kindle = require("standin")
local check = Kindle.check

for _, name in ipairs({ "locations", "headwords", "read_mark", "draw", "status", "definition", "translation" }) do
    Kindle.stub("lexeme/" .. name, Kindle.anything())
end
Kindle.stub("ffi/sha2", { md5 = function() end })

-- The sentence ---------------------------------------------------------------------------
local Reading = require("lexeme/reading")
local function sentence(what, before, word, after, expected)
    check(what, Reading.sentence(before, word, after), expected)
end
sentence("a word in a sentence", "Fin. Il marchait dans la ", "rue", " déserte. Puis",
    "Il marchait dans la rue déserte.")
sentence("one after an apostrophe", "Il sortit de l’", "égout", ", couvert de boue.",
    "Il sortit de l’égout, couvert de boue.")
sentence("a typed apostrophe", "Fin. C'était d'", "ailleurs", " vrai.", "C'était d'ailleurs vrai.")
sentence("a bracket", "Un mot (", "deux", " mots) ici.", "Un mot (deux mots) ici.")
sentence("an opening quote", "They became “", "tame", "” at last.", "They became “tame” at last.")
sentence("a French quote and its hard space", "Il dit «\194\160", "oui", "\194\160» et sortit.",
    "Il dit «\194\160oui\194\160» et sortit.")
sentence("a hyphen", "She was well-", "read", " and kind.", "She was well-read and kind.")
sentence("a word that opens the sentence", "It ended.", "Then", " it began.", "Then it began.")
sentence("a line that ends without a space", "so that we may", "appease", " the god", "so that we may appease the god")
sentence("after a letter with an accent too", "le café", "noir", " du matin", "le café noir du matin")
sentence("and after a colon", "wisdom stamps it true:", "He", " only learns.", "wisdom stamps it true: He only learns.")
sentence("a next line that starts without a space", "a fresh start and ", "curb", "his anger and wait.",
    "a fresh start and curb his anger and wait.")
sentence("a note's number stays on its word", "a new ", "word", "2, he said", "a new word2, he said")
check("a word alone has no sentence", Reading.sentence("", "rue", "") == nil)

-- The language ---------------------------------------------------------------------------
local ifos = { ["en-en.ifo"] = "English Words", ["fr-en.ifo"] = "French Words" }
Kindle.files["/koreader/data/dict"] = { mode = "directory" }
for name in pairs(ifos) do Kindle.files["/koreader/data/dict/" .. name] = { mode = "file" } end
local open = io.open
io.open = function(path, ...) -- luacheck: ignore
    local title = ifos[path:match("[^/]+$")]
    if not title then return open(path, ...) end
    return { read = function() return "\nbookname=" .. title .. "\n" end, close = function() end }
end
local Languages = require("lexeme/languages")
local function language(text, book, ...)
    local results = {}
    for i, dict in ipairs({ ... }) do results[i] = { dict = dict } end
    return Languages.ofLookup(results, text, book)
end
local ITALIAN = "Il cane non era nella casa ma nel giardino che era grande."
local FRENCH = "Il est dans la maison avec une amie et le chien."
check("a word of a clear Italian sentence only the French dictionary has is Italian",
    language(ITALIAN, "en", "French Words"), "it")
check("so is one both others have", language(ITALIAN, "en", "English Words", "French Words"), "it")
check("an unclear sentence leaves it to the dictionary", language("Il cane.", "it", "French Words"), "fr")
check("a language with a dictionary that lacks the word does too", language(FRENCH, "fr", "English Words"), "en")
check("between two dictionaries a clear sentence decides",
    language(FRENCH, "en", "English Words", "French Words"), "fr")

-- Definitions ----------------------------------------------------------------------------
Kindle.stub("ui/trapper", { wrap = function(_, f) f() end })
Kindle.stub("lexeme/vocabulary", { usages = function() return {} end, setMastered = function() end })
local View = Kindle.class({ init = function() end, hit = function() end, pressable = function() end,
    refresh = function(self) self.refreshed = true end })
function View:close() if self.on_close then self.on_close() end end
Kindle.stub("lexeme/view", View)
local Definition = package.loaded["lexeme/definition"]
Definition.closestFirst = function(_, results) return results end
local answers, asked = {}, 0
local ui = { dictionary = { enabled_dict_names = {}, startSdcv = function(_, word)
    asked = asked + 1
    return answers[word]
end } }
local UI = require("lexeme/vocabulary_ui")
local function lookUp(word)
    local got
    UI.lookUp(ui, { id = "fr:" .. word, word = word, lang = "fr" }, function(results) got = #results end)
    return got
end
check("a dictionary that fails finds nothing", lookUp("rue"), 0)
answers.rue = { { dict = "French Words" } }
check("asked again, it answers", lookUp("rue"), 1)
asked = 0
check("and what it found is kept", lookUp("rue") + asked, 1)
for i = 1, 60 do
    answers["mot" .. i] = { { dict = "French Words" } }
    lookUp("mot" .. i)
end
check("for the last words only", UI.found({ id = "fr:rue" }) == nil)
check("the last of them among them", UI.found({ id = "fr:mot60" }) ~= nil)

-- Flashcards -----------------------------------------------------------------------------
local Flashcards = require("lexeme/flashcards")
local closed = 0
local cards = Flashcards:new{ ui = ui, deck = { { id = "fr:nuit", word = "nuit", lang = "fr" } },
    on_close = function() closed = closed + 1 end }
cards:flip()
cards:paintDefinition(nil, cards.deck[1])
check("a card nothing is found for says so", cards.not_found == cards.deck[1])
asked = 0
cards:paintDefinition(nil, cards.deck[1])
check("without asking again each time it's drawn", asked, 0)
answers.nuit = { { dict = "French Words" } }
cards:flip()
cards:flip()
cards:paintDefinition(nil, cards.deck[1])
check("turned over, it's looked up again", UI.found(cards.deck[1]) ~= nil)
cards:close()
check("closing the cards tells the list once", closed, 1)

Kindle.finish()
