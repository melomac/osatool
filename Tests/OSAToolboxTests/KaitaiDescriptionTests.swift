import Foundation
import Testing
import TestSupport

/**
 Tests of the description for Kaitai Struct,
 `Templates/applescript_compiled.ksy`.

 A description is not a program. The compiler of Kaitai Struct makes a
 parser from it, here in Python, and `uv` runs that parser with
 `Tests/testdata/kaitai/show.py`:

 ```sh
 kaitai-struct-compiler -t python --debug --outdir out applescript_compiled.ksy
 uv run --offline --script show.py out/applescript_compiled.py file.scpt
 ```

 That file prints the tree of what the parser read, then a line of
 numbers:

 ```
 > objects[0]                        a structure
   kind: 14 (value_block_14)         a field: bytes of the file
   has_body = true                   a value that the description gives
 *** fields=120 gaps=0 overlaps=0
 ```

 The tests run when the system has the compiler and `uv`, and when `uv`
 has the module `kaitaistruct` that the parser needs. `make brew`
 installs the compiler and `uv`. `uv` runs offline here: a test gets
 nothing from the network. Without the module, the tests do not run.
 This command gets it once:

 ```sh
 uv run --script Tests/testdata/kaitai/show.py --check
 ```

 A compiled script is only read, never run.
 */
private let compiler = tool("kaitai-struct-compiler")
private let uv = tool("uv")

/**
 The path of a tool: in a folder of `PATH`, or in a folder where
 Homebrew or `uv` puts its tools.
 */
private func tool(_ name: String) -> String? {
    let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
    let folders = path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin"]
    return folders.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
}

/** The description, found from the folder of the test data like the test data itself. */
private let description = TestData.root
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Templates/applescript_compiled.ksy")

private let runner = TestData.url("kaitai/show.py")

/**
 What the compiler says of the description, and the parser that it
 makes. The compiler runs once for all the tests. `nil`: the system
 does not have the compiler.
 */
private let compiled: (status: Int32, output: String, parser: URL)? = {
    guard let compiler else {
        return nil
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-kaitai")
    guard let done = try? run(compiler, ["-t", "python", "--debug", "--outdir", folder.path, description.path]) else {
        return nil
    }
    return (done.status, String(decoding: done.output, as: UTF8.self) + done.error, folder.appendingPathComponent("applescript_compiled.py"))
}()

/** True when `uv` runs the runner with no network: it has the module that the parser needs. */
private let runnerAvailable: Bool = {
    guard let uv, let done = try? run(uv, ["run", "--quiet", "--offline", "--script", runner.path, "--check"]) else {
        return false
    }
    return done.status == 0 && String(decoding: done.output, as: UTF8.self).hasPrefix("kaitaistruct ")
}()

private let kaitaiAvailable = compiler != nil && runnerAvailable

private let tclsh = "/usr/bin/tclsh"
private let tclshAvailable = FileManager.default.isExecutableFile(atPath: tclsh)

/** Every compiled script under `Tests/testdata`, as a path under that folder. */
private let descriptionScripts: [String] = {
    guard let files = FileManager.default.enumerator(atPath: TestData.root.path) else {
        return []
    }
    return files.compactMap { $0 as? String }.filter { $0.hasSuffix(".scpt") }.sorted()
}()

/** What the parser reads of one file. */
private struct DescriptionTree {
    /** The lines of the tree, without their indentation. */
    var lines: [String] = []
    var fields = 0
    /** The bytes of the file that no field holds. */
    var gaps = 0
    /** The bytes of the file that two fields hold. */
    var overlaps = 0

    /** The `Error` line: the parser stopped, because the description refuses the file. */
    var error: String? {
        self.lines.first { $0.hasPrefix("Error: ") }
    }

    /** The header of each object, in the order of the file: its kind, its reference and its size. */
    var headers: [[Int]] {
        objectHeaders(in: self.lines, kind: "kind: ", reference: "reference: ", sizes: ["size: "])
    }
}

/**
 The headers in the lines of a tree. A header is three lines: the kind,
 whose number can have a name after it, the reference, and the size.
 */
private func objectHeaders(in lines: [String], kind: String, reference: String, sizes: [String]) -> [[Int]] {
    func number(_ line: String, after prefixes: [String]) -> Int? {
        guard let prefix = prefixes.first(where: { line.hasPrefix($0) }) else {
            return nil
        }
        return line.dropFirst(prefix.count).split(separator: " ").first.flatMap { Int($0) }
    }
    var found: [[Int]] = []
    for index in lines.indices.dropLast(2) {
        if let kind = number(lines[index], after: [kind]),
           let reference = number(lines[index + 1], after: [reference]),
           let size = number(lines[index + 2], after: sizes)
        {
            found.append([kind, reference, size])
        }
    }
    return found
}

/** Reads a file with the parser. */
private func read(_ file: URL) throws -> DescriptionTree {
    let compiled = try #require(compiled)
    try #require(compiled.status == 0, "\(compiled.output)")
    let done = try run(#require(uv), ["run", "--quiet", "--offline", "--script", runner.path, compiled.parser.path, file.path])
    let printed = String(decoding: done.output, as: UTF8.self)
    // Another status: the runner itself failed, not the parser.
    try #require(done.status == 0, "\(printed.suffix(200))\(done.error)")
    var tree = DescriptionTree()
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
            case "fields": tree.fields = number
            case "gaps": tree.gaps = number
            case "overlaps": tree.overlaps = number
            default: break
            }
        }
    }
    return tree
}

