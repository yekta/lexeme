-- Installing on a Kindle played by a folder, `ssh` running its commands there: run with
-- `lua spec/deploy_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

local function output(command)
    local pipe = io.popen(command)
    local text = pipe:read("*a")
    pipe:close()
    return (text:gsub("%s+$", ""))
end
local function write(path, text)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

local root = output("mktemp -d")
assert(root:match("^/.*/"))
local app, bin, kindle = root .. "/app", root .. "/bin", root .. "/kindle"
local plugins, libs = kindle .. "/koreader/plugins", kindle .. "/koreader/libs"
for _, dir in ipairs{ plugins, libs, bin, app .. "/scripts", app .. "/patches", app .. "/lexeme.koplugin/lexeme" } do
    os.execute("mkdir -p " .. dir)
end
os.execute("cp scripts/deploy.sh " .. app .. "/scripts/")
write(app .. "/patches/one.patch", "patch")
write(kindle .. "/koreader/git-rev", "v1\n")

-- The connection drops after $CUT bytes of the plugin, $CUT_ENGINE of an engine library.
write(bin .. "/ssh", (([[#!/bin/sh
shift
command=$(printf '%s' "$*" | sed 's#/mnt/us#KINDLE#g')
case "$command" in
  "sh -s"*) script=$(sed 's#/mnt/us#KINDLE#g'); exec sh -c "$script" sh ${command#sh -s} ;;
  tar*) [ -z "$CUT" ] || { head -c "$CUT" | sh -c "$command"; exit $?; } ;;
  *"cat > "*) [ -z "$CUT_ENGINE" ] || { head -c "$CUT_ENGINE" | sh -c "$command"; exit $?; } ;;
esac
exec sh -c "$command"
]]):gsub("KINDLE", kindle)))
write(kindle .. "/koreader/luajit", "#!/bin/sh\nexec lua \"$@\"\n")
write(bin .. "/pidof", "#!/bin/sh\n[ -f " .. kindle .. "/lexeme-dev/restart-request ] && echo 2 || echo 1\n")
write(bin .. "/sleep", "#!/bin/sh\n")
os.execute(string.format("chmod +x %s/* %s/koreader/luajit", bin, kindle))

local function plugin(version, part)
    write(app .. "/lexeme.koplugin/main.lua", "return '" .. version .. "'\n")
    write(app .. "/lexeme.koplugin/lexeme/part.lua", part or "return {}\n" .. ("-- more\n"):rep(5000))
end
local function deploy(env)
    return output(string.format("%s PATH=%s:$PATH sh %s/scripts/deploy.sh >%s/log 2>&1; echo $?",
        env or "", bin, app, root)) == "0"
end
local function installed(name)
    local file = io.open(plugins .. "/" .. name .. "/main.lua")
    if not file then return "none" end
    local text = file:read("*a")
    file:close()
    return text:match("'(.-)'")
end
local function folders() return output("ls " .. plugins .. " | tr '\\n' ' '") end

plugin("one")
S.check("the first install works", true, deploy())
S.check("and is the only one there", "lexeme.koplugin", folders())
plugin("two")
S.check("the next works", true, deploy())
S.check("the new one is in place", "two", installed("lexeme.koplugin"))
S.check("the one before is kept", "one", installed("lexeme.old"))
S.check("under a name KOReader doesn't load", "lexeme.koplugin lexeme.old", folders())

plugin("three")
for _, bytes in ipairs{ 0, 700, 20000 } do
    S.check("cut off after " .. bytes .. " bytes it fails", false, deploy("CUT=" .. bytes))
    S.check("and the plugin in use stays", "two", installed("lexeme.koplugin"))
    S.check("so does the one before", "one", installed("lexeme.old"))
end
plugin("four", "return {\n")
S.check("one that doesn't compile fails", false, deploy())
S.check("and the plugin in use stays", "two", installed("lexeme.koplugin"))
S.check("with nothing left behind", "lexeme.koplugin lexeme.old", folders())

-- The engine, built for the Kindle's KOReader.
plugin("five")
os.execute(string.format("mkdir -p %s/build/v1/libs && cat %s/patches/*.patch | cksum > %s/build/v1/patches.sum",
    app, app, app))
for _, lib in ipairs{ "libkoreader-cre.so", "libwrap-mupdf.so", "libharfbuzz.so.0" } do
    write(app .. "/build/v1/libs/" .. lib, ("new engine"):rep(500))
    write(libs .. "/" .. lib, "old engine")
end
local function engineSize() return output("wc -c < " .. libs .. "/libkoreader-cre.so | tr -d ' '") end
S.check("cut off in the engine it fails", false, deploy("CUT_ENGINE=1000"))
S.check("and the engine in use stays", "10", engineSize())
-- This Mac or PC has no Kindle FreeType to copy, so the install stops right after the engine.
deploy()
S.check("whole, it's installed", "5000", engineSize())

os.execute("rm -rf '" .. root .. "'")
S.done()
