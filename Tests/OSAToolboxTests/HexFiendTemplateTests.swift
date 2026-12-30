import Foundation
import Testing
import TestSupport

private let tclsh = "/usr/bin/tclsh"

/**
 Tests of the Hex Fiend template, `Templates/AppleScript Compiled.tcl`.

 Hex Fiend cannot run in a test. The template is a Tcl script, so
 `tclsh` runs it, with `Tests/testdata/hexfiend/commands.tcl` in place
 of the commands of Hex Fiend:

 ```sh
 tclsh commands.tcl "AppleScript Compiled.tcl" file.scpt
 ```

 That file prints the tree that Hex Fiend would show, then a line of
 numbers:

 ```
 > Root                                      a section
   Kind: 14 (value block)                    an entry
   = value block #0: class 15 (script)       the value of the section
 *** entries=120 gaps=0 overlaps=0 open=0
 ```

 So these tests say that the template agrees with the stand-in
 commands, which follow the source of Hex Fiend. They do not say what
 Hex Fiend itself shows.

 The tests run when the system has `tclsh`: Hex Fiend uses the Tcl of
 the system too. A compiled script is only read, never run.
 */
private let tclshAvailable = FileManager.default.isExecutableFile(atPath: tclsh)

/** The template, found from the folder of the test data like the test data itself. */
private let template = TestData.root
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

/** What the template shows of one file. */
private struct TemplateTree {
    /** The lines of the tree, without their indentation. */
    var lines: [String] = []
    var entries = 0
    /** The bytes of the file that no entry shows. */
    var gaps = 0
    /** The bytes of the file that two entries show. */
    var overlaps = 0
    /** The sections that the template did not close. */
    var open = 0

    /** The `Error` entry: the template ends with it when it cannot read the file. */
    var error: String? {
        self.lines.first { $0.hasPrefix("Error: ") }
    }

    /** The `Note` entries: what the system does not read as the bytes say. */
    var notes: [String] {
        self.lines.filter { $0.hasPrefix("Note: ") }
    }

    /**
     True when a reference did not match. The header that the loader
     keeps for the next object is then shown twice.
     */
    var hasMismatch: Bool {
        self.lines.contains { $0.contains(": nil: the next object has the reference ") }
    }
}

/** Runs the template on a file. */
private func show(_ file: URL) throws -> TemplateTree {
    let done = try run(tclsh, [TestData.url("hexfiend/commands.tcl").path, template.path, file.path])
    let printed = String(decoding: done.output, as: UTF8.self)
    // Another status: an error that the template did not catch. Hex Fiend would show it in place of the tree.
    try #require(done.status == 0, "\(printed.suffix(200))\(done.error)")
    var tree = TemplateTree()
    for line in printed.split(separator: "\n") {
        guard line.hasPrefix("*** ") else {
            tree.lines.append(String(line.drop { $0 == " " }))
            continue
        }
        for field in line.dropFirst(4).split(separator: " ") {
            let parts = field.split(separator: "=")
            guard parts.count == 2, let number = Int(parts[1]) else {
                continue
            }
            switch parts[0] {
            case "entries": tree.entries = number
            case "gaps": tree.gaps = number
            case "overlaps": tree.overlaps = number
            case "open": tree.open = number
            default: break
            }
        }
    }
    return tree
}

/** Runs the template on bytes, written to a file for the time of the run. */
private func show(_ bytes: [UInt8]) throws -> TemplateTree {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-template-\(UUID().uuidString).scpt")
    try Data(bytes).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    return try show(file)
}

/**
 Every sample is shown to its last byte: each byte of the file is in
 one entry, and in one only.

 A file of the fuzzer can have a reference that does not match. The
 loader keeps the header that it read for the next object, and the
 template shows these five bytes at the two places.
 */
@Test(.enabled(if: tclshAvailable), arguments: templateScripts)
func `the Hex Fiend template shows every byte of a script`(path: String) throws {
    let tree = try show(TestData.url(path))
    #expect(tree.error == nil)
    #expect(tree.lines.contains("> Trailer"))
    #expect(tree.entries > 0)
    #expect(tree.gaps == 0)
    #expect(tree.open == 0)
    if !tree.hasMismatch {
        #expect(tree.overlaps == 0)
    }
}

/** A file made by hand, and what the template must show of it. */
struct TemplateCase: CustomTestStringConvertible, Sendable {
    var name: String
    var bytes: [UInt8]
    /** Lines that the tree must have. */
    var shows: [String] = []
    /** The `Note` entries that the tree must have: `nil` when the test does not count them. */
    var notes: Int?
    /** A part of the `Error` entry. `nil`: the template must read the file to its last byte. */
    var error: String?

    var testDescription: String {
        self.name
    }
}

