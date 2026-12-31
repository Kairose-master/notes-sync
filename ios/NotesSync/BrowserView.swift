import SwiftUI

enum Route: Hashable {
    case folder([String])
    case note(String)
    case conflicts
}

struct BrowserView: View {
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            FolderView(folder: [])
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .folder(let folder): FolderView(folder: folder)
                    case .note(let id): NoteView(id: id)
                    case .conflicts: ConflictsView()
                    }
                }
        }
    }
}

struct FolderView: View {
    @EnvironmentObject private var store: NotesStore
    let folder: [String]
    @State private var query = ""
    @State private var results: [Note] = []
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
                ForEach(results) { NoteRow(note: $0, showFolder: true) }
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
        .task(id: SearchKey(query: trimmed, notes: trimmed.isEmpty ? [] : store.notes)) { await search(trimmed) }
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
        let conflicts = store.notes.filter(\.isConflict).count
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

    private struct SearchKey: Equatable { let query: String; let notes: [Note] }

    private func search(_ text: String) async {
        guard !text.isEmpty else { results = []; searched = ""; return }
        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        let notes = store.notes
        let found = await Task.detached {
            notes.filter { $0.title.localizedStandardContains(text) || ($0.body?.localizedStandardContains(text) ?? false) }
        }.value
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

    var body: some View {
        NavigationLink(value: Route.note(note.id)) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(note.title.isEmpty ? String(localized: "Untitled") : note.title).font(.headline).lineLimit(1)
                    if note.body == nil { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("Not downloaded") }
                }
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

struct ConflictsView: View {
    @EnvironmentObject private var store: NotesStore

    var body: some View {
        List {
            Section {
                ForEach(store.notes.filter(\.isConflict)) { NoteRow(note: $0, showFolder: true) }
            } footer: {
                Text("Syncthing keeps these copies when two devices change the same file. The note in its folder is the current one.")
            }
        }
        .navigationTitle("Sync conflicts")
    }
}
