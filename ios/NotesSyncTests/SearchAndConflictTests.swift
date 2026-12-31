import XCTest
@testable import NotesSync

final class TextSearchTests: XCTestCase {
    private func marked(_ text: String, _ ranges: [Range<Int>]) -> [String] {
        let units = Array(text.utf16)
        return ranges.map { String(decoding: units[$0], as: UTF16.self) }
    }
    private func hit(_ query: String, _ title: String, _ body: String = "") -> TextSearch.Hit? {
        TextSearch.search(title: title, body: body, terms: TextSearch.terms(query))
    }
    private func titles(_ query: String, _ title: String) -> [String]? { hit(query, title).map { marked($0.title, $0.titleRanges) } }

    func testPlainText() {
        XCTAssertEqual(titles("mEETing", "Weekly Meeting"), ["Meeting"])
        XCTAssertEqual(titles("买菜", "周末买菜清单"), ["买菜"])
        XCTAssertEqual(titles("é", "CAFÉ"), ["É"])
        XCTAssertNil(hit("없음", "회의 메모", "본문"))
        XCTAssertNil(hit("  ", "회의"))
    }

    func testNormalizationAndSpaces() {
        XCTAssertEqual(titles("회의", "회의 메모".decomposedStringWithCanonicalMapping), ["회의"])
        XCTAssertEqual(titles("회의".decomposedStringWithCanonicalMapping, "회의 메모"), ["회의"])
        XCTAssertEqual(titles("회의메모", "오늘 회의 메모"), ["회의 메모"])
        XCTAssertEqual(titles("회의 메모", "오늘 회의메모"), ["회의메모"])
        XCTAssertNil(hit("회의", "", "회\n의"))
    }

    func testChoseong() {
        XCTAssertEqual(titles("ㅎㅇ", "주간 회의"), ["회의"])
        XCTAssertEqual(titles("ㅎㅇㅁㅁ", "회의 메모"), ["회의 메모"])
        XCTAssertEqual(titles("장ㅂㄱ", "장보기 목록"), ["장보기"])
        XCTAssertEqual(titles("ㅎㅇ", "ㅎㅇ 안녕"), ["ㅎㅇ"])
        XCTAssertEqual(titles("ㄳ", "감사 인사"), ["감사"])
        XCTAssertEqual(titles("ㄳ", "ㄳ"), ["ㄳ"])
        XCTAssertEqual(titles("ㅃ", "빵집"), ["빵"])
        XCTAssertNil(hit("ㅂ", "빵집"))
        XCTAssertEqual(titles("\u{1112}\u{110B}", "회의"), ["회의"])
        XCTAssertNil(hit("ㅏ", "가"))
    }

    func testAllTermsMustMatch() {
        XCTAssertNotNil(hit("회의 milk", "회의", "buy MILK"))
        XCTAssertNil(hit("회의 eggs", "회의", "buy milk"))
    }

    func testSnippets() throws {
        let body = String(repeating: "가", count: 200) + "\n장보기 목록\n" + String(repeating: "나", count: 300)
        let found = try XCTUnwrap(hit("ㅈㅂㄱ", "제목", body))
        XCTAssertEqual(marked(found.snippet, found.snippetRanges), ["장보기"])
        XCTAssertTrue(found.snippet.hasPrefix("…") && found.snippet.hasSuffix("…") && !found.snippet.contains("\n"))
        XCTAssertLessThanOrEqual(found.snippet.count, 162)
        XCTAssertEqual(hit("제목", "제목", "\n첫 줄\n둘째"), .init(title: "제목", titleRanges: [0..<2], snippet: "첫 줄 둘째", snippetRanges: []))
        XCTAssertEqual(hit("제목", "제목")?.snippet, "")
        let emoji = String(repeating: "😀", count: 100)
        XCTAssertFalse(try XCTUnwrap(hit("x", "", emoji + "x" + emoji)).snippet.contains("\u{FFFD}"))
    }

