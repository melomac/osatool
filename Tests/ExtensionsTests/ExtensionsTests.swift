import Extensions
import Testing

@Test func `real formatting`() {
    let cases: [(UInt64, String)] = [
        (0x0000_0000_0000_0000, "0"),
        (0x8000_0000_0000_0000, "-0"),
        (0x3ff0_0000_0000_0000, "1"),
        (0xbff0_0000_0000_0000, "-1"),
        (0x4008_0000_0000_0000, "3"),
        (0x3ff8_0000_0000_0000, "1.5"),
        (0x3fb9_9999_9999_999a, "0.1"),
        (0x40f8_6a00_0000_0000, "100000"),
        (0x412e_847e_0000_0000, "999999"),
        (0x412e_8480_0000_0000, "1e+06"),
        (0x4132_d687_0000_0000, "1.234567e+06"),
        (0x4167_8c29_d000_0000, "1.23456785e+07"),
        (0x4415_af1d_78b5_8c40, "1e+20"),
        (0x444b_1ae4_d6e2_ef50, "1e+21"),
        (0x4454_542b_a12a_337c, "1.5e+21"),
        (0x4480_f0cf_064d_d592, "1e+22"),
        (0x3f1a_36e2_eb1c_432d, "0.0001"),
        (0x3f20_2e4b_6ce5_dc68, "0.00012345"),
        (0x3ee4_f8b5_88e3_68f1, "1e-05"),
        (0x3e84_21f5_f40d_8376, "1.5e-07"),
        (0x0000_0000_0000_0001, "5e-324"),
        (0x7fef_ffff_ffff_ffff, "1.7976931348623157e+308"),
        (0x419d_6f34_5400_0000, "1.23456789e+08"),
        (0x3fe0_0000_0000_0000, "0.5"),
        (0x3efa_36e2_eb1c_432d, "2.5e-05"),
        (0x40fe_240b_3333_3333, "123456.7"),
        (0x4009_21f9_f01b_866e, "3.14159"),
        (0xc217_4876_e800_0000, "-2.5e+10"),
        (0x7ff0_0000_0000_0000, "+Inf"),
        (0xfff0_0000_0000_0000, "-Inf"),
        (0x7ff8_0000_0000_0001, "NaN"),
        (0x4059_0000_0000_0000, "100"),
        (0x430c_6bf5_2634_0000, "1e+15"),
        (0x4341_c379_37e0_8000, "1e+16"),
        (0x4376_3457_85d8_a000, "1e+17"),
        (0x3f06_0525_02ee_c7c9, "4.2e-05"),
        (0x4028_0000_0000_0000, "12"),
    ]
    for (bits, want) in cases {
        #expect(Double(bitPattern: bits).shortestDescription == want, "bits \(String(bits, radix: 16))")
    }
}

/** Each case is the bytes to quote, as hexadecimal, and the expected text. */
@Test func quoting() throws {
    let cases: [(String, String)] = [
        ("", "\"\""),
        ("616263", "\"abc\""),
        ("6122625c63", "\"a\\\"b\\\\c\""),
        ("7461620968657265", "\"tab\\there\""),
        ("6e6c0a", "\"nl\\n\""),
        ("00017f", "\"\\x00\\x01\\x7f\""),
        ("636166c3a9", "\"café\""),
        ("c2a06e627370", "\"\\u00a0nbsp\""),
        ("e280a86c73", "\"\\u2028ls\""),
        ("efa3bf", "\"\\uf8ff\""),
        ("f09f9880", "\"😀\""),
        ("626164fffe6279746573", "\"bad\\xff\\xfebytes\""),
        ("e282", "\"\\xe2\\x82\""),
        ("e282ac", "\"€\""),
        ("07080c0d0b", "\"\\a\\b\\f\\r\\v\""),
        ("c2ad", "\"\\u00ad\""),
        ("e2808b", "\"\\u200b\""),
        ("efbfbd", "\"\u{FFFD}\""),
        ("65cc81", "\"e\u{301}\""),
    ]
    for (hex, want) in cases {
        let bytes = try #require([UInt8](hex: hex))
        #expect(bytes.quoted == want, "bytes \(hex)")
    }
}

