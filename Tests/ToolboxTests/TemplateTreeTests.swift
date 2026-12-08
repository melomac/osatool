import Extensions
import Foundation
@testable import OSAToolbox
import Testing
import TestSupport

/**
 Tests of the tree that the library makes of a file
 (`templateTree`), and of the command that prints it (`osatool tree`).

 The library runs the template for Hex Fiend with commands of its own
 (`TemplateRun`). The tests of the template run it with `tclsh` and
 the stand-in commands (`HexFiendTemplateTests`). The two must show
 the same tree: these tests write the tree of the library in the
 lines of the stand-in, and compare.

 ```
 > Root                                      a section
   = value block #0: class 15 (script)       the value of the section
   Kind: 14 (value block)                    an entry
   Bytes: <e0e1e2>                           an entry that shows bytes only
 ```
 */
private let tclsh = "/usr/bin/tclsh"
private let tclshAvailable = FileManager.default.isExecutableFile(atPath: tclsh)

/** The template, found from the folder of the test data like the test data itself. */
private let templateFile = TestData.root
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Templates/AppleScript Compiled.tcl")

/** Every compiled script under `Tests/testdata`, as a path under that folder. */
private let templateScripts: [String] = {
    guard let files = FileManager.default.enumerator(atPath: TestData.root.path) else {
        return []
    }
    return files.compactMap { $0 as? String }.filter { $0.hasSuffix(".scpt") }.sorted()
}()

private func escaped(_ text: String) -> String {
    text.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r")
}

/**
 The tree of the library in the lines of the stand-in. The value of a
 section comes right after its first line. The lines are not written
 by a function that calls itself: a test has a small stack.
 */
private func lines(of tree: TemplateTree, _ input: [UInt8]) -> [String] {
    var out: [String] = []
    var rest = tree.nodes.reversed().map { (node: $0, depth: 0) }
    while let (node, depth) = rest.popLast() {
        let indent = String(repeating: "  ", count: depth)
        if node.isSection {
            out.append(indent + escaped("> " + node.label))
            if let value = node.value {
                out.append(indent + "  " + escaped("= " + value))
            }
            rest.append(contentsOf: node.children.reversed().map { (node: $0, depth: depth + 1) })
        } else {
            let value = node.value ?? "<" + input[node.range ?? 0 ..< 0].hex + ">"
            out.append(indent + escaped(node.label + ": " + value))
        }
    }
    return out
}

/**
 What the stand-in prints of a file, with the value of each section
 moved right after its first line: the stand-in prints it where the
 template sets it. The last line, with the numbers, is left out.
 */
private func standInLines(of file: URL, template: URL = templateFile) throws -> [String] {
    let done = try run(tclsh, [TestData.url("hexfiend/commands.tcl").path, template.path, file.path])
    let printed = String(decoding: done.output, as: UTF8.self)
    try #require(done.status == 0, "\(printed.suffix(200))\(done.error)")
    var out: [String] = []
    // For each open section, where its first line is in `out`, and where its value is.
    var open: [(line: Int, value: Int?)] = []
    for line in printed.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) where !line.isEmpty && !line.hasPrefix("*** ") {
        let depth = line.prefix { $0 == " " }.count / 2
        let content = line.dropFirst(depth * 2)
        while open.count > depth {
            open.removeLast()
        }
        if content.hasPrefix("= "), depth > 0, open.count == depth {
            if let value = open[depth - 1].value {
                out[value] = line
            } else {
                // The sections that are still open started before this one: their lines do not move.
                out.insert(line, at: open[depth - 1].line + 1)
                open[depth - 1].value = open[depth - 1].line + 1
            }
            continue
        }
        out.append(line)
        if content.hasPrefix("> ") {
            open.append((out.count - 1, nil))
        }
    }
    return out
}

/** The same for bytes, and for a template of the test: each is written to a file for the time of the run. */
private func standInLines(of bytes: [UInt8], template: String? = nil) throws -> [String] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-tree-\(UUID().uuidString).scpt")
    try Data(bytes).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    guard let template else {
        return try standInLines(of: file)
    }
    let templateFile = file.appendingPathExtension("tcl")
    try Data(template.utf8).write(to: templateFile)
    defer { try? FileManager.default.removeItem(at: templateFile) }
    return try standInLines(of: file, template: templateFile)
}

// MARK: - The tree of the library and the tree of the stand-in

