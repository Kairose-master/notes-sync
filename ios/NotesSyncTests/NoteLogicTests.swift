import XCTest
@testable import NotesSync

final class NoteLogicTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    func testFrontMatter() {
        let p = NoteLogic.parse("---\ntitle: \"a\\\"b 한글\"\nfolder: \"iCloud/x\"\nmodified: 1970-01-01T00:00:01.000Z\nnote_id: \"x-coredata://1/p1\"\n---\n\nhi\n")
        XCTAssertEqual(p, .init(title: "a\"b 한글", folder: "iCloud/x", modified: Date(timeIntervalSince1970: 1), noteID: "x-coredata://1/p1", body: "hi\n"))
        XCTAssertEqual(NoteLogic.parse("---\r\nnote_id: \"p\"\r\n---\r\n\r\nx").body, "x")
        for plain in ["---\ntags: x\n---\nhi", "hi", "", "---\nnote_id: \"open\""] {
            XCTAssertEqual(NoteLogic.parse(plain).body, plain)
            XCTAssertNil(NoteLogic.parse(plain).noteID)
        }
    }

    func testNames() {
        XCTAssertEqual(NoteLogic.hash(fromName: "제목-0A1b2c3d.md"), "0a1b2c3d")
        XCTAssertNil(NoteLogic.hash(fromName: "제목-0a1b2c3.md"))
        let conflict = "제목-0a1b2c3d.sync-conflict-20261231-101010-ABCDEFG.md"
        XCTAssertTrue(NoteLogic.isConflict(conflict))
        XCTAssertEqual(NoteLogic.hash(fromName: conflict), "0a1b2c3d")
        XCTAssertEqual(NoteLogic.title(fromName: conflict), "제목")
        XCTAssertEqual(["a.md", "b.TXT", ".h.md", "c.pdf", "~syncthing~x.md", ".syncthing.a.md.tmp"].filter(NoteLogic.isNoteFile), ["a.md", "b.TXT"])
        XCTAssertEqual(NoteLogic.placeholderTarget(".a.md.icloud"), "a.md")
        XCTAssertNil(NoteLogic.placeholderTarget("a.md"))
    }

    func testSanitize() {
        XCTAssertEqual(NoteLogic.sanitize("  a/b\\c:d*e?\"<>|\n한글 中文. "), "abcde 한글 中文")
        XCTAssertEqual(NoteLogic.sanitize("../.."), "Untitled")
        XCTAssertEqual(NoteLogic.sanitize(String(repeating: "가", count: 99)).count, 40)
        XCTAssertEqual(NoteLogic.sanitize(String(repeating: "a", count: 99)).count, 60)
    }

    func testInboxNames() {
        let date = Date(timeIntervalSince1970: 0.123)
        XCTAssertEqual(NoteLogic.inboxName(title: "회의/록", hash: "0a1b2c3d", date: date, timeZone: utc), "19700101-000000123-회의록-0a1b2c3d.md")
        let new = NoteLogic.inboxName(title: "Meeting-20261231", hash: nil, date: date, timeZone: utc)
        XCTAssertEqual(new, "19700101-000000123-Meeting-20261231_.md")
        XCTAssertNil(NoteLogic.hash(fromName: new))
        XCTAssertNil(NoteLogic.hash(fromName: NoteLogic.inboxName(title: "", hash: nil, date: date, timeZone: utc)))
    }

    func testDecideSave() {
        let old = "# T\n\nmilk\n"
        XCTAssertEqual(NoteLogic.decideSave(original: old, edited: old), .unchanged)
        XCTAssertEqual(NoteLogic.decideSave(original: old, edited: "# T\n\nmilk\n\n  "), .unchanged)
        XCTAssertEqual(NoteLogic.decideSave(original: old, edited: " \n"), .unchanged)
        XCTAssertEqual(NoteLogic.decideSave(original: old, edited: "# T\r\n\r\nmilk\r\n\r\neggs\r\n"), .append("eggs"))
        XCTAssertEqual(NoteLogic.decideSave(original: old, edited: "# T\n\nmilk\n  - eggs"), .append("  - eggs"))
        XCTAssertEqual(NoteLogic.decideSave(original: old, edited: "# T\n\nmilk and eggs"), .append(" and eggs"))
        XCTAssertEqual(NoteLogic.decideSave(original: old, edited: "# T\n\nsoy milk\neggs"), .newNote("# T\n\nsoy milk\neggs"))
        XCTAssertEqual(NoteLogic.decideSave(original: old, edited: "# T"), .newNote("# T"))
        XCTAssertEqual(NoteLogic.decideSave(original: "", edited: "\n\nx"), .append("x"))
        XCTAssertEqual(NoteLogic.decideSave(original: "👩", edited: "👩\u{200D}💻"), .newNote("👩\u{200D}💻"))
        XCTAssertEqual(NoteLogic.firstLine("\n ## 제목 \nx"), "제목")
    }

    func testMarkdown() {
        let text = "# T\n\na  \nb\n\n- [x] done  \n  more\n  - sub\n1. one\n\n> q\n> r\n\n```\nx\n\ny\n```\n\n| a | b\\|c |\n| --- | --- |\n| 1 | 2<br>3 |\n\n---\n#tag"
        XCTAssertEqual(Markdown.blocks(text), [
            .heading(1, "T"), .paragraph("a\nb"),
            .item(indent: 0, marker: "•", checked: true, text: "done\nmore"),
            .item(indent: 2, marker: "•", checked: nil, text: "sub"),
            .item(indent: 0, marker: "1.", checked: nil, text: "one"),
            .quote("q\nr"), .code("x\n\ny"), .table([["a", "b|c"], ["1", "2\n3"]]), .rule, .paragraph("#tag")
        ])
        XCTAssertEqual(String(Markdown.inline("**a** *b*\n\\*c <https://x.y>").characters), "a b\n*c https://x.y")
        XCTAssertEqual(Markdown.blocks("```\nopen"), [.code("open")])
    }
}

