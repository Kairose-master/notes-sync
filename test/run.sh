#!/bin/bash
# All tests. Works only inside test/.tmp and never contacts Notes or launchd.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$ROOT/test/.tmp"
rm -rf "$TMP"; mkdir -p "$TMP/home"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" NOTES_SYNC_DIR="$TMP/sync dir" NOTES_SYNC_GATEWAY="$ROOT/test/fake-gateway.js"
export FAKE_NOTES="$TMP/notes.json" FAKE_LOG="$TMP/fetched"
NS="$ROOT/bin/notes-sync"
fails=0; passes=0
check() { local name="$1"; shift; if "$@"; then passes=$((passes+1)); else fails=$((fails+1)); echo "FAIL $name"; fi; }
code() { local want="$1"; shift; "$@" >> "$TMP/out" 2>&1; local got=$?; [ "$got" = "$want" ] || { echo "exit $got, wanted $want"; tail -3 "$TMP/out"; return 1; }; }
files() { find "$NOTES_SYNC_DIR/notes" -type f | wc -l | tr -d ' '; }
is() { [ "$1" = "$2" ] || { echo "got '$1', wanted '$2'"; return 1; }; }
# db <javascript that edits d>
db() { /usr/bin/osascript -l JavaScript -e 'ObjC.import("Foundation"); function run(a){const r=$.NSString.stringWithContentsOfFileEncodingError($(a[0]),4,null); const d=r.isNil()?{notes:[]}:JSON.parse(r.js); (new Function("d",a[1]))(d); $(JSON.stringify(d)).writeToFileAtomicallyEncodingError($(a[0]),true,4,null);}' "$FAKE_NOTES" "$1" >/dev/null; }
old() { touch -t 202001010000 "$@"; }
IN="$NOTES_SYNC_DIR/inbox"

LONG="$(printf '한%.0s' $(seq 100) | shasum | cut -c1-40)"
check "unit tests" /usr/bin/osascript -l JavaScript "$ROOT/test/unit.js" "$ROOT" "$LONG"

db 'const L="가".repeat(120); d.notes=[
 {id:"n1",name:"SECRET 하나",folder:"iCloud/메모/하위",modified:1000,body:"<div>one</div>"},
 {id:"n2",name:L,folder:"iCloud/메모",modified:1000,body:"<div>two</div>"},
 {id:"n3",name:"SECRET lock",folder:"iCloud/메모",modified:1000,locked:true,body:"no"},
 {id:"n4",name:"trash",folder:"iCloud/최근 삭제된 항목",modified:1000,body:"no"},
 {id:"n5",name:"pdf",folder:"iCloud/메모",modified:1000,body:"<div>five</div>",files:["a.pdf"]}]'
check "first export" code 0 "$NS" export
check "three files" is "$(files)" 3
H1="$(printf n1 | shasum | cut -c1-8)"
F1="$NOTES_SYNC_DIR/notes/iCloud/메모/하위/SECRET 하나-$H1.md"
check "nested Korean path" test -f "$F1"
check "attachment placeholder" grep -rqF '[attachment: a.pdf]' "$NOTES_SYNC_DIR/notes"

: > "$FAKE_LOG"; old "$F1"; before="$(stat -f '%m %i' "$F1")"
check "second export" code 0 "$NS" export
check "no bodies fetched" is "$(cat "$FAKE_LOG")" ""
check "file untouched" is "$(stat -f '%m %i' "$F1")" "$before"

db 'd.notes[1].modified=2000; d.notes[1].body="<div>changed</div>"'
check "changed export" code 0 "$NS" export
check "only changed body fetched" is "$(cat "$FAKE_LOG")" n2

db 'd.notes[0].folder="iCloud/Other"; d.notes[0].name="renamed"'
check "move" code 0 "$NS" export
check "new path" test -f "$NOTES_SYNC_DIR/notes/iCloud/Other/renamed-$H1.md"
check "old folder removed" test ! -e "$NOTES_SYNC_DIR/notes/iCloud/메모/하위"
db 'd.notes[0].folder="iCloud/OTHER"; d.notes[0].name="Renamed"; d.notes[0].modified=3000'
check "case-only rename" code 0 "$NS" export
check "file survives case-only rename" is "$(files)" 3