@Test func `hex helpers`() {
    #expect(([0x0a, 0xff] as [UInt8]).hex == "0aff")
    #expect([UInt8](hex: "0AfF") == [0x0a, 0xff])
    #expect([UInt8](hex: "abc") == nil)
    #expect([UInt8](hex: "zz") == nil)
    #expect(255.hex == "ff")
    #expect(5.hex(width: 5) == "00005")
    #expect(UInt8(0x0f).hex(width: 2) == "0f")
}

@Test func padding() {
    #expect("ab".padded(to: 5) == "ab   ")
    #expect("abcdef".padded(to: 5) == "abcdef")
}

@Test func `scalar classes`() {
    #expect(("é" as Unicode.Scalar).isLetter)
    #expect(!("1" as Unicode.Scalar).isLetter)
    #expect(("٣" as Unicode.Scalar).isDecimalDigit)
    #expect((" " as Unicode.Scalar).isPrintable)
    #expect(!("\u{00A0}" as Unicode.Scalar).isPrintable)
    #expect(!("\n" as Unicode.Scalar).isPrintable)
}

@Test func `error messages`() {
    #expect(ScriptError("boom").message == "boom")
    #expect(String(describing: ScriptError("boom")) == "boom")
}

@Test func `printable ASCII bytes`() {
    #expect(Array("pnam ~".utf8).isPrintableASCII)
    #expect(([] as [UInt8]).isPrintableASCII)
    #expect(![0x41, 0x0a].isPrintableASCII)
    #expect(![0x41, 0x7f].isPrintableASCII)
    #expect(![0xc3, 0xa9].isPrintableASCII)
}

@Test func `UTF-16 big-endian text`() {
    #expect(String(utf16BigEndian: [0x00, 0x68, 0x00, 0x69]) == "hi")
    #expect(String(utf16BigEndian: [0xd8, 0x3d, 0xde, 0x00]) == "😀")
    // A high surrogate alone is damaged text.
    #expect(String(utf16BigEndian: [0xd8, 0x3d, 0x00, 0x41]) == "\u{FFFD}A")
    // The last byte of an odd count is ignored.
    #expect(String(utf16BigEndian: [0x00, 0x68, 0x00]) == "h")
    #expect(String(utf16BigEndian: []) == "")
}

/** The line printed for a diagnostic names the stage, and the position when there is one. */
@Test func `diagnostic description`() {
    let located = Diagnostic(stage: .parse, offset: 0xa1, message: "RefID mismatch: expected 2, found 7")
    #expect(located.description == "parse at 0xa1: RefID mismatch: expected 2, found 7")
    #expect(located.function == nil && located.opcode == nil)

    // Offset 0 is a position: the first instruction of a function.
    let first = Diagnostic(stage: .decode, function: 2, offset: 0, opcode: 97, message: "truncated operand")
    #expect(first.description == "decode at 0x0: truncated operand")

    let general = Diagnostic(stage: .decompile, function: 3, message: "expression stack underflow")
    #expect(general.description == "decompile: expression stack underflow")
}

/** A code written as a string literal has the bytes of its characters. */
@Test func `codes from string literals`() {
    let name: Code4 = "pnam"
    #expect(name.rawValue == 0x706e_616d)
    #expect(name.bytes == Array("pnam".utf8))
    #expect(name == Code4(bytes: "pnam".utf8))
    #expect(name != "pnan")

    let run: EventCode = "aevtoapp"
    #expect(run.rawValue == 0x6165_7674_6f61_7070)
    #expect(run.first == "aevt")
    #expect(run.second == "oapp")
    #expect(run == EventCode(first: "aevt", second: "oapp"))

    // A literal works as a dictionary key and in a `switch`.
    let words: [Code4: String] = ["to  ": "to", "by  ": "by"]
    #expect(words[Code4(bytes: "by  ".utf8)] == "by")
    switch name {
    case "pnam":
        break
    default:
        Issue.record("the code did not match its literal")
    }
}

