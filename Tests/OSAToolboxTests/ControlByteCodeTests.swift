import Foundation
@testable import osatool
import OSAToolbox
import Testing
import TestSupport

/**
 The fixture `enumeration_unknown`, `return «constant testABCD»`, with
 the bytes of an enumerator of Microsoft Office in place of `ABCD`:
 `00 ce 00 03` is a selection type of PowerPoint.
 */
private func officeConstant() throws -> [UInt8] {
    var script = try TestData.bytes("compiled/enumeration_unknown.scpt")
    let code = Array("testABCD".utf8)
    let place = try #require(script.indices.first { script[$0...].starts(with: code) })
    script.replaceSubrange(place + 4 ..< place + 8, with: [0x00, 0xce, 0x00, 0x03])
    return script
}

/**
 A code of a raw form can hold a control byte. Microsoft Office gives
 such codes to its enumerators, and a script for Office that is read
 on a Mac without Office has them in their raw form.

 The compiler reads each character between the chevrons as one byte of
 MacRoman, so the only source of such a code has the control byte
 itself. The tool prints no control character. It writes the code in
 hexadecimal, as a mark: a program that shows the source knows from
 the kind of the token that the tool wrote these characters.
 */
@Test func `a code with a control byte is a mark of the source`() throws {
    let result = try decompile(officeConstant())
    #expect(result.source.contains("    return «constant test0x00ce0003»\n"))
    #expect(result.diagnostics.isEmpty)
    #expect(result.codesInHexadecimal == ["0x00ce0003"])

    var raw: [String] = []
    var marks: [String] = []
    result.readTokens { token, text in
        if token.kind == .raw {
            raw.append(String(text))
        } else if token.kind == .mark {
            marks.append(String(text))
        }
    }
    #expect(raw == ["«constant test", "»"])
    #expect(marks == ["0x00ce0003"])

    // A code with no control byte is not one of them: only a mark is.
    #expect(try decompile(TestData.bytes("compiled/enumeration_unknown.scpt")).codesInHexadecimal.isEmpty)
}

/**
 A constant of eight bytes can start with zero bytes: the compiler
 makes one from a raw form whose first character is the byte 0. As a
 number, such a constant fits in fewer bytes, and the tool read it as
 a shorter code:

 ```
 00 00 00 00 41 42 43 44    «class ABCD»              a class: another file
 00 65 73 74 41 42 43 44    «constant 65737441424344» a form of no compiler
 ```

 The file says how many bytes the constant has. With that count the
 constant is two codes, and the code with the zero bytes is a mark.
 */
@Test func `a constant of eight bytes that starts with zero bytes is two codes`() throws {
    let fixture = try TestData.bytes("compiled/enumeration_unknown.scpt")
    let place = try #require(fixture.indices.first { fixture[$0...].starts(with: Array("testABCD".utf8)) })
    let cases: [(first: [UInt8], source: String, listing: String, codes: [String])] = [
        ([0, 0, 0, 0], "«constant 0x00000000ABCD»", "constant(0x0000000041424344)", ["0x00000000"]),
        ([0, 0x65, 0x73, 0x74], "«constant 0x00657374ABCD»", "constant(0x0065737441424344)", ["0x00657374"]),
        ([0, 0, 0, 0x74], "«constant 0x00000074ABCD»", "constant(0x0000007441424344)", ["0x00000074"]),
    ]
    for test in cases {
        var script = fixture
        script.replaceSubrange(place ..< place + 4, with: test.first)
        let result = try decompile(script, options: DecompileOptions(strict: true))
        #expect(result.source.contains("    return \(test.source)\n"), "\(test.source)")
        #expect(result.codesInHexadecimal == test.codes)
        #expect(result.diagnostics.isEmpty)
        // The listing shows the eight bytes: a code of four bytes has eight digits there.
        let listing = runTool(["disassemble", "--color", "never", "-"], input: script)
        #expect(listing.output.contains(test.listing), "\(test.listing)")
    }
}

/**
 The source with such a mark does not compile, and nothing else of the
 text shows it: the command tells it, with the codes.
 */
