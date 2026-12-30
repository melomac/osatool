import Foundation
@testable import osatool
import Testing

// MARK: - The `terminology` command

/**
 `terminology list` and `terminology delete` work on the user's file
 of learned terminology. A test gives a file of its own, with three
 dictionaries:

 ```
 Numbers    no identifier, no file           1 term
 Pages      /Applications/Pages.app          10 terms
 Pages      /Volumes/Old/Pages.app           1 term      another application of the same name
 ```
 */
private struct SavedFile {
    let root: URL
    let file: URL

    init() throws {
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-terminology-\(UUID().uuidString)")
        self.file = self.root.appendingPathComponent("terminology.json")
        try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        try self.write()
    }

    /** Writes the three dictionaries. */
    func write() throws {
        let terms = (0 ..< 10).map { #"{ "code": "T00\#($0)", "name": "term \#($0)" }"# }.joined(separator: ", ")
        try Data("""
        { "schema_version": 1, "system": "Version 27.3", "dictionaries": [
          { "name": "Numbers", "terms": [{ "code": "NmTb", "name": "table" }] },
          { "name": "Pages", "id": "com.apple.iWork.Pages", "sources": ["/Applications/Pages.app/Contents/Resources/Pages.sdef"], "terms": [\(terms)] },
          { "name": "Pages", "sources": ["/Volumes/Old/Pages.app/Contents/Resources/Pages.sdef"], "terms": [{ "code": "pTxt", "name": "main text" }] }
        ] }
        """.utf8).write(to: self.file)
    }

    /** The dictionaries of the file: the name of each, with the first file that it was read from. */
    func names() throws -> [String] {
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: self.file)) as? [String: Any]
        return (saved?["dictionaries"] as? [[String: Any]] ?? []).map { dictionary in
            let source = (dictionary["sources"] as? [String])?.first.map { " " + $0.components(separatedBy: "/Contents/")[0] } ?? ""
            return (dictionary["name"] as? String ?? "?") + source
        }
    }

    var isThere: Bool {
        FileManager.default.fileExists(atPath: self.file.path)
    }

    func remove() {
        try? FileManager.default.removeItem(at: self.root)
    }
}

