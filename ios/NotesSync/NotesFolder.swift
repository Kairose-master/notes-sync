import Foundation

struct Note: Identifiable, Hashable, Sendable {
    /// Path below notes/.
    let id: String
    let folder: [String]
    let fileName: String
    var title: String
    var modified: Date
    let fileDate: Date
    let size: Int
    /// Text without the header, or nil while the file is not downloaded.
    var body: String?

    var hash: String? { NoteLogic.hash(fromName: fileName) }
    var isConflict: Bool { NoteLogic.isConflict(fileName) }
}

struct FolderScan: Sendable {
    var notes: [Note] = []
    var pending = 0
    var hasNotesFolder = false
    var waiting: Int { notes.filter { $0.body == nil }.count }
}

/// All file access. Calls block, so run them off the main thread.
struct NotesFolder: Sendable {
    let root: URL

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey]
    private var notes: URL { root.appendingPathComponent("notes", isDirectory: true) }
    private var inbox: URL { root.appendingPathComponent("inbox", isDirectory: true) }

    /// Reads only files that changed since `previous`.
    func scan(previous: [Note] = []) throws -> FolderScan {
        var result = FolderScan()
        let known = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let top = try FileManager.default.contentsOfDirectory(atPath: root.path)
        result.hasNotesFolder = top.contains("notes")
        if result.hasNotesFolder {
            try coordinateRead(notes) { try walk($0, [], known, &result.notes) }
        }
        if top.contains("inbox") {
            let names = try FileManager.default.contentsOfDirectory(atPath: inbox.path)
            result.pending = Set(names.map { NoteLogic.placeholderTarget($0) ?? $0 }).filter(NoteLogic.isNoteFile).count
        }
        result.notes.sort { $0.modified != $1.modified ? $0.modified > $1.modified : $0.id < $1.id }
        return result
    }

    private func walk(_ directory: URL, _ folder: [String], _ known: [String: Note], _ out: inout [Note]) throws {
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(Self.keys))
        for url in urls {
            let listed = url.lastPathComponent, target = NoteLogic.placeholderTarget(listed)
            let name = target ?? listed
            let values = try? url.resourceValues(forKeys: Self.keys)
            if values?.isDirectory == true {
                // One unreadable folder must not hide the others.
                if !name.hasPrefix(".") { try? walk(url, folder + [name], known, &out) }
                continue
            }
            guard NoteLogic.isNoteFile(name), target != nil || values?.isRegularFile == true else { continue }
            let id = (folder + [name]).joined(separator: "/")
            let date = values?.contentModificationDate ?? .distantPast, size = values?.fileSize ?? 0
            var note = Note(id: id, folder: folder, fileName: name, title: NoteLogic.title(fromName: name),
                            modified: date, fileDate: date, size: size, body: nil)
            if target != nil || values?.ubiquitousItemDownloadingStatus == .notDownloaded {
                try? FileManager.default.startDownloadingUbiquitousItem(at: directory.appendingPathComponent(name))
            } else if let old = known[id], old.body != nil, old.fileDate == date, old.size == size {
                note = old
            } else if let text = try? read(url) {
                note = Self.fill(note, text)
            }
            out.append(note)
        }
    }

    private static func fill(_ note: Note, _ text: String) -> Note {
        var note = note
        let parsed = NoteLogic.parse(text)
        note.body = parsed.body
        if let title = parsed.title, !title.isEmpty { note.title = title }
        if let modified = parsed.modified { note.modified = modified }
        return note
    }

    /// Downloads the file first if necessary.
    func load(_ note: Note) throws -> Note {
        let url = note.folder.reduce(notes) { $0.appendingPathComponent($1, isDirectory: true) }.appendingPathComponent(note.fileName)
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
        var coordination: NSError?, failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordination) { target in
            do { try data.write(to: target, options: .atomic) } catch { failure = error }
        }
        if let error = coordination ?? failure { throw error }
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