final class NotesFolderTests: XCTestCase {
    private var root: URL!
    private let header = "---\ntitle: \"제목\"\nmodified: 2026-01-01T00:00:00.000Z\nnote_id: \"p1\"\n---\n\n"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("notes/iCloud/메모"), withIntermediateDirectories: true)
        try write("notes/iCloud/메모/제목-0a1b2c3d.md", header + "hello\n")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func write(_ path: String, _ text: String) throws { try Data(text.utf8).write(to: root.appendingPathComponent(path)) }

    func testScanAndSend() throws {
        let folder = NotesFolder(root: root)
        try write("notes/iCloud/.later-11111111.md.icloud", "bplist")
        try write("notes/iCloud/x-22222222.sync-conflict-20260101-000000-AAAAAAA.md", "c")
        var scan = try folder.scan()
        XCTAssertEqual(scan.notes.count, 3)
        XCTAssertEqual(scan.waiting, 1)
        XCTAssertEqual(scan.pending, 0)
        XCTAssertEqual(scan.notes.filter(\.isConflict).count, 1)
        let note = try XCTUnwrap(scan.notes.first { $0.hash == "0a1b2c3d" })
        XCTAssertEqual(note.title, "제목")
        XCTAssertEqual(note.body, "hello\n")
        XCTAssertEqual(try folder.load(note).body, "hello\n")

        let name = try folder.send("more", title: note.title, hash: note.hash)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("inbox/" + name), encoding: .utf8), "more\n")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("inbox/.done"), withIntermediateDirectories: true)
        try write("notes/iCloud/메모/제목-0a1b2c3d.md", header + "changed text\n")
        scan = try folder.scan(previous: scan.notes)
        XCTAssertEqual(scan.pending, 1)
        XCTAssertEqual(scan.notes.first { $0.hash == "0a1b2c3d" }?.body, "changed text\n")
        let date = Date()
        try folder.send("a", title: "t", hash: nil, date: date)
        XCTAssertThrowsError(try folder.send("b", title: "t", hash: nil, date: date))
    }

    func testMissingNotesFolder() throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent("notes"))
        XCTAssertFalse(try NotesFolder(root: root).scan().hasNotesFolder)
    }
}
