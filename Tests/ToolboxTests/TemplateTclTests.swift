import Extensions
import Foundation
@testable import OSAToolbox
import Testing
import TestSupport

/**
 Tests of what the Tcl of Hex Fiend (8.5) makes of a value, written
 in Swift (`TclText`): the template in Swift must write the texts of
 the template for Hex Fiend.

 Each test has values with the text that Tcl gives, written here. It
 then gives many more values to `/usr/bin/tclsh`, which is Tcl 8.5,
 and compares: this part runs when the system has `tclsh`.
 */
private let tclsh = "/usr/bin/tclsh"
private let tclshAvailable = FileManager.default.isExecutableFile(atPath: tclsh)

/** Runs a script of Tcl on a file of lines, and gives the lines that it prints. `nil` when the system has no `tclsh`. */
private func tcl(_ script: String, lines: [String] = []) throws -> [String]? {
    guard tclshAvailable else {
        return nil
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-tcl-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let scriptFile = folder.appendingPathComponent("script.tcl")
    let linesFile = folder.appendingPathComponent("lines.txt")
    try Data(script.utf8).write(to: scriptFile)
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: linesFile)
    let done = try run(tclsh, [scriptFile.path, linesFile.path])
    try #require(done.status == 0, "\(done.error)")
    return String(decoding: done.output, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init)
}

/** The values that differ, the first ten only: a table of 65,000 lines is not printed. */
private func expectSame(_ mine: [String], _ theirs: [String], of values: [String], sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(mine.count == theirs.count, sourceLocation: sourceLocation)
    let different = zip(values, zip(mine, theirs)).filter { $0.1.0 != $0.1.1 }
    for (value, texts) in different.prefix(10) {
        Issue.record("\(value): Swift \"\(texts.0)\", Tcl \"\(texts.1)\"", sourceLocation: sourceLocation)
    }
    #expect(different.isEmpty, "\(different.count) values", sourceLocation: sourceLocation)
}

/** A small random generator (SplitMix64) with a fixed seed. */
private struct Random {
    var state: UInt64

    mutating func next() -> UInt64 {
        self.state &+= 0x9e37_79b9_7f4a_7c15
        var value = self.state
        value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
        return value ^ (value >> 31)
    }

    mutating func below(_ bound: Int) -> Int {
        Int(self.next() % UInt64(max(bound, 1)))
    }
}

@Test func `a real number as Tcl writes it`() throws {
    let written: [(Double, String)] = [
        (1.5, "1.5"), (10000, "10000.0"), (0.1, "0.1"), (1e300, "1e+300"), (-0.0, "-0.0"), (0, "0.0"), (1.5e-7, "1.5e-7"),
        (123_456_789.125, "123456789.125"), (0.001, "0.001"), (0.0001, "0.0001"), (0.00001, "1e-5"), (2.5e-5, "2.5e-5"),
        (1e16, "10000000000000000.0"), (1e17, "1e+17"), (1.2345678901234568e17, "1.2345678901234568e+17"), (1e22, "1e+22"),
        (5e-324, "5e-324"), (-5e-324, "-5e-324"), (.greatestFiniteMagnitude, "1.7976931348623157e+308"), (-3.14, "-3.14"),
        (.infinity, "Inf"), (-.infinity, "-Inf"), (.nan, "NaN"), (-.nan, "-NaN"),
        (Double(bitPattern: 0x7ff8_0000_0000_0001), "NaN(1)"), (Double(bitPattern: 0x7ff4_0000_0000_0000), "NaN(4000000000000)"),
        // Just in the middle of two texts: Tcl takes the one above, and Swift the even one.
        (1_099_514_114_116_857.25, "1099514114116857.3"), (12_510_373_090_564.0625, "12510373090564.063"),
        // A power of two: Tcl 8.5 stops one digit early.
        (0x1p-1018, "3.560118173611523e-307"), (0x1p-1011, "4.556951262222749e-305"),
    ]
    for (value, text) in written {
        #expect(TclText.real(value) == text, "\(value)")
    }

    var random = Random(state: 42)
    var values = written.map(\.0)
    for _ in 0 ..< 4000 {
        values.append(Double(bitPattern: random.next()))
        // Numbers near the ones that a person writes.
        values.append(Double(random.below(1_000_000)) * Foundation.pow(10, Double(random.below(50) - 25)))
        // Numbers with a few bits after the point: two texts can be as near.
        let whole = Double(random.next() >> UInt64(11 + random.below(24)))
        let parts = Double(1 << UInt64(1 + random.below(8)))
        values.append((whole * parts + Double(1 + 2 * random.below(Int(parts) / 2))) / parts)
    }
    // Every power of two: the numbers below are closer than the numbers above.
    for power in -1074 ... 1023 {
        values.append(Foundation.pow(2, Double(power)))
    }
    let bits = values.map { $0.bitPattern.hex(width: 16) }
    guard let theirs = try tcl("""
    set lines [open [lindex $argv 0]]
    while {[gets $lines line] >= 0} {
        binary scan [binary format H* $line] Q number
        puts $number
    }
    """, lines: bits) else {
        return
    }
    expectSame(values.map(TclText.real), theirs, of: bits)
}

