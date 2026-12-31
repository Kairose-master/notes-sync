# notes-sync

[한국어](README.ko.md)

Exports Apple Notes on a Mac to Markdown files. [Syncthing](https://syncthing.net) then syncs them directly to an Android phone. Text files that you put in an inbox folder on the phone become Apple Notes.

```
Apple Notes --(every 60 s)--> ~/NotesSync/notes/  --Syncthing--> Android (read)
Apple Notes <--(every 60 s)-- ~/NotesSync/inbox/  <--Syncthing-- Android (write)
```

There is also an [Android app](#android-app), and an [iPhone and iPad app](#iphone-and-ipad-app) that uses iCloud Drive instead of Syncthing.

It needs only what macOS includes: `bash` and `osascript`.

## Why Syncthing

- **It works without Google.** Google services are blocked in mainland China. Syncthing needs no Google account or Play services.
- **It is peer to peer.** Devices connect directly, with encryption, and no cloud storage holds your notes (unless you use the optional [iCloud Drive folder](#icloud-drive-folder)). On the same Wi-Fi, no internet connection is needed.
- **It is quicker to use than iCloud on the web.** Notes are local files on the phone, so they open at once and work offline.

Away from the local network, Syncthing uses public discovery and relay servers, which can be slow or unreachable from some networks. If so, set the Mac's address by hand in Syncthing, for example over a VPN between your devices.

## Install on the Mac

1. Run the installer. You can run it again to update.

   ```
   bash install.sh
   ```

2. macOS asks for permission to control Notes. Choose **Allow**. If you missed the prompt, look in System Settings > Privacy & Security > Automation. Full Disk Access is not needed.
3. Install Syncthing, for example with `brew install syncthing` and `brew services start syncthing`, and open <http://127.0.0.1:8384>.
4. Add the folder `~/NotesSync`. Keep the type **Send & Receive**, because the inbox needs both directions.

The program is copied to `~/.local/share/notes-sync`, outside the synced folder, so other devices cannot change it.

## Set up Android

1. Install **Syncthing-Fork** from F-Droid or its GitHub releases. The project has changed maintainers before, so follow the link from its F-Droid page. If you are travelling to China, install it before you leave.
2. In Syncthing-Fork, add a device and scan or enter the Mac's device ID (on the Mac: Actions > Show ID). Accept the phone on the Mac.
3. On the Mac, share the `NotesSync` folder with the phone. Accept it on the phone.
4. Choose a folder in shared storage, such as `/storage/emulated/0/NotesSync`, so that [Markor](https://github.com/gsantner/markor) can open it.
5. Exclude Syncthing-Fork from battery optimization, so that it syncs in the background.

## Send text from the phone

Save a `.md`, `.markdown` or `.txt` file in `inbox/`.

- It becomes a new note in the Notes folder `Android에서`. The first line is the title.
- To **append** to an existing note, end the file name with that note's 8-character code, for example `anything-1a2b3c4d.md`, or keep the `note_id` header of an exported file. Write only the new text: the whole file is appended.
- Imported files move to `inbox/.done/`. Empty files, and files changed in the last 5 seconds, wait.

Markdown is imported as plain text.

## Android app

The app in `android/` browses, searches and shows the notes, and writes new text to `inbox/`. It works on the folder that Syncthing-Fork syncs, so set up [Syncthing](#set-up-android) first. It needs Android 8 or later, uses no Google services, and asks for no permissions, not even network access.

1. Build it with a JDK 17 or later and the Android SDK (API 35). Either open `android/` in Android Studio, which includes a JDK and offers to install the SDK, or run:

   ```
   cd android
   ./gradlew assembleDebug
   ```

   The first build downloads Gradle and libraries. If you are travelling to China, build and install the app before you leave.
2. Install `android/app/build/outputs/apk/debug/app-debug.apk`, for example with `adb install`, or copy it to the phone and open it.
3. On first launch, choose the `NotesSync` folder itself, not the `notes` folder inside it.

Sync conflict copies (`*.sync-conflict-*`) are listed separately under **Sync conflicts**, where you can [resolve them](#conflicts).

**Widget.** Hold an empty spot on the home screen, choose **Widgets**, and drag **Recent notes** from NotesSync. It lists the latest notes; tap one to open it, or **+** to write a new one. It is refreshed whenever the app loads or saves notes, and about every 30 minutes. Android may delay this to save battery. Until a folder is chosen, the widget shows a hint that opens the app.

## iPhone and iPad app

iOS apps cannot read Apple Notes. The app in `ios/` works on a folder in iCloud Drive that the bridge keeps up to date. It is useful for notes that exist only on the Mac, or for plain-text copies. It needs iOS 17 and Xcode 16 or later.

1. Turn on iCloud Drive on the Mac and the device, with the same Apple Account, and run `bash install.sh` on the Mac. See [iCloud Drive folder](#icloud-drive-folder).
2. Open `ios/NotesSync.xcodeproj` in Xcode. Under Signing & Capabilities, select your team, and change the bundle identifier if Xcode says that it is taken.
3. Select your device and run. The first time, turn on Developer Mode on the device, and trust the certificate in Settings > General > VPN & Device Management if asked.
4. In the app, choose **iCloud Drive > NotesSync**.

A free Apple Account is enough, because the app uses the folder picker and no iCloud entitlement. Apps signed with a free account stop opening after 7 days; run the app from Xcode again to renew it.

Files that are not on the device yet are downloaded when the app sees them. Search covers a note's text once it is downloaded.

**Widget.** Hold an empty spot on the home screen, tap **Edit > Add Widget**, and choose **NotesSync**. The medium widget opens the note that you tap, or a new one. The small widget has a single tap target, which iOS does not let apps divide with links, so it always opens a new note. The widget shows the list from the last time the app loaded notes. While an editor is open in the app, a tap only brings the app to the front, so that no text is lost.

**App Group for the widget.** A widget cannot open the folder that you picked, so the app leaves a small list (titles, short previews, paths and dates of the 12 latest notes) in an App Group container on the device.

- On a real device, the App Group must be enabled for your signing team. In Xcode, select each of the targets **NotesSync** and **NotesSyncWidget**, and check the group under Signing & Capabilities > App Groups.
- The identifier is `group.com.kairose.notessync`. If it is taken, change the project build setting `APP_GROUP_ID`; both targets use it.
- If you change the app's bundle identifier, change the widget's too. It must start with the app's, for example `com.example.NotesSync.Widget`.
- If your team cannot use App Groups, clear the build setting **Code Signing Entitlements** of both targets. Everything else works, and the widget simply shows the hint to open the app.

## Search

Both apps search titles and text.

- Upper and lower case, spaces, and the way accents or Hangul are encoded make no difference: `회의메모` finds `회의 메모`. Because spaces are ignored, a short word can also match across two words.
- **Choseong:** initial consonants find Korean words. `ㅎㅇ` finds `회의`, and you can mix them with syllables, as in `장ㅂㄱ` for `장보기`.
- With several words, a note must contain all of them, in the title or the text.
- Matches are highlighted in the title and in an excerpt around the first match.
- While you search, use the folder button to search only one folder and its subfolders, or **All folders**.

## Conflicts

When two devices change the same file, Syncthing keeps the second version as `name.sync-conflict-<date>-<time>-<device>.md`. iCloud Drive can also keep several versions of one file. The apps find these in `notes/` and `inbox/`, and show their number on the first screen. The iPhone and iPad app also finds the versions that iCloud kept.

Open one to see both versions, their dates, the device and the differences line by line. The original is the file with the same name in the same folder, or, if the note was moved or renamed, the one with the same 8-character code. If there is none, only the copy is shown.

| Choice | New note in `Android에서` | Conflict copy |
| --- | --- | --- |
| Keep original | none | archived |
| Keep conflict version | its text, titled `<title> (병합)` | archived |
| Keep both | its text, titled `<title> (충돌 사본)` | archived |
| Save merged text | your text, titled `<title> (병합)` | archived |

- **Why a new note?** `notes/` is one-way, and the bridge can only add to a note, not replace its text. So the original in Apple Notes is never changed. If you no longer want it, delete it in Apple Notes yourself.
- **Merged text** starts with every line of both versions, so you only delete what you do not need.
- **Order:** the app saves the chosen text in `inbox/` first, and only then moves the conflict copy away. If something fails in between, you may get a duplicate, but no text is lost.
- **Archive:** copies are moved to `.conflicts-resolved/<time>/` in the sync folder, next to `notes/` and `inbox/`. Nothing deletes them. The folder is hidden (in Finder, press Command-Shift-Period) and is synced like the rest, without encryption. Empty it yourself when you are sure.
- If both versions have the same text, or the text you save equals the original, no new note is made.
- **In `inbox/`**, the original has not reached Apple Notes yet. If you keep the conflict version or merged text, the original is archived too, so that it is not imported as well.
- **Versions kept by iCloud** are first written to the archive as `name.sync-conflict-<date>-<time>-icloud.md`, and only then marked as resolved. The app never removes versions itself.
- If Android's storage cannot move a file, the app copies it, compares every byte, and only then removes the source.

### What the bridge does

- **Inbox:** a conflict copy becomes a new note titled `… (충돌 사본)`. It is never appended, even if its name has a note's code, because it is another version and not an addition. The Mac does this within about a minute, so conflicts in `inbox/` often disappear before you open them.
- **Export:** conflict copies in `notes/` are never overwritten or deleted, even when their note is moved, locked or deleted.
- **iCloud Drive:** conflict copies are mirrored like notes. A copy that you resolve in one app is also archived on the other side.
- **Changes on the iCloud side:** the bridge remembers a hash of every file it wrote. If a file in the iCloud `notes/` was changed there, that version is kept beside it as `name.sync-conflict-<date>-<time>-icloud.md` before the note is written again.
- `status` shows the number of conflicts and archived copies.

## How edits in the apps are handled

The bridge can only add to an existing note, so the apps never write to `notes/`. What happens depends on the change, and the editor shows which case applies:

| Change | Result |
| --- | --- |
| Text added only at the end | The added part is appended to the note, starting on a new line |
| Any other change | The whole text becomes a new note in `Android에서`; the original stays as it is |
| New note | A new note in `Android에서`; the first line is the title |

Text continued on the last line also starts on a new line in Apple Notes. Notes that are locked or have attachments get a new note instead of an addition. The apps show how many files are still waiting for the Mac. A change appears in the app after the Mac has imported and exported it again, usually within a few minutes.

## iCloud Drive folder

If iCloud Drive is on, the bridge keeps a second copy for the iPhone and iPad app in `NotesSync` in iCloud Drive. It creates the folder itself.

- After each export, `notes/` is copied there. Only changed files are written, and files that are gone from `~/NotesSync/notes` are deleted. Text that was changed on the iCloud side is [kept as a conflict copy](#what-the-bridge-does). Do not keep your own files in this `notes` folder: they are moved to `.conflicts-resolved/`.
- The first run after an update from 0.1 has no hashes yet. A note that changed just before it can leave one conflict copy too many.
- Its `inbox/` works like the other inbox.
- A problem with iCloud Drive is logged, but does not stop the Syncthing folder.
- macOS may ask for access to iCloud Drive. Choose **Allow**.

**This puts unencrypted copies of your notes in iCloud Drive.** To turn it off, install with:

```
NOTES_SYNC_ICLOUD_DIR=off bash install.sh
```

Files already in iCloud Drive stay there; delete the folder yourself. To use another folder, set the variable to its full path. The folder that contains it must exist. `install.sh` stores the setting, so give it again each time you run the installer.

## Commands

```
~/.local/share/notes-sync/bin/notes-sync status
```

| Command | Action |
| --- | --- |
| `export` | Export new and changed notes |
| `import` | Import the inbox |
| `run` | Export, then import |
| `status` | Show counts |
| `install` / `uninstall` | Add or remove the launchd agent; files are kept |

| Variable | Default | Meaning |
| --- | --- | --- |
| `NOTES_SYNC_DIR` | `~/NotesSync` | Synced folder. Set it when you run `install.sh`. |
| `NOTES_SYNC_ICLOUD_DIR` | `NotesSync` in iCloud Drive | [iCloud Drive folder](#icloud-drive-folder). `off` or empty disables it. Set it when you run `install.sh`. |
| `NOTES_SYNC_TIMEOUT` | `600` | Seconds before a hung run is stopped |
| `NOTES_SYNC_ALLOW_MASS_DELETE` | unset | Set to `1` for one export to confirm a large deletion |

The log is `~/Library/Logs/notes-sync.log`. Exit codes: 0 success, 1 some items failed, 2 aborted, 3 no Automation permission, 75 already running, 124 timed out.

## Limitations

- **`notes/` is one-way.** Edits there never reach Apple Notes, and are overwritten when the note next changes (in iCloud Drive, the edited version is [kept](#what-the-bridge-does)). A file deleted there is exported again.
- **Locked notes are skipped.** If you lock an exported note, its file is deleted, but conflict copies and archived copies of it stay until you delete them. Syncthing file versioning, if you turned it on, may keep old copies.
- **Attachments are placeholders**, such as `[attachment: image/png]`.
- **Appending rewrites the whole note.** AppleScript offers no other way, and this can turn checklists into plain lists and simplify formatting. Notes with attachments would lose them, so text for these goes into a new note instead. The same applies to locked notes.
- **Checklists may be exported as plain lists**, because the HTML that Notes provides may not include the check marks.
- Underline, colors and most indentation are dropped.
- The Mac must be awake and logged in. Each run opens Notes in the background if it is closed.
- The first export can take several minutes. If it times out, the next run continues from there.
- If 20 or more notes, and over half of all exported notes, vanish at once, the export stops and keeps the files. This protects against an account that is temporarily offline.

## Privacy

- notes-sync and the apps make no network connections. Syncthing and iCloud Drive do the transfer.
- The log has counts and error numbers, never titles or text.
- Exported notes are **unencrypted files** on both devices, and apps with storage access on the phone can read them. Use a screen lock and device encryption.
- The widgets show titles and previews on the home screen. The apps keep the list for them in their private storage on the device.
- `~/NotesSync/.state` contains file names and hashes. The installer adds it to `.stignore`, so it is not synced.

## Tests

```
bash test/run.sh
```

The tests use a fake Notes and work only inside `test/.tmp`.

For the apps, run `./gradlew test` in `android/`, and `bash ios/test-mac.sh` or Product > Test in Xcode.

## License

[MIT](LICENSE)
