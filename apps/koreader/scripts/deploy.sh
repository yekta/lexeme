#!/bin/sh
# Copies the plugin to the Kindle over SSH and restarts KOReader.
# KINDLE_HOST is an ssh host, `kindle` by default.
set -e
HOST="${KINDLE_HOST:-kindle}"
PLUGINS=/mnt/us/koreader/plugins
cd "$(dirname "$0")/.."

# The plugin arrives beside the one in use, under a name KOReader doesn't load, and takes its place
# only once all of it is there and compiles. The one it replaces stays as plugins/lexeme.old.
BYTES=$(find lexeme.koplugin -type f | xargs cat | wc -c | tr -d ' ')
ssh "$HOST" "rm -rf $PLUGINS/lexeme.new && mkdir $PLUGINS/lexeme.new"
tar -C lexeme.koplugin -cf - . | ssh "$HOST" "tar -C $PLUGINS/lexeme.new -xf -"
ssh "$HOST" "sh -s $BYTES" <<'EOF'
cd /mnt/us/koreader/plugins || exit 1
stop() { rm -rf lexeme.new; echo "$1 The Kindle keeps the plugin it has." >&2; exit 1; }
[ "$(find lexeme.new -type f | xargs cat | wc -c | tr -d ' ')" = "$1" ] || stop "The plugin didn't arrive whole."
for f in $(find lexeme.new -name "*.lua"); do
  /mnt/us/koreader/luajit -e "assert(loadfile('$f'))" || stop "The plugin doesn't compile."
done
sync
# Between the two renames the Kindle has no plugin: a dropped connection mustn't stop them there.
trap '' HUP PIPE
rm -rf lexeme.old
[ ! -d lexeme.koplugin ] || mv lexeme.koplugin lexeme.old || stop "The old plugin couldn't be moved."
mv lexeme.new lexeme.koplugin || { mv lexeme.old lexeme.koplugin; stop "The new plugin couldn't be moved."; }
sync
EOF

# Amazon's reader draws text with the Kindle's own FreeType, which renders through Monotype's
# iType; KOReader uses it too. crengine and MuPDF need patches/ (scripts/build-engine.sh) to work
# with iType, and HarfBuzz to load with a FreeType older than 2.11, so they are installed only when
# that build exists for this KOReader and was built from patches/ as they are now; an older build
# is left out, and the Kindle keeps the engine it has. HarfBuzz goes only to Kindles whose FreeType
# needs it.
VERSION=$(ssh "$HOST" cat /mnt/us/koreader/git-rev)
ENGINE="libkoreader-cre.so libwrap-mupdf.so"
ssh "$HOST" 'grep -q FT_Get_Transform /usr/lib/libfreetype.so.6' || ENGINE="$ENGINE libharfbuzz.so.0"
BUILT=yes
for lib in $ENGINE; do [ -f "build/$VERSION/libs/$lib" ] || BUILT=; done
CURRENT=yes
[ "$(cat "build/$VERSION/patches.sum" 2>/dev/null)" = "$(cat patches/*.patch | cksum)" ] || CURRENT=
if [ -n "$BUILT" ] && [ -z "$CURRENT" ]; then
  echo "The engine build for KOReader $VERSION is older than patches/; the Kindle keeps its engine." \
    "Run scripts/build-engine.sh." >&2
elif [ -n "$BUILT" ]; then
  for lib in $ENGINE; do
    # A dropped connection ends `cat` as the end of the file does, so the size is checked.
    BYTES=$(wc -c < "build/$VERSION/libs/$lib" | tr -d ' ')
    ssh "$HOST" "cd /mnt/us/koreader/libs && cat > $lib.new && [ \$(wc -c < $lib.new) -eq $BYTES ] && mv $lib.new $lib" \
      < "build/$VERSION/libs/$lib" || { echo "$lib didn't arrive whole. The Kindle keeps the one it has." >&2; exit 1; }
  done
  ssh "$HOST" 'cp /usr/lib/libfreetype.so.6 /mnt/us/koreader/libs/libfreetype.so.6.new && mv /mnt/us/koreader/libs/libfreetype.so.6.new /mnt/us/koreader/libs/libfreetype.so.6'
else
  echo "No engine build for KOReader $VERSION; text keeps KOReader's own FreeType. Run scripts/build-engine.sh." >&2
fi

ssh "$HOST" 'sh -s' <<'EOF'
# KOReader restarts itself (lexeme/devrestart.lua). Killing it from outside makes its launcher
# toggle the Kindle's own services, which has failed to read the frontlight and crashed the Kindle.
mkdir -p /mnt/us/lexeme-dev
before=$(pidof reader.lua)
touch /mnt/us/lexeme-dev/restart-request
for _ in $(seq 1 20); do
  sleep 1
  now=$(pidof reader.lua)
  [ -n "$now" ] && [ "$now" != "$before" ] && { echo "KOReader restarted."; exit 0; }
done
rm -f /mnt/us/lexeme-dev/restart-request
echo "KOReader didn't restart by itself: it only listens for deploys in dev mode (scripts/dev-mode.sh on)." >&2
EOF
