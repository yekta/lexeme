"""Builds a Turkish-English StarDict dictionary from English Wiktionary's data.

The data is Wiktionary's, as extracted by Wiktextract and published by kaikki.org:

    curl -LO https://kaikki.org/dictionary/Turkish/kaikki.org-dictionary-Turkish.jsonl
    python3 -I scripts/turkish_dictionary.py kaikki.org-dictionary-Turkish.jsonl "Wiktionary Turkish-English"

Copy the folder it writes to koreader/data/dict/ on the Kindle.

lexeme/turkish.lua finds the headword of an inflected word, so the .syn, which sdcv reads at every
look-up, lists only the forms it can't find (scripts/turkish_stems.lua asks it; it needs `lua`), and
each headword without capitals and circumflexes, which is how it is looked up.
"""
import collections
import concurrent.futures
import datetime
import html
import json
import os
import re
import struct
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sort_stardict import key  # noqa: E402

HEADINGS = {
    "noun": "Noun", "name": "Proper noun", "verb": "Verb", "adj": "Adjective", "adv": "Adverb", "pron": "Pronoun",
    "prep": "Preposition", "postp": "Preposition", "conj": "Conjunction", "intj": "Interjection",
    "det": "Determiner", "num": "Numeral", "particle": "Particle", "phrase": "Phrase", "proverb": "Proverb",
    "contraction": "Contraction", "abbrev": "Abbreviation", "article": "Article", "prep_phrase": "Prepositional phrase",
}
SKIPPED_TAGS = {"table-tags", "inflection-template", "romanization", "class"}
# Senses left out when the entry has others, and those that put a word after the others it could be.
OLD = {"dialectal", "regional", "dialect", "obsolete", "archaic"}
RARE = OLD | {"dated", "misspelling", "rare", "uncommon", "vulgar", "Internet"}
# What a novel uses and Wiktionary doesn't have.
EXTRA = {"orada": "orda ordan", "burada": "burda burdan",
         "şurada": "şurda şurdan şuraya şuradan şurası şurasında", "nerede": "nerde", "nereden": "nerden",
         "içeri": "içerde içerden", "dışarı": "dışarda dışardan", "yukarı": "yukarda yukardan", "ileri": "ilerde ilerden",
         "bir şey": "birşey birşeyi birşeyler"}
# Short nouns whose forms are irregular; the rest are letters, whose forms look like other words.
SHORT_NOUNS = {"su", "ne"}
LOWER = str.maketrans({"I": "ı", "İ": "i"})
PLAIN = str.maketrans("âîû", "aiu")
# Verb forms longer than this beyond the infinitive are endings put together, which need no listing.
VERB_FORM_EXTRA = 2


def lower(word):
    return word.translate(LOWER).lower()


def plain(word):
    return lower(word).translate(PLAIN)


def meaning(sense):
    """The sense's glosses, outermost first; None for one that only says which form of a word it is."""
    glosses = sense.get("glosses")
    if not glosses or glosses[-1].startswith("The name of the Latin"):
        return None
    if sense.get("form_of"):
        # "singular locative of ora: there" has a meaning too.
        translated = re.match(r"(?!inflection of).+ of .+?: (\S.*)$", glosses[-1])
        return [translated.group(1)] if translated else None
    if "form-of" in sense.get("tags", []) or re.match(r"\S*-person .+ of \S+$", glosses[-1]):
        return None
    return glosses


def label(sense):
    raw = (sense.get("raw_glosses") or [""])[-1]
    found = re.match(r"\(([^)]*)\) ", raw)
    return found.group(1) if found and not sense["glosses"][-1].startswith(found.group(0)) else ""


def list_item(sense, text):
    labels, shown = html.escape(label(sense), False), ""
    if labels and OLD & set(sense.get("tags", [])):
        # Only there when the word has no other sense: lexeme/definition.lua would leave it out by its label.
        shown = "<i>(%s)</i> " % labels
    elif labels:
        shown = '<span class="usage-label-sense"><span class="ib-content">(%s)</span></span> ' % labels
    return shown + html.escape(text, False)


def senses_html(senses):
    out, parent = [], None
    for sense in senses:
        glosses = meaning(sense)
        own = glosses[-2] if len(glosses) > 1 else None
        if own != parent:
            if parent:
                out.append("</ol></li>")
            if own:
                out.append("<li>%s<ol>" % html.escape(own, False))
            parent = own
        out.append("<li>%s</li>" % list_item(sense, glosses[-1]))
    if parent:
        out.append("</ol></li>")
    return "<ol>%s</ol>" % "".join(out)


def article(entries):
    """All of a headword's entries as the HTML lexeme/definition.lua reads."""
    senses = [(e, s) for e in entries for s in e["senses"] if meaning(s)]
    senses = [(e, s) for e, s in senses if not OLD & set(s.get("tags", []))] or senses
    ipa = next((s["ipa"] for e in entries for s in e.get("sounds", []) if s.get("ipa", "").startswith("/")), None)
    out = ['<ul><li>IPA: <span class="IPA">%s</span></li></ul>' % html.escape(ipa, False)] if ipa else []
    # lexeme/turkish.lua puts a word like "and", an old spelling of "ant", after the others.
    if all(RARE & set(s.get("tags", [])) for _, s in senses):
        out.insert(0, "<!--rare-->")
    sections = collections.OrderedDict()
    for entry, sense in senses:
        sections.setdefault((entry.get("etymology_number"), HEADINGS[entry["pos"]]), []).append(sense)
    for (_, heading), listed in sections.items():
        out.append("<h4>%s</h4>%s" % (heading, senses_html(listed)))
    return "".join(out)