/** The bytes that start a compiled script, and the bytes that end it. */
private let start = Array("FasdUAS 1.101.10".utf8)
private let trailer = Array("ascr".utf8) + [0, 1, 0, 12, 0xfa, 0xde, 0xde, 0xad]

/** A signed 16-bit number, big-endian. */
private func word(_ value: Int) -> [UInt8] {
    [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
}

/** The five bytes in front of an object. */
private func header(_ kind: UInt8, _ reference: Int, _ size: Int) -> [UInt8] {
    [kind] + word(reference) + word(size)
}

/**
 `count` pointer blocks, each one in the block before it, around nil.
 The loader does not remember an object with a negative reference, so
 each block is read.
 */
private func nested(_ count: Int) -> [UInt8] {
    var bytes = start
    for level in 0 ..< count {
        bytes += header(16, level == 0 ? 0 : -1, 1) + word(-1)
    }
    return bytes + header(1, -1, 0) + trailer
}

/** A script that is one text: a value block of class 177 around the UTF-16 bytes. */
private func text(_ value: String) -> [UInt8] {
    let units = value.utf16.flatMap { word(Int($0)) }
    return start + header(14, 0, 1) + [177] + word(1) + header(17, 1, units.count) + units + trailer
}

/** A script that is one name: a user identifier with its key and its value. */
private func name(key: String, value: String) -> [UInt8] {
    let key = Array(key.utf8)
    let value = Array(value.utf8)
    return start + header(11, 0, key.count + value.count + 4) + [48] + word(key.count) + key + word(value.count) + value + trailer
}

/** The eight bytes of a real number. */
private func real(_ value: Double) -> [UInt8] {
    (0 ..< 8).map { UInt8(truncatingIfNeeded: value.bitPattern >> UInt64(56 - 8 * $0)) }
}

private let demo = (try? TestData.bytes("demo.scpt")) ?? []

let templateCases: [TemplateCase] = [
    // The limit of the tool: 1,024 objects, each one in the object before it.
    TemplateCase(name: "1,024 nested objects", bytes: nested(1023), shows: ["> Trailer"]),
    TemplateCase(name: "1,025 nested objects", bytes: nested(1024), error: "the objects are nested more than 1024 deep"),
    TemplateCase(name: "a file that is cut short", bytes: Array(demo.prefix(300)), error: "Failed to read"),
    TemplateCase(name: "a file that is not a script", bytes: [UInt8](repeating: 0xff, count: 64), error: "the magic is not Fasd"),
    // The Tcl of Hex Fiend cannot give these characters to Hex Fiend: the template shows a placeholder.
    TemplateCase(
        name: "a text with a character above U+FFFF",
        bytes: text("a\u{1F600}"),
        shows: ["Bytes as UTF-16: a«U+1F600»", "= value block #0: class 177 (Unicode text): \"a«U+1F600»\""],
    ),
    TemplateCase(
        name: "a text with characters that hide text",
        bytes: text("a\u{0}b\u{202E}c\u{200B}"),
        shows: ["Bytes as UTF-16: a«U+0000»b«U+202E»c«U+200B»"],
    ),
    TemplateCase(
        name: "a styled text",
        bytes: start + header(12, 0, 10) + word(4) + [0x63, 0x61, 0x66, 0x8e] + word(2) + word(0) + trailer,
        shows: ["Text as characters: café", "= text #0: \"café\""],
    ),
    // The `ascii` command of Hex Fiend fails on such a line.
    TemplateCase(
        name: "a shell line that is not ASCII",
        bytes: Array("#!/usr/bin/env osascript -- café\n".utf8) + demo,
        shows: ["Shell line: #!/usr/bin/env osascript -- caf\\xc3\\xa9\\x0a", "> Trailer"],
    ),
    TemplateCase(
        name: "a name that is shown under another name",
        bytes: name(key: "evil", value: "helper"),
        shows: ["= user identifier #0: helper, known to the system as evil"],
        notes: 1,
    ),
    // The system changes the ASCII letters only to make the key.
    TemplateCase(
        name: "a name with a capital letter that is not ASCII",
        bytes: name(key: "Écolier", value: "ÉCOLIER"),
        shows: ["= user identifier #0: ÉCOLIER"],
        notes: 0,
    ),
    TemplateCase(
        name: "a block of 40,000 slots",
        bytes: start + header(16, 0, 40000) + trailer,
        shows: ["Note: the system reads this block as empty"],
    ),
    TemplateCase(
        name: "one reference that does not match",
        bytes: start + header(16, 0, 1) + word(1) + header(1, 99, 0) + trailer,
        shows: [
            "[0]: nil: the next object has the reference 99, not 1",
            "Note: the loader read one more header, which no object uses",
        ],
    ),
    TemplateCase(
        name: "six references that do not match",
        bytes: start + header(16, 0, 6) + (1 ... 6).flatMap(word) + header(1, 99, 0) + trailer,
        error: "mismatch of reference number 6: the loader stops",
    ),
    TemplateCase(
        name: "a version that the system refuses",
        bytes: Array("FasdUAS 1.101.11".utf8) + header(1, 0, 0) + trailer,
        shows: ["Note: the system refuses this file: the version is more than 1.10"],
    ),
    TemplateCase(
        name: "a trailer with another magic",
        bytes: start + header(1, 0, 0) + Array("ascr".utf8) + [0, 1, 0, 12, 0xfa, 0xde, 0xde, 0xae],
        shows: ["Note: the magic of the trailer is not fa de de ad", "Note: the file does not end with the trailer of a compiled script: \(asText)"],
    ),
    // The end of a file says what the file is for the system: these files are not compiled scripts for it.
    TemplateCase(
        name: "a compiled AppleScript with no trailer",
        bytes: start + header(1, 0, 0),
        shows: ["Note: the file does not end with the trailer of a compiled script: \(asText)"],
        notes: 1,
    ),
    TemplateCase(
        name: "a compiled AppleScript with a few bytes after its root object",
        bytes: start + header(1, 0, 0) + [1, 2, 3],
        shows: ["Bytes that are not an object: <010203>", "Note: the file does not end with the trailer of a compiled script: \(asText)"],
        notes: 1,
    ),
    TemplateCase(
        name: "a trailer with another version",
        bytes: start + header(1, 0, 0) + [0] + Array("ascr".utf8) + [0, 2, 0, 13, 0xfa, 0xde, 0xde, 0xad],
        shows: ["Note: the trailer of the file has the version 2, not 1: \(asText)"],
        notes: 1,
    ),
    TemplateCase(
        name: "a file of odd size",
        bytes: start + header(1, 0, 0) + trailer,
        shows: ["Note: the size of the file is odd: \(asText)"],
        notes: 1,
    ),
    TemplateCase(
        name: "a compiled AppleScript that ends as the system needs",
        bytes: start + header(1, 0, 0) + [0] + Array("ascr".utf8) + [0, 1, 0, 13, 0xfa, 0xde, 0xde, 0xad],
        shows: ["Padding: <00>", "> Trailer"],
        notes: 0,
    ),
    TemplateCase(
        name: "a trailer that names another component",
        bytes: start + header(1, 0, 0) + [0] + Array("xxxx".utf8) + [0, 1, 0, 13, 0xfa, 0xde, 0xde, 0xad],
        shows: ["Note: the trailer of the file names the component xxxx, not ascr: the system gives the file to that component"],
        notes: 1,
    ),
    // A file whose trailer names the JavaScript component is JavaScript for the system, with or without the magic.
    TemplateCase(
        name: "a JavaScript text with no magic",
        bytes: TestData.withTrailer(Array("1 + 1\n".utf8)),
        shows: ["Source text: 1 + 1«U+000A»", "Component: jscr"],
        notes: 0,
    ),
    TemplateCase(
        name: "a JavaScript file with nothing before its trailer",
        bytes: TestData.withTrailer([]),
        shows: ["Source text: (empty)", "> Trailer"],
        notes: 0,
    ),
    TemplateCase(
        name: "a JavaScript text that is not UTF-8",
        bytes: TestData.withTrailer([0x31, 0x20, 0xff, 0xfe]),
        shows: ["Source text: 1 \\xff\\xfe", "Note: the system refuses this file: the bytes are not text in UTF-8"],
        notes: 1,
    ),
    TemplateCase(
        name: "a property list with no magic",
        bytes: TestData.withTrailer(scriptList),
        shows: ["Note: the file has no magic JsOsaDAS: the system reads the property list that it starts with", "> Trailer"],
        notes: 1,
    ),
    TemplateCase(
        name: "a file that starts as an AppleScript and is JavaScript",
        bytes: TestData.withTrailer(Array("FasdUAS =1; /*  ".utf8) + [4, 0, 0, 0, 0] + Array(" */ 1 + 1\n".utf8)),
        shows: [
            "Note: the file starts as a compiled AppleScript, but its trailer names the JavaScript component: the system reads the file as JavaScript source text",
            "Component: jscr",
        ],
        notes: 1,
    ),
    TemplateCase(
        name: "a JavaScript file with versions that the system refuses",
        bytes: TestData.withTrailer(Array("JsOsaDAS0.001.01".utf8) + scriptList),
        shows: [
            "Version: 0.00",
            "Second version: 1.01",
            "Note: the system refuses this file: the version is less than 1.00",
            "Note: the system refuses this file: the second version is more than 1.00",
        ],
        notes: 2,
    ),
    TemplateCase(
        name: "a JavaScript file with a trailer for AppleScript",
        bytes: TestData.withTrailer(Array("JsOsaDAS1.001.00".utf8) + scriptList, component: "ascr"),
        shows: ["Magic: JsOsaDAS", "Note: the trailer of the file names the component ascr, not jscr: the system gives the file to that component"],
        notes: 1,
    ),
    // What Tcl alone does with a value: the template in Swift must write the same text (`TclText`).
    TemplateCase(
        name: "a real number",
        bytes: start + header(8, 0, 8) + real(10000) + [0] + trailer,
        shows: ["Value: 10000", "= real #0: 10000.0"],
    ),
    // Two texts of 17 digits give this number back, and it is just between them: Tcl writes the one above.
    TemplateCase(
        name: "a real number in the middle of two texts",
        bytes: start + header(8, 0, 8) + real(1_099_514_114_116_857.25) + [0] + trailer,
        shows: ["Value: 1099514114116857.2", "= real #0: 1099514114116857.3"],
    ),
    // Tcl 8.5 stops one digit early for a power of two: the number has 17 digits.
    TemplateCase(
        name: "a real number that is a power of two",
        bytes: start + header(8, 0, 8) + real(0x1p-1018) + [0] + trailer,
        shows: ["Value: 3.5601181736115222e-307", "= real #0: 3.560118173611523e-307"],
    ),
    TemplateCase(
        name: "a real number that is not a number",
        bytes: start + header(8, 0, 8) + real(.nan) + [0] + trailer,
        shows: ["Value: nan", "= real #0: NaN"],
    ),
    // Tcl counts with numbers of any size. It takes 2^64 from a number of 8 bytes or more that is not under 2^63.
    TemplateCase(
        name: "a whole number of 16 bytes",
        bytes: start + header(15, 0, 16) + [6] + [UInt8](repeating: 0xff, count: 16) + trailer,
        shows: ["Value: 340282366920938463444927863358058659839"],
    ),
    TemplateCase(
        name: "a whole number of 8 bytes with a sign",
        bytes: start + header(15, 0, 8) + [6] + [UInt8](repeating: 0xff, count: 8) + trailer,
        shows: ["Value: -1"],
    ),
    // Tcl writes the last 64 bits of a number in base 16.
    TemplateCase(
        name: "a special value of 9 bytes",
        bytes: start + header(15, 0, 9) + [2, 1, 0, 0, 0, 0, 0, 0, 0, 0x79] + [0] + trailer,
        shows: ["Value: 0x79"],
    ),
    TemplateCase(
        name: "a special value with zeros in front",
        bytes: start + header(15, 0, 9) + [2, 0, 0, 0, 0, 0, 0, 0, 0, 0x79] + [0] + trailer,
        shows: ["Value: false"],
    ),
    // The small letters of Tcl 8.5: one letter for one letter, from a table that does not know every letter of today.
    TemplateCase(
        name: "a name whose small letter is another letter for Swift",
        bytes: name(key: "ii", value: "\u{130}\u{130}"),
        shows: ["= user identifier #0: \u{130}\u{130}"],
        notes: 0,
    ),
    TemplateCase(
        name: "a name with a capital letter that Tcl 8.5 does not know",
        bytes: name(key: "\u{a641}", value: "\u{a640}"),
        shows: ["= user identifier #0: \u{a640}, known to the system as \u{a641}"],
        notes: 1,
    ),
    // Tcl 8.5 reads a byte that is not UTF-8 as the character of its number: the key is the name in small letters.
    TemplateCase(
        name: "a name that is not UTF-8",
        bytes: start + header(11, 0, 8) + [48] + word(2) + [0xe9, 0x61] + word(2) + [0xc9, 0x41] + trailer,
        shows: ["= user identifier #0: \\xc9A"],
        notes: 0,
    ),
]

/** What the template says of a file that the system does not read as a compiled script. */
private let asText = "the system reads such a file as source text, not as a compiled script"

/** A property list with a source text, in the binary form. */
private let scriptList = (try? TestData.propertyList(["script": "1"])) ?? []

/**
 Files made by hand: what a compiler does not write, and what Hex
 Fiend cannot show.

 Hex Fiend shows nothing of a template that stops with an error. So
 the template must end by itself on a file that it cannot read: it
 closes its sections and adds an `Error` entry.
 */
@Test(.enabled(if: tclshAvailable), arguments: templateCases)
func `the Hex Fiend template on a file made by hand`(_ test: TemplateCase) throws {
    let tree = try show(test.bytes)
    #expect(tree.open == 0)
    for line in test.shows {
        #expect(tree.lines.contains(line), "no line \"\(line)\"")
    }
    if let notes = test.notes {
        #expect(tree.notes.count == notes, "\(tree.notes)")
    }
    guard let error = test.error else {
        #expect(tree.error == nil)
        #expect(tree.gaps == 0)
        return
    }
    #expect(tree.error?.contains(error) == true, "\(tree.error ?? "no Error entry")")
}
