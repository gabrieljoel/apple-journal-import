#!/bin/zsh
# Import one batch safely: quit Journal, back up the store, insert and enrich, reopen Journal,
# and wait until Journal has uploaded every entry to iCloud.
# Usage: ./run-batch.sh batch.json [--tz Europe/Madrid]
set -euo pipefail
BATCH=$1; shift
LIB="$HOME/Library/Group Containers/group.com.apple.moments/Library"
DB="$LIB/moments.sqlite"
HERE=${0:A:h}
WAIT_SECONDS=300  # how long to wait for Journal to upload a batch
POLL_SECONDS=5

osascript -e 'quit app "Journal"' >/dev/null 2>&1 || true
for i in {1..20}; do pgrep -qf "Journal.app/Contents/MacOS/Journal" || break; sleep 1; done
pgrep -qf "Journal.app/Contents/MacOS/Journal" && { echo "Journal is still running; quit it first."; exit 1; }

BACKUP="$HERE/backups/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP"
cp "$DB"* "$BACKUP/"
echo "store backed up to $BACKUP"

"$HERE/bin/journal-insert" "$BATCH" "$@"
"$HERE/bin/journal-enrich" "$BATCH"

open -g -a Journal
PENDING="?"
for i in {1..$((WAIT_SECONDS / POLL_SECONDS))}; do
  sleep $POLL_SECONDS
  PENDING=$(sqlite3 -readonly "file:$DB?mode=ro" \
    "select count(*) from ZJOURNALENTRYMO where ZISDRAFT = 0 and ZISUPLOADEDTOCLOUD = 0" 2>/dev/null || echo "?")
  [[ $PENDING == 0 ]] && break
done
echo "waiting for upload: $PENDING entries"
