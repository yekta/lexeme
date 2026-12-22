#!/bin/sh
# One fixed speed check, to run before and after a change: opening a book, page turns, look-ups, back to
# Home, the Library, waking, and the most memory KOReader took. About 5 minutes; hands off the Kindle.
#   sh scripts/speed-check.sh "<a finished book's file name>" > before.txt
#   sh scripts/speed-check.sh compare before.txt after.txt
# It only runs in dev mode (scripts/dev-mode.sh on), with KOReader up and Amazon's framework not, and
# only on a book marked as read: the pages it turns must not be anyone's place in a book.
# KINDLE_HOST is an ssh host, `kindle` by default.
set -e
HOST="${KINDLE_HOST:-kindle}"
SCRIPTS=$(dirname "$0")

if [ "$1" = compare ]; then
  [ -f "$2" ] && [ -f "$3" ] || { echo "usage: speed-check.sh compare <before> <after>" >&2; exit 1; }
  awk -F '\t' 'NR == FNR { before[$1] = $2; next }
    $2 ~ /^[0-9]+$/ && before[$1] > 0 {
      printf "%-16s %7d %7d  %+.0f%%\n", $1, before[$1], $2, 100 * ($2 / before[$1] - 1) }' "$2" "$3"
  exit
fi
[ -n "$1" ] || { echo "usage: speed-check.sh \"<a finished book's file name>\"" >&2; exit 1; }

# The name goes over as it is, on standard input: it can hold quotes.
BOOK=$(printf '%s\n' "$1" | ssh "$HOST" 'read -r name
stop() { echo "$1" >&2; exit 1; }
pidof reader.lua >/dev/null || stop "KOReader is not running."
pidof cvm KPPMainApp >/dev/null && stop "The Amazon framework is running."
[ -s /mnt/us/lexeme-dev/snapshot/data.tar ] || stop "Dev mode is off: run scripts/dev-mode.sh on first."
[ ! -e /mnt/us/lexeme-dev/speed-check.job ] || stop "A speed check is waiting already."
book=$(find /mnt/us/documents -type f | grep -F "/$name" | while read -r path; do
  [ "${path##*/}" = "$name" ] && echo "$path"; done)
[ -n "$book" ] || stop "No such book: $name"
[ "$(echo "$book" | wc -l)" -eq 1 ] || stop "More than one book is called $name."
grep -qF "[\"status\"] = \"complete\"" "/mnt/us/koreader/docsettings${book%.*}.sdr/metadata.${book##*.}.lua" 2>/dev/null ||
  stop "That book is not marked as read: use a finished one."
echo "$book"')
[ -n "$BOOK" ] || exit 1

ssh "$HOST" 'mkdir -p /mnt/us/koreader/patches && cat > /mnt/us/koreader/patches/2-lexeme-speed-check.lua' < "$SCRIPTS/speed_check.lua"
printf '%s' "$BOOK" | ssh "$HOST" 'cd /mnt/us/lexeme-dev && rm -f speed-check.txt &&
  { printf "return [==["; cat; printf "]==]"; } > speed-check.job
before=$(pidof reader.lua)
touch restart-request
for _ in $(seq 1 60); do
  sleep 1
  now=$(pidof reader.lua)
  [ -n "$now" ] && [ "$now" != "$before" ] && exit 0
done
rm -f restart-request speed-check.job /mnt/us/koreader/patches/2-lexeme-speed-check.lua
echo "KOReader did not restart." >&2
exit 1'
echo "Running on the Kindle: about 5 minutes. Do not touch it." >&2
ssh "$HOST" 'cd /mnt/us/lexeme-dev
for _ in $(seq 1 300); do
  grep -qE "^(DONE|STOPPED)" speed-check.txt 2>/dev/null && break
  sleep 3
done
cat speed-check.txt
# The check measures from inside KOReader: it starts once more without it.
rm -f speed-check.job /mnt/us/koreader/patches/2-lexeme-speed-check.lua
touch restart-request
grep -q "^DONE" speed-check.txt'
