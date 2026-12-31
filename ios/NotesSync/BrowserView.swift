import SwiftUI

enum Route: Hashable {
    case folder([String])
    case note(String)
    case conflicts
    case resolve(String)
}

struct BrowserView: View {
    @EnvironmentObject private var store: NotesStore
    @State private var path: [Route] = []
    @State private var composing = false

    var body: some View {
        NavigationStack(path: $path) {
            FolderView(folder: [])
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .folder(let folder): FolderView(folder: folder)
                    case .note(let id): NoteView(id: id).id(id)
                    case .conflicts: ConflictsView()
                    case .resolve(let id): ResolveView(id: id)
                    }
                }
        }
        .sheet(isPresented: $composing) { EditorView(note: nil, original: "") }
        .onChange(of: store.link, initial: true) { _, link in
            if link != nil && store.openEditors > 0 { store.link = nil; return }
            switch link {
            case .new: composing = true
            case .note(let id): path = [.note(id)]
            case nil: return
            }
            store.link = nil
        }
    }
}

struct FolderView: View {
    @EnvironmentObject private var store: NotesStore
    let folder: [String]
    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var filter: [String] = []
    @State private var searched = ""
    @State private var picking = false
    @State private var composing = false

    private var subfolders: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for note in store.notes where !note.isConflict && note.folder.count > folder.count && note.folder.starts(with: folder) {
            counts[note.folder[folder.count], default: 0] += 1
        }
        return counts.map { ($0.key, $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        List {
            if trimmed.isEmpty { browse } else {
                folderFilter
                ForEach(results) { NoteRow(note: $0.note, showFolder: true, hit: $0.hit) }
            }
        }
        .overlay {
            if !trimmed.isEmpty {
                if results.isEmpty && searched == trimmed { ContentUnavailableView.search(text: trimmed) }
            } else if store.notes.isEmpty && !store.missingNotesFolder && store.error == nil {
                if store.loading { ProgressView() } else { ContentUnavailableView("No notes yet", systemImage: "note.text") }
            }
        }
        .navigationTitle(folder.last ?? String(localized: "Notes"))
        .navigationBarTitleDisplayMode(folder.isEmpty ? .large : .inline)
        .searchable(text: $query, prompt: Text("Search titles and text"))
        .refreshable { await store.refresh() }
        .task(id: SearchKey(query: trimmed, folder: filter, notes: trimmed.isEmpty ? [] : store.notes)) { await search(trimmed) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New note", systemImage: "square.and.pencil") { composing = true }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await store.refresh() } }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Change folder", systemImage: "folder") { picking = true }
            }
        }
        .sheet(isPresented: $picking) { FolderPicker { store.choose($0) }.ignoresSafeArea() }
        .sheet(isPresented: $composing) { EditorView(note: nil, original: "") }
    }

    @ViewBuilder private var browse: some View {
        let status = StatusRows()
        if status.isNeeded(store) { Section { status } }
        if !folder.isEmpty {
            Text(folder.joined(separator: " › ")).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
        }
        let conflicts = store.conflicts.count
        if folder.isEmpty && conflicts > 0 {
            NavigationLink(value: Route.conflicts) {
                Label("Sync conflicts", systemImage: "exclamationmark.triangle").badge(conflicts)
            }
        }
        let folders = subfolders
        if !folders.isEmpty {
            Section("Folders") {
                ForEach(folders, id: \.name) { item in
                    NavigationLink(value: Route.folder(folder + [item.name])) {
                        Label(item.name, systemImage: "folder").badge(item.count)
                    }
                }
            }
        }
        let here = store.notes.filter { $0.folder == folder && !$0.isConflict }
        if !here.isEmpty {
            Section("Notes") { ForEach(here) { NoteRow(note: $0, showFolder: false) } }
        }
    }

    private var folderFilter: some View {
        Menu {
            Picker("Folder", selection: $filter) {
                Text("All folders").tag([String]())
                ForEach(TextSearch.folders(store.notes.map(\.folder)), id: \.self) { Text($0.joined(separator: " › ")).tag($0) }
            }
        } label: {
            HStack {
                Label(filter.isEmpty ? String(localized: "All folders") : filter.joined(separator: " › "), systemImage: "folder").lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption).accessibilityHidden(true)
            }
        }
    }

    private struct SearchResult: Identifiable, Sendable {
        let note: Note
        let hit: TextSearch.Hit
        var id: String { note.id }
    }
    private struct SearchKey: Equatable { let query: String; let folder: [String]; let notes: [Note] }

    private func search(_ text: String) async {
        guard !text.isEmpty else { results = []; searched = ""; return }
        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        let notes = store.notes, folder = filter
        let task = Task.detached { () -> [SearchResult] in
            let terms = TextSearch.terms(text)
            var found: [SearchResult] = []
            for note in notes where note.folder.starts(with: folder) {
                if Task.isCancelled { return [] }
                if let hit = TextSearch.search(title: note.title, body: note.body ?? "", terms: terms) { found.append(.init(note: note, hit: hit)) }
            }
            return found
        }
        let found = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if !Task.isCancelled { results = found; searched = text }
    }
}

struct StatusRows: View {
    @EnvironmentObject private var store: NotesStore

    @MainActor func isNeeded(_ store: NotesStore) -> Bool {
        store.pending > 0 || store.waiting > 0 || store.missingNotesFolder || store.error != nil
    }

    var body: some View {
        if let error = store.error { Label(error, systemImage: "xmark.octagon").foregroundStyle(.red) }
        if store.missingNotesFolder {
            Label("This folder has no notes folder. Choose the NotesSync folder, or run the bridge on the Mac first.", systemImage: "questionmark.folder")
        }
        if store.pending > 0 { Label("Waiting for the Mac: \(store.pending)", systemImage: "tray.and.arrow.up") }
        if store.waiting > 0 { Label("Downloading from iCloud: \(store.waiting)", systemImage: "icloud.and.arrow.down") }
    }
}

struct NoteRow: View {
    let note: Note
    let showFolder: Bool
    var hit: TextSearch.Hit?

    private var title: Text {
        if note.title.isEmpty { return Text("Untitled") }
        return hit.map { Text(highlighted($0.title, $0.titleRanges)) } ?? Text(note.title)
    }

    var body: some View {
        NavigationLink(value: Route.note(note.id)) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    title.font(.headline).lineLimit(1)
                    if note.body == nil { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("Not downloaded") }
                }
                if let hit, !hit.snippet.isEmpty { Text(highlighted(hit.snippet, hit.snippetRanges)).font(.subheadline).lineLimit(2) }
                HStack(spacing: 6) {
                    if note.modified != .distantPast { Text(note.modified, format: .dateTime.year().month().day()) }
                    if note.isConflict { Text("Conflict").foregroundStyle(.orange) }
                    if showFolder { Text(note.folder.joined(separator: " › ")).lineLimit(1) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// The ranges are UTF-16 positions, as TextSearch returns them.
private func highlighted(_ text: String, _ ranges: [Range<Int>]) -> AttributedString {
    let units = Array(text.utf16)
    var out = AttributedString(), at = 0
    func part(_ range: Range<Int>) -> AttributedString { AttributedString(String(decoding: units[range], as: UTF16.self)) }
    for range in ranges {
        out += part(at..<range.lowerBound)
        var match = part(range)
        match.backgroundColor = .accentColor.opacity(0.25)
        match.inlinePresentationIntent = .stronglyEmphasized
        out += match
        at = range.upperBound
    }
    return out + part(at..<units.count)
}