/** Two trees must have the same lines: the first line that differs is told, not all of the two trees. */
private func expectSameLines(_ mine: [String], _ theirs: [String], sourceLocation: SourceLocation = #_sourceLocation) {
    guard mine != theirs else {
        return
    }
    let index = zip(mine, theirs).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(mine.count, theirs.count)
    let shown = index < mine.count ? mine[index] : "no line"
    let wanted = index < theirs.count ? theirs[index] : "no line"
    Issue.record("line \(index + 1) of \(mine.count) and \(theirs.count): the library shows \"\(shown)\", the stand-in \"\(wanted)\"", sourceLocation: sourceLocation)
}

@Test func `the program holds the template for Hex Fiend`() throws {
    let text = try #require(BundledTemplate.text)
    #expect(try text == String(contentsOf: templateFile, encoding: .utf8))
    #expect(TemplateRun.isAvailable)
}

@Test(.enabled(if: tclshAvailable), arguments: templateScripts)
func `the library shows the tree of the stand-in`(path: String) throws {
    let input = try TestData.bytes(path)
    let tree = try templateTree(input)
    let mine = lines(of: tree, input)
    #expect(mine.count(where: { !$0.drop { $0 == " " }.hasPrefix("= ") }) == tree.count)
    #expect(tree.error == nil)
    try expectSameLines(mine, standInLines(of: TestData.url(path)))
}

@Test(.enabled(if: tclshAvailable), arguments: templateCases)
func `the library shows the tree of the stand-in for a file made by hand`(_ test: TemplateCase) throws {
    let tree = try templateTree(test.bytes)
    let mine = lines(of: tree, test.bytes)
    try expectSameLines(mine, standInLines(of: test.bytes))
    let shown = Set(mine.map { String($0.drop { $0 == " " }) })
    for line in test.shows {
        #expect(shown.contains(line), "no line \"\(line)\"")
    }
    if let error = test.error {
        #expect(tree.error?.contains(error) == true, "\(tree.error ?? "no error")")
    } else {
        #expect(tree.error == nil)
    }
}

/** Every byte of a sample is in one entry of the tree, and the bytes of a section are those of its lines. */
@Test(arguments: ["demo.scpt", "seccon.scpt", "showcase.scpt"])
func `the entries of the tree are all of the file`(path: String) throws {
    let input = try TestData.bytes(path)
    let tree = try templateTree(input)
    var shown = [Int](repeating: 0, count: input.count)
    var rest = tree.nodes
    var count = 0
    while let node = rest.popLast() {
        count += 1
        rest.append(contentsOf: node.children)
        guard node.isSection else {
            for index in node.range ?? 0 ..< 0 {
                shown[index] += 1
            }
            continue
        }
        let ranges = node.children.compactMap(\.range)
        #expect(node.range?.lowerBound == ranges.map(\.lowerBound).min())
        #expect(node.range?.upperBound == ranges.map(\.upperBound).max())
    }
    #expect(count == tree.count)
    #expect(shown.allSatisfy { $0 == 1 })
}

// MARK: - The commands of a template

/** Runs a template of the test on bytes, and gives the tree in the lines of the stand-in. */
private func run(template: String, on bytes: [UInt8] = [], seconds: Int = 5, maximumCount: Int = 1000) throws -> [String] {
    try lines(of: TemplateTree(running: template, on: bytes, seconds: seconds, maximumCount: maximumCount), bytes)
}

@Test func `a template reads numbers`() throws {
    let bytes: [UInt8] = [0xff, 0xfe, 1, 2, 3, 4, 0, 0, 0xc0, 0x3f] + [UInt8](repeating: 0xff, count: 8) + [0x3f, 0xf8, 0, 0, 0, 0, 0, 0]
    let template = """
    uint8 a
    int8 b
    big_endian
    uint16 -hex c
    little_endian
    uint16 d
    float e
    entry "what Tcl is given" [expr {[uint64 f] + 1}]
    big_endian
    double g
    entry end [end]
    """
    #expect(try run(template: template, on: bytes) == [
        "a: 255", "b: -2", "c: 0x102", "d: 1027", "e: 1.5", "f: 18446744073709551615", "what Tcl is given: 18446744073709551616", "g: 1.5", "end: 1",
    ])
    // A number with no label adds no line.
    #expect(try run(template: "set a [uint8]; byte; entry sum [expr {$a + [int8]}]", on: [1, 2, 0xff]) == ["sum: 0"])
}

