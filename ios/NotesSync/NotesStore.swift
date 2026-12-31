import SwiftUI
import WidgetKit

@MainActor
final class NotesStore: ObservableObject {
    enum Saved { case unchanged, appended, created }

    @Published private(set) var root: URL?
    @Published private(set) var notes: [Note] = []
    @Published private(set) var conflicts: [Conflict] = []
    @Published private(set) var pending = 0
    @Published private(set) var waiting = 0
    @Published private(set) var missingNotesFolder = false
    @Published private(set) var loading = false
    @Published var error: String?
    /// A tap in the widget that was not followed yet.
    @Published var link: DeepLink?
    /// Editors on screen. Following a link would close them and lose their text.
    var openEditors = 0

    private static let bookmarkKey = "folderBookmark"
    private var refreshAgain = false

    init() {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale), url.startAccessingSecurityScopedResource() else {
            error = String(localized: "The folder can no longer be opened. Choose it again.")
            return
        }
        if stale, let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey) }
        root = url
    }

    func choose(_ url: URL) {
        // Access stays open for as long as the app uses the folder.
        guard url.startAccessingSecurityScopedResource() else {
            error = String(localized: "The folder can no longer be opened. Choose it again.")
            return
        }
        do {
            UserDefaults.standard.set(try url.bookmarkData(), forKey: Self.bookmarkKey)
        } catch {
            url.stopAccessingSecurityScopedResource()
            self.error = error.localizedDescription
            return
        }
        root?.stopAccessingSecurityScopedResource()
        root = url
        notes = []; conflicts = []; pending = 0; waiting = 0; missingNotesFolder = false; error = nil
        Task { await refresh() }
    }

    func refresh() async {
        guard root != nil else { return }
        if loading { refreshAgain = true; return }
        loading = true
        defer { loading = false }
        repeat {
            refreshAgain = false
            guard let root else { return }
            let old = notes
            do {
                let scan = try await background { try NotesFolder(root: root).scan(previous: old) }
                guard root == self.root else { refreshAgain = true; continue }
                if notes != scan.notes { notes = scan.notes }
                if conflicts != scan.conflicts { conflicts = scan.conflicts }
                pending = scan.pending
                waiting = scan.waiting
                missingNotesFolder = !scan.hasNotesFolder
                error = nil
                await publishRecent()
            } catch {
                self.error = error.localizedDescription
            }
        } while refreshAgain
    }

    /// Leaves the latest notes for the widget. Does nothing without the App Group.
    private func publishRecent() async {
        guard let file = RecentNotes.file else { return }
        let latest = notes.lazy.filter { !$0.isConflict }.prefix(RecentNotes.limit)
        let recent = RecentNotes(items: latest.map {
            .init(id: $0.id, title: $0.title, preview: NoteLogic.preview(title: $0.title, body: $0.body ?? ""), modified: $0.modified)
        })
        let changed = try? await background {
            if RecentNotes.read(from: file) == recent { return false }
            try recent.write(to: file)
            return true
        }
        if changed == true { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Returns whether a new note was sent to the Mac.
    func resolve(_ conflict: Conflict, _ choice: ConflictLogic.Choice) async throws -> Bool {
        guard let root else { throw CocoaError(.fileNoSuchFile) }
        do {
            let sent = try await background { try NotesFolder(root: root).resolve(conflict, choice) }
            await refresh()
            return sent
        } catch {
            await refresh()
            throw error
        }
    }

    func load(_ note: Note) async throws -> Note {
        guard let root else { throw CocoaError(.fileNoSuchFile) }
        let loaded = try await background { try NotesFolder(root: root).load(note) }
        if let i = notes.firstIndex(where: { $0.id == note.id && $0.body == nil }) {
            notes[i] = loaded
            waiting = notes.filter { $0.body == nil }.count
        }
        return loaded
    }

    /// Without a hash the bridge cannot find the note, so everything goes into a new one.
    static func action(for note: Note?, original: String, edited: String) -> NoteLogic.SaveAction {
        let action = NoteLogic.decideSave(original: original, edited: edited)
        if case .append = action, note?.hash == nil { return .newNote(NoteLogic.dropBlankLines(NoteLogic.trimEnd(NoteLogic.normalizeNewlines(edited)))) }
        return action
    }

    func save(_ note: Note?, original: String, edited: String) async throws -> Saved {
        guard let root else { throw CocoaError(.fileNoSuchFile) }
        let folder = NotesFolder(root: root), saved: Saved
        switch Self.action(for: note, original: original, edited: edited) {
        case .unchanged:
            return .unchanged
        case .append(let text):
            let title = note?.title ?? "", hash = note?.hash
            _ = try await background { try folder.send(text, title: title, hash: hash) }
            saved = .appended
        case .newNote(let text):
            _ = try await background { try folder.send(text, title: NoteLogic.firstLine(text), hash: nil) }
            saved = .created
        }
        await refresh()
        return saved
    }

    // File coordination can block for a long time, so keep it off Swift's own threads.
    private func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result(catching: work)) }
        }
    }
}
