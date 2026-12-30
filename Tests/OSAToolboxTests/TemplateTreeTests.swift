import Extensions
import Foundation
@testable import OSAToolbox
import Testing
import TestSupport

/**
 Tests of the tree that the library makes of a file
 (`templateTree`), and of the command that prints it (`osatool tree`).

 The library has the template for Hex Fiend in Swift
 (`CompiledScriptTemplate`), on commands of its own
 (`TemplateCommands`). The tests of the template run the file of Tcl
 with `tclsh` and the stand-in commands (`HexFiendTemplateTests`).
 The two must show the same tree: these tests write the tree of the
 library in the lines of the stand-in, and compare. They are what
 keeps the two texts of the template together: every sample, the
 files made by hand, and files made at random.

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

/** The Tcl of the system is deprecated, and the App Store refuses a program that names it: no part of the program loads it. `RTLD_DEFAULT` is -2. */
@Test func `the program does not use the Tcl of the system`() {
    #expect(unsafe dlsym(UnsafeMutableRawPointer(bitPattern: -2), "Tcl_CreateInterp") == nil)
}

@Test(.enabled(if: tclshAvailable), arguments: templateScripts)
func `the library shows the tree of the stand-in`(path: String) throws {
    let input = try TestData.bytes(path)
    let tree = templateTree(input)
    let mine = lines(of: tree, input)
    #expect(mine.count(where: { !$0.drop { $0 == " " }.hasPrefix("= ") }) == tree.count)
    #expect(tree.error == nil)
    try expectSameLines(mine, standInLines(of: TestData.url(path)))
}

@Test(.enabled(if: tclshAvailable), arguments: templateCases)
func `the library shows the tree of the stand-in for a file made by hand`(_ test: TemplateCase) throws {
    let tree = templateTree(test.bytes)
    let mine = lines(of: tree, test.bytes)
    try expectSameLines(mine, standInLines(of: test.bytes))
}

