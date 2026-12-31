import Foundation

/// A small block parser for the Markdown that the bridge writes.
enum Markdown {
    enum Block: Equatable {
        case heading(Int, String)
        case paragraph(String)
        case item(indent: Int, marker: String, checked: Bool?, text: String)
        case quote(String)
        case code(String)
        case table([[String]])
        case rule
    }

    static func blocks(_ text: String) -> [Block] {
        let lines = NoteLogic.normalizeNewlines(text).components(separatedBy: "\n")
        var out: [Block] = [], joins = false, i = 0
        while i < lines.count {
            let line = lines[i], trimmed = line.trimmingCharacters(in: .whitespaces)
            i += 1
            if trimmed.isEmpty { joins = false; continue }

            let ticks = trimmed.prefix { $0 == "`" }.count
            if ticks >= 3, !trimmed.dropFirst(ticks).contains("`") {
                let indent = line.prefix { $0 == " " }.count
                var code: [String] = []
                while i < lines.count {
                    let next = lines[i], bare = next.trimmingCharacters(in: .whitespaces)
                    i += 1
                    if bare.count >= ticks, bare.allSatisfy({ $0 == "`" }) { break }
                    code.append(String(next.dropFirst(min(indent, next.prefix { $0 == " " }.count))))
                }
                out.append(.code(code.joined(separator: "\n")))
                joins = false
            } else if let m = trimmed.wholeMatch(of: #/(\#{1,6})\s+(.*)/#) {
                out.append(.heading(m.1.count, String(m.2)))
                joins = false
            } else if trimmed.wholeMatch(of: #/-{3,}|\*{3,}|_{3,}/#) != nil {
                out.append(.rule)
                joins = false
            } else if let m = line.wholeMatch(of: #/(\s*)([-*+]|\d{1,9}[.)])\s+(?:\[([ xX])\]\s+)?(.*)/#) {
                let marker = m.2.count == 1 ? "•" : String(m.2)
                out.append(.item(indent: m.1.count, marker: marker, checked: m.3.map { $0 != " " }, text: trim(m.4)))
                joins = true
            } else if trimmed.hasPrefix(">") {
                let text = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if case .quote(let old)? = out.last, joins { out[out.count - 1] = .quote(old + "\n" + text) } else { out.append(.quote(text)) }
                joins = true
            } else if trimmed.hasPrefix("|"), trimmed.hasSuffix("|"), trimmed.count > 1 {
                let row = cells(trimmed)
                if case .table(let rows)? = out.last, joins {
                    if !row.allSatisfy({ $0.wholeMatch(of: #/:?-{3,}:?/#) != nil }) { out[out.count - 1] = .table(rows + [row]) }
                } else { out.append(.table([row])) }
                joins = true
            } else {
                switch out.last {
                case .paragraph(let old)? where joins:
                    out[out.count - 1] = .paragraph(old + "\n" + trim(line[...]))
                case .item(let indent, let marker, let checked, let old)? where joins:
                    out[out.count - 1] = .item(indent: indent, marker: marker, checked: checked, text: old + "\n" + trimmed)
                default:
                    out.append(.paragraph(trim(line[...])))
                }
                joins = true
            }
        }
        return out
    }

    private static func trim(_ text: Substring) -> String { text.trimmingCharacters(in: .whitespaces) }

    private static func cells(_ line: String) -> [String] {
        var out = [""], escaped = false
        for c in line.dropFirst().dropLast() {
            if c == "|" && !escaped { out.append(""); continue }
            if c == "|" { out[out.count - 1].removeLast() }
            out[out.count - 1].append(c)
            escaped = c == "\\" && !escaped
        }
        return out.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "<br>", with: "\n") }
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