@Test func `terminology list prints the dictionaries that were learned`() throws {
    let saved = try SavedFile()
    defer { saved.remove() }
    let list = runTool(["terminology", "list"], learned: saved.file)
    #expect(list.code == 0, "\(list.error)")
    // The numbers are in line on their right side, and a dictionary with no file has no last text.
    #expect(list.output == """
    Numbers  -                      0 commands   1 terms  0 enumerators
    Pages    com.apple.iWork.Pages  0 commands  10 terms  0 enumerators  /Applications/Pages.app
    Pages    -                      0 commands   1 terms  0 enumerators  /Volumes/Old/Pages.app
    3 dictionaries in \(saved.file.path)

    """)

    // Nothing was learned: the file is not there.
    let none = runTool(["terminology", "list"], learned: saved.root.appendingPathComponent("none.json"))
    #expect(none.code == 0 && none.output == "0 dictionaries in \(saved.root.path)/none.json\n")

    // A tool with no place for its file, and a file that is not one of the tool.
    let nowhere = runTool(["terminology", "list"], learned: nil)
    #expect(nowhere.code == 1 && nowhere.output.isEmpty && nowhere.error == "there is no place for the saved terminology\n")
    let broken = saved.root.appendingPathComponent("broken.json")
    try Data("{ not a file of the tool".utf8).write(to: broken)
    let unread = runTool(["terminology", "list"], learned: broken)
    #expect(unread.code == 1 && unread.output.isEmpty && unread.error.hasPrefix("\(broken.path): parse terminology store: "), "\(unread.error)")
}

/** Anyone can write a file of dictionaries: in a terminal, a name cannot change how the lines are shown. */
@Test func `terminology list marks a character of a name that a terminal would obey`() throws {
    let saved = try SavedFile()
    defer { saved.remove() }
    try Data(#"{ "schema_version": 1, "dictionaries": [{ "name": "Bad\u001b[2JName", "terms": [{ "code": "NmTb", "name": "table" }] }] }"#.utf8).write(to: saved.file)
    let kept = runTool(["terminology", "list"], learned: saved.file)
    #expect(kept.output.contains("Bad\u{1B}[2JName"))
    let shown = runTool(["terminology", "list"], learned: saved.file, terminal: true)
    #expect(shown.code == 0 && !shown.output.contains("\u{1B}") && shown.output.contains("Bad"), "\(shown.output)")
}

@Test func `terminology delete takes a dictionary by its name, by its identifier or by its place`() throws {
    let saved = try SavedFile()
    defer { saved.remove() }

    // A name, whatever the case of its letters.
    let byName = runTool(["terminology", "delete", "numbers"], learned: saved.file)
    #expect(byName.code == 0, "\(byName.error)")
    #expect(byName.output == "Numbers: deleted\n2 dictionaries saved in \(saved.file.path)\n")
    #expect(try saved.names() == ["Pages /Applications/Pages.app", "Pages /Volumes/Old/Pages.app"])
    // The file stays one that a person reads, and it keeps the system that it tells.
    let text = try String(contentsOf: saved.file, encoding: .utf8)
    #expect(text.hasPrefix("{\n") && text.contains(#""system": "Version 27.3""#))

    // The place of one of two applications of one name: the other one stays.
    let byPlace = runTool(["terminology", "delete", "/Volumes/Old/Pages.app/"], learned: saved.file)
    #expect(byPlace.output == "Pages: deleted (/Volumes/Old/Pages.app)\n1 dictionaries saved in \(saved.file.path)\n")
    #expect(try saved.names() == ["Pages /Applications/Pages.app"])

    // The identifier of the application. No dictionary is left: the file is deleted.
    let byIdentifier = runTool(["terminology", "delete", "COM.APPLE.IWORK.PAGES"], learned: saved.file)
    #expect(byIdentifier.output == "Pages: deleted (/Applications/Pages.app)\nno dictionaries left in \(saved.file.path)\n")
    #expect(!saved.isThere)

    // The name of two dictionaries deletes both, and the file of a dictionary names it too.
    try saved.write()
    let both = runTool(["terminology", "delete", "Pages"], learned: saved.file)
    #expect(both.output == "Pages: deleted (/Applications/Pages.app)\nPages: deleted (/Volumes/Old/Pages.app)\n1 dictionaries saved in \(saved.file.path)\n")
    try saved.write()
    let byFile = runTool(["terminology", "delete", "/Applications/Pages.app/Contents/Resources/Pages.sdef", "Numbers"], learned: saved.file)
    #expect(byFile.code == 0, "\(byFile.error)")
    #expect(try saved.names() == ["Pages /Volumes/Old/Pages.app"])
}

@Test func `terminology delete deletes nothing when a name is not one of a dictionary`() throws {
    let saved = try SavedFile()
    defer { saved.remove() }
    let before = try Data(contentsOf: saved.file)
    let result = runTool(["terminology", "delete", "Numbers", "Keynote"], learned: saved.file)
    #expect(result.code == 1 && result.output.isEmpty)
    #expect(result.error == "no dictionary named \"Keynote\" in \(saved.file.path)\n")
    #expect(try Data(contentsOf: saved.file) == before)
    // A part of a name is not the name, and a name is not a place.
    #expect(runTool(["terminology", "delete", "Page"], learned: saved.file).code == 1)
    #expect(runTool(["terminology", "delete", "/Applications"], learned: saved.file).code == 1)
    #expect(try Data(contentsOf: saved.file) == before)
}

@Test func `terminology delete with all deletes every dictionary, and the file`() throws {
    let saved = try SavedFile()
    defer { saved.remove() }
    let all = runTool(["terminology", "delete", "--all"], learned: saved.file)
    #expect(all.code == 0, "\(all.error)")
    #expect(all.output == """
    Numbers: deleted
    Pages: deleted (/Applications/Pages.app)
    Pages: deleted (/Volumes/Old/Pages.app)
    no dictionaries left in \(saved.file.path)

    """)
    #expect(!saved.isThere)
    // Nothing is left to delete: it is no error.
    let again = runTool(["terminology", "delete", "--all"], learned: saved.file)
    #expect(again.code == 0 && again.output == "no dictionaries left in \(saved.file.path)\n")

    // The command line names dictionaries, or all of them.
    try saved.write()
    #expect(runTool(["terminology", "delete"], learned: saved.file).code == 64)
    #expect(runTool(["terminology", "delete", "--all", "Pages"], learned: saved.file).code == 64)
    #expect(try saved.names().count == 3)
}

/** `learn` was a command of the tool itself: it is one of `terminology` now. */
@Test func `learn is a command of terminology only`() {
    #expect(runTool(["learn", "/Applications"]).code == 64)
    let help = runTool(["terminology", "--help"]).output
    for command in ["learn", "list", "delete"] {
        #expect(help.contains("\n  \(command) "), "\(command)")
    }
    #expect(runTool(["--help"]).output.contains("\n  terminology "))
    #expect(!runTool(["--help"]).output.contains("\n  learn "))
}
