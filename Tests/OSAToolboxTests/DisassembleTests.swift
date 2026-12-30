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
    #expect(text.contains("literal-index=6     ; \"Starting demo script…\"\n"))
    #expect(!text.contains("vector(type=177"))
}

/** The comments give what the bytes do not show: names, words, forms. */
@Test func `comments in the listing`() throws {
    let text = try disassemble(TestData.bytes("demo.scpt")).text()
    let wanted = [
        "MakeObjectAlias                             ; index\n",
        "RepeatInRange           variable-index=3    ; \"i\"\n",
        "PushParentVariable      parent-depth=1, variable-index=0    ; \"current_prefix\"\n",
        "; constant(0x636f626a) 'cobj' item\n",
        "; constant(0x54455854) 'TEXT' string\n",
        "0xffff8000,\"TEXT\",0x00000000) do shell script\n",
    ]
    for want in wanted {
        #expect(text.contains(want), "listing missing \(want)")
    }
}

/**
 The summary of a descriptor is bytes in hexadecimal. The target of
 `tell application "Finder"` is such a descriptor, an alias record, and
 so is an application of another machine. For these two the listing
 also gives the application, as the source writes it.
 */
@Test func `the listing names the application of a descriptor`() throws {
    let local = try disassemble(TestData.bytes("compiled/application_target.scpt"))
    #expect(local.text().contains("PushLiteral             literal-index=0     ; descriptor(\"alis\",000000000140000200010c4d6163696e746f736820484400...) application \"Finder\"\n"))
    #expect(listingLines(local).contains(["comment:00000", "comment:e0", "keyword:PushLiteral", "number:0", "type:application", "string:\"Finder\""]))
    #expect(local.json().contains(#"...) application \"Finder\"""#))

    let remote = try disassemble(TestData.bytes("remote/remote-application.scpt"))
    // The name is stored with `%` and two digits for a byte that an address cannot have.
    #expect(remote.text().contains(#"...) application "Café %41 #1?x" of machine "eppc://example.invalid/Other""# + "\n"))
    #expect(listingLines(remote).contains { $0.suffix(4) == ["type:application", "string:\"My App\"", "type:machine", "string:\"eppc://user:pwd@example.invalid:3031\""] })

    // The name comes from the record, not from a dictionary.
    let bare = try disassemble(TestData.bytes("compiled/application_target.scpt"), options: DisassembleOptions(terminology: ScriptingTerminology(Registry())))
    #expect(bare.text().contains("...) application \"Finder\"\n"))
}

