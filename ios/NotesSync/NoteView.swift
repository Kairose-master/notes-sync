import SwiftUI

struct NoteView: View {
    @EnvironmentObject private var store: NotesStore
    let id: String
    @State private var loaded: Note?
    @State private var failure: String?
    // The editor keeps its own copy, so a refresh cannot take the text away.
    @State private var editing: Note?

    private var listed: Note? { store.notes.first { $0.id == id } }
    // After a refresh, the listed copy is the newest.
    private var note: Note? { listed?.body != nil ? listed : loaded ?? listed }

    var body: some View {
        ScrollView {
            if let note, let text = note.body {
                VStack(alignment: .leading, spacing: 12) {
                    Text(note.folder.joined(separator: " › ")).font(.footnote).foregroundStyle(.secondary)
                    if note.isConflict { Label("This is a sync conflict copy.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    MarkdownView(text: text)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if note == nil && store.loading {
                ProgressView()
            } else if note == nil {
                ContentUnavailableView("This note is no longer in the folder", systemImage: "note.text")
            } else if note?.body == nil {
                if let failure {
                    ContentUnavailableView("Could not open the note", systemImage: "xmark.octagon", description: Text(failure))
                } else {
                    ProgressView("Downloading from iCloud")
                }
            }
        }
        .navigationTitle(note?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit", systemImage: "pencil") { editing = note }.disabled(note?.body == nil) }
        .sheet(item: $editing) { EditorView(note: $0, original: $0.body ?? "") }
        .task(id: listed?.id) {
            guard let listed, listed.body == nil else { return }
            do { loaded = try await store.load(listed) } catch { failure = error.localizedDescription }
        }
    }
}

struct EditorView: View {
    @EnvironmentObject private var store: NotesStore
    @Environment(\.dismiss) private var dismiss
    private let note: Note?
    private let original: String
    @State private var text: String
    @State private var saving = false
    @State private var confirmDiscard = false
    @State private var result: LocalizedStringKey?
    @State private var failure: String?
    @FocusState private var focused: Bool

    init(note: Note?, original: String) {
        // Keep the text as it was when editing began, even if the file changes.
        let start = NoteLogic.trimEnd(NoteLogic.normalizeNewlines(original))
        _text = State(initialValue: start)
        self.note = note
        self.original = start
    }

    private var action: NoteLogic.SaveAction { NotesStore.action(for: note, original: original, edited: text) }

    private var hint: LocalizedStringKey {
        if note == nil { return "The first line becomes the title. The note is created in “Android에서” in Apple Notes." }
        switch action {
        case .unchanged: return "Text added at the end is appended to the note. Any other change is saved as a new note."
        case .append: return "The added text will be appended to this note as a new line."
        case .newNote: return "Existing text was changed, so this will be saved as a new note in “Android에서”. The original stays as it is."
        }
    }

    var body: some View {
        let changed = action != .unchanged
        NavigationStack {
            VStack(spacing: 0) {
                TextEditor(text: $text).font(.body).focused($focused).padding(.horizontal, 12)
                Divider()
                Text(hint).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.vertical, 10)
            }
            .navigationTitle(note == nil ? "New note" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if text != original { confirmDiscard = true } else { dismiss() } }
                        .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!changed || saving) }
            }
            .alert("Saved", isPresented: .init(get: { result != nil }, set: { if !$0 { result = nil } }), presenting: result) { _ in
                Button("OK") { dismiss() }
            } message: { Text($0) }
            .alert("Could not save", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
        }
        .interactiveDismissDisabled(text != original || saving)
        .onAppear {
            store.openEditors += 1
            if note == nil { focused = true }
        }
        .onDisappear { store.openEditors -= 1 }
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                switch try await store.save(note, original: original, edited: text) {
                case .unchanged: dismiss()
                case .appended: result = "The Mac will append the text to this note. If the note is locked or has attachments, it becomes a new note in “Android에서”."
                case .created: result = "The Mac will create a new note in “Android에서”."
                }
            } catch { failure = error.localizedDescription }
        }
    }
}
