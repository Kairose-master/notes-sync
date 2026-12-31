import SwiftUI

private func details(_ conflict: Conflict) -> String {
    let copy = conflict.copy
    if let cloud = conflict.cloud {
        return String(localized: "Changed \(copy.modified.formatted(date: .abbreviated, time: .shortened)) on device \(cloud.device)")
    }
    if let origin = ConflictLogic.origin(copy.fileName) { return String(localized: "Changed \(origin.date) on device \(origin.device)") }
    return String(localized: "Changed \(copy.modified.formatted(date: .abbreviated, time: .shortened))")
}

struct ConflictsView: View {
    @EnvironmentObject private var store: NotesStore

    var body: some View {
        List {
            Section {
                ForEach(store.conflicts) { conflict in
                    NavigationLink(value: Route.resolve(conflict.id)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(conflict.copy.title.isEmpty ? String(localized: "Untitled") : conflict.copy.title).font(.headline).lineLimit(1)
                            Text(details(conflict)).font(.subheadline).foregroundStyle(.secondary)
                            Text(conflict.inInbox ? String(localized: "Waiting in inbox") : conflict.copy.folder.joined(separator: " › "))
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            } footer: {
                if !store.conflicts.isEmpty {
                    Text("Syncthing and iCloud keep these copies when two devices change the same file. Tap one to compare it and decide what to keep.")
                }
            }
        }
        .overlay { if store.conflicts.isEmpty && !store.loading { ContentUnavailableView("No sync conflicts", systemImage: "checkmark.circle") } }
        .refreshable { await store.refresh() }
        .navigationTitle("Sync conflicts")
    }
}

struct ResolveView: View {
    @EnvironmentObject private var store: NotesStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var lines: [ConflictLogic.Line]?
    @State private var merging: Conflict?
    @State private var saving = false
    @State private var result: LocalizedStringKey?
    @State private var failure: String?

    private var conflict: Conflict? { store.conflicts.first { $0.id == id } }

    var body: some View {
        List {
            if let conflict {
                if !conflict.ready {
                    Section { Label("One of the versions is not downloaded or could not be read. Refresh and try again.", systemImage: "icloud.and.arrow.down") }
                }
                choices(conflict)
                if let lines, !conflict.identical {
                    Section {
                        ForEach(Array(lines.enumerated()), id: \.offset) { DiffRow(line: $0.element) }
                            .listRowSeparator(.hidden)
                    } header: { Text("Differences") } footer: { Text("− only in the original   + only in the conflict version") }
                }
                version("Original", conflict.original.map { String(localized: "Changed \($0.modified.formatted(date: .abbreviated, time: .shortened))") }, conflict.original)
                version("Conflict version", details(conflict), conflict.copy)
            }
        }
        .overlay {
            if conflict == nil && result == nil && !saving { ContentUnavailableView("This conflict no longer exists", systemImage: "checkmark.circle") }
        }
        .navigationTitle(conflict?.copy.title ?? String(localized: "Sync conflicts"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: conflict) {
            guard let original = conflict?.original?.body, let copy = conflict?.copy.body else { lines = nil; return }
            let found = await Task.detached { ConflictLogic.diff(original, copy) }.value
            if !Task.isCancelled { lines = found }
        }
        .sheet(item: $merging) { MergeView(conflict: $0) { result = $0 } }
        .alert("Done", isPresented: .init(get: { result != nil }, set: { if !$0 { result = nil } }), presenting: result) { _ in
            Button("OK") { dismiss() }
        } message: { Text($0) }
        .alert("Could not finish", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text("Nothing was deleted. The text may already be in the inbox; check before you try again.") + Text(verbatim: "\n" + $0) }
    }

    @ViewBuilder private func choices(_ conflict: Conflict) -> some View {
        Section {
            if conflict.identical {
                Text("Both versions have the same text. The copy can simply be archived.")
                Button("Archive the copy") { resolve(conflict, .keepOriginal) }
            } else {
                Button(conflict.original == nil ? "Archive the copy" : "Keep original") { resolve(conflict, .keepOriginal) }
                Button("Keep conflict version") { resolve(conflict, .keepConflict) }
                if conflict.original != nil { Button("Keep both") { resolve(conflict, .keepBoth) } }
                Button("Edit merged text") { merging = conflict }
            }
        } footer: {
            if !conflict.identical {
                Text("Nothing in Apple Notes is overwritten. The text you keep becomes a new note in “Android에서”, marked “(병합)” or “(충돌 사본)”, and the conflict copy moves to .conflicts-resolved.")
            }
        }
        .disabled(saving || !conflict.ready)
    }

    @ViewBuilder private func version(_ title: LocalizedStringKey, _ details: String?, _ note: Note?) -> some View {
        Section(title) {
            if let details { Text(details).font(.footnote).foregroundStyle(.secondary) }
            if let note { Text(note.body ?? String(localized: "Could not open the note")).textSelection(.enabled) } else { Text("The original file no longer exists.") }
        }
    }

    private func resolve(_ conflict: Conflict, _ choice: ConflictLogic.Choice) {
        saving = true
        Task {
            defer { saving = false }
            do { result = try await store.resolve(conflict, choice) ? ResolveView.savedText : ResolveView.archivedText } catch { failure = error.localizedDescription }
        }
    }

    static let savedText: LocalizedStringKey = "The Mac will create a new note in “Android에서”. The conflict copy is in .conflicts-resolved."
    static let archivedText: LocalizedStringKey = "The conflict copy is in .conflicts-resolved."
}

private struct DiffRow: View {
    let line: ConflictLogic.Line

    var body: some View {
        let sign = line.side == .both ? "  " : line.side == .original ? "− " : "+ "
        Text(sign + line.text)
            .font(.footnote.monospaced())
            .foregroundStyle(line.side == .both ? .secondary : .primary)
            .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))
            .listRowBackground(line.side == .both ? nil : line.side == .original ? Color.red.opacity(0.18) : Color.green.opacity(0.18))
    }
}

/// Keeps its own copy of the conflict and the text, so a refresh cannot take them away.
private struct MergeView: View {
    @EnvironmentObject private var store: NotesStore
    @Environment(\.dismiss) private var dismiss
    let conflict: Conflict
    let onDone: (LocalizedStringKey) -> Void
    private let start: String
    @State private var text: String
    @State private var saving = false
    @State private var confirmDiscard = false
    @State private var failure: String?

    init(conflict: Conflict, onDone: @escaping (LocalizedStringKey) -> Void) {
        self.conflict = conflict
        self.onDone = onDone
        start = ConflictLogic.mergeStart(conflict)
        _text = State(initialValue: start)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextEditor(text: $text).font(.body).padding(.horizontal, 12)
                Divider()
                Text("This starts with every line of both versions. Delete what you do not need.").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.vertical, 10)
            }
            .navigationTitle("Merge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if text != start { confirmDiscard = true } else { dismiss() } }
                        .disabled(saving)
                        .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(saving || text.allSatisfy(\.isWhitespace))
                }
            }
            .alert("Could not finish", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text("Nothing was deleted. The text may already be in the inbox; check before you try again.") + Text(verbatim: "\n" + $0) }
        }
        .interactiveDismissDisabled(text != start || saving)
        .onAppear { store.openEditors += 1 }
        .onDisappear { store.openEditors -= 1 }
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                let sent = try await store.resolve(conflict, .merge(text))
                dismiss()
                onDone(sent ? ResolveView.savedText : ResolveView.archivedText)
            } catch { failure = error.localizedDescription }
        }
    }
}