@Test func `saturating addition`() {
    #expect(2.addingSaturating(3) == 5)
    #expect((-2).addingSaturating(-3) == -5)
    #expect(Int.max.addingSaturating(1) == .max)
    #expect((Int.max - 1).addingSaturating(Int.max) == .max)
    #expect(Int.min.addingSaturating(-1) == .min)
    #expect(Int.max.addingSaturating(Int.min) == -1)
}

/**
 The source text of a program is not made by the tool: its tabs stay,
 and its line ends, also those of two characters. Every other
 character that changes what a terminal shows is a mark.
 */
@Test func `the source of a program keeps its tabs and its line ends`() {
    #expect("if (a) {\r\n\treturn 1;\n}\n".markedSource() == "if (a) {\r\n\treturn 1;\n}\n")
    #expect("a\u{1b}[2Kb\rc\r".markedSource() == "a\u{ab}U+001B\u{bb}[2Kb\u{ab}U+000D\u{bb}c\u{ab}U+000D\u{bb}")
    #expect("\u{202e}x".markedSource() == "\u{ab}U+202E\u{bb}x")
}

/**
 A character that draws nothing, or that draws as a space and is not
 U+0020, changes nothing of the text around it. The printer writes it
 as it is, and what shows a source text to a reader marks it.
 */
@Test func `a character that draws nothing`() {
    let hidden: [Unicode.Scalar] = [
        "\u{a0}", "\u{2003}", "\u{202f}", "\u{3000}", // spaces
        "\u{ad}", "\u{61c}", "\u{200e}", "\u{200f}", // format characters
        "\u{115f}", "\u{1160}", "\u{3164}", "\u{ffa0}", "\u{34f}", // letters and a mark that draw nothing
        "\u{e0001}", "\u{e0041}", "\u{e007f}", // tags
        "\u{2800}", "\u{f8ff}", "\u{f0000}", "\u{ffff}", // no dot, private use, not a character
        "\u{200c}", "\u{200d}", "\u{fe0f}", "\u{e0100}", // joiners and selectors
    ]
    for scalar in hidden {
        #expect(scalar.drawsNothing, "\(scalar.number)")
    }
    let shown: [Unicode.Scalar] = [" ", "a", "~", "é", "\u{301}", "漢", "ف", "👨", "\u{1f3fd}", "\u{20e3}", "«"]
    for scalar in shown {
        #expect(!scalar.drawsNothing && !scalar.hidesText, "\(scalar.number)")
    }
    // The two lists are one rule for a reader, and two for the printer.
    #expect(("\u{1b}" as Unicode.Scalar).hidesText && ("\u{202e}" as Unicode.Scalar).hidesText)
    #expect(!("\u{a0}" as Unicode.Scalar).hidesText && !("\u{200d}" as Unicode.Scalar).hidesText)
    #expect(("\u{1f600}" as Unicode.Scalar).number == "U+1F600" && ("\u{a0}" as Unicode.Scalar).mark == "\u{ab}U+00A0\u{bb}")
}

/** A source text is read as runs of text, with each character that is not shown as it is between two runs. */
@Test func `a source text is read in runs`() {
    func read(_ text: String) -> [String] {
        var pieces: [String] = []
        text.readSource(shown: { pieces.append(String($0)) }, hidden: { pieces.append($0.number) })
        return pieces
    }
    #expect(read("") == [])
    #expect(read("a\tb\r\nc\n") == ["a\tb\r\nc\n"])
    #expect(read("a\u{a0}b") == ["a", "U+00A0", "b"])
    #expect(read("\u{1b}[2K\u{3000}") == ["U+001B", "[2K", "U+3000"])
    #expect(read("a\rb") == ["a", "U+000D", "b"])
    // A name made of letters that draw nothing.
    #expect(read("var \u{3164}\u{3164} = 1") == ["var ", "U+3164", "U+3164", " = 1"])
    // A copy of `curl` in tags.
    #expect("x\u{e0063}\u{e0075}\u{e0072}\u{e006c}".markedSource() == "x«U+E0063»«U+E0075»«U+E0072»«U+E006C»")
}

