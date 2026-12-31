# notes-sync

[한국어](README.ko.md)

Exports Apple Notes on a Mac to Markdown files. [Syncthing](https://syncthing.net) then syncs them directly to an Android phone. Text files that you put in an inbox folder on the phone become Apple Notes.

```
Apple Notes --(every 60 s)--> ~/NotesSync/notes/  --Syncthing--> Android (read)
Apple Notes <--(every 60 s)-- ~/NotesSync/inbox/  <--Syncthing-- Android (write)
```

It needs only what macOS includes: `bash` and `osascript`.

## Why Syncthing

- **It works without Google.** Google services are blocked in mainland China. Syncthing needs no Google account or Play services.
- **It is peer to peer.** Devices connect directly, with encryption, and no cloud storage holds your notes. On the same Wi-Fi, no internet connection is needed.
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
| `NOTES_SYNC_TIMEOUT` | `600` | Seconds before a hung run is stopped |
| `NOTES_SYNC_ALLOW_MASS_DELETE` | unset | Set to `1` for one export to confirm a large deletion |

The log is `~/Library/Logs/notes-sync.log`. Exit codes: 0 success, 1 some items failed, 2 aborted, 3 no Automation permission, 75 already running, 124 timed out.

## Limitations

- **`notes/` is one-way.** Edits there never reach Apple Notes, and are overwritten when the note next changes. A file deleted there is exported again.
- **Locked notes are skipped.** If you lock an exported note, its file is deleted. Syncthing file versioning, if you turned it on, may keep old copies.
- **Attachments are placeholders**, such as `[attachment: image/png]`.
- **Appending rewrites the whole note.** AppleScript offers no other way, and this can turn checklists into plain lists and simplify formatting. Notes with attachments would lose them, so text for these goes into a new note instead. The same applies to locked notes.
- **Checklists may be exported as plain lists**, because the HTML that Notes provides may not include the check marks.
- Underline, colors and most indentation are dropped.
- The Mac must be awake and logged in. Each run opens Notes in the background if it is closed.
- The first export can take several minutes. If it times out, the next run continues from there.
- If 20 or more notes, and over half of all exported notes, vanish at once, the export stops and keeps the files. This protects against an account that is temporarily offline.

## Privacy

- notes-sync makes no network connections. Syncthing does the transfer.
- The log has counts and error numbers, never titles or text.
- Exported notes are **unencrypted files** on both devices, and apps with storage access on the phone can read them. Use a screen lock and device encryption.
- `~/NotesSync/.state` contains file names. The installer adds it to `.stignore`, so it is not synced.

## Tests

```
bash test/run.sh
```

The tests use a fake Notes and work only inside `test/.tmp`.

## License

[MIT](LICENSE)
