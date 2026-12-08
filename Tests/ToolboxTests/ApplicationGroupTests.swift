import Foundation
@testable import osatool
import Testing

// MARK: - The file that the tool shares with an application

/**
 The tool keeps its learned terminology in the folder of an
 application group when it can use one (see `ApplicationGroup`):

 ```
 the signature claims the group, and the group      the folder of the group: a command that reads needs
 starts with the team of the signature              the folder to be there, and `learn` has it made
 anything else                                      no group: the tool keeps its own file
 ```

 A test gives the groups and the team that a signature would have, and
 a folder of its own in place of `~/Library/Group Containers`.
 */
@Test func `the tool uses a group that its signature claims, when the folder is there and the team is its own`() throws {
    let containers = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-groups-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: containers) }
    for group in ["TEAM123456.com.example.tool", "OTHER98765.com.example.tool"] {
        try FileManager.default.createDirectory(at: containers.appendingPathComponent(group), withIntermediateDirectories: true)
    }
    // A file with the name of a group is not the folder of a group.
    try Data().write(to: containers.appendingPathComponent("TEAM123456.com.example.file"))
    var asked = 0
    func group(_ claimed: [String], team: String?, needsFolder: Bool = true) -> String? {
        ApplicationGroup.group(claimed: claimed, team: { asked += 1
            return team
        }, containers: containers, needsFolder: needsFolder)
    }

    #expect(group(["TEAM123456.com.example.tool"], team: "TEAM123456") == "TEAM123456.com.example.tool")
    #expect(asked == 1)

    // No group is claimed, or the folder of the group is not there: the team is not asked.
    #expect(group([], team: "TEAM123456") == nil)
    #expect(group(["TEAM123456.com.example.none"], team: "TEAM123456") == nil)
    #expect(group(["TEAM123456.com.example.file"], team: "TEAM123456") == nil)
    #expect(group(["", "../TEAM123456.com.example.tool", "TEAM123456.com.example.tool/Library"], team: "TEAM123456") == nil)
    #expect(asked == 1)

    // The group of another team, and a tool that no team signed: the system would refuse, or ask the user.
    #expect(group(["OTHER98765.com.example.tool"], team: "TEAM123456") == nil)
    #expect(group(["TEAM123456.com.example.tool"], team: nil) == nil)
    #expect(group(["TEAM123456.com.example.tool"], team: "") == nil)
    // The team is the start of the group up to the dot, not some of its letters.
    #expect(group(["TEAM123456.com.example.tool"], team: "TEAM1234") == nil)

    // The first group that can be used is the one, and the team is asked one time for all of them.
    asked = 0
    #expect(group(["OTHER98765.com.example.tool", "TEAM123456.com.example.none", "TEAM123456.com.example.tool"], team: "TEAM123456") == "TEAM123456.com.example.tool")
    #expect(asked == 1)

    // `learn` has the folder made: a group whose folder is not there is the one, when the team is its own.
    asked = 0
    #expect(group(["OTHER98765.com.example.tool", "TEAM123456.com.example.none", "TEAM123456.com.example.tool"], team: "TEAM123456", needsFolder: false) == "TEAM123456.com.example.none")
    #expect(asked == 1)
    #expect(group(["OTHER98765.com.example.none"], team: "TEAM123456", needsFolder: false) == nil)
    #expect(group(["TEAM123456.com.example.none"], team: nil, needsFolder: false) == nil)
    #expect(group(["", "../TEAM123456.com.example.none"], team: "TEAM123456", needsFolder: false) == nil)
    #expect(!FileManager.default.fileExists(atPath: containers.appendingPathComponent("TEAM123456.com.example.none").path), "nothing is made here")
}

/** The tests are not signed for a group: they keep the file of the tool alone. */
@Test func `a tool that claims no group keeps its own file`() {
    #expect(ApplicationGroup.claimedGroups().isEmpty)
    #expect(ApplicationGroup.terminologyFile(making: false) == nil)
    #expect(ApplicationGroup.terminologyFile(making: true) == nil)
    #expect(Streams.standard.learnedTerminology == Streams.ownTerminology)
    // `learn` is given no other place: it saves in the same file.
    #expect(Streams.standard.terminologyPlace?() == nil)
    #expect(Streams.ownTerminology?.path.hasSuffix("/Library/Application Support/osatool/terminology.json") == true)
}

/**
 An application that shares the file keeps two applications of one
 name apart. `learn` leaves both in the file, and replaces both when
 it learns an application of that name.
 */
