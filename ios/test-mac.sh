#!/bin/bash
# Runs the unit tests directly on the Mac, without a simulator. Needs Xcode.
set -eu
cd "$(dirname "${BASH_SOURCE[0]}")"
OUT=build/mac-tests
BUNDLE="$OUT/NotesSyncTests.xctest/Contents/MacOS"
rm -rf "$OUT"; mkdir -p "$BUNDLE"
FRAMEWORKS="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer"
TARGET="$(uname -m)-apple-macos14.0"
xcrun --sdk macosx swiftc -target "$TARGET" -enable-testing -parse-as-library -module-name NotesSync \
  -emit-module -emit-module-path "$OUT/NotesSync.swiftmodule" -emit-library -static -o "$OUT/libNotesSync.a" \
  NotesSync/NoteLogic.swift NotesSync/Markdown.swift NotesSync/NotesFolder.swift \
  NotesSync/TextSearch.swift NotesSync/Conflicts.swift Shared/RecentNotes.swift
xcrun --sdk macosx swiftc -target "$TARGET" -module-name NotesSyncTests -I "$OUT" -L "$OUT" -lNotesSync \
  -F "$FRAMEWORKS/Library/Frameworks" -I "$FRAMEWORKS/usr/lib" -L "$FRAMEWORKS/usr/lib" \
  -Xlinker -bundle -Xlinker -rpath -Xlinker "$FRAMEWORKS/Library/Frameworks" -Xlinker -rpath -Xlinker "$FRAMEWORKS/usr/lib" \
  -emit-library -o "$BUNDLE/NotesSyncTests" NotesSyncTests/*.swift
xcrun xctest "$OUT/NotesSyncTests.xctest"
