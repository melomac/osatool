import Bytecode
@testable import ControlFlow
import Extensions
import Testing

// The shapes the compiler writes, as they are in the fixtures of
// `Tests/testdata/compiled` (see `control_forms`).

let ifElse: [Line] = [
    .op(.pushTrue), .to(.testIf, "else"),
] + statement + [
    .to(.jump, "end"),
    .label("else"),
] + statement + [
    .label("end"), .op(.storeResult), .op(.return),
]

let ifAlone: [Line] = [
    .op(.pushTrue), .to(.testIf, "else"),
] + statement + [
    .to(.jump, "end"),
    .label("else"), .op(.pushUndefined),
    .label("end"), .op(.storeResult), .op(.return),
]

let repeatWhile: [Line] = [
    .to(.linkRepeat, "end"), .op(.pushUndefined),
    .label("top"), .op(.pushTrue), .op(.repeatWhile),
] + statement + [
    .to(.jump, "top"),
    .label("end"), .op(.storeResult), .op(.return),
]

let repeatTimes: [Line] = [
    .to(.linkRepeat, "end"), .op(.push2), .op(.push1), .op(.pushUndefined),
    .label("top"), .op(.repeatNTimes),
] + statement + [
    .to(.jump, "top"),
    .label("end"), .op(.storeResult), .op(.return),
]

/** `repeat` … `if true then exit repeat` … `end repeat`. */
let repeatForever: [Line] = [
    .to(.linkRepeat, "end"), .op(.pushUndefined),
    .label("top"), .op(.pop),
    .op(.pushTrue), .to(.testIf, "else"), .op(.exit), .to(.jump, "endif"),
    .label("else"), .op(.pushUndefined),
    .label("endif"), .op(.storeResult),
    .to(.jump, "top"),
    .label("end"), .op(.storeResult), .op(.return),
]

let tryBlock: [Line] = [
    .to(.errorHandler, "handler"),
] + statement + [
    .to(.endErrorHandler, "end"),
    .label("handler"), .words(.handleError, [0, 1]),
] + statement + [
    .label("end"), .op(.storeResult), .op(.return),
]

@Test(arguments: [
    ("if else", ifElse), ("if", ifAlone), ("repeat while", repeatWhile), ("repeat times", repeatTimes),
    ("repeat", repeatForever), ("try", tryBlock),
])
func `the shapes of the compiler have no finding`(name: String, lines: [Line]) throws {
    #expect(try findings(lines).isEmpty, "\(name)")
    let reached = try graph(lines)
    #expect(reached.problems.isEmpty && reached.hidden.isEmpty, "\(name)")
}

@Test func `blocks inside blocks have no finding`() throws {
    // if (true and true) then  tell … repeat while … end … end  else  try … end
    let lines: [Line] = [
        .op(.pushTrue), .to(.and, "right"), .op(.pushTrue),
        .label("right"), .to(.testIf, "else"),
        .op(.pushTrue), .words(.tell, [0]),
        .to(.linkRepeat, "loopEnd"), .op(.pushUndefined),
        .label("top"), .op(.pushTrue), .op(.repeatWhile),
    ] + statement + [
        .to(.jump, "top"),
        .label("loopEnd"), .op(.endTell), .to(.jump, "end"),
        .label("else"), .to(.errorHandler, "handler"),
    ] + statement + [
        .to(.endErrorHandler, "end"),
        .label("handler"), .words(.handleError, [0, 1]),
        .label("end"), .op(.storeResult), .op(.return),
    ]
    #expect(try findings(lines) == [])
    #expect(try graph(lines).problems == [])
}

@Test func `an else if chain ends at one place`() throws {
    let lines: [Line] = [
        .op(.pushTrue), .to(.testIf, "second"),
    ] + statement + [
        .to(.jump, "end"),
        .label("second"), .op(.pushTrue), .to(.testIf, "else"),
    ] + statement + [
        .to(.jump, "end"),
        .label("else"), .op(.pushUndefined),
        .label("end"), .op(.storeResult), .op(.return),
    ]
    #expect(try findings(lines) == [])
}

@Test func `considering ends where its instruction says`() throws {
    let good: [Line] = [
        .op(.pushTrue), .op(.pushTrue), .to(.consider, "after"),
    ] + statement + [
        .op(.endConsider), .label("after"), .op(.storeResult), .op(.return),
    ]
    #expect(try findings(good) == [])
    // The operand ends the block one statement early: the reading would print the second one outside it.
    let early: [Line] = [
        .op(.pushTrue), .op(.pushTrue), .to(.consider, "after"),
    ] + statement + [
        .label("after"),
    ] + statement + [
        .op(.endConsider), .op(.storeResult), .op(.return),
    ]
    #expect(try findings(early).map(\.kind) == [.block])
}