@Test func `a whole number of any size as Tcl writes it`() throws {
    let written: [([UInt8], String)] = [
        ([], "0"), ([0], "0"), ([0, 0, 0, 0, 0], "0"), ([0xff], "255"), ([0x3b, 0x9a, 0xca, 0x00], "1000000000"), ([0x3b, 0x9a, 0xc9, 0xff], "999999999"),
        ([1, 0, 0, 0, 0, 0, 0, 0, 0], "18446744073709551616"),
        ([UInt8](repeating: 0xff, count: 16), "340282366920938463463374607431768211455"),
    ]
    for (bytes, text) in written {
        #expect(try TclText.decimal(of: bytes) == text, "\(bytes.hex)")
    }
    // The work is stopped by what it asks again and again.
    #expect(throws: TemplateStop.self) {
        try TclText.decimal(of: [UInt8](repeating: 0xff, count: 64)) { () throws(TemplateStop) in throw TemplateStop("stopped", isLimit: true) }
    }

    var random = Random(state: 7)
    var values = written.map(\.0)
    for _ in 0 ..< 600 {
        let count = 1 + random.below(random.below(4) == 0 ? 300 : 24)
        var bytes = (0 ..< count).map { _ in UInt8(truncatingIfNeeded: random.next()) }
        // Zeros in front, and zeros in the middle: a group of nine digits that is all zeros.
        if random.below(3) == 0 {
            for index in 0 ..< random.below(count) {
                bytes[index] = 0
            }
        }
        values.append(bytes)
    }
    guard let theirs = try tcl("""
    set lines [open [lindex $argv 0]]
    while {[gets $lines line] >= 0} {
        binary scan [binary format H* $line] cu* digits
        set number 0
        foreach digit $digits {
            set number [expr {($number << 8) | $digit}]
        }
        puts $number
    }
    """, lines: values.map(\.hex)) else {
        return
    }
    try expectSame(values.map { try TclText.decimal(of: $0) }, theirs, of: values.map(\.hex))
}

/** The characters of a text as numbers, then the same in small letters: what the two tests of text compare. */
private func read(_ bytes: [UInt8]) -> String {
    let units = TclText.units(utf8: bytes)
    return units.map { $0.hex(width: 4) }.joined(separator: ",") + " " + TclText.lowercased(units).map { $0.hex(width: 4) }.joined(separator: ",")
}

@Test func `text as Tcl reads it and makes it small`() throws {
    let written: [([UInt8], String)] = [
        ([0x41, 0xc3, 0x89], "0041,00c9 0061,00e9"),
        // Not the shortest form, and half of a pair: Tcl 8.5 reads them.
        ([0xc0, 0x80], "0000 0000"), ([0xc1, 0xbf], "007f 007f"), ([0xe0, 0x80, 0x80], "0000 0000"), ([0xed, 0xa0, 0x80], "d800 d800"),
        // A character of four bytes, and bytes that are no character: each byte is the character of its number.
        ([0xf0, 0x9f, 0x98, 0x80], "00f0,009f,0098,0080 00f0,009f,0098,0080"), ([0xff], "00ff 00ff"), ([0x80], "0080 0080"),
        ([0xc3], "00c3 00e3"), ([0xe2, 0x82], "00e2,0082 00e2,0082"),
        // One letter for one letter: Swift writes two characters for this one.
        ([0xc4, 0xb0], "0130 0069"),
        // A mistake of the table of Tcl 8.5: the small letter of the Kelvin sign is k, U+006B.
        ([0xe2, 0x84, 0xaa], "212a 206b"),
        // A letter that Tcl 8.5 does not know.
        ([0xea, 0x99, 0x80], "a640 a640"),
    ]
    for (bytes, text) in written {
        #expect(read(bytes) == text, "\(bytes.hex)")
    }

    var random = Random(state: 99)
    var values = written.map(\.0)
    for _ in 0 ..< 5000 {
        values.append((0 ... random.below(12)).map { _ in
            let sort = random.below(6)
            let byte = UInt8(truncatingIfNeeded: random.next())
            return sort < 2 ? byte : sort < 4 ? byte | 0x80 : sort == 4 ? 0xc0 | (byte & 0x3f) : byte & 0x7f
        })
    }
    // Every character of two and of three bytes: all of the table of small letters.
    for code in 0x80 ... 0xffff {
        if code < 0x800 {
            values.append([UInt8(0xc0 | code >> 6), UInt8(0x80 | code & 0x3f)])
        } else {
            values.append([UInt8(0xe0 | code >> 12), UInt8(0x80 | (code >> 6) & 0x3f), UInt8(0x80 | code & 0x3f)])
        }
    }
    guard let theirs = try tcl("""
    proc codes {text} {
        set out {}
        foreach char [split $text ""] {
            scan $char %c code
            lappend out [format %04x $code]
        }
        return [join $out ,]
    }
    set lines [open [lindex $argv 0]]
    while {[gets $lines line] >= 0} {
        set text [encoding convertfrom utf-8 [binary format H* $line]]
        puts "[codes $text] [codes [string tolower $text]]"
    }
    """, lines: values.map(\.hex)) else {
        return
    }
    expectSame(values.map(read), theirs, of: values.map(\.hex))
}

/** The template in Swift reads MacRoman with the table of the library: it must be the table of Tcl. */
@Test func `MacRoman as Tcl reads it`() throws {
    #expect(Unicode.Scalar(macRoman: 0xdb).value == 0x20ac)
    #expect(Unicode.Scalar(macRoman: 0xf0).value == 0xf8ff)
    guard let theirs = try tcl("""
    for {set byte 0} {$byte < 256} {incr byte} {
        scan [encoding convertfrom macRoman [binary format c $byte]] %c code
        puts $code
    }
    """) else {
        return
    }
    #expect(theirs == (0 ... 255).map { String(Unicode.Scalar(macRoman: UInt8($0)).value) })
}