echo '{broken' > "$NOTES_SYNC_DIR/.state/state.json"
db 'd.saved=d.notes.splice(1,1)'
check "damaged state" code 0 "$NS" export
check "deleted note cleaned up after state loss" is "$(files)" 2
db 'd.notes.push(d.saved[0])'; "$NS" export >/dev/null

db 'd.keep=d.notes; d.notes=[]'
check "zero notes aborts" code 2 "$NS" export
db 'd.error=-1743'
check "permission error" code 3 "$NS" run
check "error number logged" grep -q -- '-1743' "$TMP/out"
check "nothing deleted" is "$(files)" 3
db 'd.notes=d.keep; delete d.error; d.hang=true'
check "timeout" code 124 env NOTES_SYNC_TIMEOUT=2 "$NS" run
check "lock released after timeout" test ! -e "$NOTES_SYNC_DIR/.state/lock"
db 'delete d.hang; d.notes.find(n=>n.id=="n2").locked=true; d.notes.find(n=>n.id=="n1").folder="iCloud/최근 삭제된 항목"'
check "lock and trash" code 0 "$NS" export
check "locked and trashed files removed" is "$(files)" 1

db 'for(let i=0;i<30;i++) d.notes.push({id:"m"+i,name:"m",folder:"iCloud/M",modified:1000,body:"x"})'
"$NS" export >/dev/null
db 'd.many=d.notes.filter(n=>n.id[0]=="m"); d.notes=d.notes.filter(n=>n.id[0]!="m")'
check "mass delete refused" code 2 "$NS" export
check "mass delete kept files" is "$(files)" 31
check "mass delete allowed" code 0 env NOTES_SYNC_ALLOW_MASS_DELETE=1 "$NS" export
check "mass delete done" is "$(files)" 1
db 'd.notes=d.notes.filter(n=>n.id=="n5").concat({id:"n1",name:"one",folder:"iCloud/A",modified:5000,body:"<div>one</div>"})'
"$NS" export >/dev/null