@Test func `learn keeps two dictionaries of one name that it does not learn again`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-learn-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let saved = root.appendingPathComponent("terminology.json")
    try Data("""
    { "schema_version": 1, "dictionaries": [
      { "name": "Pages", "sources": ["/Applications/Pages.app"], "terms": [{ "code": "pTxt", "name": "body text" }] },
      { "name": "Pages", "sources": ["/Volumes/Old/Pages.app"], "terms": [{ "code": "pTxt", "name": "main text" }] },
      { "name": "Numbers", "terms": [{ "code": "NmTb", "name": "table" }] }
    ] }
    """.utf8).write(to: saved)
    func names() throws -> [String] {
        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: saved)) as? [String: Any]
        return (file?["dictionaries"] as? [[String: Any]] ?? []).map { dictionary in
            let terms = dictionary["terms"] as? [[String: String]] ?? []
            return "\(dictionary["name"] as? String ?? "?"): \(terms.compactMap { $0["name"] }.joined(separator: ", "))"
        }
    }
    func definition(_ name: String, _ word: String) throws -> String {
        let file = root.appendingPathComponent("\(name).sdef")
        try Data(#"<dictionary><suite name="S" code="SSSS"><class name="\#(word)" code="pTxt"/></suite></dictionary>"#.utf8).write(to: file)
        return file.path
    }

    // Another application is learned: the two of one name stay, in their order.
    let other = try runTool(["terminology", "learn", definition("Keynote", "slide text")], learned: saved)
    #expect(other.code == 0, "\(other.error)")
    #expect(other.output.contains("4 dictionaries saved in \(saved.path)\n"))
    #expect(try names() == ["Keynote: slide text", "Numbers: table", "Pages: body text", "Pages: main text"])

    // An application of that name is learned: it takes the place of both.
    let same = try runTool(["terminology", "learn", definition("Pages", "page text")], learned: saved)
    #expect(same.code == 0, "\(same.error)")
    #expect(try names() == ["Keynote: slide text", "Numbers: table", "Pages: page text"])
}

/**
 The tool makes the folder of its group the first time it learns
 there. The dictionaries that it saved before, in its own file, are
 saved in the new file with the ones that it learns: nothing is lost
 when the tool changes its file. It happens one time: the own file is
 not read when the new file is there.

 A test gives the place that `Streams.standard` would give.
 */
@Test func `learn takes the dictionaries of its earlier file to a place that is new`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-place-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("group"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let own = root.appendingPathComponent("own.json")
    let shared = root.appendingPathComponent("group/terminology.json")
    let earlier = #"{ "schema_version": 1, "dictionaries": [{ "name": "Numbers", "terms": [{ "code": "NmTb", "name": "table" }] }] }"#
    try Data(earlier.utf8).write(to: own)
    func names(_ file: URL) throws -> [String] {
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        return (saved?["dictionaries"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
    }
    func definition(_ name: String) throws -> String {
        let file = root.appendingPathComponent("\(name).sdef")
        try Data(#"<dictionary><suite name="S" code="SSSS"><class name="thing" code="thng"/></suite></dictionary>"#.utf8).write(to: file)
        return file.path
    }

    // The place is new: the dictionary of the own file comes along, and the tool says so.
    let first = try runTool(["terminology", "learn", definition("Keynote")], learned: own, place: { TerminologyPlace(file: shared, earlier: own) })
    #expect(first.code == 0, "\(first.error)")
    #expect(first.output.hasSuffix("1 dictionaries copied from \(own.path)\n2 dictionaries saved in \(shared.path)\n"), "\(first.output)")
    #expect(try names(shared) == ["Keynote", "Numbers"])
    #expect(try String(contentsOf: own, encoding: .utf8) == earlier, "the own file stays as it is")

    // The file of the place is there: the own file is not read again, though it has another dictionary now.
    try Data(#"{ "schema_version": 1, "dictionaries": [{ "name": "Old", "terms": [{ "code": "OldT", "name": "old" }] }] }"#.utf8).write(to: own)
    let second = try runTool(["terminology", "learn", definition("Pages")], learned: own, place: { TerminologyPlace(file: shared, earlier: own) })
    #expect(second.code == 0, "\(second.error)")
    #expect(!second.output.contains("copied"))
    #expect(try names(shared) == ["Keynote", "Numbers", "Pages"])

    // A place that an application made first gives no earlier file: the own file is not taken.
    let other = root.appendingPathComponent("group/other.json")
    let third = try runTool(["terminology", "learn", definition("Pages")], learned: own, place: { TerminologyPlace(file: other) })
    #expect(third.code == 0, "\(third.error)")
    #expect(try names(other) == ["Pages"])

    // An earlier file that cannot be read is told: what is learned is saved.
    try Data("{ not a file of the tool".utf8).write(to: own)
    let broken = root.appendingPathComponent("group/broken.json")
    let fourth = try runTool(["terminology", "learn", definition("Pages")], learned: own, place: { TerminologyPlace(file: broken, earlier: own) })
    #expect(fourth.code == 0)
    #expect(fourth.error.hasPrefix("\(own.path): ") && fourth.error.hasSuffix("; its dictionaries are not copied\n"), "\(fourth.error)")
    #expect(try names(broken) == ["Pages"])

    // No place is given: the tool saves in the file that it reads.
    let fifth = try runTool(["terminology", "learn", definition("Pages")], learned: other, place: { nil })
    #expect(fifth.output.hasSuffix("1 dictionaries saved in \(other.path)\n"))
}
