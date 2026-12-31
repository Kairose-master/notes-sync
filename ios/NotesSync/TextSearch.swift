import Foundation

/// Text search with the same rules as TextSearch.kt. No file access here.
///
/// Text is compared in NFC, without case, and spaces are ignored. A choseong
/// letter such as "ㅎ" also matches any syllable that starts with it.
enum TextSearch {
    /// The strings are in NFC; the ranges are UTF-16 positions in them.
    struct Hit: Equatable, Sendable {
        var title: String
        var titleRanges: [Range<Int>]
        var snippet: String
        var snippetRanges: [Range<Int>]
    }

    /// One word of the query. Any of the variants may match.
    struct Term: Sendable { let variants: [[UInt16]] }

    private static let choseong = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".utf16)
    /// Korean keyboards join some consonants, for example ㄱ and ㅅ to ㄳ.
    private static let clusters: [UInt16: [UInt16]] = Dictionary(uniqueKeysWithValues: [
        "ㄳㄱㅅ", "ㄵㄴㅈ", "ㄶㄴㅎ", "ㄺㄹㄱ", "ㄻㄹㅁ", "ㄼㄹㅂ", "ㄽㄹㅅ", "ㄾㄹㅌ", "ㄿㄹㅍ", "ㅀㄹㅎ", "ㅄㅂㅅ"
    ].map { let u = Array($0.utf16); return (u[0], Array(u[1...])) })

    private static let before = 30, snippetLength = 160

    static func terms(_ query: String) -> [Term] {
        query.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).map { word in
            let plain = word.utf16.map { (0x1100...0x1112).contains($0) ? choseong[Int($0) - 0x1100] : fold($0) }
            let split = plain.flatMap { clusters[$0] ?? [$0] }
            return Term(variants: split == plain ? [plain] : [plain, split])
        }
    }

    private static func fold(_ unit: UInt16) -> UInt16 {
        if unit < 128 { return (65...90).contains(unit) ? unit + 32 : unit }
        // Hangul and Han have no case.
        if unit >= 0x2E80 && unit < 0xFF00 { return unit }
        guard let scalar = Unicode.Scalar(unit) else { return unit }
        let lower = scalar.properties.lowercaseMapping.utf16
        return lower.count == 1 ? lower.first! : unit
    }

    private static func matches(_ query: UInt16, _ unit: UInt16) -> Bool {
        if query == unit { return true }
        if unit < 128 { return (65...90).contains(unit) && query == unit + 32 }
        if (0xAC00...0xD7A3).contains(unit) {
            return (0x3131...0x314E).contains(query) && choseong[Int(unit - 0xAC00) / 588] == query
        }
        return query == fold(unit)
    }

    private static func isSpace(_ unit: UInt16) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0xA0 || unit == 0x3000 }

    /// The end of a match that starts exactly at `start`. Spaces in the text are skipped, but not line breaks.
    private static func matchEnd(_ text: UnsafeBufferPointer<UInt16>, _ start: Int, _ term: [UInt16]) -> Int? {
        var i = start, k = 0
        while true {
            if !matches(term[k], text[i]) { return nil }
            i += 1; k += 1
            if k == term.count { return i }
            while i < text.count, isSpace(text[i]) { i += 1 }
            if i >= text.count { return nil }
        }
    }

    private static func find(_ text: [UInt16], _ term: Term, _ range: Range<Int>) -> Range<Int>? {
        text.withUnsafeBufferPointer { buffer in
            for i in range {
                for variant in term.variants { if let end = matchEnd(buffer, i, variant) { return i..<end } }
            }
            return nil
        }
    }

    /// All matches that start in the range, in order and merged where they touch.
    private static func ranges(_ text: [UInt16], _ terms: [Term], _ range: Range<Int>) -> [Range<Int>] {
        var all: [Range<Int>] = []
        for term in terms {
            var at = range.lowerBound
            while at < range.upperBound, let found = find(text, term, at..<range.upperBound) {
                all.append(found)
                at = found.upperBound
            }
        }
        var out: [Range<Int>] = []
        for item in all.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, item.lowerBound <= last.upperBound {
                out[out.count - 1] = last.lowerBound..<max(last.upperBound, item.upperBound)
            } else { out.append(item) }
        }
        return out
    }

    /// Nil unless every term is in the title or in the body.
    static func search(title: String, body: String, terms: [Term]) -> Hit? {
        if terms.isEmpty { return nil }
        let title = title.precomposedStringWithCanonicalMapping
        let name = Array(title.utf16), text = Array(body.precomposedStringWithCanonicalMapping.utf16)
        var first: Int?
        for term in terms {
            let inBody = find(text, term, text.indices)
            if inBody == nil && find(name, term, name.indices) == nil { return nil }
            if let start = inBody?.lowerBound { first = min(first ?? start, start) }
        }
        let (snippet, found) = snippet(text, first, terms)
        return Hit(title: title, titleRanges: ranges(name, terms, name.indices), snippet: snippet, snippetRanges: found)
    }

    private static func isBlank(_ unit: UInt16) -> Bool { isSpace(unit) || unit == 0x0A || unit == 0x0D }

    private static func snippet(_ text: [UInt16], _ match: Int?, _ terms: [Term]) -> (String, [Range<Int>]) {
        var start = max(0, (match ?? 0) - before)
        while start < match ?? text.count, isBlank(text[start]) { start += 1 }
        if start > 0, start < text.count, UTF16.isTrailSurrogate(text[start]) { start -= 1 }
        var end = min(text.count, start + snippetLength)
        if end < text.count, end > start, UTF16.isLeadSurrogate(text[end - 1]) { end -= 1 }
        let head = text[..<start].allSatisfy(isBlank) ? "" : "…", tail = end < text.count ? "…" : ""
        // One unit for another, so that positions stay the same.
        let middle = String(decoding: text[start..<end].map { isBlank($0) ? 0x20 : $0 }, as: UTF16.self)
        guard match != nil else { return (head + middle + tail, []) }
        let shift = head.utf16.count - start
        return (head + middle + tail, ranges(text, terms, start..<end).map { ($0.lowerBound + shift)..<(min($0.upperBound, end) + shift) })
    }

    /// Every folder that has notes, and the folders above them.
    static func folders(_ paths: [[String]]) -> [[String]] {
        var all: Set<[String]> = []
        for path in Set(paths) { for n in path.indices { all.insert(Array(path[...n])) } }
        return all.sorted { a, b in
            for (x, y) in zip(a, b) where x != y { return x.localizedStandardCompare(y) == .orderedAscending }
            return a.count < b.count
        }
    }
}