printf '# SECRET 새 메모\n본문 <b>\n' > "$IN/새 메모.md"
printf 'by hash' > "$IN/x-$H1.md"
printf -- '---\nnote_id: "n1"\n---\nby header' > "$IN/y.txt"
printf 'has pdf' > "$IN/z-$(printf n5 | shasum | cut -c1-8).md"
printf 'hidden' > "$IN/.syncthing.a.md.tmp"; : > "$IN/empty.md"; ln -s "$FAKE_NOTES" "$IN/link.txt"
old "$IN"/*.md "$IN/y.txt" "$IN/.syncthing.a.md.tmp"
printf 'fresh' > "$IN/fresh.md"
check "import" code 0 "$NS" import
check "imported counts" grep -q 'created=2 appended=2 waiting=2 errors=0' "$TMP/out"
check "note created with escaped body" grep -qF '본문 &lt;b&gt;' "$FAKE_NOTES"
check "created in Android folder" grep -qF 'iCloud/Android에서' "$FAKE_NOTES"
check "appended" grep -qF '<div>one</div><div>by hash</div><div>by header</div>' "$FAKE_NOTES"
check "note with attachment untouched" grep -qF '"body":"<div>five</div>"' "$FAKE_NOTES"
check "four in .done" is "$(ls "$IN/.done" | wc -l | tr -d ' ')" 4
check "four left in inbox" is "$(ls -A "$IN" | grep -vc '^.done$')" 4

rm "$IN/fresh.md"; printf 'once' > "$IN/once.md"; old "$IN/once.md"; chmod 500 "$IN/.done"
check "failed move reported" code 1 "$NS" import
chmod 700 "$IN/.done"
check "retry" code 0 "$NS" import
check "imported exactly once" is "$(grep -o '>once<' "$FAKE_NOTES" | wc -l | tr -d ' ')" 1
printf '\377\376bad' > "$IN/SECRET.txt"; old "$IN/SECRET.txt"
check "bad encoding fails" code 1 "$NS" import
check "bad file kept" test -f "$IN/SECRET.txt"

mkdir "$NOTES_SYNC_DIR/.state/lock"; echo 99999999 > "$NOTES_SYNC_DIR/.state/lock/pid"
check "stale lock" code 0 "$NS" export
mkdir "$NOTES_SYNC_DIR/.state/lock"; bash -c 'sleep 30; :' notes-sync 2>/dev/null & P=$!
echo $P > "$NOTES_SYNC_DIR/.state/lock/pid"
check "active lock, manual" code 75 "$NS" export
check "active lock, run" code 0 "$NS" run
pkill -P $P; kill $P 2>/dev/null; wait $P 2>/dev/null; rm -rf "$NOTES_SYNC_DIR/.state/lock"

# ---------- iCloud Drive (a fake folder) ----------
check "no iCloud Drive, no iCloud output" bash -c '! grep -q "icloud m" "$1"' _ "$TMP/out"
mkdir -p "$TMP/Cloud Docs"; export NOTES_SYNC_ICLOUD_DIR="$TMP/Cloud Docs/NotesSync"; IC="$NOTES_SYNC_ICLOUD_DIR"
rm -f "$IN/SECRET.txt" "$IN/link.txt" "$IN/empty.md"
last() { "$NS" "$@" > "$TMP/last" 2>&1; local got=$?; cat "$TMP/last" >> "$TMP/out"; return $got; }
said() { grep -qF -- "$1" "$TMP/last" || { cat "$TMP/last"; return 1; }; }
same() { diff -r "$NOTES_SYNC_DIR/notes" "$IC/notes"; }
db 'd.notes.push({id:"c1",name:"SECRET 구름",folder:"iCloud/구름/하위",modified:1000,body:"<div>cloud</div>"})'
check "mirror" last export
check "mirror equals source" same
check "only notes and inbox" is "$(ls -A "$IC" | tr '\n' ' ')" "inbox notes "
C1="$IC/notes/iCloud/구름/하위/SECRET 구름-$(printf c1 | shasum | cut -c1-8).md"
before="$(stat -f '%m %i %c' "$C1")"
check "mirror again" last export
check "nothing copied again" said 'copied=0 '
check "mirrored file untouched" is "$(stat -f '%m %i %c' "$C1")" "$before"
db 'const n=d.notes.find(n=>n.id=="c1"); n.modified=2000; n.body="<div>cloud changed</div>"'
check "mirror change" last export
check "one copied" said 'copied=1 '
check "changed file equals source" same
printf 'edited on the phone' > "$C1"; printf 'stray' > "$IC/notes/stray.md"; touch "$IC/notes/.DS_Store"
ln -s "$NOTES_SYNC_DIR/notes" "$IC/notes/link"
check "mirror repairs" last export
rm -f "$IC/notes/.DS_Store"
# The edited text is kept beside the note, and the stray file in the archive.
check "repair counts" said 'copied=1 unchanged=5 removed=1 waiting=0 errors=0 conflicts=1 archived=1'
CC="$(find "$IC/notes" -name '*.sync-conflict-*-icloud.md')"
check "iCloud edit kept" is "$(cat "$CC")" 'edited on the phone'
check "stray file archived" is "$(cat "$IC/.conflicts-resolved"/*/stray.md)" stray
rm -r "$CC" "$IC/.conflicts-resolved"
check "repaired" same
check "link target untouched" test -n "$(ls "$NOTES_SYNC_DIR/notes")"
rm "$C1"; EV="$(dirname "$C1")/.$(basename "$C1").icloud"; printf 'bplist' > "$EV"
check "evicted file waits" last export
check "evicted counted" said 'waiting=1 errors=0'
check "evicted file not replaced" test ! -e "$C1"
db 'd.notes=d.notes.filter(n=>n.id!="c1")'
check "mirror delete" last export
check "deleted folders are gone" test ! -e "$IC/notes/iCloud/구름"
check "equal after delete" same

