import Extensions
import OSAToolbox
import Terminology
import Testing
import TestSupport

@Test func `demo disassembly`() throws {
    let listing = try disassemble(TestData.bytes("demo.scpt"), options: DisassembleOptions(strict: true))
    #expect(!listing.functions.isEmpty, "no functions")
    let text = listing.text()
    #expect(!text.contains(" owner=") && !text.contains(" path="), "ordinary root disassembly gained nested ownership metadata")
    let mnemonics = [
        "PushLiteral", "PushGlobal", "PopGlobal", "PushVariable", "PopVariable",
        "PushParentVariable", "PositionalMessageSend", "MessageSend",
        "MakeObjectAlias", "StoreResult", "LinkRepeat", "TestIf", "Jump", "Return",
        "ErrorHandler", "RepeatInRange",
    ]
    for want in mnemonics {
        #expect(text.contains(want), "disassembly missing \(want)")
    }
    let expectedNames = [
        5: "collectEnvironmentInfo",
        6: "deobfuscateStringList",
        7: "demoRepeats",
        14: "escapeQuotes",
    ]
    for (offset, name) in expectedNames {
        let found = listing.functions.contains { $0.offset == offset && $0.name.contains(name) }
        #expect(found, "function[\(offset)] \(name) missing from stable demo shape")
    }
}

@Test func `nested function ownership text`() {
    let listing = Disassembly(version: "1.10", functions: [
        DisassemblyFunction(offset: 8, name: "\"clicked_\"", arguments: "nil", owner: "\"AppDelegate\"", path: "root[2].vector[4][8]"),
    ])
    let text = listing.text()
    for want in ["owner=\"AppDelegate\"", "path=root[2].vector[4][8]"] {
        #expect(text.contains(want), "nested disassembly missing \(want)")
    }
}

/**
 The JSON form of the diagnostics is part of schema version 1: the
 severity is always 1, a position that is not known is written as -1,
 and a position that is 0 is left out.
 */
@Test func `diagnostics in the JSON listing`() {
    let listing = Disassembly(version: "1.10", diagnostics: [
        Diagnostic(stage: .parse, offset: 161, message: "RefID mismatch: expected 2, found 7"),
        Diagnostic(stage: .decode, function: 2, offset: 0, opcode: 97, message: "truncated operand"),
    ])
    let want = """
      "diagnostics": [
        {
          "severity": 1,
          "stage": "parse",
          "offset": 161,
          "function": -1,
          "message": "RefID mismatch: expected 2, found 7"
        },
        {
          "severity": 1,
          "stage": "decode",
          "function": 2,
          "opcode": 97,
          "message": "truncated operand"
        }
      ]
    """
    #expect(listing.json().contains(want), "\(listing.json())")
}

/**
 A text literal is a vector of class 177 around its UTF-16 text: the
 listing shows the text, not the vector.
 */
@Test func `text literals in the listing`() throws {
    let text = try disassemble(TestData.bytes("demo.scpt")).text()
    #expect(text.contains("literal-index=6  ; \"Starting demo script…\"\n"))
    #expect(!text.contains("vector(type=177"))
}

/** The comments give what the bytes do not show: names, words, forms. */
@Test func `comments in the listing`() throws {
    let text = try disassemble(TestData.bytes("demo.scpt")).text()
    let wanted = [
        "MakeObjectAlias           ; index\n",
        "RepeatInRange           variable-index=3  ; \"i\"\n",
        "PushParentVariable      parent-depth=1, variable-index=0  ; \"current_prefix\"\n",
        "; constant(0x636f626a) 'cobj' item\n",
        "; constant(0x54455854) 'TEXT' string\n",
        "0xffff8000,\"TEXT\",0x00000000) do shell script\n",
    ]
    for want in wanted {
        #expect(text.contains(want), "listing missing \(want)")
    }
}

/** Without a dictionary a code keeps its characters and gets no word. */
@Test func `comments without terminology`() throws {
    let options = DisassembleOptions(terminology: ScriptingTerminology(Registry()))
    let text = try disassemble(TestData.bytes("demo.scpt"), options: options).text()
    #expect(text.contains("; constant(0x636f626a) 'cobj'\n"))
    #expect(text.contains("0xffff8000,\"TEXT\",0x00000000)\n"))
    #expect(text.contains("MakeObjectAlias           ; index\n"))
}

/** The parts of a listing, each one as `kind:text`. The plain ones are left out: spaces, signs, what has no colour. */
func listingParts(_ listing: Disassembly) -> [String] {
    var out: [String] = []
    listing.readTokens { token, text in
        if token.kind != .plain {
            out.append("\(token.kind):\(text)")
        }
    }
    return out
}