@Test func `decompile tells that a code in hexadecimal does not compile`() throws {
    let script = try officeConstant()
    let note = "note: 1 code has a control byte (0x00ce0003): it is printed in hexadecimal, "
        + "a form that the compiler does not read, so the printed source does not compile\n"
    let plain = runTool(["decompile", "--color", "never", "-"], input: script)
    #expect(plain.code == 0)
    #expect(plain.error == note)
    #expect(plain.output.contains("return «constant test0x00ce0003»\n"))

    // In colours, the mark is in reverse video inside the raw form, and the note is the same.
    let colored = runTool(["decompile", "--color", "always", "-"], input: script)
    #expect(colored.error == note)
    #expect(colored.output.contains("\u{1b}[31m«constant test\u{1b}[0m\u{1b}[7m0x00ce0003\u{1b}[0m\u{1b}[31m»\u{1b}[0m"))

    // Strict mode does not refuse the script: a compiler wrote this code.
    #expect(runTool(["decompile", "--strict", "--color", "never", "-"], input: script).code == 0)

    // The listing shows the bytes of every code: it has no note.
    let listing = runTool(["disassemble", "--color", "never", "-"], input: script)
    #expect(listing.error.isEmpty)
    #expect(listing.output.contains("constant(0x7465737400ce0003)"))

    let none = try runTool(["decompile", "--color", "never", "-"], input: TestData.bytes("compiled/enumeration_unknown.scpt"))
    #expect(none.error.isEmpty)
}

/** The text of the note for several codes: the first ones are named, and the others are counted. */
@Test func `the note names the first codes in hexadecimal`() {
    #expect(Decompile.told(codes: []) == nil)
    #expect(Decompile.told(codes: ["0x00000001", "0x00000002"]) == "note: 2 codes have a control byte (0x00000001, 0x00000002): each one is printed in hexadecimal, "
        + "a form that the compiler does not read, so the printed source does not compile")
    let many = (1 ... 7).map { "0x0000000\($0)" }
    #expect(Decompile.told(codes: many)?.hasPrefix("note: 7 codes have a control byte (0x00000001, 0x00000002, 0x00000003, 0x00000004, 0x00000005 and 2 more): each one is") == true)
}

/**
 The source of the three raw forms with each of the 256 bytes in a
 code: the byte itself, as a character of MacRoman. A constant has
 the byte in each of its two codes, and at the start of the first one:
 with the byte 0 there, the constant starts with a zero byte.

 The compiler stores two enumerators of one handler with the same
 second code as one value, so each constant has its own second code.
 */
private func sourceWithEveryByte() throws -> String {
    var items: [String] = []
    for byte in UInt8.min ... UInt8.max {
        let character = try #require(String(data: Data([byte]), encoding: .macOSRoman))
        let digits = unsafe String(format: "%02x", byte)
        items.append("«class a\(character)bc»")
        items.append("«constant test\(character)xyz»")
        items.append("«constant \(character)estk\(digits)z»")
        items.append("«data d\(character)bc00CE»")
    }
    return "return {" + items.joined(separator: ", ") + "}\n"
}

/**
 The compiler is asked, compile only, for each of the 256 bytes in a
 class, in the two codes of a constant and in the type of a data
 literal.

 ```
 source with the bytes ── osacompile -x ──▶ script ── osatool ──▶ printed
        │                                                           │
        └──── the same text, with the bytes in place of the marks ──┘
 ```

 So each character that the tool prints for a byte is the character
 that the compiler reads as that byte, `»` and a no-break space too.
 Only the 33 control bytes have a mark, and the compiler refuses the
 text with the marks.
 */
@Test(.enabled(if: appleToolsEnabled))
func `the compiler reads each byte of a raw code as the tool prints it`() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-codes-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let source = try sourceWithEveryByte()
    let file = folder.appendingPathComponent("source.applescript")
    try Data(source.utf8).write(to: file)
    let script = folder.appendingPathComponent("source.scpt")
    let compiled = try osacompile(file, to: script, runOnly: true)
    try #require(compiled.status == 0, "osacompile: \(compiled.error)")

    let result = try decompile([UInt8](Data(contentsOf: script)))
    #expect(result.diagnostics.isEmpty)
    // A control byte is one of 33, in four places: the code of a class, each code of a constant, the type of a data literal.
    #expect(result.codesInHexadecimal.count == 33 * 4)
    #expect(result.source.contains("«constant 0x00657374k00z»"))

    // The printed text, with the bytes of each mark in place of the mark.
    var rebuilt = ""
    result.readTokens { token, text in
        guard token.kind == .mark else {
            rebuilt += text
            return
        }
        for digits in text.split(separator: "0x") {
            var bytes: [UInt8] = []
            var index = digits.startIndex
            while index < digits.endIndex {
                let next = digits.index(index, offsetBy: 2)
                bytes.append(UInt8(digits[index ..< next], radix: 16) ?? 0)
                index = next
            }
            rebuilt += String(data: Data(bytes), encoding: .macOSRoman) ?? ""
        }
    }
    #expect(rebuilt == source)

    // The compiler does not read the hexadecimal form.
    let printed = folder.appendingPathComponent("printed.applescript")
    try Data(result.source.utf8).write(to: printed)
    let refused = try osacompile(printed, to: folder.appendingPathComponent("printed.scpt"), runOnly: true)
    #expect(refused.status != 0)
}