printf 'twin' > "$IN/twin.md"; printf 'twin' > "$IC/inbox/twin.md"
printf 'cloud append' > "$IC/inbox/20260101-SECRET-$H1.md"; printf 'bplist' > "$IC/inbox/.later.md.icloud"
printf 'hidden' > "$IC/inbox/.hidden.md"
old "$IN/twin.md" "$IC/inbox/"*.md "$IC/inbox/.later.md.icloud"
printf 'fresh' > "$IC/inbox/fresh.md"
check "import both" last run
check "cloud counts" said 'icloud import: created=1 appended=1 waiting=2 errors=0'
check "same name in both inboxes" is "$(grep -o '>twin<' "$FAKE_NOTES" | wc -l | tr -d ' ')" 2
check "cloud text appended" grep -qF '<div>cloud append</div>' "$FAKE_NOTES"
check "placeholder never imported" bash -c '! grep -q bplist "$1"' _ "$FAKE_NOTES"
check "placeholder kept" test -f "$IC/inbox/.later.md.icloud"
check "two in cloud .done" is "$(ls "$IC/inbox/.done" | wc -l | tr -d ' ')" 2
rm "$IC/inbox/fresh.md"
printf 'cloudonce' > "$IC/inbox/c.md"; old "$IC/inbox/c.md"; chmod 500 "$IC/inbox/.done"
check "failed cloud move" code 1 "$NS" import
chmod 700 "$IC/inbox/.done"
check "cloud retry" code 0 "$NS" import
check "cloud file imported once" is "$(grep -o '>cloudonce<' "$FAKE_NOTES" | wc -l | tr -d ' ')" 1
"$NS" status > "$TMP/last"
check "status shows iCloud" said 'icloud folder: on'
check "status shows mirrored files" said "icloud mirrored files: $(find "$IC/notes" -type f | wc -l | tr -d ' ')"
check "status shows pending" said 'icloud inbox pending: 1'

db 'd.notes.push({id:"c2",name:"later",folder:"iCloud/A",modified:1000,body:"<div>later</div>"})'
printf 'despite' > "$IN/despite.md"; old "$IN/despite.md"; chmod 500 "$IC/notes/iCloud/A"
check "broken mirror reported" code 1 "$NS" run
chmod 700 "$IC/notes/iCloud/A"
check "export survives a broken mirror" test -f "$NOTES_SYNC_DIR/notes/iCloud/A/later-$(printf c2 | shasum | cut -c1-8).md"
check "import survives a broken mirror" grep -qF '>despite<' "$FAKE_NOTES"
"$NS" export >> "$TMP/out" 2>&1; n="$(files)"
check "overlapping folders refused" code 1 env NOTES_SYNC_ICLOUD_DIR="$NOTES_SYNC_DIR/notes" "$NS" export
check "relative folder refused" code 1 env NOTES_SYNC_ICLOUD_DIR="./x" "$NS" export
check "same folder refused" code 1 env NOTES_SYNC_ICLOUD_DIR="$NOTES_SYNC_DIR" "$NS" export
check "source intact" is "$(files)" "$n"
for v in off ""; do
  NOTES_SYNC_ICLOUD_DIR="$v" last export
  check "disabled with '$v'" bash -c '! grep -q icloud "$1"' _ "$TMP/last"
done
NOTES_SYNC_ICLOUD_DIR="$TMP/none/NotesSync" last export
check "missing iCloud Drive skipped" bash -c '! grep -q icloud "$1" && [ ! -e "$2" ]' _ "$TMP/last" "$TMP/none"
(
  unset NOTES_SYNC_ICLOUD_DIR
  mkdir -p "$HOME/Library/Mobile Documents/com~apple~CloudDocs"
  "$NS" export
) >> "$TMP/out" 2>&1
check "default folder" test -d "$HOME/Library/Mobile Documents/com~apple~CloudDocs/NotesSync/notes/iCloud"

