-- What lexeme/turkish.lua takes each word of the input for, one line each: for turkish_dictionary.py, which
-- lists the forms it can't find in the dictionary. The words are lowercase already.
local here = arg[0]:match("^(.*)/") or "."
package.path = here .. "/../lexeme.koplugin/?.lua;" .. package.path
package.loaded["ffi/utf8proc"] = { lowercase = function(text) return text end }
package.loaded["lexeme/languages"] = {}
local Turkish = require("lexeme/turkish")

for word in io.lines() do
    local stems = {}
    for i, stem in ipairs(Turkish.stems(word)) do stems[i] = stem.word end
    print(table.concat(stems, " "))
end