    func testFolders() {
        XCTAssertEqual(Set(TextSearch.folders([["iCloud", "일", "회의"], ["iCloud", "메모"]])), [["iCloud"], ["iCloud", "메모"], ["iCloud", "일"], ["iCloud", "일", "회의"]])
        XCTAssertEqual(TextSearch.folders([["b", "c"], ["a"]]), [["a"], ["b"], ["b", "c"]])
    }
}

final class ConflictTests: XCTestCase {
    private let mark = ".sync-conflict-20260102-030405-ABCDEFG"

    private func note(_ path: String, _ body: String? = "", inbox: Bool = false) -> Note {
        var parts = path.components(separatedBy: "/")
        let name = parts.removeLast()
        return Note(id: inbox ? "/inbox/" + path : path, folder: parts, fileName: name, title: NoteLogic.title(fromName: name),
                    modified: .distantPast, fileDate: .distantPast, size: 0, body: body, inInbox: inbox)
    }

    func testNames() {
        XCTAssertEqual(ConflictLogic.origin("회의-0a1b2c3d\(mark).md")?.date, "2026-01-02 03:04")
        XCTAssertEqual(ConflictLogic.origin("회의-0a1b2c3d\(mark).md")?.device, "ABCDEFG")
        XCTAssertEqual(ConflictLogic.origin("a.sync-conflict-20260102-030405-icloud.md")?.device, "icloud")
        XCTAssertNil(ConflictLogic.origin("a.md"))
        XCTAssertEqual(ConflictLogic.originalName("회의-0a1b2c3d\(mark).md"), "회의-0a1b2c3d.md")
        XCTAssertEqual(ConflictLogic.cloudName("a.md", date: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!), "a.sync-conflict-19700101-000000-icloud.md")
        XCTAssertFalse(NoteLogic.isConflict(NoteLogic.inboxName(title: "a.sync-conflict-b", hash: nil, date: Date())))
    }

    func testPairs() {
        let notes = [
            note("일/회의-0a1b2c3d.md"), note("일/회의-0a1b2c3d\(mark).md"), note("옛/장보기-11111111\(mark).md"), note("새/장보기-11111111.md"),
            note("일/없음-22222222\(mark).md"), note("m.md", inbox: true), note("m\(mark).md", inbox: true), note("m\(mark).md")
        ]
        XCTAssertEqual(ConflictLogic.pair(notes).map(\.original?.id), ["일/회의-0a1b2c3d.md", "새/장보기-11111111.md", nil, "/inbox/m.md", nil])
    }

    func testPlans() {
        let copy = note("회의-0a1b2c3d\(mark).md", "# 회의\n사본\n"), conflict = Conflict(copy: copy, original: note("회의-0a1b2c3d.md", "# 회의\n원본\n"))
        XCTAssertEqual(ConflictLogic.plan(conflict, .keepOriginal), .init())
        XCTAssertEqual(ConflictLogic.plan(conflict, .keepConflict), .init(text: "회의 (병합)\n사본"))
        XCTAssertEqual(ConflictLogic.plan(conflict, .keepBoth), .init(text: "회의 (충돌 사본)\n사본"))
        XCTAssertEqual(ConflictLogic.plan(conflict, .merge("둘 다")), .init(text: "회의 (병합)\n\n둘 다"))
        XCTAssertEqual(ConflictLogic.plan(conflict, .merge("# 회의\r\n원본")), .init())
        XCTAssertFalse(conflict.identical)
        XCTAssertTrue(Conflict(copy: copy, original: note("x.md", "# 회의\n사본")).identical)
        XCTAssertFalse(Conflict(copy: copy, original: note("x.md", nil)).ready)
        XCTAssertEqual(ConflictLogic.mergeStart(Conflict(copy: copy, original: nil)), "# 회의\n사본")
        let inbox = Conflict(copy: note("m\(mark).md", "b", inbox: true), original: note("m.md", "a", inbox: true))
        XCTAssertEqual(ConflictLogic.plan(inbox, .keepConflict), .init(text: "m (병합)\n\nb", archiveOriginal: true))
        XCTAssertEqual(ConflictLogic.plan(inbox, .keepBoth), .init(text: "m (충돌 사본)\n\nb"))
        XCTAssertEqual(ConflictLogic.titled("회의 (병합)\nx", "회의", ConflictLogic.merged), "회의 (병합)\nx")
    }

