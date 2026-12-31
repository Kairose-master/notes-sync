import Foundation

/// Rules shared with the Mac bridge and the Android app. No file access here.
enum NoteLogic {
    struct Parsed: Equatable {
        var title: String?
        var folder: String?
        var modified: Date?
        var noteID: String?
        var body: String
    }

    enum SaveAction: Equatable {
        case unchanged
        case append(String)
        case newNote(String)
    }

    static func normalizeNewlines(_ text: String) -> String {
        var text = text
        if text.unicodeScalars.first == "\u{FEFF}" { text = String(String.UnicodeScalarView(text.unicodeScalars.dropFirst())) }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Splits off the header that the bridge writes. Text with any other
    /// front matter, or none, is returned whole.
    static func parse(_ raw: String) -> Parsed {
        let text = normalizeNewlines(raw)
        let whole = Parsed(body: text)
        let lines = text.components(separatedBy: "\n")
        guard lines[0] == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return whole }
        var values: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            values[key] = unquote(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        guard let id = values["note_id"], !id.isEmpty else { return whole }
        var body = lines[(end + 1)...]
        if body.first == "" { body = body.dropFirst() }
        return Parsed(title: values["title"], folder: values["folder"],
                      modified: values["modified"].flatMap(date), noteID: id,
                      body: body.joined(separator: "\n"))
    }

    private static func unquote(_ value: String) -> String {
        guard value.hasPrefix("\"") else { return value }
        return (try? JSONDecoder().decode(String.self, from: Data(value.utf8))) ?? value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    private static func date(_ value: String) -> Date? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = format.date(from: value) { return date }
        format.formatOptions = [.withInternetDateTime]
        return format.date(from: value)
    }

    // MARK: File names

    private static let extensions = ["md", "markdown", "txt"]

    static func isNoteFile(_ name: String) -> Bool {
        !name.hasPrefix(".") && !name.hasPrefix("~syncthing~") && extensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func isConflict(_ name: String) -> Bool { name.contains(".sync-conflict-") }

    private static func stem(_ name: String) -> String {
        let base = (name as NSString).deletingPathExtension
        return base.range(of: ".sync-conflict-").map { String(base[..<$0.lowerBound]) } ?? base
    }

    /// The 8 characters that identify a note, as in "title-1a2b3c4d.md".
    static func hash(fromName name: String) -> String? {
        guard isNoteFile(name) else { return nil }
        let base = stem(name)
        guard base.range(of: "-[0-9a-fA-F]{8}$", options: .regularExpression) != nil else { return nil }
        return String(base.suffix(8)).lowercased()
    }

    static func title(fromName name: String) -> String {
        let base = stem(name)
        return hash(fromName: name) == nil ? base : String(base.dropLast(9))
    }

    /// iCloud lists a file that is not downloaded as ".name.icloud" on older systems.
    static func placeholderTarget(_ name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 else { return nil }
        return String(name.dropFirst().dropLast(7))
    }

    /// At most 60 characters and 120 UTF-8 bytes: the bridge and Syncthing add
    /// to the name, and file systems allow 255 bytes.
    static func sanitize(_ title: String) -> String {
        var clean = ""
        for scalar in title.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.value {
            case 0x00...0x1F, 0x7F...0x9F, 0x200E, 0x200F, 0x2028...0x202E, 0x2066...0x2069: clean += " "
            default: if !"/\\:*?\"<>|".unicodeScalars.contains(scalar) { clean.unicodeScalars.append(scalar) }
            }
        }
        clean = clean.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        clean = String(clean.drop { $0 == "." || $0 == " " })
        var out = "", bytes = 0
        for character in clean.prefix(60) {
            bytes += character.utf8.count
            if bytes > 120 { break }
            out.append(character)
        }
        while let last = out.last, last == "." || last == " " { out.removeLast() }
        // A title must not make the file look like a conflict copy.
        out = out.replacingOccurrences(of: ".sync-conflict-", with: "-sync-conflict-")
        return out.isEmpty ? "Untitled" : out
    }

    static func firstLine(_ text: String) -> String {
        let line = normalizeNewlines(text).components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
    }

    static func timeStamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyyMMdd-HHmmssSSS"
        return format.string(from: date)
    }

    /// The beginning of the text on one line, without the title and most Markdown signs.
    static func preview(title: String, body: String) -> String {
        var lines = body.prefix(1000).components(separatedBy: "\n").map { line in
            line.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "^(?:#{1,6}\\s+|>\\s?|[-*+]\\s+(?:\\[[ xX]\\]\\s+)?|```.*$)", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\*\\*|~~|`", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\\\(?=[!-/:-@\\[-`{-~])", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        if lines.first == title.trimmingCharacters(in: .whitespaces) { lines.removeFirst() }
        return String(lines.joined(separator: " ").prefix(140))
    }

    /// The time stamp keeps names unique, so that two additions to one note
    /// never overwrite each other. A hash at the end means "append".
    static func inboxName(title: String, hash: String?, date: Date, timeZone: TimeZone = .current) -> String {
        let base = timeStamp(date, timeZone: timeZone) + "-" + sanitize(title)
        if let hash { return "\(base)-\(hash).md" }
        // A title such as "Meeting-20261231" would look like a hash.
        let ambiguous = self.hash(fromName: base + ".md") != nil
        return base + (ambiguous ? "_" : "") + ".md"
    }

    // MARK: Saving

    /// The bridge can only append to a note, so other changes become a new note.
    static func decideSave(original: String, edited: String) -> SaveAction {
        let old = trimEnd(normalizeNewlines(original)), new = trimEnd(normalizeNewlines(edited))
        if new.isEmpty || new == old { return .unchanged }
        // Compares whole characters, so an added accent or emoji part counts as a change.
        if new.hasPrefix(old) { return .append(dropBlankLines(String(new.dropFirst(old.count)))) }
        return .newNote(dropBlankLines(new))
    }

    static func trimEnd(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
        return String(text[..<end])
    }

    static func dropBlankLines(_ text: String) -> String {
        text.replacingOccurrences(of: "\\A(?:[ \\t]*\\n)+", with: "", options: .regularExpression)
    }
}