/** Reads bytes with the parser, written to a file for the time of the run. */
private func read(_ bytes: [UInt8]) throws -> DescriptionTree {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-kaitai-\(UUID().uuidString).scpt")
    try Data(bytes).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    return try read(file)
}

/**
 The compiler accepts the description, and it has nothing to say about
 it: a warning of the compiler is a mistake in the description.
 */
@Test(.enabled(if: compiler != nil))
func `the Kaitai description compiles with no warning`() throws {
    let compiled = try #require(compiled)
    #expect(compiled.status == 0)
    #expect(compiled.output.isEmpty, "\(compiled.output)")
}

/**
 Every sample is read to its last byte: each byte of the file is in
 one field, and in one only.

 The list of objects ends with a byte that is not a kind, and what
 follows that byte is one field. So a description with a wrong size
 for an object can still read every byte. For a file that a compiler
 wrote, the test also needs the list to end at the trailer, after one
 byte of padding at most. A file of the fuzzer can have other bytes
 there, or no trailer: the tool reads such a file, and the system
 reads it as text.
 */
@Test(.enabled(if: kaitaiAvailable), arguments: descriptionScripts)
func `the Kaitai description reads every byte of a script`(path: String) throws {
    let tree = try read(TestData.url(path))
    #expect(tree.error == nil)
    let hasTrailer = try TestData.bytes(path).suffix(4) == [0xfa, 0xde, 0xde, 0xad]
    #expect(tree.lines.contains("> trailer") == hasTrailer)
    #expect(tree.fields > 0)
    #expect(tree.gaps == 0)
    #expect(tree.overlaps == 0)
    if !path.hasPrefix("fuzz/") {
        #expect(hasTrailer)
        #expect(!tree.lines.contains("is_object = false"))
        #expect(tree.lines.contains("padding: <>") || tree.lines.contains("padding: <00>"))
    }
}

/**
 The description and the template for Hex Fiend are two readers of the
 same format, written apart. The template follows the loader of the
 system, with its table of references. The description has no table:
 it reads one object after the other. For a file that a compiler
 wrote, the two find the same objects.

 The template shows the empty list that ends a list, and the empty
 record that ends a record, as one entry, with no entry for the kind.

 A file of the fuzzer can have a reference that does not match. The
 loader then uses nil for an object and reads the next ones in another
 way: the two readers do not agree on such a file, and it is not
 compared.
 */
@Test(.enabled(if: kaitaiAvailable && tclshAvailable), arguments: descriptionScripts)
func `the Kaitai description and the Hex Fiend template find the same objects`(path: String) throws {
    let template = description.deletingLastPathComponent().appendingPathComponent("AppleScript Compiled.tcl")
    let done = try run(tclsh, [TestData.url("hexfiend/commands.tcl").path, template.path, TestData.url(path).path])
    try #require(done.status == 0)
    var shown: [String] = []
    for line in String(decoding: done.output, as: UTF8.self).split(separator: "\n").map({ String($0.drop { $0 == " " }) }) {
        if line.contains(": nil: the next object has the reference ") {
            return
        }
        // "tail: list #12: empty" is the object of kind 2, reference 12 and size 0.
        if let end = [("tail: list #", 2), ("next: record #", 6)].first(where: { line.hasPrefix($0.0) && line.hasSuffix(": empty") }) {
            shown += ["Kind: \(end.1)", "Reference: \(line.dropFirst(end.0.count).dropLast(": empty".count))", "Size: 0"]
        } else {
            shown.append(line)
        }
    }
    let expected = objectHeaders(in: shown, kind: "Kind: ", reference: "Reference: ", sizes: ["Size: ", "Value: "])
    #expect(try read(TestData.url(path)).headers == expected)
}