# ---------- conflicts ----------
N="$NOTES_SYNC_DIR/notes"; AR="$NOTES_SYNC_DIR/.conflicts-resolved"; rm -rf "$IC" "$NOTES_SYNC_DIR/.state/icloud.json"
rm -f "$IN"/*.md "$IN"/*.txt
db 'd.notes=["k1","k2","k3","k4"].map(id=>({id,name:"SECRET "+id,folder:"iCloud/"+id,modified:1000,body:"<div>"+id+" body</div>"}))'
check "conflict setup" last export
code8() { printf "$1" | shasum | cut -c1-8; }
S=".sync-conflict-20260101-101010-ABCDEFG.md"
K1="iCloud/k1/SECRET k1-$(code8 k1)"; K2="iCloud/k2/SECRET k2-$(code8 k2)"; K3="iCloud/k3/SECRET k3-$(code8 k3)"; K4="iCloud/k4/SECRET k4-$(code8 k4)"

# Inbox: a new note for each conflict copy, never an addition.
printf '회의 메모\nfirst' > "$IN/m.md"; printf '회의 메모\nsecond' > "$IN/m$S"
printf 'added' > "$IN/a-$(code8 k1).md"; printf 'other addition' > "$IN/a-$(code8 k1)$S"
{ cat "$N/$K1.md"; echo 'edited copy'; } > "$IC/inbox/b-$(code8 k1)$S"
old "$IN"/*.md "$IC/inbox/"*.md
check "import conflicts" last import
check "local conflict counts" said ' import: created=3 appended=1 waiting=0 errors=0 conflicts=2'
check "cloud conflict counts" said 'icloud import: created=1 appended=0 waiting=0 errors=0 conflicts=1'
check "conflict copy marked" grep -qF '<h1>회의 메모 (충돌 사본)</h1></div>\n<div>second' "$FAKE_NOTES"
check "normal copy not marked" grep -qF '<h1>회의 메모</h1></div>\n<div>first' "$FAKE_NOTES"
check "hashed conflict is a new note" grep -qF '<h1>other addition (충돌 사본)</h1>' "$FAKE_NOTES"
check "header conflict is a new note" grep -qF '<div>edited copy</div>' "$FAKE_NOTES"
check "target got only the addition" grep -qF '"body":"<div>k1 body</div><div>added</div>"' "$FAKE_NOTES"
check "no conflicts left in inbox" is "$(ls "$IN" "$IC/inbox" | grep -c sync-conflict)" 0

# notes/: pruning and state recovery leave conflict copies alone, and they are mirrored.
printf 'alt1' > "$N/$K1$S"; printf 'alt2' > "$N/$K2$S"; printf 'alt3' > "$N/$K3$S"
check "mirror conflict copies" last export
check "conflict copies mirrored" same
check "again" last export
check "conflict copies stable" said 'copied=0 '
"$NS" status > "$TMP/last"
check "status counts conflicts" said 'conflicts in notes: 3'
check "status counts iCloud conflicts" said 'icloud conflicts in notes: 3'
db 'd.notes=d.notes.filter(n=>n.id!="k1"); d.notes.find(n=>n.id=="k3").name="SECRET moved"; d.notes.find(n=>n.id=="k3").folder="iCloud/new"'
check "delete and move notes" last export
check "note deleted" test ! -e "$N/$K1.md"
check "conflict of a deleted note kept" is "$(cat "$N/$K1$S")$(cat "$IC/notes/$K1$S")" alt1alt1
check "conflict of a moved note kept" is "$(cat "$N/$K3$S")$(cat "$IC/notes/$K3$S")" alt3alt3
echo broken > "$NOTES_SYNC_DIR/.state/state.json"
check "state loss" last export
check "conflicts survive state loss" is "$(find "$N" -name '*sync-conflict*' | wc -l | tr -d ' ')" 3

# Resolved in the iPhone app: the source follows. Merely missing: copied again.
mkdir -p "$IC/.conflicts-resolved/1"; mv "$IC/notes/$K1$S" "$IC/.conflicts-resolved/1/"; rm "$IC/notes/$K2$S"
check "resolved in iCloud" last export
check "resolved source archived" is "$(cat "$AR"/*/"$(basename "$K1$S")")" alt1
check "resolved copy not mirrored again" test ! -e "$IC/notes/$K1$S"
check "missing copy mirrored again" is "$(cat "$IC/notes/$K2$S")" alt2
# Resolved on Android: the iCloud copy is archived, not deleted.
mkdir -p "$AR/2"; mv "$N/$K3$S" "$AR/2/"
check "resolved on Android" last export
check "iCloud copy archived" is "$(cat "$IC/.conflicts-resolved"/*/"$(basename "$K3$S")")" alt3
# Resolved nowhere, and changed in iCloud after its source went: the only copy stays.
printf 'alt2 edited' > "$IC/notes/$K2$S"; mv "$N/$K2$S" "$AR/2/"
check "edited conflict copy" last export
check "edited conflict copy again" last export
check "edited conflict copy kept" is "$(cat "$IC/notes/$K2$S")" 'alt2 edited'

