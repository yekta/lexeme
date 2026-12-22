-- Turkish words looked up by the words they are forms of, in a small dictionary: run with
-- `lua spec/turkish_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

-- KOReader's lowercase, which makes "İ" an "i" with a dot of its own and "I" an "i".
local LOWER = { ["İ"] = "i\204\135", ["Ö"] = "ö", ["Ş"] = "ş", ["Ç"] = "ç", ["Ğ"] = "ğ", ["Ü"] = "ü" }
package.loaded["ffi/utf8proc"] = { lowercase = function(text)
    return (text:lower():gsub("[\195-\197][\128-\191]", LOWER))
end }
package.loaded["lexeme/languages"] = { ofDictionary = function(name) return name:lower():sub(1, 2) end }
local Turkish = require("lexeme/turkish")

local failures = 0
local function check(what, actual, expected)
    if actual == expected then return print("ok   " .. what) end
    failures = failures + 1
    print("FAIL " .. what .. "\n     expected " .. tostring(expected) .. "\n     got      " .. tostring(actual))
end

-- The dictionary: headwords, and the spellings that lead to them as in its .syn.
local ENTRIES = {}
local function entry(dict, word, definition) ENTRIES[word] = ENTRIES[word] or {}
    table.insert(ENTRIES[word], { dict = dict, word = word, definition = definition })
end
for word in ("ev iyi saat burun akıl şehir kitap renk ağaç hak ret lütuf an ant su son yüz göz gözyaşı ırmak kent "
    .. "Ankara Irmak Deniz deniz kâğıt hâlâ hala kendi birbiri o kapı güzel çocuk hiçbir üzeri değil var gelin "
    .. "için içinde iç ne Türk konu konut"):gmatch("%S+") do entry("tr", word, "<h4>Noun</h4>") end
for word in ("gitmek gelmek etmek demek yemek başlamak anlamak anlatmak okumak okunmak yapmak görmek söylemek olmak "
    .. "bakmak çevirmek yüzmek bilmek istemek düşünmek uyumak açmak aldırmak"):gmatch("%S+") do
    entry("tr", word, "<h4>Verb</h4>")
end
entry("tr", "sumak", "<h4>Noun</h4>") -- no verb, so "su" isn't one of its forms
entry("tr", "and", "<!--rare--><h4>Noun</h4>")
entry("en", "an", "an article")
entry("en", "ant", "an insect")
entry("en", "yap", "to bark")
entry("en", "anda", "another word")
local SPELLINGS = { ["kağıt"] = "kâğıt", hala = "hâlâ", ankara = "Ankara", ["ırmak"] = "Irmak", deniz = "Deniz",
    ["türk"] = "Türk", suyu = "su" }
local function find(word)
    local list = {}
    for _, found in ipairs(ENTRIES[word] or {}) do table.insert(list, found) end
    for _, found in ipairs(ENTRIES[SPELLINGS[word]] or {}) do table.insert(list, found) end
    return list
end

local asked
local function lookUp(word)
    local cancelled, results = Turkish.lookUp(word, function(words)
        asked = words
        local lists = {}
        for i, candidate in ipairs(words) do lists[i] = find(candidate) end
        return false, lists
    end)
    local shown = {}
    for _, result in ipairs(results and results[1] or {}) do
        table.insert(shown, (result.dict == "tr" and "" or result.dict .. ":") .. result.word)
    end
    return table.concat(shown, " "), cancelled
end
local function shows(list)
    for word, expected in list:gmatch("(%S+) = ([^;]+)") do check(word, (lookUp(word)), expected) end
end

-- Verbs as a novel has them.
shows("gidiyordu = gitmek; gidiyorlardı = gitmek; gittiler = gitmek; ederek = etmek; diyor = demek; "
    .. "yiyecek = yemek; başlıyordu = başlamak; istiyorum = istemek; söylüyor = söylemek; gelmeseydi = gelmek; "
    .. "gelebilseydi = gelmek; yapamayacağını = yapmak; olduğunu = olmak; bakıverdi = bakmak; görmeden = görmek; "
    .. "baktıkça = bakmak; uyurken = uyumak; düşünmeksizin = düşünmek; aldırmalıymışsın = aldırmak; "
    .. "okunuyordu = okunmak okumak; anlattıklarınızdan = anlatmak anlamak; çevrilmişti = çevirmek; "
    .. "bilmiyormuş = bilmek; açan = açmak")
-- Nouns, with the stems that change.
shows("evlerindeki = ev; çocuklarımızın = çocuk; burnunu = burun; aklına = akıl; şehri = şehir; kitabı = kitap; "
    .. "rengi = renk; ağacın = ağaç; hakkı = hak; reddi = ret; lütfu = lütuf; saatler = saat; suyu = su; "
    .. "gözyaşlarını = gözyaşı; değilmiş = değil; güzelleşmiş = güzel; üzerine = üzeri; kapısını = kapı")
-- Pronouns.
shows("onunla = o; neyin = ne; kendini = kendi; kendisine = kendi; birbirlerini = birbiri")
-- Capitals, with and without a dot, and names.
shows("Irmak = Irmak ırmak; ırmakta = ırmak; IRMAĞA = ırmak Irmak; İyi = iyi; İYİ = iyi; EVDE = ev; "
    .. "Ankara'da = Ankara; Ankara’da = Ankara; ANKARA'DAN = Ankara; Deniz'in = Deniz deniz; Türkler = Türk; "
    .. "türk = Türk; deniz = deniz; Çocuk'a = çocuk")
-- Circumflexes the book or the dictionary leaves out.
shows("kağıdı = kâğıt; kâğıdı = kâğıt; hala = hala hâlâ")
-- The word itself first, then the likeliest it can be a form of; what's less likely isn't shown.
shows("yüz = yüz yüzmek; su = su; son = son; içinde = içinde için; konuda = konu konut; gelin = gelin gelmek")
-- An old spelling only when there's nothing else, and other languages' words only for the word itself.
shows("anda = en:anda an ant; and = and")
check("an English word isn't what a Turkish one is a form of", (lookUp("yapı")), "")

-- What KOReader is told.
local cancelled = Turkish.lookUp("evde", function() return true, {} end)
check("a look-up cancelled stays so", cancelled, true)
check("a word that isn't there is left to KOReader's own search",
    select(2, Turkish.lookUp("raskol", function() return false, {} end)), nil)
asked = nil
lookUp("bir kapı")
check("and so is a phrase", asked, nil)

-- The dictionary shown is the Turkish one, though the English one has the word as it's written.
package.loaded["util"] = { htmlEscape = function(text) return text end }
package.loaded["lexeme/forms"] = { describe = function() end }
local Definition = dofile("lexeme.koplugin/lexeme/definition.lua")
local _, found = Turkish.lookUp("anda", function(words)
    local lists = {}
    for i, candidate in ipairs(words) do lists[i] = find(candidate) end
    return false, lists
end)
local first = Definition.closestFirst("anda", found[1], "tr")[1]
check("the Turkish dictionary comes first in a Turkish book", first.dict .. " " .. first.word, "tr an")

if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