/** A file made by hand, and what the parser must read of it. */
struct DescriptionCase: CustomTestStringConvertible, Sendable {
    var name: String
    var bytes: [UInt8]
    /** Lines that the tree must have. */
    var shows: [String] = []
    /** No line of the tree starts with one of these. */
    var lacks: [String] = []
    /** A part of the `Error` line. `nil`: the parser must read the file to its last byte. */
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

/** The UTF-16 bytes of a text, big-endian. */
private func utf16(_ value: String) -> [UInt8] {
    value.utf16.flatMap { word(Int($0)) }
}

/** A script that is one name: a user identifier with its key and its value. */
private func name(key: String, value: String, size: Int? = nil) -> [UInt8] {
    let key = Array(key.utf8)
    let value = Array(value.utf8)
    return start + header(11, 0, size ?? key.count + value.count + 4) + [48] + word(key.count) + key + word(value.count) + value + trailer
}

private let demo = (try? TestData.bytes("demo.scpt")) ?? []

/** A property list with a source text, in the binary form. */
private let scriptList = (try? TestData.propertyList(["script": "1"])) ?? []

private let descriptionCases: [DescriptionCase] = [
    // A text of the script: a value block of class 177, then the byte string that its slot 1 names.
    DescriptionCase(
        name: "a text of the script",
        bytes: start + header(14, 0, 1) + [177] + word(1) + header(17, 1, 6) + utf16("a\u{1F600}") + trailer,
        shows: ["value_class: 177 (text)", "is_text = true", "data_str = \"a\u{1F600}\""],
    ),
    DescriptionCase(
        name: "a long byte string that is a text",
        bytes: start + header(14, 0, 1) + [177] + word(1) + header(19, 1, 0) + [0, 0, 0, 4] + utf16("ab") + trailer,
        shows: ["len_data: 4", "is_text = true", "data_str = \"ab\""],
    ),
    // Nothing in a byte string says what its bytes are: without the block, it is no text.
    DescriptionCase(
        name: "a byte string that no text block names",
        bytes: start + header(16, 0, 1) + word(1) + header(17, 1, 2) + utf16("a") + trailer,
        shows: ["data: <0061>", "is_text = false"],
        lacks: ["data_str"],
    ),
    DescriptionCase(
        name: "a byte string after a text block that names another object",
        bytes: start + header(14, 0, 1) + [177] + word(2) + header(17, 1, 2) + utf16("a") + trailer,
        shows: ["is_text = false"],
        lacks: ["data_str"],
    ),
    DescriptionCase(
        name: "a text in a data block",
        bytes: start + header(15, 0, 4) + [177] + utf16("ab") + [0] + trailer,
        shows: ["data_class: 177 (unicode_text)", "data_str = \"ab\""],
    ),
    DescriptionCase(
        name: "a name of the script",
        bytes: name(key: "totalcount", value: "totalCount"),
        shows: ["marker: <30>", "key_str = \"totalcount\"", "value_str = \"totalCount\""],
    ),
    // MacRoman has no name that every language of the compiler knows: the description gives the bytes.
    DescriptionCase(
        name: "a styled text",
        bytes: start + header(12, 0, 10) + word(4) + [0x63, 0x61, 0x66, 0x8e] + word(2) + word(0) + [0] + trailer,
        shows: ["text: <6361668e>", "len_style_table: 2", "num_styles: 0"],
    ),
    DescriptionCase(
        name: "a short integer and a boolean",
        bytes: start + header(16, 0, 2) + word(-1) + word(-1) + header(3, -1, 0xfffe) + header(9, -1, 0x0100) + trailer,
        shows: ["kind: 3 (short_integer)", "integer_value = -2", "kind: 9 (boolean)", "boolean_value = false"],
    ),
    DescriptionCase(
        name: "an event",
        bytes: start + header(10, 0, 24) + [46] + Array("aevtoapp****".utf8) + [0, 0, 0, 0, 0, 0, 0x90, 0] + Array("null".utf8) + [0] + trailer,
        shows: ["form: 46", "event_class: \"aevt\"", "event_id: \"oapp\"", "field_3: \"****\"", "field_4: 0", "field_6: 36864", "field_5: \"null\""],
    ),
    DescriptionCase(
        name: "a class and a member",
        bytes: start + header(10, 0, 8) + [11] + Array("kfrmID  ".utf8) + [0] + trailer,
        shows: ["class_code: \"kfrm\"", "code: \"ID  \""],
    ),
    DescriptionCase(
        name: "a date",
        bytes: start + header(15, 0, 102) + [8] + [UInt8](repeating: 0, count: 82) + Array("MACS".utf8) + [0, 0, 0, 0] + Array("ldt ".utf8)
            + [0, 0, 0, 0, 0xe0, 0, 0, 0] + [0] + trailer,
        shows: ["data_class: 8 (descriptor)", "creator: \"MACS\"", "descriptor_type: \"ldt \"", "content: <00000000e0000000>"],
    ),
    DescriptionCase(
        name: "a statement of the stored source",
        bytes: start + header(13, 0, 1) + [108] + word(1) + word(6) + word(23) + word(-1) + header(1, -1, 0) + [0] + trailer,
        shows: ["tag: 108 (line)", "type: 1", "ofs_start: 6", "ofs_end: 23", "references[0]: -1"],
    ),
    // The system counts the slots of a block in 16 bits, with a sign: it reads such a block as empty.
    DescriptionCase(
        name: "a block of 40,000 slots",
        bytes: start + header(16, 0, 40000) + [0] + trailer,
        shows: ["size: 40000", "num_references = 0"],
        lacks: ["references"],
    ),
    DescriptionCase(
        name: "a shell line",
        bytes: Array("#!/usr/bin/osascript\n".utf8) + demo,
        shows: ["has_shell_line = true", "ofs_data = 21", "is_compiled_script = true", "> trailer"],
    ),
    DescriptionCase(
        name: "one version only",
        bytes: Array("FasdUAS 1.00".utf8) + header(1, 0, 0) + [0] + trailer,
        shows: ["text: \"1.00\"", "is_version_accepted = true"],
        lacks: ["> second_version"],
    ),
    DescriptionCase(
        name: "a version that the system refuses",
        bytes: Array("FasdUAS 1.101.11".utf8) + header(1, 0, 0) + [0] + trailer,
        shows: ["text: \"1.11\"", "is_version_accepted = false"],
    ),
    // The end of a file says what the file is for the system.
    DescriptionCase(
        name: "a compiled AppleScript that ends as the system needs",
        bytes: start + header(1, 0, 0) + [0] + Array("ascr".utf8) + [0, 1, 0, 13, 0xfa, 0xde, 0xde, 0xad],
        shows: ["padding: <00>", "len_trailer: 13", "is_compiled_script = true"],
    ),
    DescriptionCase(
        name: "a compiled AppleScript with no trailer",
        bytes: start + header(1, 0, 0),
        shows: ["has_trailer = false", "is_compiled_script = false"],
        lacks: ["> trailer"],
    ),
    DescriptionCase(
        name: "a file of odd size",
        bytes: start + header(1, 0, 0) + trailer,
        shows: ["has_trailer = true", "is_compiled_script = false"],
    ),
    DescriptionCase(
        name: "a trailer with another version",
        bytes: start + header(1, 0, 0) + [0] + Array("ascr".utf8) + [0, 2, 0, 13, 0xfa, 0xde, 0xde, 0xad],
        shows: ["version: 2", "is_compiled_script = false"],
    ),
    DescriptionCase(
        name: "a trailer that names another component",
        bytes: start + header(1, 0, 0) + [0] + Array("xxxx".utf8) + [0, 1, 0, 13, 0xfa, 0xde, 0xde, 0xad],
        shows: ["component: \"xxxx\"", "is_javascript = false"],
    ),
    // The loader of the system does not read what follows the root object. The description has
    // no table of references, so it cannot know where the root object ends.
    DescriptionCase(
        name: "a few bytes after the root object",
        bytes: start + header(1, 0, 0) + [1, 2, 3] + trailer,
        shows: ["padding: <010203>"],
        lacks: ["> objects[1]"],
    ),
    DescriptionCase(
        name: "bytes that are not an object after the root object",
        bytes: start + header(1, 0, 0) + [0xff, 1, 2, 3, 4, 5] + [0] + trailer,
        shows: ["> objects[1]", "kind: 255", "is_object = false", "padding: <010203040500>"],
        lacks: ["> objects[2]"],
    ),
    DescriptionCase(
        name: "bytes that start as an object after the root object",
        bytes: start + header(1, 0, 0) + header(3, 7, 9) + [0] + trailer,
        shows: ["> objects[1]", "integer_value = 9"],
    ),
    // What the system refuses in an object, the description refuses too.
    DescriptionCase(name: "a file that is cut short", bytes: Array(demo.prefix(300)), error: "EndOfStreamError"),
    DescriptionCase(name: "a file that is not a script", bytes: [UInt8](repeating: 0xff, count: 64), error: "/types/applescript/seq/0"),
    DescriptionCase(name: "nil with a size", bytes: start + header(1, 0, 1) + trailer, error: "/types/stored_object/seq/2"),
    DescriptionCase(name: "a list cell of another size", bytes: start + header(2, 0, 3) + trailer, error: "/types/stored_object/seq/2"),
    DescriptionCase(
        name: "a code identifier of another size",
        bytes: start + header(10, 0, 8) + [10] + Array("pnampnam".utf8) + trailer,
        error: "/types/code_identifier/seq/0",
    ),
    DescriptionCase(name: "a name of another size", bytes: name(key: "a", value: "A", size: 7), error: "/types/user_identifier/seq/3"),
    DescriptionCase(
        name: "a styled text with a table of another size",
        bytes: start + header(12, 0, 10) + word(4) + Array("text".utf8) + word(2) + word(1) + [0] + trailer,
        error: "/types/styled_text/seq/3",
    ),
    // A file whose trailer names the JavaScript component is JavaScript for the system, with or without the magic.
    DescriptionCase(
        name: "a JavaScript file",
        bytes: TestData.javaScript(propertyList: scriptList),
        shows: ["is_javascript = true", "magic: <4a734f7361444153>", "text: \"1.00\"", "is_version_accepted = true", "component: \"jscr\""],
        lacks: ["source"],
    ),
    DescriptionCase(
        name: "a JavaScript text with no magic",
        bytes: TestData.withTrailer(Array("1 + 1\n".utf8)),
        shows: ["is_javascript = true", "source: <31202b20310a>", "source_str = \"1 + 1\\n\""],
        lacks: ["> version", "property_list"],
    ),
    DescriptionCase(
        name: "a JavaScript file with nothing before its trailer",
        bytes: TestData.withTrailer([]),
        shows: ["source: <>", "> trailer"],
    ),
    DescriptionCase(
        name: "a property list with no magic",
        bytes: TestData.withTrailer(scriptList),
        shows: ["is_property_list = true", "has_magic = false"],
        lacks: ["source", "> version"],
    ),
    DescriptionCase(
        name: "a file that starts as an AppleScript and is JavaScript",
        bytes: TestData.withTrailer(Array("FasdUAS =1; /*  ".utf8) + [4, 0, 0, 0, 0] + Array(" */ 1 + 1\n".utf8)),
        shows: ["head = \"FasdUAS \"", "names_javascript = true", "is_javascript = true"],
        lacks: ["> objects"],
    ),
    DescriptionCase(
        name: "a JavaScript file with versions that the system refuses",
        bytes: TestData.withTrailer(Array("JsOsaDAS0.001.01".utf8) + scriptList),
        shows: ["text: \"0.00\"", "text: \"1.01\"", "is_version_accepted = false"],
    ),
    DescriptionCase(
        name: "a JavaScript file with a trailer for AppleScript",
        bytes: TestData.withTrailer(Array("JsOsaDAS1.001.00".utf8) + scriptList, component: "ascr"),
        shows: ["names_javascript = false", "is_javascript = true", "has_magic = true", "component: \"ascr\""],
    ),
]

/**
 Files made by hand: what a compiler does not write, and what the
 description gives for each kind of object.

 A file that the parser reads has each of its bytes in one field. A
 file that the description refuses ends with an `Error` line, which
 names the place of the rule in the description.
 */
@Test(.enabled(if: kaitaiAvailable), arguments: descriptionCases)
func `the Kaitai description on a file made by hand`(_ test: DescriptionCase) throws {
    let tree = try read(test.bytes)
    for line in test.shows {
        #expect(tree.lines.contains(line), "no line \"\(line)\"")
    }
    for start in test.lacks {
        #expect(!tree.lines.contains { $0.hasPrefix(start) }, "a line starts with \"\(start)\"")
    }
    guard let error = test.error else {
        #expect(tree.error == nil)
        #expect(tree.gaps == 0)
        #expect(tree.overlaps == 0)
        return
    }
    #expect(tree.error?.contains(error) == true, "\(tree.error ?? "no Error line")")
}