    func testDiff() {
        XCTAssertEqual(ConflictLogic.diff("제목\n우유\n빵\n끝", "제목\n우유\n달걀\n끝\n"), [
            .init(side: .both, text: "제목"), .init(side: .both, text: "우유"), .init(side: .original, text: "빵"), .init(side: .conflict, text: "달걀"), .init(side: .both, text: "끝")
        ])
        let long = (0..<3000).map { "a\($0)" }.joined(separator: "\n"), other = (0..<3000).map { "b\($0)" }.joined(separator: "\n")
        XCTAssertEqual(ConflictLogic.diff(long, other).count, 6000)
        XCTAssertEqual(ConflictLogic.mergeStart(Conflict(copy: note("m\(mark).md", "a\nc\nd"), original: note("m.md", "a\nb\nd"))), "a\nb\nc\nd")
    }

    func testResolveKeepsAllText() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), files = FileManager.default
        defer { try? files.removeItem(at: root) }
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func texts(_ path: String) -> [String] {
            let all = files.enumerator(at: root.appendingPathComponent(path), includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            return all.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.sorted()
        }
        try write("notes/일/회의-0a1b2c3d.md", "원본")
        try write("notes/일/회의-0a1b2c3d\(mark).md", "사본")
        try write("inbox/장보기.md", "우유")
        try write("inbox/장보기\(mark).md", "달걀")
        let folder = NotesFolder(root: root)
        var scan = try folder.scan()
        XCTAssertEqual(scan.pending, 2)
        XCTAssertEqual(scan.conflicts.map(\.original?.body), ["원본", "우유"])

        // The archive cannot be created: the text is sent, and the copy stays.
        try write(".conflicts-resolved", "in the way")
        XCTAssertThrowsError(try folder.resolve(scan.conflicts[0], .keepBoth))
        XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("notes/일/회의-0a1b2c3d\(mark).md").path))
        try files.removeItem(at: root.appendingPathComponent(".conflicts-resolved"))

        XCTAssertFalse(try folder.resolve(scan.conflicts[0], .keepOriginal))
        XCTAssertEqual(texts(".conflicts-resolved"), ["사본"])
        XCTAssertEqual(texts("notes"), ["원본"])
        XCTAssertThrowsError(try folder.resolve(scan.conflicts[0], .keepConflict), "already resolved")
        XCTAssertTrue(try folder.resolve(scan.conflicts[1], .keepConflict))
        XCTAssertEqual(texts(".conflicts-resolved"), ["달걀", "사본", "우유"])
        XCTAssertEqual(texts("inbox"), ["장보기 (병합)\n\n달걀\n", "회의 (충돌 사본)\n\n사본\n"])
        scan = try folder.scan(previous: scan.notes)
        XCTAssertEqual(scan.conflicts, [])
        XCTAssertEqual(scan.pending, 2)
    }
}

final class RecentNotesTests: XCTestCase {
    func testLinks() {
        for link in [DeepLink.new, .note("iCloud/메모/a?b#c %25 회의-0a1b2c3d.md")] { XCTAssertEqual(DeepLink(link.url), link) }
        for bad in ["notessync://note", "notessync://note/", "notessync://x", "https://new"] { XCTAssertNil(DeepLink(URL(string: bad)!)) }
    }

    func testSnapshot() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(RecentNotes.read(from: nil))
        XCTAssertNil(RecentNotes.read(from: file))
        let recent = RecentNotes(items: [.init(id: "a.md", title: "회의", preview: "본문", modified: Date(timeIntervalSince1970: 1.5))])
        try recent.write(to: file)
        XCTAssertEqual(RecentNotes.read(from: file), recent)
    }

    func testPreview() {
        XCTAssertEqual(NoteLogic.preview(title: "회의", body: "# 회의\n\n- [x] **우유** \\*\n> 인용\n"), "우유 * 인용")
        XCTAssertEqual(NoteLogic.preview(title: "다른 제목", body: "첫 줄"), "첫 줄")
    }
}