// Code that no compiler writes.

@Test func `a jump outside an if and a repeat is a finding`() throws {
    // The statement after the jump never runs, and is read as one that does.
    let lines: [Line] = statement + [.to(.jump, "over")] + statement + [.label("over")] + statement + [.op(.return)]
    let found = try findings(lines)
    #expect(found.map(\.kind) == [.jump])
    #expect(found.first?.offset == 4)
    #expect(found.first?.message == "Jump leads to 0xb and ends no if and no repeat")
}

@Test func `a jump into an instruction is a finding`() throws {
    // 0: Jump → 5, the second operand byte of the instruction at 3.
    let code: [UInt8] = [89, 0, 4, 97, 0, 15, 15]
    let found = try findings(code)
    #expect(found.map(\.kind) == [.target])
    #expect(found.first?.message == "Jump leads to 0x5, inside another instruction")
}

@Test func `a branch outside the code is a finding`() throws {
    let found = try findings([101, 29, 0x30, 0, 15])
    #expect(found.map(\.kind) == [.target])
    #expect(found.first?.message == "TestIf leads to 0x3002, outside the code")
    #expect(try findings([101, 29, 0xff, 0xf0, 15]).first?.message == "TestIf leads to -0xe, outside the code")
}

@Test func `a conditional branch that leads backward is a finding`() throws {
    let lines: [Line] = [.label("top")] + statement + [.op(.pushTrue), .to(.testIf, "top"), .op(.return)]
    #expect(try findings(lines).first?.message == "TestIf leads backward, to 0x0")
}

@Test func `a jump out of a repeat is a finding`() throws {
    // Leaves the loop without Exit: its frame stays linked.
    let lines: [Line] = [
        .to(.linkRepeat, "end"), .op(.pushUndefined),
        .label("top"), .op(.pushTrue), .op(.repeatWhile),
        .to(.jump, "out"),
        .to(.jump, "top"),
        .label("end"), .op(.storeResult),
        .label("out"), .op(.return),
    ]
    #expect(try findings(lines).map(\.kind) == [.jump])
}

@Test func `a block that ends after the block around it is a finding`() throws {
    let lines: [Line] = [
        .to(.linkRepeat, "end"), .op(.pushUndefined),
        .label("top"), .op(.pushTrue), .op(.repeatWhile),
        .op(.pushTrue), .to(.testIf, "outside"),
        .to(.jump, "top"),
        .label("end"), .op(.storeResult),
        .label("outside"), .op(.storeResult), .op(.return),
    ]
    let found = try findings(lines)
    #expect(found.first?.kind == .target)
    #expect(found.first?.message.hasSuffix("past the end of the block around it") == true)
}

@Test func `a block cannot reach past the last Return`() throws {
    // The first part of the if jumps past the end of the code.
    let lines: [Line] = [
        .op(.pushTrue), .to(.testIf, "else"), .to(.jump, "end"),
        .label("else"), .op(.return), .label("end"),
    ]
    #expect(try findings(lines).first?.message.hasSuffix("past the end of the block around it") == true)
    #expect(try findings([Line.op(.pushTrue), .to(.testIf, "end"), .op(.return), .label("end")]).first?.message
        == "TestIf leads to 0x5, past the Return that ends the code")
}

@Test func `code that does not end with Return is a finding`() throws {
    #expect(try findings(statement).map(\.kind) == [.end])
    #expect(try findings([UInt8]()).isEmpty)
}

@Test func `Exit outside a repeat is a finding`() throws {
    #expect(try findings([Line.op(.exit), .op(.return)]).map(\.kind) == [.exit])
}

@Test func `a repeat needs its jump, to its start`() throws {
    // No jump at the end: the body runs once, and is read as a loop.
    let once: [Line] = [.to(.linkRepeat, "end"), .op(.pushUndefined), .op(.pop)] + statement + [.label("end"), .op(.storeResult), .op(.return)]
    #expect(try findings(once).map(\.kind) == [.loop])
    // The jump leads past the first statement of the body, which then runs once.
    let late: [Line] = [
        .to(.linkRepeat, "end"), .op(.pushUndefined), .op(.pop),
    ] + statement + [.label("late")] + statement + [
        .to(.jump, "late"),
        .label("end"), .op(.storeResult), .op(.return),
    ]
    let found = try findings(late)
    #expect(found.map(\.kind) == [.loop])
    #expect(found.first?.message == "Jump leads to 0x9, which is not the start of its repeat, 0x4")
}

