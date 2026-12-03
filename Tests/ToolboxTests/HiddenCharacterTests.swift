import Foundation
import OSAToolbox
import Testing
import TestSupport

/**
 The library says which characters of a source text a reader does not
 see as they are: the tool and any program that shows a source use the
 same list.
 */
@Test func `the hidden characters of a source text`() {
    let source = "var a = \"x\u{1b}[2K\";\r\n\tvar b\u{a0}= \"👨\u{200d}👩 cu\u{200d}rl\";\n"
    var pieces: [String] = []
    var found: [HiddenCharacter] = []
    HiddenCharacter.read(source, shown: { pieces.append(String($0)) }, hidden: {
        pieces.append($0.number)
        found.append($0)
    })
    #expect(pieces == ["var a = \"x", "U+001B", "[2K\";\r\n\tvar b", "U+00A0", "= \"👨\u{200d}👩 cu", "U+200D", "rl\";\n"])
    #expect(found.map(\.effect) == [.changesDisplay, .drawsNothing, .drawsNothing])
    #expect(found.map(\.mark) == ["«U+001B»", "«U+00A0»", "«U+200D»"])
    #expect(found.map(\.name) == ["ESCAPE", "NO-BREAK SPACE", "ZERO WIDTH JOINER"])
    #expect(HiddenCharacter("\u{f8ff}").name == nil)

    #expect(HiddenCharacter.count(in: source) == 3)
    #expect(HiddenCharacter.marked(source) == "var a = \"x«U+001B»[2K\";\r\n\tvar b«U+00A0»= \"👨\u{200d}👩 cu«U+200D»rl\";\n")
    #expect(HiddenCharacter.count(in: "on run\n\treturn \"Café ✓\"\nend run\n") == 0)
    #expect(HiddenCharacter.marked("") == "")
}

/**
 The source of an AppleScript has no character that changes how the
 text around it is shown: `decompile` writes it in another form. A
 character that draws nothing stays, so that the source compiles to
 the same text, and the library finds it there.
 */
@Test func `the hidden characters of the source of an AppleScript`() throws {
    #expect(!TestData.compiledFixtures.isEmpty)
    for name in TestData.compiledFixtures {
        let source = try decompile(TestData.bytes("compiled/\(name).scpt")).source
        HiddenCharacter.read(source, shown: { _ in }, hidden: { character in
            #expect(character.effect == .drawsNothing, "\(name): \(character.number)")
        })
    }
}