/**
 The code that writes a line of the listing knows what each part of it
 is, and gives it a kind of a source text: one table of colours draws
 the source and the listing.
 */
@Test func `each part of the listing has its kind`() {
    let listing = Disassembly(version: "1.10", functions: [
        DisassemblyFunction(
            offset: 2, name: "\"run\"", arguments: "nil",
            instructions: [
                DisassemblyInstruction(
                    offset: 0, opcode: 0x59, mnemonic: "Jump", rawHex: "590004",
                    operands: [DisassemblyOperand(kind: "branch-target", value: 5)],
                ),
                DisassemblyInstruction(
                    offset: 3, opcode: 0x61, mnemonic: "PushLiteralExtended", rawHex: "61000f",
                    operands: [DisassemblyOperand(kind: "literal-index", value: 15)],
                    annotations: ["\"hello\"", "constant(0x636f626a) 'cobj' item"], unreachable: true,
                ),
            ],
            findings: [DisassemblyFinding(offset: 0, message: "Jump leads to 0x5, inside another instruction")],
            hiddenInstructions: [DisassemblyInstruction(offset: 5, opcode: 0x0f, mnemonic: "Return", rawHex: "0f")],
        ),
    ])
    #expect(listing.text() == """
    FAS 1.10

    function[2] "run" arguments=nil
      ; not the code of a compiler: a run may not follow the order of the listing
      ; 00000: Jump leads to 0x5, inside another instruction
      00000  590004       Jump                    branch-target=0x5
      00003  61000f       PushLiteralExtended     literal-index=15  ; "hello", constant(0x636f626a) 'cobj' item, never reached
      ; reached inside the instructions above:
      00005  0f           Return                  \n
    """)
    #expect(listingParts(listing) == [
        "function:\"run\"",
        "note:; not the code of a compiler: a run may not follow the order of the listing",
        "note:; 00000: Jump leads to 0x5, inside another instruction",
        "comment:00000", "comment:590004", "keyword:Jump", "number:0x5",
        "comment:00003", "comment:61000f", "keyword:PushLiteralExtended", "number:15", "string:\"hello\"", "note:never reached",
        "note:; reached inside the instructions above:",
        "comment:00005", "comment:0f", "keyword:Return",
    ])
}

/**
 A name and an annotation can have any character. One that hides text
 is a mark in the listing, and the mark is a part of its own. One that
 draws nothing stays in the text, and is a part of its own too: a
 program that draws the listing can show it.
 */
@Test func `a character that is not shown as it is is a part of the listing`() {
    let listing = Disassembly(version: "1.10", functions: [
        DisassemblyFunction(
            offset: 2, name: "\"a\u{1b}[2Kb\"", arguments: "nil",
            instructions: [
                DisassemblyInstruction(
                    offset: 0, opcode: 0xe0, mnemonic: "PushLiteral", rawHex: "e0",
                    annotations: ["\"a\u{2800}b\"", "constant(0x61626364) 'abcd' no\u{a0}break"],
                ),
            ],
        ),
    ])
    #expect(listing.text().contains("function[2] \"a«U+001B»[2Kb\" arguments=nil\n"))
    #expect(listing.text().contains("  ; \"a\u{2800}b\", constant(0x61626364) 'abcd' no\u{a0}break\n"))
    #expect(listingParts(listing) == [
        "function:\"a", "mark:«U+001B»", "function:[2Kb\"",
        "comment:00000", "comment:e0", "keyword:PushLiteral",
        "string:\"a", "hidden:\u{2800}", "string:b\"", "hidden:\u{a0}",
    ])
}

/** The parts follow each other, and together they are all of the text of the listing. */
@Test func `the parts of a listing are all of its text`() throws {
    let fuzz = try TestData.names(in: "fuzz", suffix: ".scpt").map { "fuzz/\($0)" }
    for name in TestData.compiledFixtures.map({ "compiled/\($0)" }) + fuzz + ["demo", "seccon"] {
        guard let listing = try? disassemble(TestData.bytes("\(name).scpt")) else {
            // A file of the fuzzer can have no listing.
            #expect(name.hasPrefix("fuzz/"), "\(name)")
            continue
        }
        let text = listing.text()
        var joined = ""
        var end = 0
        listing.readTokens { token, part in
            #expect(token.range.lowerBound == end && part.utf8.count == token.range.count, "\(name)")
            end = token.range.upperBound
            joined += part
        }
        #expect(joined == text, "\(name)")
    }
}
