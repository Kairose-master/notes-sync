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

check "status" code 0 "$NS" status
check "no titles in any output" bash -c '! grep -q SECRET "$1"' _ "$TMP/out"

export NOTES_SYNC_DIR="$TMP/home/A & B"
mkdir -p "$NOTES_SYNC_DIR/notes"; echo keep > "$NOTES_SYNC_DIR/notes/keep.md"
check "install" code 0 bash "$ROOT/install.sh" --no-load
check "install again" code 0 bash "$ROOT/install.sh" --no-load
PL="$HOME/Library/LaunchAgents/com.kairose.notes-sync.plist"
check "plist path" is "$(plutil -extract EnvironmentVariables.NOTES_SYNC_DIR raw "$PL")" "$NOTES_SYNC_DIR"
check "no placeholders left" bash -c '! grep -q __ "$1"' _ "$PL"
check "existing notes kept" test -f "$NOTES_SYNC_DIR/notes/keep.md"
check "installed copy runs" code 0 "$HOME/.local/share/notes-sync/bin/notes-sync" status

echo "integration: $passes passed, $fails failed"
[ "$fails" = 0 ]