/**
 A joiner and a selector are shown as they are where a text is written
 with them: an emoji, a word of a language that needs them. Next to an
 ASCII character, at an end of the text, or after another one, they
 hide something.
 */
@Test func `a joiner and a selector are marks where they join nothing`() {
    let written = [
        "👨\u{200d}👩\u{200d}👧", // a family
        "❤\u{fe0f}\u{200d}🔥", // a heart on fire: a selector, then a joiner
        "🏳\u{fe0f}\u{200d}🌈",
        "👍\u{1f3fd}",
        "می\u{200c}خواهم", // Persian
        "क\u{94d}\u{200d}ष", // Devanagari
        "葛\u{e0100}", // a form of an ideograph
        "\"⚠\u{fe0f} Café\"",
    ]
    for text in written {
        #expect(text.markedSource() == text, "\(text)")
    }
    #expect("cu\u{200d}rl".markedSource() == "cu«U+200D»rl")
    #expect("\u{200d}é".markedSource() == "«U+200D»é")
    #expect("é\u{200d}".markedSource() == "é«U+200D»")
    #expect("é\u{200d}\"".markedSource() == "é«U+200D»\"")
    #expect("é\u{200d}\u{200d}é".markedSource() == "é«U+200D»«U+200D»é")
    #expect("é\u{200c}\u{a0}é".markedSource() == "é«U+200C»«U+00A0»é")
    #expect("a\u{fe0f}".markedSource() == "a«U+FE0F»")
    #expect("\u{fe0f}".markedSource() == "«U+FE0F»")
    // Data can be hidden as a run of selectors after one character: all but the first are marks.
    #expect("😀\u{fe00}\u{fe01}\u{e0101}".markedSource() == "😀\u{fe00}«U+FE01»«U+E0101»")
    #expect("\u{a0}\u{fe0f}".markedSource() == "«U+00A0»«U+FE0F»")
    // A keycap is written with a selector after a digit.
    #expect("1\u{fe0f}\u{20e3}".markedSource() == "1«U+FE0F»\u{20e3}")
}

/** The system gives no name to a control character: the table has the alias that Unicode gives. */
@Test func `a control character has a name`() {
    #expect(("\u{0}" as Unicode.Scalar).unicodeName == "NULL")
    #expect(("\u{7}" as Unicode.Scalar).unicodeName == "ALERT")
    #expect(("\u{1b}" as Unicode.Scalar).unicodeName == "ESCAPE")
    #expect(("\u{1f}" as Unicode.Scalar).unicodeName == "INFORMATION SEPARATOR ONE")
    #expect(("\u{7f}" as Unicode.Scalar).unicodeName == "DELETE")
    #expect(("\u{85}" as Unicode.Scalar).unicodeName == "NEXT LINE")
    #expect(("\u{9b}" as Unicode.Scalar).unicodeName == "CONTROL SEQUENCE INTRODUCER")
    #expect(("\u{9f}" as Unicode.Scalar).unicodeName == "APPLICATION PROGRAM COMMAND")
    #expect(("\u{a0}" as Unicode.Scalar).unicodeName == "NO-BREAK SPACE")
    #expect(("\u{202e}" as Unicode.Scalar).unicodeName == "RIGHT-TO-LEFT OVERRIDE")
    #expect(("\u{f8ff}" as Unicode.Scalar).unicodeName == nil)
    // Every control character has one.
    #expect((0 ... 0x9f).compactMap(Unicode.Scalar.init).allSatisfy { $0.unicodeName?.isEmpty == false })
}
