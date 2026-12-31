import Foundation

struct Note: Identifiable, Hashable, Sendable {
    /// Path below notes/, or "/inbox/" and the name.
    let id: String
    let folder: [String]
    let fileName: String
    var title: String
    var modified: Date
    let fileDate: Date
    let size: Int
    /// Text without the header, or nil while the file is not downloaded.
    var body: String?
    var inInbox = false

    var hash: String? { NoteLogic.hash(fromName: fileName) }
    var isConflict: Bool { NoteLogic.isConflict(fileName) }
}

struct FolderScan: Sendable {
    var notes: [Note] = []
    var pending = 0
    var hasNotesFolder = false
    var conflicts: [Conflict] = []
    var waiting: Int { notes.filter { $0.body == nil }.count }
}

/// All file access. Calls block, so run them off the main thread.
struct NotesFolder: Sendable {
    let root: URL

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey,
                                                    .ubiquitousItemHasUnresolvedConflictsKey]
    private var notes: URL { root.appendingPathComponent("notes", isDirectory: true) }
    private var inbox: URL { root.appendingPathComponent("inbox", isDirectory: true) }

    /// Reads only files that changed since `previous`.
    func scan(previous: [Note] = []) throws -> FolderScan {
        var result = FolderScan(), flagged: [Note] = []
        let known = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let top = try FileManager.default.contentsOfDirectory(atPath: root.path)
        result.hasNotesFolder = top.contains("notes")
        if result.hasNotesFolder {
            try coordinateRead(notes) { try walk($0, [], known, &result.notes, &flagged) }
        }
        var waiting: [Note] = []
        if top.contains("inbox") {
            let urls = try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: Array(Self.keys))
            let names = Set(urls.map { NoteLogic.placeholderTarget($0.lastPathComponent) ?? $0.lastPathComponent }).filter(NoteLogic.isNoteFile)
            result.pending = names.count
            // Only files that belong to a conflict are read.
            let copies = names.filter(NoteLogic.isConflict)
            let sides = copies.union(copies.map(ConflictLogic.originalName))
            for url in urls {
                let name = NoteLogic.placeholderTarget(url.lastPathComponent) ?? url.lastPathComponent
                let values = try? url.resourceValues(forKeys: Self.keys)
                let inCloudConflict = values?.ubiquitousItemHasUnresolvedConflicts == true
                guard NoteLogic.isNoteFile(name), sides.contains(name) || inCloudConflict,
                      let note = entry(url, [], values, [:], inInbox: true) else { continue }
                waiting.append(note)
                if inCloudConflict { flagged.append(note) }
            }
        }
        result.notes.sort { $0.modified != $1.modified ? $0.modified > $1.modified : $0.id < $1.id }
        result.conflicts = ConflictLogic.pair(result.notes + waiting) + flagged.flatMap(cloudConflicts)
        return result
    }

    private func walk(_ directory: URL, _ folder: [String], _ known: [String: Note], _ out: inout [Note], _ flagged: inout [Note]) throws {
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(Self.keys))
        for url in urls {
            let name = NoteLogic.placeholderTarget(url.lastPathComponent) ?? url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Self.keys)
            if values?.isDirectory == true {
                // One unreadable folder must not hide the others.
                if !name.hasPrefix(".") { try? walk(url, folder + [name], known, &out, &flagged) }
                continue
            }
            guard let note = entry(url, folder, values, known) else { continue }
            out.append(note)
            if values?.ubiquitousItemHasUnresolvedConflicts == true { flagged.append(note) }
        }
    }

    private func entry(_ url: URL, _ folder: [String], _ values: URLResourceValues?, _ known: [String: Note], inInbox: Bool = false) -> Note? {
        let listed = url.lastPathComponent, target = NoteLogic.placeholderTarget(listed), name = target ?? listed
        guard NoteLogic.isNoteFile(name), target != nil || values?.isRegularFile == true else { return nil }
        let id = inInbox ? "/inbox/" + name : (folder + [name]).joined(separator: "/")
        let date = values?.contentModificationDate ?? .distantPast, size = values?.fileSize ?? 0
        let note = Note(id: id, folder: folder, fileName: name, title: NoteLogic.title(fromName: name),
                        modified: date, fileDate: date, size: size, body: nil, inInbox: inInbox)
        if target != nil || values?.ubiquitousItemDownloadingStatus == .notDownloaded {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url.deletingLastPathComponent().appendingPathComponent(name))
            return note
        }
        if let old = known[id], old.body != nil, old.fileDate == date, old.size == size { return old }
        return (try? read(url)).map { Self.fill(note, $0) } ?? note
    }

    private static func fill(_ note: Note, _ text: String) -> Note {
        var note = note
        let parsed = NoteLogic.parse(text)
        note.body = parsed.body
        if let title = parsed.title, !title.isEmpty { note.title = title }
        if let modified = parsed.modified { note.modified = modified }
        return note
    }

    private func location(_ note: Note) -> URL {
        if note.inInbox { return inbox.appendingPathComponent(note.fileName) }
        return note.folder.reduce(notes) { $0.appendingPathComponent($1, isDirectory: true) }.appendingPathComponent(note.fileName)
    }

    // MARK: Conflicts

    private func unresolvedVersions(_ url: URL) -> [NSFileVersion] { NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] }

    private static func key(_ version: NSFileVersion) -> String {
        "\(version.modificationDate?.timeIntervalSince1970 ?? 0) \(version.localizedNameOfSavingComputer ?? "")"
    }

    /// The versions of one file that iCloud could not combine. The file itself is the "original" side.
    private func cloudConflicts(_ note: Note) -> [Conflict] {
        unresolvedVersions(location(note)).map { version in
            var copy = note
            copy.body = nil
            copy.modified = version.modificationDate ?? .distantPast
            // The header's date is that of the note, not of this edit.
            if let text = try? read(version.url) { copy.body = NoteLogic.parse(text).body }
            return Conflict(copy: copy, original: note, cloud: .init(key: Self.key(version), device: version.localizedNameOfSavingComputer ?? "iCloud"))
        }
    }

    /// Carries out a decision. The chosen text is saved to the inbox first; only
    /// then is the conflict copy moved to the archive, or, for a version that
    /// iCloud kept, written there and marked as resolved. Nothing is deleted.
    /// Returns whether a new note was sent.
    @discardableResult
    func resolve(_ conflict: Conflict, _ choice: ConflictLogic.Choice) throws -> Bool {
        let plan = ConflictLogic.plan(conflict, choice), file = location(conflict.copy)
        let versions = conflict.cloud.map { cloud in unresolvedVersions(file).filter { Self.key($0) == cloud.key } } ?? []
        let present = conflict.cloud == nil ? FileManager.default.fileExists(atPath: file.path) : !versions.isEmpty
        // If it is already gone, the Mac or another device dealt with it, so only text typed here is still sent.
        if !present {
            guard case .merge = choice else { throw CocoaError(.fileNoSuchFile) }
        }
        if let text = plan.text { try send(text, title: NoteLogic.firstLine(text), hash: nil) }
        if conflict.cloud == nil {
            try archive(file)
        } else if !versions.isEmpty {
            for version in versions {
                var data = Data()
                try coordinateRead(version.url) { data = try Data(contentsOf: $0) }
                try archive(data, name: ConflictLogic.cloudName(conflict.copy.fileName, date: version.modificationDate ?? Date()))
            }
            // Every version is in the archive now. They are only marked, never removed.
            try coordinateWrite(file, .contentIndependentMetadataOnly) { _ in versions.forEach { $0.isResolved = true } }
        }
        if plan.archiveOriginal, let original = conflict.original { try archive(location(original)) }
        return plan.text != nil
    }

    /// A new folder .conflicts-resolved/<time>/, which the bridge and the apps do not read.
    private func archiveFolder() throws -> URL {
        let parent = root.appendingPathComponent(".conflicts-resolved", isDirectory: true), stamp = NoteLogic.timeStamp(Date())
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        var folder = parent.appendingPathComponent(stamp, isDirectory: true), n = 1
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = parent.appendingPathComponent("\(stamp)-\(n)", isDirectory: true)
            n += 1
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    private func archive(_ source: URL) throws {
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let target = try archiveFolder().appendingPathComponent(source.lastPathComponent)
        let coordinator = NSFileCoordinator()
        var coordination: NSError?, failure: Error?
        coordinator.coordinate(writingItemAt: source, options: .forMoving, writingItemAt: target, options: .forReplacing, error: &coordination) { from, to in
            do {
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch { failure = error }
        }
        if let error = coordination ?? failure { throw error }
    }

    private func archive(_ data: Data, name: String) throws {
        let target = try archiveFolder().appendingPathComponent(name)
        try coordinateWrite(target, []) { try data.write(to: $0, options: .atomic) }
        guard try Data(contentsOf: target) == data else { throw CocoaError(.fileWriteUnknown) }
    }

    private func coordinateWrite(_ url: URL, _ options: NSFileCoordinator.WritingOptions, _ body: (URL) throws -> Void) throws {
        var coordination: NSError?, failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &coordination) { target in
            do { try body(target) } catch { failure = error }
        }
        if let error = coordination ?? failure { throw error }
    }

    /// Downloads the file first if necessary.
    func load(_ note: Note) throws -> Note {
        let url = location(note)
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return Self.fill(note, try read(url))
    }

    /// Writes a new inbox file. Existing files are never replaced.
    @discardableResult
    func send(_ text: String, title: String, hash: String?, date: Date = Date()) throws -> String {
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let name = NoteLogic.inboxName(title: title, hash: hash, date: date)
        let url = inbox.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        let data = Data((text.hasSuffix("\n") ? text : text + "\n").utf8)
        try coordinateWrite(url, []) { try data.write(to: $0, options: .atomic) }
        return name
    }

    private func read(_ url: URL) throws -> String {
        var text = ""
        try coordinateRead(url) { text = String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
        return text
    }

    private func coordinateRead(_ url: URL, _ body: (URL) throws -> Void) throws {
        var coordination: NSError?, failure: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordination) { target in
            do { try body(target) } catch { failure = error }
        }
        if let error = coordination ?? failure { throw error }
    }
}