/** The numbers of every size, in the two orders of bytes: the library and the stand-in show the same text, and give the same value to Tcl. */
@Test(.enabled(if: tclshAvailable)) func `the library shows numbers as the stand-in`() throws {
    let reals: [Double] = [10000, 0.1, 1.0e300, -0.0, 1.5e-7, 123_456_789.125, .infinity, -.infinity, .nan, .leastNonzeroMagnitude]
    var bytes: [UInt8] = []
    var template = ""
    for (index, real) in reals.enumerated() {
        bytes += unsafe withUnsafeBytes(of: real.bitPattern.littleEndian, Array.init)
        bytes += unsafe withUnsafeBytes(of: Float(real).bitPattern.littleEndian, Array.init)
        template += "double d\(index)\nfloat f\(index)\n"
    }
    let whole: [UInt8] = [0, 1, 0x7f, 0x80, 0xfe, 0xff, 0x12, 0x34]
    for (order, command) in ["little_endian", "big_endian"].enumerated() {
        template += command + "\n"
        for (name, size) in [("int8", 1), ("uint8", 1), ("int16", 2), ("uint16", 2), ("int32", 4), ("uint32", 4), ("int64", 8), ("uint64", 8)] {
            for (index, first) in whole.enumerated() {
                bytes += [first] + [UInt8](repeating: 0xa5, count: size - 2 < 0 ? 0 : size - 2) + (size > 1 ? [whole[whole.count - 1 - index]] : [])
                let label = "\(name)-\(order)-\(index)"
                template += "entry \"\(label) for Tcl\" [\(name) \(label)]\n"
                if name.hasPrefix("u") {
                    template += "move -\(size)\n\(name) -hex \"\(label) hex\"\n"
                }
            }
        }
    }
    template += "entry end [end]\n"
    let mine = try run(template: template, on: bytes)
    #expect(mine.last == "end: 1")
    #expect(mine.contains("d0: 10000"))
    #expect(mine.contains("f1: 0.100000001"))
    #expect(mine.contains("d8: nan"))
    try expectSameLines(mine, standInLines(of: bytes, template: template))
}

@Test func `a template reads bytes and adds entries`() throws {
    let tree = try TemplateTree(running: """
    bytes 2 first
    entry made "by the template"
    entry here value 1
    entry there value 2 0
    entry outside value 100 3
    set rest [bytes eof rest]
    entry length [string length $rest]
    """, on: [1, 2, 3, 4, 5])
    #expect(lines(of: tree, [1, 2, 3, 4, 5]) == [
        "first: <0102>", "made: by the template", "here: value", "there: value", "outside: value", "rest: <030405>", "length: 3",
    ])
    // An entry shows the bytes that the template names, and only those of the file.
    #expect(tree.nodes.map(\.range) == [0 ..< 2, nil, 2 ..< 3, 0 ..< 2, 3 ..< 5, 2 ..< 5, nil])
    #expect(tree.count == 7)
}

@Test func `a template makes sections`() throws {
    let tree = try TemplateTree(running: """
    section -collapsed A {
        uint8 one
        section B
        sectionvalue "the value"
        uint8 two
        sectionname C
        endsection
    }
    section D
    sectioncollapse
    section E
    """, on: [1, 2, 3])
    #expect(lines(of: tree, [1, 2, 3]) == ["> A", "  one: 1", "  > C", "    = the value", "    two: 2", "> D", "  > E"])
    #expect(tree.nodes.map(\.isCollapsed) == [true, true])
    #expect(tree.nodes.map(\.range) == [0 ..< 2, nil])
    #expect(tree.nodes[0].children[1].range == 1 ..< 2)
    #expect(tree.count == 6)
    #expect(tree.path(to: 1 ..< 2).map(\.label) == ["A", "C", "two"])
    #expect(tree.path(to: 0 ..< 2).map(\.label) == ["A"])
    #expect(tree.path(to: 2 ..< 3).isEmpty)
    for command in ["endsection", "sectionvalue a", "sectionname a", "sectioncollapse"] {
        #expect(try TemplateTree(running: command, on: []).error == "No active section.", "\(command)")
    }
}

