#!/bin/sh
# Opens KOReader again without Amazon's interface: relaunch.sh <pid of koreader.sh> <KOReader's folder>.
# Runs on its own while KOReader closes (lexeme/amazon_interface.lua). koreader.sh starts the Kindle's
# services again as it ends, and a launch while they're still coming up can take the Kindle down, so this
# waits until they have been up for SETTLE seconds. If they never are, the Kindle stays on Amazon's Home.
trap "" HUP TERM
LAUNCHER=$1
KO=$2
SETTLE=10

giveUp() {
  echo "Lexeme: not opening KOReader again: $1" >> "$KO/crash.log"
  exit 1
}

servicesUp() {
  status lab126_gui 2>/dev/null | grep -q "start/running" || return 1
  lipc-get-prop com.lab126.powerd battLevel 2>/dev/null | grep -q "^[0-9]"
}

left=60
while kill -0 "$LAUNCHER" 2>/dev/null; do
  [ "$left" -gt 0 ] || giveUp "it didn't close"
  left=$((left - 1))
  sleep 1
done

left=120
up=0
while [ "$up" -lt "$SETTLE" ]; do
  [ "$left" -gt 0 ] || giveUp "the Kindle's services didn't come up"
  if servicesUp; then up=$((up + 1)); else up=0; fi
  left=$((left - 1))
  sleep 1
done

# Opened by hand meanwhile.
if pidof reader.lua >/dev/null; then exit 0; fi
exec sh "$KO/koreader.sh" --framework_stop