@Test func `the test of a repeat is at its start, once`() throws {
    let afterStatement: [Line] = [
        .to(.linkRepeat, "end"), .op(.pushUndefined), .label("top"),
    ] + statement + [
        .op(.pushTrue), .op(.repeatWhile),
        .to(.jump, "top"),
        .label("end"), .op(.storeResult), .op(.return),
    ]
    #expect(try findings(afterStatement).map(\.kind) == [.loop])
    let twice: [Line] = [
        .to(.linkRepeat, "end"), .op(.pushUndefined),
        .label("top"), .op(.pushTrue), .op(.repeatWhile), .op(.pushTrue), .op(.repeatWhile),
        .to(.jump, "top"),
        .label("end"), .op(.storeResult), .op(.return),
    ]
    #expect(try findings(twice).map(\.kind) == [.loop])
    #expect(try findings([Line.op(.pushTrue), .op(.repeatWhile), .op(.return)]).map(\.kind) == [.loop])
}

@Test func `a statement inside an and is a finding`() throws {
    // `false and …`: the right side is skipped, with the statement in it.
    let lines: [Line] = [.op(.pushTrue), .to(.and, "end")] + statement + [.op(.pushTrue), .label("end"), .op(.storeResult), .op(.return)]
    let found = try findings(lines)
    #expect(found.map(\.kind) == [.statement, .statement])
    #expect(found.first?.message == "PopVariable is inside the right side of an 'and' or an 'or'")
}

@Test func `an end instruction closes a block of its kind`() throws {
    #expect(try findings([Line.op(.endTell), .op(.return)]).first?.message == "EndTell has no Tell block to close")
    let open: [Line] = [.op(.pushTrue), .words(.tell, [0])] + statement + [.op(.return)]
    let found = try findings(open)
    #expect(found.map(\.kind) == [.block])
    #expect(found.first?.offset == 1)
    #expect(found.first?.message == "the Tell block opened here is not closed")
    // A tell opened in the first part of an if, closed after it.
    let across: [Line] = [
        .op(.pushTrue), .to(.testIf, "else"), .op(.pushTrue), .words(.tell, [0]), .to(.jump, "end"),
        .label("else"), .op(.pushUndefined),
        .label("end"), .op(.endTell), .op(.storeResult), .op(.return),
    ]
    #expect(try !findings(across).isEmpty)
    let mixed: [Line] = [.op(.pushTrue), .words(.tell, [0]), .op(.push1), .op(.beginTimeout), .op(.endTell), .op(.endTimeout), .op(.return)]
    #expect(try findings(mixed).contains { $0.message == "EndTell has no Tell block to close" })
}

@Test func `the two parts of a try are where they must be`() throws {
    let noEnd: [Line] = [
        .to(.errorHandler, "handler"),
    ] + statement + [
        .label("handler"), .words(.handleError, [0, 1]), .op(.return),
    ]
    #expect(try findings(noEnd).map(\.kind) == [.handler, .handler])
    #expect(try findings([Line.to(.endErrorHandler, "end"), .label("end"), .op(.return)]).map(\.kind) == [.handler])
    #expect(try findings([Line.words(.handleError, [0, 1]), .op(.return)]).map(\.kind) == [.handler])
    // The first part ends before the handler: what is between them is read as its start.
    let gap: [Line] = [
        .to(.errorHandler, "handler"), .to(.endErrorHandler, "end"),
    ] + statement + [
        .label("handler"), .words(.handleError, [0, 1]),
        .label("end"), .op(.return),
    ]
    #expect(try !findings(gap).isEmpty)
}

@Test func `findings are counted past a limit`() throws {
    let code = [UInt8](repeating: Op.exit.rawValue, count: 1000) + [Op.return.rawValue]
    let found = try findings(code)
    #expect(found.count == maximumFindings + 1)
    #expect(found.last?.message == "\(1000 - maximumFindings) more places like these are not listed")
}

@Test func `a cut instruction is left to the decoder`() throws {
    // TestIf with one operand byte: `decode` reports it.
    #expect(try findings([101, 29, 0]).map(\.kind) == [.end])
}

@Test func `deep blocks stop the check`() throws {
    var code: [UInt8] = []
    for _ in 0 ... maximumRegionDepth + 8 {
        code += [Op.pushTrue.rawValue, Op.tell.rawValue, 0, 0]
    }
    code.append(Op.return.rawValue)
    #expect(try findings(code).contains { $0.message.hasPrefix("blocks are nested deeper") })
}