def is_word(text):
    return bool(text) and " " not in text and "?" not in text and "*" not in text and not text.startswith("-")


def read(source):
    """headword -> its entries, form -> the headwords it's listed under, and the forms that are old spellings."""
    entries, forms = collections.defaultdict(list), collections.defaultdict(set)
    old = set()
    spellings = []
    with open(source, encoding="utf-8") as f:
        for line in f:
            entry = json.loads(line)
            word, pos = entry.get("word", ""), entry.get("pos")
            if pos not in HEADINGS or not word or word[0] in "-'" or word[-1] == "-":
                continue
            senses = [s for s in entry["senses"] if s.get("glosses")]
            others = [f["word"] for s in senses for f in s.get("form_of", []) if f.get("word")]
            forms[word].update(other for other in others if is_word(word))
            real = [s for s in senses if meaning(s)]
            if real and all(s.get("alt_of") and not {"abbreviation", "initialism", "acronym"} & set(s.get("tags", []))
                            for s in real):
                spellings.append((word, entry, [f["word"] for s in real for f in s["alt_of"]]))
            elif real:
                entries[word].append(entry)
            limit = len(word) + VERB_FORM_EXTRA
            if " " in word or len(word) <= 2 and pos != "pron" and word not in SHORT_NOUNS:
                continue
            for form in entry.get("forms", []):
                text = form.get("form", "")
                if is_word(text) and "'" not in text and not SKIPPED_TAGS & set(form.get("tags", [])):
                    if pos != "verb" or len(text) <= limit:
                        forms[text].add(word)
    # "gardrop" leads to "gardırop"; a spelling whose word isn't there keeps its own line.
    for word, entry, targets in spellings:
        known = [target for target in targets if target in entries and target != word]
        if known:
            if RARE & set(entry["senses"][0].get("tags", [])) and word not in forms:
                old.add(word)
            forms[word].update(known)
        else:
            entries[word].append(entry)
    return entries, forms, old


def stems_of(words):
    """What lexeme/turkish.lua takes each word for."""
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "turkish_stems.lua")

    def ask(part):
        done = subprocess.run(["lua", script], input="".join(word + "\n" for word in part), capture_output=True,
                              encoding="utf-8", check=True)
        return zip(part, (line.split() for line in done.stdout.split("\n")))

    workers = os.cpu_count() or 1
    with concurrent.futures.ThreadPoolExecutor(workers) as pool:
        return dict(pair for part in pool.map(ask, (words[i::workers] for i in range(workers))) for pair in part)


def synonyms(entries, forms, old):
    found = set()
    for word in entries:
        # "GBT" is only that; "Ankara" is "ankara" too.
        if len(word) == 1 or not word[1].isupper():
            found.update((spelling, word) for spelling in (lower(word), plain(word)) if spelling != word)
    listed = {form: {word for word in words if word in entries and word != form} for form, words in forms.items()}
    listed = {form: words for form, words in listed.items() if words and form not in entries}
    stems = stems_of(sorted({plain(form) for form in listed}))
    for form, words in listed.items():
        # "anda", an old "ant", is "in a moment".
        if form in old and any(stem in entries for stem in stems[plain(form)]):
            continue
        # "bizi" is listed under "ben" as well as "biz", which is enough.
        if any(plain(word) in stems[plain(form)] or plain(word) == plain(form) for word in words):
            continue
        for word in words:
            found.update({(plain(form), word), (lower(form), word)})
    for word, others in EXTRA.items():
        if word in entries:
            found.update((other, word) for other in others.split() if other not in entries)
    return found


def main(source, folder):
    entries, forms, old = read(source)
    articles = {word: article(found).encode() for word, found in entries.items()}
    order = sorted(articles, key=lambda word: key(word.encode()))
    position = {word: i for i, word in enumerate(order)}
    names = sorted(synonyms(entries, forms, old), key=lambda pair: (key(pair[0].encode()), position[pair[1]]))

    os.makedirs(folder, exist_ok=True)
    base = os.path.join(folder, "tr-en")
    offset = 0
    with open(base + ".idx", "wb") as idx, open(base + ".dict", "wb") as definitions:
        for word in order:
            idx.write(word.encode() + b"\0" + struct.pack(">II", offset, len(articles[word])))
            definitions.write(articles[word])
            offset += len(articles[word])
    with open(base + ".syn", "wb") as syn:
        for spelling, word in names:
            syn.write(spelling.encode() + b"\0" + struct.pack(">I", position[word]))
    taken = datetime.date.fromtimestamp(os.path.getmtime(source))
    with open(base + ".ifo", "w", encoding="utf-8", newline="\n") as info:
        info.write("StarDict's dict ifo file\nversion=2.4.2\nbookname=Wiktionary Turkish-English\nwordcount=%d\n"
                   "synwordcount=%d\nidxfilesize=%d\nsametypesequence=h\nlang=tr-en\nauthor=Wiktionary's contributors\n"
                   "website=https://en.wiktionary.org\ndate=%s\ndescription=English Wiktionary's Turkish entries, "
                   "extracted by Wiktextract (Tatu Ylonen) and published by kaikki.org; shortened. Licensed under "
                   "CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/) and the GFDL.\n"
                   % (len(order), len(names), os.path.getsize(base + ".idx"), taken.isoformat()))
    print("%d headwords, %d other spellings and forms" % (len(order), len(names)))
    for name in sorted(os.listdir(folder)):
        print("%s: %.1f MB" % (name, os.path.getsize(os.path.join(folder, name)) / 1048576))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
