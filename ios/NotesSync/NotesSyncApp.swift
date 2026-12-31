import SwiftUI

@main
struct NotesSyncApp: App {
    @StateObject private var store = NotesStore()

    var body: some Scene {
        WindowGroup { RootView().environmentObject(store) }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: NotesStore
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if store.root == nil { WelcomeView() } else { BrowserView() }
        }
        .onOpenURL { store.link = DeepLink($0) }
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .active { Task { await store.refresh() } }
        }
        // Look again for a while when iCloud is still downloading.
        .task(id: store.waiting > 0) {
            guard store.waiting > 0 else { return }
            for _ in 0..<30 {
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                await store.refresh()
            }
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject private var store: NotesStore
    @State private var picking = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "note.text").font(.system(size: 64)).foregroundStyle(.tint).accessibilityHidden(true)
            Text("Choose your NotesSync folder").font(.title2.bold()).multilineTextAlignment(.center)
            Text("The Mac bridge creates it in iCloud Drive. Select the NotesSync folder itself, not the notes folder inside it.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let error = store.error { Text(error).foregroundStyle(.red).multilineTextAlignment(.center) }
            Button { picking = true } label: { Text("Choose folder").foregroundStyle(Color(.systemBackground)) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: 520)
        .sheet(isPresented: $picking) { FolderPicker { store.choose($0) }.ignoresSafeArea() }
    }
}

struct FolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void
        init(_ onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) }
        }
    }
}
