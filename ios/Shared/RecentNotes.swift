import Foundation

/// The latest notes, written by the app for the widget. An extension cannot
/// open the folder that the user picked, so the app leaves this small file in
/// the App Group container.
struct RecentNotes: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        /// Path below notes/.
        let id: String
        let title: String
        let preview: String
        let modified: Date
    }

    static let limit = 12
    var items: [Item]

    /// Nil when the app was signed without the App Group. The name comes from
    /// the build setting APP_GROUP_ID, through Info.plist.
    static var file: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "NotesSyncAppGroup") as? String, !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("recent-notes.json")
    }

    static func read(from file: URL?) -> RecentNotes? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(RecentNotes.self, from: data)
    }

    func write(to file: URL) throws {
        try JSONEncoder().encode(self).write(to: file, options: [.atomic])
    }
}

/// notessync://new and notessync://note/<path below notes/>
enum DeepLink: Equatable {
    case new
    case note(String)

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "notessync", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch parts.host?.lowercased() {
        case "new": self = .new
        case "note" where parts.path.count > 1: self = .note(String(parts.path.dropFirst()))
        default: return nil
        }
    }

    var url: URL {
        var parts = URLComponents()
        parts.scheme = "notessync"
        switch self {
        case .new: parts.host = "new"
        case .note(let id): parts.host = "note"; parts.path = "/" + id
        }
        return parts.url ?? URL(string: "notessync://new")!
    }
}
