import Foundation

/// A second version of a file, and the file itself if it still exists.
struct Conflict: Identifiable, Hashable, Sendable {
    /// Set for a version that iCloud kept; nil for a Syncthing conflict copy, which is a file.
    struct CloudVersion: Hashable, Sendable {
        let key: String
        let device: String
    }

    let copy: Note
    let original: Note?
    var cloud: CloudVersion?

    var id: String { copy.id + (cloud.map { "#" + $0.key } ?? "") }
    var inInbox: Bool { copy.inInbox }
    /// Both texts must be known before anything is decided.
    var ready: Bool { copy.body != nil && (original == nil || original?.body != nil) }
    var identical: Bool {
        guard let a = original?.body, let b = copy.body else { return false }
        return ConflictLogic.sameText(a, b)
    }
}

/// Rules shared with Conflicts.kt. No file access here.
enum ConflictLogic {
    enum Choice: Sendable { case keepOriginal, keepConflict, keepBoth, merge(String) }

    struct Plan: Equatable, Sendable {
        /// A new note for the inbox, or nil if nothing is to be sent.
        var text: String?
        /// Also retire the original. Only for inbox files: they have not reached
        /// Apple Notes yet, and would be imported next to the chosen text.
        var archiveOriginal = false
    }

    static let merged = " (병합)", copyMark = " (충돌 사본)"
    private static let marker = ".sync-conflict-"

    private static func trimmed(_ text: String) -> String { NoteLogic.trimEnd(NoteLogic.normalizeNewlines(text)) }

    static func sameText(_ a: String, _ b: String) -> Bool { trimmed(a) == trimmed(b) }

    static func plan(_ conflict: Conflict, _ choice: Choice) -> Plan {
        let original = conflict.original, title = (original ?? conflict.copy).title
        func new(_ text: String, _ mark: String) -> Plan {
            // Notes already has the original, so sending the same text would only duplicate it.
            if trimmed(text).isEmpty { return Plan() }
            if let original, sameText(text, original.body ?? "") { return Plan() }
            return Plan(text: titled(text, title, mark), archiveOriginal: mark == merged && conflict.inInbox && original != nil)
        }
        switch choice {
        case .keepOriginal: return Plan()
        case .keepConflict: return new(conflict.copy.body ?? "", merged)
        case .keepBoth: return new(conflict.copy.body ?? "", copyMark)
        case .merge(let text): return new(text, merged)
        }
    }

    /// Marks the title. The first line is the title in Apple Notes; if it is something else, a title line is added.
    static func titled(_ text: String, _ title: String, _ mark: String) -> String {
        let lines = NoteLogic.dropBlankLines(trimmed(text)).components(separatedBy: "\n")
        let first = NoteLogic.firstLine(lines[0]), name = title.trimmingCharacters(in: .whitespaces)
        if first.hasSuffix(mark.trimmingCharacters(in: .whitespaces)) { return lines.joined(separator: "\n") }
        if name.isEmpty || first == name { return ([first + mark] + lines.dropFirst()).joined(separator: "\n") }
        return ([name + mark, ""] + lines).joined(separator: "\n")
    }

    /// The time (in the clock of the device that made the copy) and the device in a Syncthing name.
    static func origin(_ name: String) -> (date: String, device: String)? {
        guard let range = name.range(of: marker, options: .backwards) else { return nil }
        let parts = name[range.upperBound...].prefix { $0 != "." }.split(separator: "-", maxSplits: 2)
        guard parts.count == 3, parts[0].count == 8, parts[1].count == 6,
              (parts[0] + parts[1]).allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let d = Array(parts[0]), t = Array(parts[1])
        return ("\(String(d[0..<4]))-\(String(d[4..<6]))-\(String(d[6..<8])) \(String(t[0..<2])):\(String(t[2..<4]))", String(parts[2]))
    }

    /// The name that a conflict copy was made from.
    static func originalName(_ name: String) -> String {
        guard let range = name.range(of: marker) else { return name }
        let type = (name as NSString).pathExtension
        return String(name[..<range.lowerBound]) + (type.isEmpty ? "" : "." + type)
    }

    /// A name for a version that iCloud kept, in the style of Syncthing.
    static func cloudName(_ name: String, date: Date, timeZone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyyMMdd-HHmmss"
        let base = originalName(name) as NSString
        return base.deletingPathExtension + marker + format.string(from: date) + "-icloud." + base.pathExtension
    }

    /// Pairs by folder and name. When a note was moved or renamed on the Mac,
    /// its conflict copies stay behind, so then the 8-character code decides.
    static func pair(_ notes: [Note]) -> [Conflict] {
        let copies = notes.filter(\.isConflict)
        if copies.isEmpty { return [] }
        let files = notes.filter { !$0.isConflict }
        let byPath = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let byHash = Dictionary(grouping: files.filter { !$0.inInbox && $0.hash != nil }, by: { $0.hash! })
        return copies.map { copy in
            let path = String(copy.id.dropLast(copy.fileName.count)) + originalName(copy.fileName)
            var original = byPath[path]
            if original == nil, !copy.inInbox, let hash = copy.hash, let moved = byHash[hash], moved.count == 1 { original = moved[0] }
            return Conflict(copy: copy, original: original)
        }
    }

    // MARK: Line diff

    enum Side: Sendable { case both, original, conflict }
    struct Line: Equatable, Sendable { let side: Side; let text: String }

    static func diff(_ original: String, _ conflict: String) -> [Line] {
        let a = trimmed(original).components(separatedBy: "\n"), b = trimmed(conflict).components(separatedBy: "\n")
        var head = 0, tail = 0
        while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
        while tail < a.count - head, tail < b.count - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        let x = Array(a[head..<(a.count - tail)]), y = Array(b[head..<(b.count - tail)])
        var out = a[..<head].map { Line(side: .both, text: $0) }
        if x.count * y.count > 1_000_000 {
            // Too long to compare line by line: show one block after the other.
            out += x.map { Line(side: .original, text: $0) } + y.map { Line(side: .conflict, text: $0) }
        } else {
            let width = y.count + 1
            var common = [Int32](repeating: 0, count: (x.count + 1) * width)
            for i in x.indices.reversed() {
                for j in y.indices.reversed() {
                    common[i * width + j] = x[i] == y[j] ? common[(i + 1) * width + j + 1] + 1
                        : max(common[(i + 1) * width + j], common[i * width + j + 1])
                }
            }
            var i = 0, j = 0
            while i < x.count || j < y.count {
                if i < x.count, j < y.count, x[i] == y[j] {
                    out.append(Line(side: .both, text: x[i])); i += 1; j += 1
                } else if j == y.count || (i < x.count && common[(i + 1) * width + j] >= common[i * width + j + 1]) {
                    out.append(Line(side: .original, text: x[i])); i += 1
                } else {
                    out.append(Line(side: .conflict, text: y[j])); j += 1
                }
            }
        }
        return out + a[(a.count - tail)...].map { Line(side: .both, text: $0) }
    }

    /// A starting point for the merged text that has every line of both versions.
    static func mergeStart(_ conflict: Conflict) -> String {
        let copy = trimmed(conflict.copy.body ?? "")
        guard let original = conflict.original?.body, !trimmed(original).isEmpty else { return copy }
        return diff(original, copy).map(\.text).joined(separator: "\n")
    }
}