/** What a file made by hand must show: this test needs no `tclsh`. */
@Test(arguments: templateCases)
func `the library shows a file made by hand`(_ test: TemplateCase) {
    let tree = templateTree(test.bytes)
    let shown = Set(lines(of: tree, test.bytes).map { String($0.drop { $0 == " " }) })
    for line in test.shows {
        #expect(shown.contains(line), "no line \"\(line)\"")
    }
    if let notes = test.notes {
        #expect(shown.count(where: { $0.hasPrefix("Note: ") }) == notes)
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
    let tree = templateTree(input)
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

// MARK: - Files made at random

/** A small random generator (SplitMix64) with a fixed seed: the files are the same at every run. */
private struct Random {
    var state: UInt64

    mutating func next() -> UInt64 {
        self.state &+= 0x9e37_79b9_7f4a_7c15
        var value = self.state
        value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
        return value ^ (value >> 31)
    }

    /** A number from zero up to `bound`, which is not reached. */
    mutating func below(_ bound: Int) -> Int {
        Int(self.next() % UInt64(max(bound, 1)))
    }

    /** One of some values. */
    mutating func one<T>(of values: [T]) -> T {
        values[self.below(values.count)]
    }

    /** True one time in `count`. */
    mutating func once(in count: Int) -> Bool {
        self.below(count) == 0
    }
}

private func word(_ value: Int) -> [UInt8] {
    [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
}

private func long(_ value: UInt64) -> [UInt8] {
    word(Int(value >> 16 & 0xffff)) + word(Int(value & 0xffff))
}

/** The five bytes in front of an object. */
private func header(_ kind: UInt8, _ reference: Int, _ size: Int) -> [UInt8] {
    [kind] + word(reference) + word(size)
}

/** Bytes of one of six sorts: any byte, ASCII, letters, and bytes that start or go on a character of UTF-8. */
private func someBytes(_ count: Int, _ random: inout Random) -> [UInt8] {
    let sort = random.below(6)
    return (0 ..< count).map { _ in
        let byte = UInt8(truncatingIfNeeded: random.next())
        switch sort {
        case 0: return byte
        case 1: return 0x20 + byte % 0x5f
        case 2: return random.once(in: 3) ? byte : 0x41 + byte % 26
        case 3: return random.once(in: 2) ? 0xc0 | (byte & 0x1f) : 0x80 | (byte & 0x3f)
        case 4: return random.once(in: 4) ? 0 : byte
        default: return random.once(in: 2) ? 0xe0 | (byte & 0x0f) : 0x80 | (byte & 0x3f)
        }
    }
}

/**
 A name with letters of many alphabets, and the key that a system
 could keep for it: in small letters as Swift makes them, with the
 ASCII letters changed only, one letter for one letter, not changed,
 or in capital letters. Tcl 8.5 has an older table of letters: it
 does not know some of these, and the template then says that the
 system knows the name under another one.
 */
private func someName(_ random: inout Random) -> (key: [UInt8], value: [UInt8]) {
    let letters: [Unicode.Scalar] = [
        "A", "b", "Z", "É", "é", "Ω", "ω", "Ж", "ж", "İ", "ı", "ß", "Ǆ", "ǅ", "ǆ", "Σ", "ς", "Ⱥ", "ⱥ", "Ꙁ", "Ａ", "ａ",
        "\u{212a}", "\u{212b}", "Ⴀ", "Ꭰ", "Ɐ", "Ꞌ", "😀", "_", "1", "Ḁ", "ẞ", "\u{2126}", "ϴ", "Ԁ", "Ա",
    ]
    var value = ""
    for _ in 0 ... random.below(8) {
        value.unicodeScalars.append(random.one(of: letters))
    }
    var key = value
    switch random.below(5) {
    case 0: key = value.lowercased()
    case 1: key = String(String.UnicodeScalarView(value.unicodeScalars.map { $0.isASCII ? Unicode.Scalar(UInt8(ascii: $0) | (($0.properties.isUppercase) ? 0x20 : 0)) : $0 }))
    case 2: key = String(String.UnicodeScalarView(value.unicodeScalars.compactMap(\.properties.lowercaseMapping.unicodeScalars.first)))
    case 3: break
    default: key = value.uppercased()
    }
    return (random.once(in: 12) ? [] : Array(key.utf8), random.once(in: 12) ? [] : Array(value.utf8))
}

/**
 One object with the reference `reference`, of a kind that holds no
 other object: a name, a text, a data block, a byte string, a number,
 a word of a dictionary. A few objects are not as the loader wants
 them: the template then stops, and the tree ends with what it says.
 */
private func someObject(_ reference: Int, _ random: inout Random) -> [UInt8] {
    switch random.below(16) {
    case 0, 1:
        let (key, value) = random.once(in: 4) ? (someBytes(random.below(12), &random), someBytes(random.below(12), &random)) : someName(&random)
        let size = key.count + value.count + 4 + (random.once(in: 60) ? 1 : 0)
        return header(11, reference, size) + [random.once(in: 60) ? 49 : 48] + word(key.count) + key + word(value.count) + value
    case 2:
        let text = someBytes(random.below(80), &random)
        let styles = random.below(3)
        let table = word(random.once(in: 8) ? styles << 8 : styles) + someBytes(20 * styles + (random.once(in: 40) ? 1 : 0), &random)
        return header(12, reference, text.count + table.count + 4) + word(text.count) + text + word(table.count) + table
    case 3, 4, 5:
        // A data block. A number is of any size, with zeros in front, and with the values that say true and false.
        let dataClass: UInt8 = random.one(of: [0, 2, 6, 6, 2, 11, 13, 177, 5])
        let count = dataClass == 177 ? random.below(60) : random.one(of: [0, 1, 2, 3, 4, 4, 4, 5, 7, 8, 8, 9, 12, 16, 17, 40])
        var data = someBytes(count, &random)
        if random.once(in: 3), count > 0 {
            for index in 0 ..< random.below(count + 1) {
                data[index] = 0
            }
            if random.once(in: 2) {
                data[count - 1] = random.one(of: [0x79, 0x7a, 0, 1])
            }
        }
        if random.once(in: 4) {
            return header(18, reference, 0) + [dataClass] + long(UInt64(count)) + data
        }
        return header(15, reference, count) + [dataClass] + data
    case 6:
        let count = 94 + random.below(8) - (random.once(in: 30) ? 3 : 0)
        return header(15, reference, count) + [8] + someBytes(count, &random)
    case 7:
        let data = someBytes(random.below(70), &random)
        return random.once(in: 4) ? header(19, reference, 0) + long(UInt64(data.count)) + data : header(17, reference, data.count) + data
    case 8, 9:
        // A real number: any bits, a number with a few bits after its point, a power of two, a number that is not finite.
        var bits = random.next()
        if random.once(in: 2) {
            let whole = Double(random.next() >> UInt64(11 + random.below(30)))
            let parts = Double(1 << UInt64(random.below(9)))
            bits = ((whole * parts + 1) / parts).bitPattern
        }
        if random.once(in: 8) {
            // The stand-in shows a NaN with its sign and its bits, and Hex Fiend does not: only the plain one is made.
            bits = random.one(of: [UInt64(random.below(2047)) << 52, 0x7ff0_0000_0000_0000, 0xfff0_0000_0000_0000, 0x7ff8_0000_0000_0000])
        } else if bits >> 52 & 0x7ff == 0x7ff {
            bits &= 0xbfff_ffff_ffff_ffff
        }
        return header(8, reference, random.once(in: 60) ? 4 : 8) + long(bits >> 32) + long(bits)
    case 10:
        return header(7, reference, 4) + someBytes(4, &random)
    case 11:
        let kind: UInt8 = random.one(of: [3, 9, 3, 9, 1, 2, 6])
        return header(kind, reference, kind == 3 || kind == 9 || random.once(in: 12) ? random.one(of: [0, 0, 1, 0x8000, 0xffff, 0x100, 4]) : 0)
    case 12:
        let form: UInt8 = random.once(in: 25) ? 12 : random.one(of: [10, 11, 46, 47])
        return header(10, reference, form == 11 ? 8 : form == 46 ? 24 : 4) + [form] + someBytes(form == 11 ? 8 : form == 46 ? 24 : 4, &random)
    case 13:
        return header(13, reference, 3) + [random.one(of: [79, 90, 104, 105, 108, 120, 3])] + someBytes(6, &random)
    default:
        // A text of the script: a value block around a byte string in UTF-16, with halves of pairs and characters that hide text.
        var units = (0 ..< random.below(40)).flatMap { _ -> [UInt8] in
            switch random.below(8) {
            case 0: word(0xd800 + random.below(0x400))
            case 1: word(0xdc00 + random.below(0x400))
            case 2: word(random.below(0x20))
            case 3: word(random.one(of: [0x200b, 0x2028, 0x202e, 0x2060, 0x2066, 0xfeff, 0x7f, 0x9f, 0xffff]))
            case 4: word(random.below(0x10000))
            default: word(0x20 + random.below(0x5f))
            }
        }
        if random.once(in: 10) {
            units.append(0x41)
        }
        return header(14, reference, 1) + [177] + word(1000 + reference) + header(17, 1000 + reference, units.count) + units
    }
}

/**
 A script made at random: a pointer block, and the objects that its
 slots name. The files of the samples are what a compiler writes.
 These have the values that a compiler does not write, and that the
 two texts of the template must show alike: a text that is not
 UTF-8, a number of 40 bytes, a real number that two texts give
 back, a name whose key is in the small letters of another table.
 */
private func someScript(_ random: inout Random) -> [UInt8] {
    let count = 1 + random.below(12)
    var bytes = Array((random.once(in: 6) ? "FasdUAS 1.00" : "FasdUAS 1.101.10").utf8) + header(16, 0, count) + (1 ... count).flatMap(word)
    for index in 1 ... count {
        bytes += someObject(index, &random)
    }
    if bytes.count % 2 != 0, !random.once(in: 8) {
        bytes.append(0)
    }
    return bytes + Array("ascr".utf8) + [0, 1, 0, UInt8(12 + bytes.count % 2), 0xfa, 0xde, 0xde, 0xad]
}

@Test(.enabled(if: tclshAvailable), arguments: 0 ..< 120)
func `the library shows the tree of the stand-in for a file made at random`(seed: Int) throws {
    var random = Random(state: UInt64(seed))
    let bytes = someScript(&random)
    try expectSameLines(lines(of: templateTree(bytes), bytes), standInLines(of: bytes))
}

/** Most of the files made at random are read to their end: the trees are compared for their values, not for one error. */
@Test func `the files made at random are read`() {
    var read = 0
    var shown: Set<String> = []
    for seed in 0 ..< 120 {
        var random = Random(state: UInt64(seed))
        let bytes = someScript(&random)
        let tree = templateTree(bytes)
        read += tree.error == nil ? 1 : 0
        for line in lines(of: tree, bytes) {
            for mark in ["known to the system as", "Inf", "e+", "e-", "class 6 (integer): -", "class 2 (special value): 0x", "\u{ab}U+", "\\x", "Bytes as UTF-16", "Text as characters"] where line.contains(mark) {
                shown.insert(mark)
            }
        }
    }
    #expect(read > 60, "\(read)")
    #expect(shown.count == 10, "\(shown.sorted())")
}

// MARK: - The commands of a template

/** What commands make of bytes. A command that fails ends the tree with what it says, as a template that stops. */
private func made(on bytes: [UInt8] = [], maximumCount: Int = 1000, _ body: (TemplateCommands) throws -> Void) -> TemplateTree {
    let commands = TemplateCommands(bytes, maximumCount: maximumCount)
    do {
        try body(commands)
        return commands.tree()
    } catch {
        return commands.tree(error: (error as? TemplateStop)?.message ?? "\(error)")
    }
}

@Test func `the commands read numbers`() {
    let bytes: [UInt8] = [0xff, 0xfe, 1, 2, 0xff, 0xfe, 0xff, 0xff, 0xff, 0xfe, 0x80, 0, 0, 0, 0x3f, 0xf8, 0, 0, 0, 0, 0, 0]
    var values: [Int] = []
    var real = 0.0
    let tree = made(on: bytes) { hf in
        try values.append(hf.uint8("a"))
        // A number with no label adds no line.
        try values.append(hf.uint8())
        try values.append(hf.uint16("c"))
        try values.append(hf.int16("d"))
        try values.append(hf.uint32("e"))
        try values.append(hf.int32("f"))
        real = try hf.double("g")
        try hf.entry("end", "\(hf.pos == hf.len)")
    }
    #expect(lines(of: tree, bytes) == ["a: 255", "c: 258", "d: -2", "e: 4294967294", "f: -2147483648", "g: 1.5", "end: true"])
    #expect(values == [255, 254, 258, -2, 4_294_967_294, -2_147_483_648])
    #expect(real == 1.5)
    #expect(tree.nodes.map(\.range) == [0 ..< 1, 2 ..< 4, 4 ..< 6, 6 ..< 10, 10 ..< 14, 14 ..< 22, nil])
}

/** The numbers of every size: the library and the stand-in show the same text, and the template is given the same value. */
@Test(.enabled(if: tclshAvailable)) func `the commands show numbers as the stand-in`() throws {
    let reals: [Double] = [10000, 0.1, 1.0e300, -0.0, 1.5e-7, 123_456_789.125, .infinity, -.infinity, .nan, .leastNonzeroMagnitude, 1_099_514_114_116_857.25, 0x1p-1018]
    var bytes: [UInt8] = []
    var steps: [(name: String, label: String)] = []
    for (index, real) in reals.enumerated() {
        bytes += unsafe withUnsafeBytes(of: real.bitPattern.bigEndian, Array.init)
        steps.append(("double", "d\(index)"))
    }
    let whole: [UInt8] = [0, 1, 0x7f, 0x80, 0xfe, 0xff, 0x12, 0x34]
    for (name, size) in [("uint8", 1), ("int16", 2), ("uint16", 2), ("int32", 4), ("uint32", 4)] {
        for (index, first) in whole.enumerated() {
            bytes += [first] + [UInt8](repeating: 0xa5, count: size - 2 < 0 ? 0 : size - 2) + (size > 1 ? [whole[whole.count - 1 - index]] : [])
            steps.append((name, "\(name)-\(index)"))
        }
    }
    let template = "big_endian\n" + steps.map { "entry \"\($0.label) for Tcl\" [\($0.name) \($0.label)]\n" }.joined() + "entry end [end]\n"
    let tree = made(on: bytes) { hf in
        for step in steps {
            let given: String = switch step.name {
            case "double": try TclText.real(hf.double(step.label))
            case "uint8": try String(hf.uint8(step.label))
            case "int16": try String(hf.int16(step.label))
            case "uint16": try String(hf.uint16(step.label))
            case "int32": try String(hf.int32(step.label))
            default: try String(hf.uint32(step.label))
            }
            try hf.entry("\(step.label) for Tcl", given)
        }
        try hf.entry("end", hf.pos == hf.len ? "1" : "0")
    }
    let mine = lines(of: tree, bytes)
    #expect(mine.last == "end: 1")
    #expect(mine.contains("d0: 10000"))
    #expect(mine.contains("d0 for Tcl: 10000.0"))
    #expect(mine.contains("d8: nan"))
    #expect(mine.contains("d10: 1099514114116857.2"))
    #expect(mine.contains("d10 for Tcl: 1099514114116857.3"))
    try expectSameLines(mine, standInLines(of: bytes, template: template))
}

@Test func `the commands read bytes and add entries`() {
    var rest: [UInt8] = []
    let tree = made(on: [1, 2, 3, 4, 5]) { hf in
        try hf.bytes(2, "first")
        try hf.entry("made", "by the template")
        try hf.entry("here", "value", 1)
        try hf.entry("there", "value", 2, 0)
        try hf.entry("outside", "value", 100, 3)
        rest = try hf.bytes(3, "rest")
        try hf.entry("length", "\(rest.count)")
    }
    #expect(lines(of: tree, [1, 2, 3, 4, 5]) == [
        "first: <0102>", "made: by the template", "here: value", "there: value", "outside: value", "rest: <030405>", "length: 3",
    ])
    #expect(rest == [3, 4, 5])
    // An entry shows the bytes that the template names, and only those of the file.
    #expect(tree.nodes.map(\.range) == [0 ..< 2, nil, 2 ..< 3, 0 ..< 2, 3 ..< 5, 2 ..< 5, nil])
    #expect(tree.count == 7)
}

@Test func `the commands make sections`() {
    let tree = made(on: [1, 2, 3]) { hf in
        try hf.section("A", collapsed: true)
        try hf.uint8("one")
        try hf.section("B")
        try hf.sectionValue("the value")
        try hf.uint8("two")
        try hf.endSection()
        try hf.endSection()
        // The sections that a template leaves open are closed.
        try hf.section("D")
        try hf.section("E")
    }
    #expect(lines(of: tree, [1, 2, 3]) == ["> A", "  one: 1", "  > B", "    = the value", "    two: 2", "> D", "  > E"])
    #expect(tree.nodes.map(\.isCollapsed) == [true, false])
    #expect(tree.nodes.map(\.range) == [0 ..< 2, nil])
    #expect(tree.nodes[0].children[1].range == 1 ..< 2)
    #expect(tree.count == 6)
    #expect(tree.path(to: 1 ..< 2).map(\.label) == ["A", "B", "two"])
    #expect(tree.path(to: 0 ..< 2).map(\.label) == ["A"])
    #expect(tree.path(to: 2 ..< 3).isEmpty)
    #expect(made { hf in try hf.endSection() }.error == "No active section.")
    #expect(made { hf in try hf.sectionValue("a") }.error == "No active section.")
}

@Test func `the commands move in the file`() {
    let tree = made(on: [10, 20, 30, 40]) { hf in
        try hf.entry("length", "\(hf.len)")
        hf.goto(2)
        try hf.entry("place", "\(hf.pos)")
        hf.goto(1)
        try hf.uint8("second")
        // A place under zero is counted from the end of the file.
        hf.goto(-1)
        try hf.uint8("last")
        try hf.entry("place", "\(hf.pos)")
    }
    #expect(lines(of: tree, [10, 20, 30, 40]) == ["length: 4", "place: 2", "second: 20", "last: 40", "place: 4"])
}

/** A command that fails: the sections are closed, and the tree ends with what the command says, in the words of Hex Fiend. */
@Test func `a command that fails ends the tree with an error`() {
    let failing: [(error: String, body: (TemplateCommands) throws -> Void)] = [
        ("Failed to read uint32 bytes", { hf in try hf.uint32("a") }),
        ("Failed to read uint8 bytes", { hf in hf.goto(9); try hf.uint8("a") }),
        ("Failed to read double bytes", { hf in try hf.double() }),
        ("Length must be greater than 0, but was 0.", { hf in try hf.bytes(0) }),
        ("Failed to read 9 bytes", { hf in try hf.bytes(9, "a") }),
        ("Failed to read 1 bytes", { hf in hf.goto(-9); try hf.bytes(1) }),
        ("Length must be greater than 0, but was 0.", { hf in try hf.entry("a", "b", 0) }),
        ("Offset must be >= 0, but was -1", { hf in try hf.entry("a", "b", 1, -1) }),
        ("No active section.", { hf in try hf.endSection(); try hf.endSection(); try hf.endSection() }),
    ]
    for (error, body) in failing {
        let tree = made(on: [1, 2]) { hf in
            try hf.section("Open")
            try hf.uint8("first")
            try hf.section("Inside")
            try body(hf)
            try hf.uint8("after")
        }
        #expect(lines(of: tree, [1, 2]) == ["> Open", "  first: 1", "  > Inside", "Error: \(error)"], "\(error)")
        #expect(tree.error == error)
        #expect(tree.count == 4)
    }
}

/** The two limits of a template: the lines of its tree, and the time of the work that grows faster than the file. */
@Test func `a template stops at its limits`() throws {
    let large = made(maximumCount: 10) { hf in
        while true {
            try hf.entry("a", "b")
        }
    }
    #expect(large.error == "the tree has more than 10 lines")
    #expect(large.count == 11)
    #expect(large.nodes.count == 11)
    let sections = made(maximumCount: 10) { hf in
        while true {
            try hf.section("a")
        }
    }
    #expect(sections.error == "the tree has more than 10 lines")
    #expect(sections.count == 11)

    // The template says that it stops, with the place of the read. It cannot say so in a tree that is full.
    let demo = try TestData.bytes("demo.scpt")
    let full = try withLargeStack { CompiledScriptTemplate(demo, maximumCount: 10).run() }
    #expect(full.error == "the tree has more than 10 lines")
    #expect(full.count == 11)
    let cut = try withLargeStack { CompiledScriptTemplate(Array(demo.prefix(300))).run() }
    #expect(cut.error?.hasPrefix("Failed to read ") == true && cut.error?.contains(", near offset ") == true, "\(cut.error ?? "no error")")

    // A whole number of 4,000 bytes: its digits are the work that grows faster than the file.
    let number = Array("FasdUAS 1.101.10".utf8) + header(18, 0, 0) + [6] + long(4000) + [UInt8](repeating: 0xff, count: 4000) + Array("ascr".utf8) + [0, 1, 0, 12, 0xfa, 0xde, 0xde, 0xad]
    let whole = try withLargeStack { CompiledScriptTemplate(number).run() }
    #expect(whole.error == nil)
    #expect(whole.nodes.first { $0.label == "Root" }?.value?.count == "long data block #0: class 6 (integer): ".count + 9633)
    let late = try withLargeStack { CompiledScriptTemplate(number, seconds: 0).run() }
    #expect(late.error == "time limit exceeded")
    #expect(late.nodes.map(\.label) == ["Magic", "Magic", "Version", "Second version", "Root", "Error"])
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

@Test func `the text of a tree`() {
    let input = script(text: "Hi")
    let tree = templateTree(input)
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

@Test func `the text of a tree shows the first bytes of an entry`() {
    let bytes = [UInt8](0 ..< 40)
    let tree = made(on: bytes) { hf in
        try hf.bytes(12, "few")
        try hf.bytes(13, "more")
        try hf.section("Empty")
        try hf.endSection()
        try hf.entry("none", "")
        try hf.entry("Note", "told")
    }
    #expect(tree.text(of: bytes) == """
    00000000  12  few: 00 01 02 03 04 05 06 07 08 09 0a 0b
    0000000c  13  more: 0c 0d 0e 0f 10 11 12 13 14 15 16 17 …
                  Empty
                  none:
                  Note: told\n
    """)
}

/** A text of the file is on one line, and no character of it changes what a terminal shows around it. */
@Test func `the text of a tree marks the characters of the file`() {
    let tree = made { hf in
        try hf.entry("a\nb", "one\ntwo\u{1b}[31m")
        try hf.entry("text", "a\u{a0}b")
    }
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
    let tree = made(on: [1, 2, 3]) { hf in
        try hf.uint8("a")
        try hf.section("S", collapsed: true)
        try hf.bytes(2, "b")
        try hf.entry("c", "d")
        try hf.endSection()
        try hf.section("Empty")
        try hf.endSection()
    }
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
    let demo = templateTree(input)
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
    var rest = templateTree(input).nodes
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