@Test func `a template moves in the file`() throws {
    #expect(try run(template: """
    entry length [len]
    goto 2
    entry place [pos]
    move -1
    uint8 second
    goto -1
    uint8 last
    entry end [end]
    """, on: [10, 20, 30, 40]) == ["length: 4", "place: 2", "second: 20", "last: 40", "end: 1"])
}

/** A template that stops: the sections are closed, and the tree ends with what stopped it. */
@Test(arguments: [
    ("uint32 a", "Failed to read uint32 bytes"),
    ("goto 9; uint8 a", "Failed to read uint8 bytes"),
    ("bytes 0", "Length must be greater than 0, but was 0."),
    ("bytes 9 a", "Failed to read 9 bytes"),
    ("goto -9; bytes eof", "Failed to read 9 bytes"),
    ("goto -9223372036854775808; bytes eof", "Failed to read 9223372036854775807 bytes"),
    ("entry a b 0", "Length must be greater than 0, but was 0."),
    ("entry a b 1 -1", "Offset must be >= 0, but was -1"),
    ("int8 -hex a", "Unknown option -hex"),
    ("uint8 a b", "wrong # args: should be \"uint8 ?-hex? ?label?\""),
    ("endsection", "No active section."),
    ("ascii 4 a", "invalid command name \"ascii\""),
    ("error \"what the template says\"", "what the template says"),
])
func `a template that stops ends the tree with an error`(template: String, error: String) throws {
    let tree = try TemplateTree(running: "section Open\nuint8 first\nsection Inside {\n\(template)\n}\nuint8 after", on: [1, 2])
    #expect(lines(of: tree, [1, 2]) == ["> Open", "  first: 1", "  > Inside", "Error: \(error)"])
    #expect(tree.error == error)
    #expect(tree.count == 4)
}

@Test func `a template that never ends is stopped`() throws {
    let slow = try TemplateTree(running: "uint8 a\nwhile 1 {}", on: [1], seconds: 1)
    #expect(slow.nodes.map(\.label) == ["a", "Error"])
    #expect(slow.error?.contains("time limit exceeded") == true, "\(slow.error ?? "no error")")

    let large = try TemplateTree(running: "while 1 {entry a b}", on: [], maximumCount: 10)
    #expect(large.error == "the tree has more than 10 lines")
    #expect(large.count == 11)
    #expect(large.nodes.count == 11)
    let sections = try TemplateTree(running: "while 1 {section a}", on: [], maximumCount: 10)
    #expect(sections.error == "the tree has more than 10 lines")
    #expect(sections.count == 11)
}

/** A thread runs a template, frees what Tcl keeps for the thread, and runs another one. */
@Test func `a thread runs a template after another`() throws {
    let trees = try withLargeStack {
        try (1 ... 3).map { try TemplateTree(running: "entry number \($0)", on: []) }
    }
    #expect(trees.map { $0.nodes.first?.value } == ["1", "2", "3"])
}

// MARK: - A deep tree

/** A section in a section, `depth` times, around one entry. */
private func nested(_ depth: Int) -> TemplateTree {
    var node = TemplateNode(label: "inside", value: "all", range: 0 ..< 1)
    for _ in 0 ..< depth {
        node = TemplateNode(label: "section", value: nil, range: 0 ..< 1, children: [node], isSection: true)
    }
    return TemplateTree(nodes: [node], count: depth + 1)
}

/** A test has a small stack: a function that calls itself for each section would use all of it. */
@Test func `a deep tree is read and freed on a small stack`() {
    #expect(Thread.current.stackSize < largeStackSize)
    var tree = nested(200_000)
    #expect(tree.path(to: 0 ..< 1).count == 200_001)
    // A line that another tree holds is not freed with the first tree.
    let kept = tree.nodes[0].children[0]
    tree = TemplateTree()
    #expect(kept.children.first?.label == "section")

    let text = nested(1500).text(of: [0])
    #expect(text.hasSuffix(String(repeating: " ", count: 2 + 2 * 1500) + "inside: all\n"))
    let json = nested(1500).json()
    #expect(json.hasPrefix("{\n  \"schema_version\": 1,\n  \"tree\": [\n    {\n      \"label\": \"section\","))
    #expect(json.contains("{ \"label\": \"inside\", \"value\": \"all\", \"offset\": 0, \"size\": 1 }\n"))
}

// MARK: - The text of the tree

/** A script that is one text: a value block of class 177 around its characters, in UTF-16. */
private func script(text: String) -> [UInt8] {
    let units = text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
    return Array("FasdUAS 1.101.10".utf8) + [14, 0, 0, 0, 1, 177, 0, 1, 17, 0, 1, 0, UInt8(units.count)] + units
        + [UInt8](repeating: 0, count: (units.count + 1) % 2) + Array("ascr".utf8) + [0, 1, 0, UInt8(12 + (units.count + 1) % 2), 0xfa, 0xde, 0xde, 0xad]
}

private let textTree = """
00000000   4  Magic: Fasd
00000004   4  Magic: UAS\u{20}
00000008   4  Version: 1.10
0000000c   4  Second version: 1.10
00000010  17  Root: value block #0: class 177 (Unicode text): "Hi"
00000010   1    Kind: 14 (value block)
00000011   2    Reference: 0
00000013   2    Size: 1
00000015   1    Class: 177 (Unicode text)
00000016   2    References: 1
00000016   2      [1] text: #1
00000018   9    [1] text: byte string #1: "Hi"
00000018   1      Kind: 17 (byte string)
00000019   2      Reference: 1
0000001b   2      Size: 4
0000001d   4      Bytes: 00 48 00 69
                  Bytes as UTF-16: Hi
00000021   1  Padding: 00
00000022  12  Trailer
00000022   4    Component: ascr
00000026   2    Trailer version: 1
00000028   2    Trailer size: 13
0000002a   4    Trailer magic: fadedead

"""

@Test func `the text of a tree`() throws {
    let input = script(text: "Hi")
    let tree = try templateTree(input)
    #expect(tree.text(of: input) == textTree)

    // The tokens are all of the text, in its order.
    var read = ""
    var end = 0
    var kinds: [String: SourceToken.Kind] = [:]
    tree.readTokens(of: input) { token, text in
        #expect(token.range.lowerBound == end)
        #expect(token.range.count == text.utf8.count)
        end = token.range.upperBound
        read += text
        kinds[String(text)] = token.kind
    }
    #expect(read == textTree)
    #expect(kinds["00000010"] == .comment)
    #expect(kinds["12"] == .comment)
    #expect(kinds["Root"] == .property)
    #expect(kinds["value block"] == .keyword)
    #expect(kinds["#0"] == .number)
    #expect(kinds["Unicode text"] == .type)
    #expect(kinds["\"Hi\""] == .string)
    #expect(kinds["00 48 00 69"] == .comment)
    #expect(kinds["fadedead"] == .number)
}

@Test func `the text of a tree shows the first bytes of an entry`() throws {
    let bytes = [UInt8](0 ..< 40)
    let tree = try TemplateTree(running: "bytes 12 few\nbytes 13 more\nsection Empty\nendsection\nentry none \"\"\nentry Note told", on: bytes)
    #expect(tree.text(of: bytes) == """
    00000000  12  few: 00 01 02 03 04 05 06 07 08 09 0a 0b
    0000000c  13  more: 0c 0d 0e 0f 10 11 12 13 14 15 16 17 …
                  Empty
                  none:
                  Note: told\n
    """)
}

/** A text of the file is on one line, and no character of it changes what a terminal shows around it. */
@Test func `the text of a tree marks the characters of the file`() throws {
    let tree = try TemplateTree(running: "entry \"a\\nb\" \"one\\ntwo\\u001b\\[31m\"\nentry text \"a\\u00a0b\"", on: [])
    let text = tree.text(of: [])
    #expect(text == "             a«U+000A»b: one«U+000A»two«U+001B»[31m\n             text: a\u{a0}b\n")
    var marks: [String] = []
    var hidden: [String] = []
    tree.readTokens(of: []) { token, text in
        if token.kind == .mark {
            marks.append(String(text))
        } else if token.kind == .hidden {
            hidden.append(String(text))
        }
    }
    #expect(marks == ["«U+000A»", "«U+000A»", "«U+001B»"])
    #expect(hidden == ["\u{a0}"])
    // The JSON form is for a program: it has the text as the template wrote it.
    #expect(tree.json().contains("{ \"label\": \"a\\nb\", \"value\": \"one\\ntwo\\u001b[31m\" }"))
}

@Test func `the JSON form of a tree`() throws {
    let tree = try TemplateTree(running: "uint8 a\nsection -collapsed S {\nbytes 2 b\nentry c d\n}\nsection Empty\nendsection", on: [1, 2, 3])
    #expect(tree.json() == """
    {
      "schema_version": 1,
      "tree": [
        { "label": "a", "value": "1", "offset": 0, "size": 1 },
        {
          "label": "S",
          "offset": 1,
          "size": 2,
          "collapsed": true,
          "children": [
            { "label": "b", "offset": 1, "size": 2 },
            { "label": "c", "value": "d" }
          ]
        },
        {
          "label": "Empty",
          "children": []
        }
      ]
    }\n
    """)
    // The JSON form of every sample is JSON, with a line for each line of the tree.
    let input = try TestData.bytes("demo.scpt")
    let demo = try templateTree(input)
    let read = try #require(JSONSerialization.jsonObject(with: Data(demo.json().utf8)) as? [String: Any])
    #expect(read["schema_version"] as? Int == templateTreeSchemaVersion)
    var rest = try #require(read["tree"] as? [[String: Any]])
    var count = 0
    while let node = rest.popLast() {
        count += 1
        rest.append(contentsOf: node["children"] as? [[String: Any]] ?? [])
    }
    #expect(count == demo.count)
}

// MARK: - The kinds of a line

@Test func `the pieces of a line are all of its text`() throws {
    let input = try TestData.bytes("showcase.scpt")
    var rest = try templateTree(input).nodes
    var kinds: Set<SourceToken.Kind> = []
    while let node = rest.popLast() {
        rest.append(contentsOf: node.children)
        let label = TemplateSyntax.label(node.label)
        #expect(label.map(\.text).joined() == node.label)
        let value = TemplateSyntax.value(node.value ?? "", label: node.label)
        #expect(value.map(\.text).joined() == node.value ?? "")
        kinds.formUnion(label.map(\.kind))
        kinds.formUnion(value.map(\.kind))
    }
    #expect(kinds.isSuperset(of: [.plain, .keyword, .operator, .string, .number, .type, .property, .variable, .raw]))
}

@Test func `the kinds of the pieces of a line`() {
    func kinds(_ pieces: [TemplateSyntax.Piece]) -> [String] {
        pieces.filter { $0.kind != .plain }.map { "\($0.kind.rawValue) \($0.text)" }
    }
    #expect(kinds(TemplateSyntax.label("[4] name")) == ["operator [", "number 4", "operator ]", "property name"])
    #expect(kinds(TemplateSyntax.label("Kind")) == ["property Kind"])
    #expect(kinds(TemplateSyntax.label("Note")) == ["note Note"])
    #expect(kinds(TemplateSyntax.value("the system refuses this file", label: "Note")) == ["note the system refuses this file"])
    #expect(kinds(TemplateSyntax.value("value block #22: class 177 (Unicode text): \"Hello\"", label: "[4]")) == [
        "keyword value block", "number #22", "number 177", "type Unicode text", "string \"Hello\"",
    ])
    #expect(kinds(TemplateSyntax.value("14 (value block)", label: "Kind")) == ["number 14", "keyword value block"])
    #expect(kinds(TemplateSyntax.value("15 (script)", label: "Class")) == ["number 15", "type script"])
    #expect(kinds(TemplateSyntax.value("user identifier #-27: errMsg", label: "[0]")) == ["keyword user identifier", "number #-27", "variable errMsg"])
    #expect(kinds(TemplateSyntax.value("'aevt'", label: "Code")) == ["raw 'aevt'"])
    #expect(kinds(TemplateSyntax.value("Hello 12", label: "Bytes as UTF-16")) == ["string Hello 12"])
    #expect(kinds(TemplateSyntax.value("fadedead", label: "Trailer magic")) == ["number fadedead"])
    #expect(kinds(TemplateSyntax.value("0x8000 1.10 -3", label: "Flags")) == ["number 0x8000", "number 1.10", "number -3"])
}

// MARK: - The command

@Test func `tree prints the tree of a script`() {
    let input = script(text: "Hi")
    let result = runTool(["tree", "-"], input: input)
    #expect(result.code == 0, "\(result.error)")
    #expect(result.error.isEmpty)
    #expect(result.output == textTree)
    // A terminal gets colours, and a file gets none.
    #expect(runTool(["tree", "-"], input: input, terminal: true).output.contains("\u{1b}[35mRoot\u{1b}[0m: \u{1b}[1mvalue block\u{1b}[0m \u{1b}[36m#0\u{1b}[0m"))
    #expect(runTool(["tree", "--color", "never", "-"], input: input, terminal: true).output == textTree)
    let colored = runTool(["tree", "--color", "always", "-"], input: input).output
    #expect(colored.replacing(/\u{1b}\[[0-9;]*m/, with: "") == textTree)
}

@Test func `tree draws a character that draws nothing as its mark`() {
    let input = script(text: "a\u{a0}b")
    #expect(runTool(["tree", "-"], input: input).output.contains("Bytes as UTF-16: a\u{a0}b\n"))
    let colored = runTool(["tree", "--color", "always", "-"], input: input).output
    #expect(colored.contains("\u{1b}[32ma\u{1b}[0m\u{1b}[7m«U+00A0»\u{1b}[0m\u{1b}[32mb\u{1b}[0m\n"))
    #expect(!colored.contains("\u{a0}"))
}

@Test func `tree writes JSON`() throws {
    let result = try runTool(["tree", "--json", "--color", "always", "-"], input: TestData.bytes("demo.scpt"))
    #expect(result.code == 0, "\(result.error)")
    #expect(result.output.hasPrefix("{\n  \"schema_version\": 1,\n  \"tree\": [\n    { \"label\": \"Magic\", \"value\": \"Fasd\", \"offset\": 0, \"size\": 4 },\n"))
    #expect(!result.output.contains("\u{1b}"))
    #expect(try JSONSerialization.jsonObject(with: Data(result.output.utf8)) is [String: Any])
}

/** What was read is printed, the error is told, and the status says that the file was not read. */
@Test func `tree on a file that the template cannot read`() throws {
    let cut = try runTool(["tree", "-"], input: Array(TestData.bytes("demo.scpt").prefix(300)))
    #expect(cut.code == 1)
    #expect(cut.output.hasPrefix("00000000    4  Magic: Fasd\n"))
    #expect(cut.output.hasSuffix("  Error: Failed to read 21 bytes, near offset 285\n"))
    #expect(cut.error == "Failed to read 21 bytes, near offset 285\n")

    let other = runTool(["tree", "-"], input: Array("hello".utf8))
    #expect(other.code == 1)
    #expect(other.output == "00000000  4  Magic: hell\n             Error: the magic is not Fasd, near offset 4\n")
    #expect(other.error == "the magic is not Fasd, near offset 4\n")

    let json = runTool(["tree", "--json", "-"], input: [])
    #expect(json.code == 1)
    #expect(json.output.contains("{ \"label\": \"Error\", \"value\": \"Failed to read 4 bytes, near offset 0\" }"))

    let missing = runTool(["tree", "/no/such/file.scpt"])
    #expect(missing.code == 1)
    #expect(missing.output.isEmpty)
    #expect(missing.error.contains("no such file or directory"))
}

@Test func `tree reads a script of a bundle and a JavaScript file`() throws {
    let script = try TestData.names(in: "jxa", suffix: ".scpt").first.map { try TestData.bytes("jxa/\($0).scpt") }
    let result = try runTool(["tree", "-"], input: #require(script))
    #expect(result.code == 0, "\(result.error)")
    #expect(result.output.contains("  Magic: JsOsaDAS\n"))
    #expect(result.output.contains("    Component: jscr\n"))

    let help = runTool(["tree", "--help"])
    for want in ["--json", "--script <name>", "--all", "--color <when>", "<file>"] {
        #expect(help.output.contains(want), "help missing \(want)")
    }
    #expect(runTool([]).output.contains("  tree  "))
}

/** The limit of the template: 1,024 objects, each one in the object before it. Its tree is as deep. */
@Test func `tree prints the deepest tree of the template`() {
    var bytes = Array("FasdUAS 1.101.10".utf8)
    for level in 0 ..< 1023 {
        bytes += [16] + (level == 0 ? [0, 0] : [0xff, 0xff]) + [0, 1, 0xff, 0xff]
    }
    bytes += [1, 0xff, 0xff, 0, 0] + Array("ascr".utf8) + [0, 1, 0, 12, 0xfa, 0xde, 0xde, 0xad]
    let text = runTool(["tree", "-"], input: bytes)
    #expect(text.code == 0, "\(text.error)")
    #expect(text.output.hasSuffix("  Trailer magic: fadedead\n"))
    let depth = text.output.split(separator: "\n").map { $0.dropFirst(16).prefix { $0 == " " }.count / 2 }.max()
    #expect(depth ?? 0 >= 1024)
    let json = runTool(["tree", "--json", "-"], input: bytes)
    #expect(json.code == 0, "\(json.error)")
    #expect(json.output.hasSuffix("\n  ]\n}\n"))
}