/** Without a dictionary a code keeps its characters and gets no word. */
@Test func `comments without terminology`() throws {
    let options = DisassembleOptions(terminology: ScriptingTerminology(Registry()))
    let text = try disassemble(TestData.bytes("demo.scpt"), options: options).text()
    #expect(text.contains("; constant(0x636f626a) 'cobj'\n"))
    #expect(text.contains("0xffff8000,\"TEXT\",0x00000000)\n"))
    #expect(text.contains("MakeObjectAlias                             ; index\n"))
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
 The lines of a listing, each one as its parts that are not plain:
 `["comment:00000", "comment:e0", "keyword:PushLiteral", "number:0", "string:\"hello\""]`.
 */
func listingLines(_ listing: Disassembly) -> [[String]] {
    var lines: [[String]] = [[]]
    listing.readTokens { token, text in
        if token.kind == .plain {
            lines.append(contentsOf: Array(repeating: [], count: text.utf8.count(where: { $0 == 0x0a })))
        } else {
            lines[lines.count - 1].append("\(token.kind):\(text)")
        }
    }
    return lines
}

/**
 The code that writes a line of the listing knows what each part of it
 is, and gives it a kind of a source text: one table of colours draws
 the source and the listing.

 This listing is made by hand: its annotations are texts alone, and
 they have no kind. See `each annotation has the kind of what it is`.
 */
@Test func `each part of the listing has its kind`() {
    let listing = Disassembly(version: "1.10", functions: [
        DisassemblyFunction(
            offset: 2, name: "\"run\"", arguments: "nil",
            instructions: [
                DisassemblyInstruction(
                    offset: 0, opcode: 0x59, mnemonic: "Jump", rawHex: "590004",
                    operands: [DisassemblyOperand(kind: .branchTarget, value: 5)],
                ),
                DisassemblyInstruction(
                    offset: 3, opcode: 0x61, mnemonic: "PushLiteralExtended", rawHex: "61000f",
                    operands: [DisassemblyOperand(kind: .literalIndex, value: 15)],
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
      00003  61000f       PushLiteralExtended     literal-index=15    ; "hello", constant(0x636f626a) 'cobj' item, never reached
      ; reached inside the instructions above:
      00005  0f           Return                  \n
    """)
    #expect(listingParts(listing) == [
        "function:\"run\"",
        "note:; not the code of a compiler: a run may not follow the order of the listing",
        "note:; 00000: Jump leads to 0x5, inside another instruction",
        "comment:00000", "comment:590004", "keyword:Jump", "number:0x5",
        "comment:00003", "comment:61000f", "keyword:PushLiteralExtended", "number:15", "note:never reached",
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
        "comment:00000", "comment:e0", "keyword:PushLiteral", "hidden:\u{2800}", "hidden:\u{a0}",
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

/** What a token of a listing is of, as a short text: `0`, `0.name`, `0:1.operand 0`, `0:0h.offset` for a hidden instruction, `-` for no part. */
func partText(_ part: ListingPart?) -> String {
    guard let part else {
        return "-"
    }
    let line = "\(part.function)" + (part.instruction.map { ":\($0)" + (part.isHidden ? "h" : "") } ?? "")
    return switch part.kind {
    case .name: line + ".name"
    case .offset: line + ".offset"
    case .bytes: line + ".bytes"
    case .mnemonic: line + ".mnemonic"
    case let .operand(index): line + ".operand \(index)"
    case .annotation: line + ".annotation"
    case .other: line
    }
}

/**
 A token of the listing names what it is of: the function, the
 instruction, and the part of the line. A program that ties the listing
 to the source and to the bytes counts no line and no token.

 A line is of its function or of its instruction from its first
 character to its line feed. The lines that the tool writes about a
 function are of no part.
 */
@Test func `each token of the listing names what it is of`() {
    let listing = Disassembly(version: "1.10", functions: [
        DisassemblyFunction(offset: 1, name: "\"first\"", arguments: "nil", instructions: [
            DisassemblyInstruction(offset: 0, opcode: 0x0f, mnemonic: "Return", rawHex: "0f"),
        ]),
        DisassemblyFunction(
            offset: 2, name: "\"run\"", arguments: "nil",
            instructions: [
                DisassemblyInstruction(
                    offset: 0, opcode: 0x59, mnemonic: "Jump", rawHex: "590004",
                    operands: [DisassemblyOperand(kind: .branchTarget, value: 5)],
                ),
                DisassemblyInstruction(
                    offset: 3, opcode: 0x62, mnemonic: "PushParentVariable", rawHex: "6200010000",
                    operands: [DisassemblyOperand(kind: .parentDepth, value: 1), DisassemblyOperand(kind: .variableIndex, value: 0)],
                    annotations: ["\"saved\""], unreachable: true,
                ),
            ],
            findings: [DisassemblyFinding(offset: 0, message: "Jump leads to 0x5, inside another instruction")],
            hiddenInstructions: [DisassemblyInstruction(offset: 5, opcode: 0x0f, mnemonic: "Return", rawHex: "0f")],
        ),
    ])
    // Each line, with the parts of its tokens that are not the rest of the line.
    var lines: [String] = [""]
    var named: [String] = []
    listing.readParts { token, text, part in
        if let part, part.kind != .other {
            named.append("\(partText(part)) \(token.kind) \(text)")
        }
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index > 0 {
                lines.append("")
            }
            if !line.isEmpty, !lines[lines.count - 1].hasSuffix("[\(partText(part))]") {
                lines[lines.count - 1] += "[\(partText(part))]"
            }
        }
    }
    #expect(named == [
        "0.name function \"first\"",
        "0:0.offset comment 00000", "0:0.bytes comment 0f", "0:0.mnemonic keyword Return",
        "1.name function \"run\"",
        "1:0.offset comment 00000", "1:0.bytes comment 590004", "1:0.mnemonic keyword Jump", "1:0.operand 0 number 0x5",
        "1:1.offset comment 00003", "1:1.bytes comment 6200010000", "1:1.mnemonic keyword PushParentVariable",
        "1:1.operand 0 number 1", "1:1.operand 1 number 0",
        "1:1.annotation plain \"saved\", ", "1:1.annotation note never reached",
        "1:0h.offset comment 00005", "1:0h.bytes comment 0f", "1:0h.mnemonic keyword Return",
    ])
    // The parts of each line, in its order: a line is of one function, or of one instruction.
    #expect(lines == [
        "[-]",
        "",
        "[0][0.name][0]",
        "[0:0][0:0.offset][0:0][0:0.bytes][0:0][0:0.mnemonic][0:0]",
        "",
        "[1][1.name][1]",
        "[-]",
        "[-]",
        "[1:0][1:0.offset][1:0][1:0.bytes][1:0][1:0.mnemonic][1:0][1:0.operand 0]",
        "[1:1][1:1.offset][1:1][1:1.bytes][1:1][1:1.mnemonic][1:1][1:1.operand 0][1:1][1:1.operand 1][1:1][1:1.annotation]",
        "[-]",
        "[1:0h][1:0h.offset][1:0h][1:0h.bytes][1:0h][1:0h.mnemonic][1:0h]",
        "",
    ])
    #expect(ListingPart(kind: .operand(1), function: 1, instruction: 1) != ListingPart(kind: .operand(1), function: 1, instruction: 1, isHidden: true))
}

/**
 A mark is longer than the character that it is written for, and the
 parts after it move with the text: the name of a function with a
 mark in it is still one part, and the instruction after it has its
 own parts.
 */
@Test func `the parts of the listing move with the marks`() {
    let listing = Disassembly(version: "1.10", functions: [
        DisassemblyFunction(
            offset: 2, name: "\"a\u{1b}[2Kb\"", arguments: "nil",
            instructions: [
                DisassemblyInstruction(
                    offset: 0, opcode: 0xe0, mnemonic: "Push\u{1b}Literal", rawHex: "e0",
                    operands: [DisassemblyOperand(kind: .literalIndex, value: 0)],
                    annotations: ["\"a\u{2800}b\"", "no\u{a0}break"],
                ),
            ],
        ),
        // A part that is a mark from its first byte to its last.
        DisassemblyFunction(offset: 3, name: "\u{1b}", arguments: "nil", instructions: [
            DisassemblyInstruction(offset: 0, opcode: 0x0f, mnemonic: "Return", rawHex: "0f"),
        ]),
    ])
    var named: [String] = []
    listing.readParts { token, text, part in
        if let part, part.kind != .other {
            named.append("\(partText(part)) \(token.kind) \(text)")
        }
    }
    #expect(named == [
        "0.name function \"a", "0.name mark «U+001B»", "0.name function [2Kb\"",
        "0:0.offset comment 00000", "0:0.bytes comment e0",
        "0:0.mnemonic keyword Push", "0:0.mnemonic mark «U+001B»", "0:0.mnemonic keyword Literal",
        "0:0.operand 0 number 0",
        "0:0.annotation plain \"a", "0:0.annotation hidden \u{2800}", "0:0.annotation plain b\", no",
        "0:0.annotation hidden \u{a0}", "0:0.annotation plain break",
        "1.name mark «U+001B»",
        "1:0.offset comment 00000", "1:0.bytes comment 0f", "1:0.mnemonic keyword Return",
    ])
}

/**
 In the listing of a file, the tokens that name their part are the
 tokens of `readTokens`, cut where a part ends: together they are all
 of the text. The text of a part is what the listing has for its
 instruction: its offset, its bytes, its mnemonic, the value of its
 operand. Each instruction has its line, in the order of the listing.
 */
@Test func `the parts of the listing of a file are those of its instructions`() throws {
    let fuzz = try TestData.names(in: "fuzz", suffix: ".scpt").map { "fuzz/\($0)" }
    var instructions = 0
    for name in TestData.compiledFixtures.map({ "compiled/\($0)" }) + fuzz + ["demo", "seccon", "showcase", "poc/guard-skipped"] {
        guard let listing = try? disassemble(TestData.bytes("\(name).scpt")) else {
            #expect(name.hasPrefix("fuzz/"), "\(name)")
            continue
        }
        var tokens: [SourceToken] = []
        listing.readTokens { token, _ in
            tokens.append(token)
        }
        var joined = ""
        var end = 0
        // The tokens of the parts, put together again where two that follow each other have one kind.
        var merged: [SourceToken] = []
        // The lines that were read: the line of each function, then one for each of its instructions.
        var read: [ListingPart] = []
        listing.readParts { token, text, part in
            #expect(token.range.lowerBound == end && text.utf8.count == token.range.count && !text.isEmpty, "\(name)")
            end = token.range.upperBound
            joined += text
            if let last = merged.last, last.kind == token.kind, token.kind != .hidden {
                merged[merged.count - 1].range = last.range.lowerBound ..< token.range.upperBound
            } else {
                merged.append(token)
            }
            guard let part else {
                return
            }
            let function = listing.functions[part.function]
            guard let index = part.instruction else {
                if part.kind == .name {
                    #expect(function.name.contains(text) || token.kind == .mark || token.kind == .hidden, "\(name)")
                    read.append(part)
                }
                return
            }
            let instruction = (part.isHidden ? function.hiddenInstructions : function.instructions)[index]
            switch part.kind {
            case .offset:
                #expect(Int(text, radix: 16) == instruction.offset && token.kind == .comment, "\(name)")
                read.append(part)
            case .bytes:
                #expect(text == instruction.rawHex && text.utf8.count == 2 * instruction.byteCount, "\(name)")
            case .mnemonic:
                #expect(text == instruction.mnemonic && token.kind == .keyword, "\(name)")
            case let .operand(operand):
                let value = instruction.operands[operand].value
                let hexadecimal = instruction.operands[operand].kind == .branchTarget
                let written = text.hasPrefix("-") ? text.dropFirst() : text[...]
                #expect((hexadecimal ? Int(written.dropFirst(2), radix: 16) : Int(written)) == abs(value) && token.kind == .number, "\(name): \(text)")
            case .annotation:
                #expect(!instruction.annotations.isEmpty || instruction.unreachable, "\(name)")
            case .name:
                Issue.record("\(name): an instruction has no name")
            case .other:
                #expect(token.kind == .plain, "\(name): \(text)")
            }
        }
        #expect(joined == listing.text(), "\(name)")
        #expect(merged == tokens, "\(name)")
        // One line for each function and for each instruction, in the order of the listing. A name with a mark in it is read in several tokens.
        var expected: [ListingPart] = []
        for (index, function) in listing.functions.enumerated() {
            expected.append(ListingPart(kind: .name, function: index))
            expected += function.instructions.indices.map { ListingPart(kind: .offset, function: index, instruction: $0) }
            expected += function.hiddenInstructions.indices.map { ListingPart(kind: .offset, function: index, instruction: $0, isHidden: true) }
            instructions += function.instructions.count + function.hiddenInstructions.count
        }
        var lines: [ListingPart] = []
        for part in read where lines.last != part {
            lines.append(part)
        }
        #expect(lines == expected, "\(name)")
    }
    #expect(instructions > 7000)
}

/**
 The kind of an operand is one of five, and its raw value is the text
 that the listings have always written: the label in the text, and
 `kind` in the JSON.
 */
@Test func `the kind of an operand has the text of the listing`() throws {
    #expect(DisassemblyOperand.Kind.allCases.map(\.rawValue) == ["signed-word", "literal-index", "variable-index", "parent-depth", "branch-target"])
    let listing = try disassemble(TestData.bytes("showcase.scpt"))
    var seen: Set<DisassemblyOperand.Kind> = []
    for function in listing.functions {
        for instruction in function.instructions {
            for operand in instruction.operands {
                seen.insert(operand.kind)
            }
        }
    }
    #expect(seen == Set(DisassemblyOperand.Kind.allCases))
    let json = listing.json()
    let text = listing.text()
    for kind in DisassemblyOperand.Kind.allCases {
        #expect(json.contains("\"kind\": \"\(kind.rawValue)\""))
        #expect(text.contains("\(kind.rawValue)="))
    }
}

/**
 An instruction tells how many bytes it is. In code that a compiler
 wrote, the instructions follow each other: the next one starts where
 this one ends.
 */
@Test func `an instruction tells its number of bytes`() throws {
    #expect(DisassemblyInstruction(offset: 0, opcode: 0x62, mnemonic: "PushParentVariable", rawHex: "6200010000").byteCount == 5)
    #expect(DisassemblyInstruction(offset: 0, opcode: 0x0f, mnemonic: "Return", rawHex: "0f").byteCount == 1)
    var checked = 0
    for name in ["demo", "showcase", "seccon"] {
        for function in try disassemble(TestData.bytes("\(name).scpt")).functions where function.findings.isEmpty {
            for (instruction, next) in zip(function.instructions, function.instructions.dropFirst()) {
                #expect(instruction.offset + instruction.byteCount == next.offset, "\(name): \(function.name) at \(instruction.offset)")
                checked += 1
            }
        }
    }
    #expect(checked > 2500)
}

/**
 The annotations start on one column: the `;` is 20 characters after
 the start of the operands. Operands that are too long for this move it
 to the next column that 4 divides, with two spaces or more in front
 of it: long lines that follow each other are aligned too.
 */
@Test func `the annotations of the listing start on one column`() throws {
    func line(_ operands: [(DisassemblyOperand.Kind, Int)]) -> String {
        let instruction = DisassemblyInstruction(
            offset: 0, opcode: 0xe0, mnemonic: "PushLiteral", rawHex: "e0",
            operands: operands.map { DisassemblyOperand(kind: $0.0, value: $0.1) }, annotations: ["x"],
        )
        let listing = Disassembly(functions: [DisassemblyFunction(offset: 2, name: "f", arguments: "nil", instructions: [instruction])])
        return String(listing.text().split(separator: "\n").last ?? "")
    }
    let start = "  00000  e0           PushLiteral             "
    #expect(line([]) == start + "                    ; x")
    #expect(line([(.literalIndex, 0)]) == start + "literal-index=0     ; x")
    #expect(line([(.variableIndex, 100)]) == start + "variable-index=100  ; x")
    #expect(line([(.variableIndex, 1000)]) == start + "variable-index=1000     ; x")
    #expect(line([(.parentDepth, 1), (.variableIndex, 0)]) == start + "parent-depth=1, variable-index=0    ; x")
    #expect(line([(.literalIndex, 42), (.literalIndex, 43)]) == start + "literal-index=42, literal-index=43  ; x")
    #expect(line([(.literalIndex, 420), (.literalIndex, 43)]) == start + "literal-index=420, literal-index=43     ; x")

    // In the listings of the fixtures, nearly every annotation is on the first column.
    var (first, later) = (0, 0)
    for name in snapshotInputs {
        let text = try disassemble(TestData.bytes("\(name).scpt")).text()
        for line in text.split(separator: "\n") where line.hasPrefix("  0") {
            guard let found = line.dropFirst(start.count).firstRange(of: "; ") else {
                continue
            }
            let column = line.distance(from: line.startIndex, to: found.lowerBound) - start.count
            #expect(column >= 20 && column.isMultiple(of: 4) && line[..<found.lowerBound].hasSuffix("  "), "\(name): \(line)")
            first += column == 20 ? 1 : 0
            later += column == 20 ? 0 : 1
        }
    }
    #expect(first > 2000 && later * 20 < first)
}

/**
 An annotation of `disassemble` has the kind of what it is, where the
 code tells it. Two things are written in quotes: a text of the script,
 which the file stores as a text, and a name, which it stores as bytes.
 The instruction tells what a name is.
 */
@Test func `each annotation has the kind of what it is`() throws {
    func lines(_ name: String) throws -> [[String]] {
        try listingLines(disassemble(TestData.bytes("\(name).scpt"), options: DisassembleOptions(terminology: .builtIn())))
    }
    let demo = try lines("demo")
    for want in [
        // A text of the script, and a number.
        ["comment:00002", "comment:e1", "keyword:PushLiteral", "number:1", "string:\"/path/to/Logger.scpt\""],
        ["comment:00083", "comment:610022", "keyword:PushLiteralExtended", "number:34", "number:22"],
        // The name of a handler that is called, and the names of variables.
        ["comment:0000e", "comment:2b0005", "keyword:PositionalMessageSend", "number:5", "function:\"logMessage\""],
        ["comment:00009", "comment:d3", "keyword:PopGlobal", "number:3", "variable:\"other_script\""],
        ["comment:0001a", "comment:6200010000", "keyword:PushParentVariable", "number:1", "number:0", "variable:\"current_prefix\""],
        // The word of an event is the name of a command.
        ["comment:00005", "comment:0c0002", "keyword:MessageSend", "number:2", "command:load script"],
    ] {
        #expect(demo.contains(want), "\(want)")
    }
    // The form of a specifier has no kind. A class of the language is a type, as in the source,
    // also when it is not next to the instruction that takes it.
    #expect(demo.contains(["comment:00003", "comment:2f", "keyword:MakeObjectAlias"]))
    #expect(demo.contains(["comment:00001", "comment:e0", "keyword:PushLiteral", "number:0", "type:POSIX file"]))

    // A name of the author is a variable, as in the source, also where the instruction that follows
    // reads it as a property. That instruction tells what a word of a dictionary is.
    let all = try (demo + lines("compiled/object_property") + lines("compiled/error_signatures") + lines("compiled/labeled_handlers")).map { $0.dropFirst(2).joined(separator: " ") }
    for want in [
        "keyword:PushLiteral number:0 variable:\"object\"",
        "keyword:PushLiteralExtended number:23 property:contents",
        "keyword:PushLiteral number:11 type:string",
        // The word of a parameter, and the name of a handler with labels.
        "keyword:PushLiteral number:0 parameter:number",
        "keyword:MessageSend number:3 function:\"describe\"",
        // The label of a parameter is a name of the author too.
        "keyword:PushLiteral number:0 variable:\"flag\"",
    ] {
        #expect(all.contains(want), "\(want)")
    }
}
