import SwiftUI
import WidgetKit

@main
struct NotesSyncWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NotesSyncWidget", provider: Provider()) { WidgetView(entry: $0) }
            .configurationDisplayName("Recent notes")
            .description("Your latest notes, and a link for a new one.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct Entry: TimelineEntry {
    let date: Date
    /// Nil until the app has written the list, or when it has no App Group.
    let recent: RecentNotes?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { sample }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let recent = RecentNotes.read(from: RecentNotes.file)
        completion(recent == nil && context.isPreview ? sample : Entry(date: .now, recent: recent))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: .now, recent: RecentNotes.read(from: RecentNotes.file))
        // The app reloads the widget when the list changes; this only refreshes the dates.
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
    }

    private var sample: Entry {
        let names = [String(localized: "Meeting notes"), String(localized: "Shopping"), String(localized: "Ideas")]
        return Entry(date: .now, recent: RecentNotes(items: names.map { .init(id: $0, title: $0, preview: "…", modified: .now) }))
    }
}

struct WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Notes").font(.headline).foregroundStyle(.tint)
                Spacer()
                if entry.recent != nil {
                    // A small widget has one tap target, set below; there this is only a sign.
                    Link(destination: DeepLink.new.url) { Image(systemName: "square.and.pencil").font(.headline).padding(4) }
                        .accessibilityLabel("New note")
                }
            }
            if let items = entry.recent?.items, !items.isEmpty {
                ForEach(items.prefix(3)) { item in
                    Link(destination: DeepLink.note(item.id).url) { row(item) }
                }
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                Text(entry.recent == nil ? "Open NotesSync to show your notes here" : "No notes yet").font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.background, for: .widget)
        .widgetURL(family == .systemSmall && entry.recent != nil ? DeepLink.new.url : nil)
    }

    private func row(_ item: RecentNotes.Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(item.title.isEmpty ? String(localized: "Untitled") : item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                if family != .systemSmall {
                    Spacer()
                    if item.modified > .distantPast { Text(item.modified, format: .dateTime.month().day()).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            if !item.preview.isEmpty { Text(item.preview).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }
}