# A note changed on both sides: both texts survive.
printf 'phone text' > "$IC/notes/$K4.md"
db 'const n=d.notes.find(n=>n.id=="k4"); n.modified=2000; n.body="<div>mac text</div>"'
check "changed on both sides" last export
check "one conflict" said 'conflicts=1'
check "mac text in place" grep -q 'mac text' "$IC/notes/$K4.md"
check "phone text beside it" is "$(cat "$IC/notes/$K4".sync-conflict-*-icloud.md)" 'phone text'
check "mirror after conflict" last export
check "no second conflict" said 'copied=0 '
check "still one conflict copy" is "$(ls "$IC/notes/iCloud/k4" | grep -c sync-conflict)" 1
# Same size and an old date, so only the hash shows the edit.
E="$IC/notes/$K4.md"; tr m M < "$E" > "$TMP/e"; cp "$TMP/e" "$E"; old "$E"
db 'd.notes.find(n=>n.id=="k4").modified=3000; d.notes.find(n=>n.id=="k4").body="<div>newer</div>"'
sleep 1
check "same-size edit" last export
check "same-size edit kept" is "$(grep -l 'Mac text' "$IC/notes/iCloud/k4/"*sync-conflict* | wc -l | tr -d ' ')" 1
# Changed in iCloud, deleted in Notes.
printf 'last words' > "$E"
db 'd.notes=d.notes.filter(n=>n.id!="k4")'
check "deleted after an iCloud edit" last export
check "source is gone" test ! -e "$N/$K4.md"
check "edited text kept" grep -q 'last words' "$IC/notes/iCloud/k4/"*sync-conflict*
# State from v0.1.0 has no hashes: an equal copy is adopted without a conflict.
printf '{"at":"x","count":{"copied":0,"unchanged":0,"waiting":0,"errors":0}}' > "$NOTES_SYNC_DIR/.state/icloud.json"
check "old state" last export
check "old state adopts copies" said 'copied=0 '
check "old state makes no conflicts" said 'errors=0 conflicts=0 archived=0'
"$NS" status > "$TMP/last"
check "status counts archive" said 'icloud conflicts archived: 2'

check "status" code 0 "$NS" status
check "no titles in any output" bash -c '! grep -q SECRET "$1"' _ "$TMP/out"

export NOTES_SYNC_DIR="$TMP/home/A & B"
mkdir -p "$NOTES_SYNC_DIR/notes"; echo keep > "$NOTES_SYNC_DIR/notes/keep.md"
check "install" code 0 bash "$ROOT/install.sh" --no-load
check "install again" code 0 bash "$ROOT/install.sh" --no-load
PL="$HOME/Library/LaunchAgents/com.kairose.notes-sync.plist"
check "plist path" is "$(plutil -extract EnvironmentVariables.NOTES_SYNC_DIR raw "$PL")" "$NOTES_SYNC_DIR"
check "plist iCloud path" is "$(plutil -extract EnvironmentVariables.NOTES_SYNC_ICLOUD_DIR raw "$PL")" "$NOTES_SYNC_ICLOUD_DIR"
check "no placeholders left" bash -c '! grep -q __ "$1"' _ "$PL"
check "existing notes kept" test -f "$NOTES_SYNC_DIR/notes/keep.md"
check "installed copy runs" code 0 "$HOME/.local/share/notes-sync/bin/notes-sync" status

echo "integration: $passes passed, $fails failed"
[ "$fails" = 0 ]
