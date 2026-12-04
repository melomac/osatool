import Bytecode
@testable import ControlFlow
import Extensions
import Testing

// What the compiler does with the stack, as it is in the fixtures of
// `Tests/testdata/compiled`, and what a file changed by hand can do.

/** `set x to 1` as the last statement of a block: a copy of its value stays, the value of the block. */
let lastStatement: [Line] = [.op(.push1), .op(.getData), .op(.popVariable), .op(.dup), .op(.storeResult)]

/** The messages of the stack check for some code. */
private func messages(_ lines: [Line]) throws -> [String] {
    try stack(lines).findings.map(\.message)
}

let compiled: [(String, [Line])] = [
    ("statements", statement + statement + [.op(.push1), .op(.return)]),
    ("a statement, then the result", statement + [.op(.getResult), .op(.return)]),
    ("no statement", [.op(.return)]),
    ("if and else", [.op(.pushTrue), .to(.testIf, "else")] + statement + lastStatement + [
        .to(.jump, "end"), .label("else"),
    ] + lastStatement + [.label("end"), .op(.storeResult), .op(.pushUndefined), .op(.return)]),
    ("if alone", [.op(.pushTrue), .to(.testIf, "else")] + lastStatement + [
        .to(.jump, "end"), .label("else"), .op(.pushUndefined), .label("end"), .op(.return),
    ]),
    ("a value as the last statement", [.op(.pushTrue), .to(.testIf, "else"), .op(.pushLiteral), .to(.jump, "end"), .label("else"), .op(.push2), .label("end"), .op(.return)]),
    ("repeat while", [.to(.linkRepeat, "end"), .op(.pushUndefined), .label("top"), .op(.pushTrue), .op(.repeatWhile)] + statement + lastStatement + [
        .to(.jump, "top"), .label("end"), .op(.dup), .op(.storeResult), .op(.return),
    ]),
    ("repeat 2 times", [.to(.linkRepeat, "end"), .op(.push2), .op(.push1), .op(.pushUndefined), .label("top"), .op(.repeatNTimes)] + lastStatement + [
        .to(.jump, "top"), .label("end"), .op(.return),
    ]),
    ("repeat with i from 1 to 4 by 2", [
        .to(.linkRepeat, "end"), .op(.push1), .op(.pushFour), .op(.push2), .op(.pushUndefined), .label("top"), .words(.repeatInRange, [1]),
    ] + lastStatement + [.to(.jump, "top"), .label("end"), .op(.return)]),
    ("repeat with x in list", [
        .to(.linkRepeat, "end"), .op(.pushVariable), .op(.dup), .op(.pushLiteral), .op(.pushLiteral), .op(.push2), .words(.messageSend, [2]),
        .op(.push1), .op(.pushUndefined), .label("top"), .words(.repeatInCollection, [1]),
    ] + lastStatement + [.to(.jump, "top"), .label("end"), .op(.return)]),
    ("repeat, with exit", [
        .to(.linkRepeat, "end"), .op(.pushUndefined), .label("top"), .op(.pop),
        .op(.pushTrue), .to(.testIf, "else"), .op(.exit), .to(.jump, "endif"), .label("else"), .op(.pushUndefined),
        .label("endif"), .op(.dup), .op(.storeResult), .to(.jump, "top"), .label("end"), .op(.return),
    ]),
    ("try", [.to(.errorHandler, "handler"), .op(.push1), .op(.getData), .op(.popVariable), .to(.endErrorHandler, "end"),
             .label("handler"), .words(.handleError, [0, 1]), .op(.pushUndefined), .label("end"), .op(.return)]),
    ("tell", [.op(.pushLiteral), .words(.tell, [0])] + statement + lastStatement + [.op(.endTell), .op(.return)]),
    ("tell, inside an expression", [
        .op(.pushVariable), .op(.pushLiteral), .words(.tell, [0]), .op(.pushVariable), .op(.push0), .words(.messageSend, [1]), .op(.endTell),
        .op(.add), .op(.getData), .op(.popVariable), .op(.storeResult), .op(.pushUndefined), .op(.return),
    ]),
    ("considering", [.op(.pushLiteral), .op(.pushLiteral), .to(.consider, "after")] + lastStatement + [.op(.endConsider), .label("after"), .op(.return)]),
    ("with timeout", [.op(.push2), .op(.beginTimeout)] + lastStatement + [.op(.endTimeout), .op(.return)]),
    ("with transaction", [.op(.pushUndefined), .to(.beginTransaction, "end")] + lastStatement + [.label("end"), .op(.endTransaction), .op(.return)]),
    ("and", [.op(.pushTrue), .to(.and, "end"), .op(.pushVariable), .to(.or, "end"), .op(.pushTrue), .label("end"), .op(.return)]),
    ("a list of four, and a call", [.op(.push1), .op(.push2), .op(.push3), .op(.pushLiteral), .op(.pushFour), .op(.makeList), .op(.push0), .words(.messageSend, [1]), .op(.return)]),
    ("a record", [.op(.pushLiteral), .op(.push1), .op(.push2), .op(.makeRecord), .op(.return)]),
    ("set {a, b} to x", [
        .op(.pushVariable), .op(.getData),
        .op(.dup), .op(.pushLiteral), .op(.push1), .op(.specifierIndex), .op(.getData), .op(.popVariable), .op(.pop),
        .op(.dup), .op(.pushLiteral), .op(.push2), .op(.specifierIndex), .op(.getData), .op(.popVariable), .op(.pop),
        .op(.storeResult), .op(.pushUndefined), .op(.return),
    ]),
    ("copy x to {name of y, {a, duplicate}}", [
        .op(.pushVariable), .op(.getData),
        .op(.dup), .op(.pushLiteral), .op(.push1), .op(.specifierIndex), .op(.pushVariable), .op(.pushLiteral), .op(.specifierProperty), .op(.copyData), .op(.pop),
        .op(.dup), .op(.pushLiteral), .op(.push2), .op(.specifierIndex), .op(.getData),
        .op(.dup), .op(.pushLiteral), .op(.push1), .op(.specifierIndex), .op(.getData), .op(.clone), .op(.popVariable), .op(.pop),
        .op(.dup), .op(.pushLiteral), .op(.push2), .op(.specifierIndex), .op(.pushCommand), .op(.specifierProperty), .op(.copyData), .op(.pop),
        .op(.pop), .op(.storeResult), .op(.pushUndefined), .op(.return),
    ]),
    ("copy x to duplicate, and with a container", [
        .op(.pushVariable), .op(.pushCommand), .op(.specifierProperty), .op(.copyData), .op(.storeResult),
        .op(.pushVariable), .op(.pushVariable), .op(.pushCommand), .op(.specifierProperty), .op(.copyData), .op(.return),
    ]),
    ("set (duplicate) to x, in a block", [
        .op(.pushLiteral), .words(.tell, [0]),
        .op(.pushVariable), .op(.pushVariable), .op(.pushCommand), .op(.specifierProperty), .op(.setData), .op(.storeResult),
        .op(.pushVariable), .op(.pushCommand), .op(.specifierProperty), .op(.setData), .op(.endTell), .op(.return),
    ]),
    ("set {duplicate, {a, duplicate of y}} to x", [
        .op(.pushVariable), .op(.getData),
        .op(.dup), .op(.pushLiteral), .op(.push1), .op(.specifierIndex), .op(.pushCommand), .op(.specifierProperty), .op(.setData), .op(.pop),
        .op(.dup), .op(.pushLiteral), .op(.push2), .op(.specifierIndex), .op(.getData),
        .op(.dup), .op(.pushLiteral), .op(.push1), .op(.specifierIndex), .op(.getData), .op(.popVariable), .op(.pop),
        .op(.dup), .op(.pushLiteral), .op(.push2), .op(.specifierIndex), .op(.pushVariable), .op(.pushCommand), .op(.specifierProperty), .op(.setData), .op(.pop),
        .op(.pop), .op(.storeResult), .op(.pushUndefined), .op(.return),
    ]),
    ("items 1 thru 2 of x", [
        .op(.pushVariable), .op(.dup), .op(.pushLiteral), .op(.gcSwap), .op(.dup), .op(.pop), .op(.push1), .op(.gcSwap), .op(.pop), .op(.push2),
        .op(.specifierRange), .op(.return),
    ]),
    ("script objects, one without a name", [
        .op(.pushLiteral), .op(.pushLiteral), .words(.defineActor, [2]), .op(.endDefineActor), .op(.popVariable), .op(.storeResult),
        .op(.pushUndefined), .op(.pushUndefined), .words(.defineActor, [2]), .op(.endDefineActor), .op(.return),
    ]),
    ("a handler of a script object", [.words(.defineProcedure, [0]), .op(.return)]),
    ("an of scope that takes its container", [.op(.pushVariable), .to(.of, "end"), .op(.pushLiteral), .op(.add), .label("end"), .op(.endOf), .op(.return)]),
    ("an of scope that removes its container", [.op(.pushVariable), .to(.of, "end"), .op(.pop), .op(.push1), .label("end"), .op(.endOf), .op(.return)]),
    ("continue", [.op(.pushMe), .op(.pushVariable), .op(.push1), .op(.pushNext), .op(.pushIt), .words(.continue, [0]), .op(.return)]),
    ("error, with and without a message", [
        .op(.pushTrue), .to(.testIf, "else"), .op(.pushMe), .op(.pushLiteral), .op(.pushFour), .op(.push2), .op(.pushLiteral), .op(.error),
        .to(.jump, "end"), .label("else"), .op(.pushUndefined), .label("end"), .op(.storeResult),
        .op(.pushMe), .op(.push0), .op(.pushUndefined), .op(.error), .op(.return),
    ]),
    ("code after return", [.op(.push1), .op(.return), .op(.storeResult), .op(.add), .op(.makeList), .op(.getResult), .op(.return)]),
    ("a block after return", [.op(.push1), .op(.return), .op(.storeResult), .op(.pushTrue), .to(.testIf, "else"), .op(.add), .to(.jump, "end"),
                              .label("else"), .op(.add), .label("end"), .op(.return)]),
]

@Test(arguments: compiled.indices)
func `what the compiler does with the stack has no finding`(index: Int) throws {
    let (name, lines) = compiled[index]
    #expect(try findings(lines).isEmpty, "\(name): the shape")
    #expect(try messages(lines) == [], "\(name)")
}

@Test func `each instruction tells what a reader holds after it`() throws {
    func depths(_ lines: [Line]) throws -> [String] {
        try stack(lines).depths.map { $0.map { $0.results > 0 ? "\($0.values)+\($0.results)" : "\($0.values)" } ?? "-" }
    }
    // The value of a statement, then nothing; after `Return`, no run goes on.
    #expect(try depths(statement + [.op(.push1), .op(.return)]) == ["1", "1", "1", "0", "1", "-"])
    // The copy of the last statement, and what `PushUndefined` leaves, are no values to read.
    #expect(try depths(lastStatement + [.op(.storeResult), .op(.pushUndefined), .op(.return)]) == ["1", "1", "1", "2", "0+1", "0", "0", "-"])
    // The count and the index of a loop are held by the loop, not by a statement.
    #expect(try depths([.to(.linkRepeat, "end"), .op(.push2), .op(.push1), .op(.pushUndefined), .label("top"), .op(.repeatNTimes), .op(.push1), .to(.jump, "top"),
                        .label("end"), .op(.return)]) == ["0", "1", "2", "2", "0", "1", "-", "-"])
    // The target of a `tell` is held by the block. Its value can be read after it, or have been made a statement.
    #expect(try depths([.op(.pushVariable), .op(.pushLiteral), .words(.tell, [0]), .op(.push1), .op(.endTell), .op(.add), .op(.return)])
        == ["1", "2", "1", "2", "1+1", "1", "-"])
    // The container of an `of` scope stays on the stack for the code of the scope, which takes it.
    #expect(try depths([.op(.pushVariable), .to(.of, "end"), .op(.pop), .op(.push1), .label("end"), .op(.endOf), .op(.return)]) == ["1", "1", "0", "1", "1", "-"])
    // Code that no run reaches tells nothing.
    #expect(try depths([.op(.push1), .op(.return), .op(.push2), .op(.storeResult), .op(.return)]) == ["1", "-", "-", "-", "-"])
    // One part of `copy x to {name of y, …}`: the value that `Dup` kept stays, under what `CopyData` left, then alone.
    #expect(try depths([
        .op(.pushVariable), .op(.dup), .op(.pushLiteral), .op(.push1), .op(.specifierIndex),
        .op(.pushVariable), .op(.pushLiteral), .op(.specifierProperty), .op(.copyData), .op(.pop), .op(.return),
    ]) == ["1", "2", "3", "4", "2", "3", "4", "3", "1+1", "1", "-"])
    // `copy x to duplicate`: the word of the command has no container, and the target takes its place.
    #expect(try depths([.op(.pushVariable), .op(.pushCommand), .op(.specifierProperty), .op(.copyData), .op(.return)]) == ["1", "2", "2", "0+1", "-"])
    // `copy x to duplicate of y`: the container goes with the word.
    #expect(try depths([.op(.pushVariable), .op(.pushVariable), .op(.pushCommand), .op(.specifierProperty), .op(.copyData), .op(.return)])
        == ["1", "2", "3", "2", "0+1", "-"])
}

/**
 The word of a command names the target of `copy` or of `set`. The
 compiler pushes a container for it only when the source has one, and
 `MakeObjectAlias` then has one value less (see
 `StackScan.commandIsAlone`). Anywhere else the instruction takes its
 two values.
 */
@Test func `the word of a command is alone only as a target`() throws {
    let target: [Line] = [.op(.pushCommand), .op(.specifierProperty)]
    // No value to assign under the word.
    #expect(try messages(target + [.op(.copyData), .op(.return)]).first == "MakeObjectAlias takes a value that its statement did not put on the stack")
    // Not a target: the value under the word is its container.
    #expect(try messages([.op(.pushVariable)] + target + [.op(.return)]) == [])
    #expect(try stack([.op(.pushVariable)] + target + [.op(.return)]).depths.first(where: { $0?.values == 2 }) != nil)
    #expect(try messages([.op(.pushVariable)] + target + [.op(.getData), .op(.popVariable), .op(.return)]) == [])
    // Another property is never alone: `PushIt` is its container.
    #expect(try messages([.op(.pushVariable), .op(.pushLiteral), .op(.specifierProperty), .op(.copyData), .op(.return)])
        == ["CopyData takes a value that its statement did not put on the stack"])
    // A value more than the statement needs is still found.
    #expect(try messages([.op(.pushVariable), .op(.pushVariable), .op(.pushVariable)] + target + [.op(.copyData), .op(.storeResult), .op(.pushUndefined), .op(.return)])
        .first == "StoreResult ends a statement that leaves 1 value on the stack")
    // A value that `Dup` kept is not a container: the part above it is assigned.
    #expect(try messages([.op(.pushVariable), .op(.dup), .op(.dup)] + target + [.op(.setData), .op(.pop), .op(.pop), .op(.return)]) == [])
}

// MARK: - Code changed by hand

/**
 In a pattern, a part whose name is a reference is copied with its own
 `CopyData`, and `Pop` removes what that instruction left (see
 `StackScan.pop`). Anywhere else, the `copy` is a statement that has
 ended, and `Pop` takes its value.
 */
@Test func `Pop takes what CopyData left only for a part of a pattern`() throws {
    // `Dup, item 1, y, 'pnam', MakeObjectAlias, CopyData, Pop`: one part of `copy x to {name of y, …}`.
    let part: [Line] = [
        .op(.dup), .op(.pushLiteral), .op(.push1), .op(.specifierIndex), .op(.pushVariable), .op(.pushLiteral), .op(.specifierProperty), .op(.copyData), .op(.pop),
    ]
    #expect(try messages([.op(.pushVariable), .op(.getData)] + part + [.op(.return)]) == [])
    // No value that `Dup` kept: the `copy` is a statement.
    let copy: [Line] = [.op(.pushVariable), .op(.pushVariable), .op(.pushLiteral), .op(.specifierProperty), .op(.copyData), .op(.pop)]
    #expect(try messages(copy + [.op(.pushUndefined), .op(.return)]).first == "Pop takes the value that another statement left")
    // A value under it that the statement worked out is not such a copy.
    #expect(try messages([.op(.pushVariable)] + copy + [.op(.return)]).first == "Pop takes the value that another statement left")
    // `Pop` does not follow `CopyData` at once: the two `Pop` of a pattern in a pattern, the wrong way round.
    #expect(try messages([.op(.pushVariable), .op(.dup)] + part + [.op(.pop), .op(.return)]) == [])
    #expect(try messages([.op(.pushVariable), .op(.dup)] + part.dropLast() + [.op(.gcSwap), .op(.pop), .op(.pop), .op(.return)])
        .contains("Pop takes the value that another statement left"))
}

@Test func `a value kept from one statement to the next is found`() throws {
    // `"a"` as a statement that keeps a copy, then a call that takes the copy.
    let lines: [Line] = [.op(.pushLiteral), .op(.dup), .op(.storeResult), .op(.push2), .op(.pop), .op(.push0), .words(.messageSend, [1]), .op(.return)]
    let found = try stack(lines).findings
    #expect(found == [Finding(.stack, at: 6, "MessageSend takes the value that another statement left")])
    // The same with other instructions.
    #expect(try messages([.op(.pushLiteral), .op(.dup), .op(.storeResult), .op(.push1), .op(.add), .op(.return)]) == ["Add takes the value that another statement left"])
    #expect(try messages([.op(.pushLiteral), .op(.dup), .op(.storeResult), .op(.push1), .op(.gcSwap), .op(.return)]).first
        == "GCSwap takes the value that another statement left")
    #expect(try messages([.op(.pushLiteral), .op(.dup), .op(.storeResult), .op(.popVariable), .op(.return)])
        == ["PopVariable takes the value that another statement left"])
    // The value of a block that has statements is one of them.
    #expect(try messages([.op(.push2), .op(.beginTimeout)] + lastStatement + [.op(.endTimeout), .op(.push1), .op(.add), .op(.return)])
        == ["Add takes the value that another statement left"])
}

@Test func `a statement that ends with values left is found`() throws {
    #expect(try messages([.op(.push1), .op(.push2), .op(.storeResult), .op(.return)]) == ["StoreResult ends a statement that leaves 1 value on the stack"])
    #expect(try messages([.op(.push1), .op(.push2), .op(.push3), .op(.dup), .op(.storeResult), .op(.return)]).first
        == "StoreResult ends a statement that leaves 3 values on the stack")
    #expect(try messages([.op(.push1), .op(.push2), .op(.return)]) == ["Return leaves 1 value of its statement on the stack"])
    #expect(try messages(statement + [.op(.return)]) == ["Return takes a value that its statement did not put on the stack"])
}

@Test func `what PushUndefined leaves is not a value`() throws {
    #expect(try messages([.op(.pushUndefined), .op(.push1), .op(.add), .op(.return)]) == ["Add takes what PushUndefined left, which is not a value"])
    #expect(try messages([.op(.push1), .op(.pushUndefined), .op(.gcSwap), .op(.pop), .op(.return)]) == ["GCSwap takes what PushUndefined left, which is not a value"])
    #expect(try messages([.op(.pushUndefined), .op(.pop), .op(.push1), .op(.return)]) == ["Pop takes what PushUndefined left, which is not a value"])
    #expect(try messages([.op(.pushUndefined), .op(.push0), .words(.messageSend, [0]), .op(.return)])
        == ["MessageSend takes what PushUndefined left, which is not a value"])
    #expect(try messages([.op(.pushNext), .op(.push1), .op(.add), .op(.return)]) == ["Add takes what PushNext left, which only Continue uses"])
}

@Test func `a count that the code does not show is found`() throws {
    #expect(try messages([.op(.push1), .op(.pushVariable), .op(.makeList), .op(.return)]).first
        == "MakeList takes its count from a value that is not a number written in the code")
    #expect(try messages([.op(.pushLiteral), .op(.push1), .op(.push1), .op(.add), .words(.messageSend, [0]), .op(.return)])
        == ["MessageSend takes its count from a value that is not a number written in the code"])
    // A number read as a value is not a count.
    #expect(try messages([.op(.push1), .op(.push1), .op(.getData), .op(.makeList), .op(.return)]).first
        == "MakeList takes its count from a value that is not a number written in the code")
    // A count of more values than the statement has.
    #expect(try messages([.op(.push1), .op(.pushFour), .op(.makeList), .op(.return)]) == ["MakeList takes a value that its statement did not put on the stack"])
    #expect(try messages([.op(.pushLiteral), .op(.push1), .op(.push2), .op(.push3), .op(.makeRecord), .op(.return)])
        == ["MakeRecord takes 3 values, which is not a label and a value for each field"])
    // The values under a block are not those of its statements.
    #expect(try messages([.op(.pushLiteral), .words(.tell, [0]), .op(.push1), .op(.makeList), .op(.endTell), .op(.return)])
        == ["MakeList takes a value that its statement did not put on the stack"])
}

@Test func `a store that does not end its statement is found`() throws {
    #expect(try messages([.op(.push1), .op(.popVariable), .op(.push2), .op(.add), .op(.storeResult), .op(.pushUndefined), .op(.return)])
        == ["PopVariable sets its target, and Push2 follows where a compiler ends the statement"])
    #expect(try messages([.op(.push1), .op(.pushVariable), .op(.setData), .op(.gcSwap), .op(.return)]).first
        == "SetData sets its target, and GCSwap follows where a compiler ends the statement")
}

@Test func `a block that does not end with its one value is found`() throws {
    // The first part ends with the stack as it was, the second one with two values.
    let lines: [Line] = [.op(.pushTrue), .to(.testIf, "else")] + statement + [
        .to(.jump, "end"), .label("else"), .op(.push1), .op(.push2), .label("end"), .op(.return),
    ]
    let found = try stack(lines).findings
    #expect(found.map(\.message) == [
        "the first part of an `if` ends with 0 values on the stack, where a compiler leaves one",
        "the second part of an `if` ends with 2 values on the stack, where a compiler leaves one",
    ])
    #expect(found.map(\.offset) == [8, 12])
    #expect(try messages([.op(.pushLiteral), .words(.tell, [0])] + statement + [.op(.endTell), .op(.return)])
        == ["a `tell` block ends with 0 values on the stack, where a compiler leaves one"])
    #expect(try messages([.to(.linkRepeat, "end"), .op(.pushUndefined), .label("top"), .op(.pushTrue), .op(.repeatWhile), .op(.push1), .op(.push2), .to(.jump, "top"),
                          .label("end"), .op(.return)]) == ["the body of a `repeat` ends with 2 values on the stack, where a compiler leaves one"])
    #expect(try messages([.to(.errorHandler, "handler"), .to(.endErrorHandler, "end"), .label("handler"), .words(.handleError, [0, 1]), .op(.pushUndefined),
                          .label("end"), .op(.return)]) == ["the first part of a `try` ends with 0 values on the stack, where a compiler leaves one"])
    #expect(try messages([.op(.pushTrue), .to(.and, "end"), .op(.pushTrue), .op(.pushTrue), .label("end"), .op(.return)])
        == ["the right side of an `and` or `or` ends with 2 values on the stack, not one"])
}

@Test func `a block that starts inside a statement is found`() throws {
    #expect(try messages([.op(.push1), .op(.pushTrue), .to(.testIf, "else"), .op(.push1), .to(.jump, "end"), .label("else"), .op(.push2), .label("end"),
                          .op(.add), .op(.return)]).first == "TestIf starts a statement with 1 value of another one on the stack")
    #expect(try messages([.op(.push1), .to(.linkRepeat, "end"), .op(.pushUndefined), .label("top"), .op(.pop), .op(.push1), .to(.jump, "top"),
                          .label("end"), .op(.return)]).first == "LinkRepeat starts a statement with 1 value of another one on the stack")
    #expect(try messages([.op(.push1), .op(.getResult), .op(.return)]).first == "GetResult starts a statement with 1 value of another one on the stack")
    // A `tell` can, when it is one expression.
    #expect(try messages([.op(.pushVariable), .op(.pushLiteral), .words(.tell, [0])] + lastStatement + [.op(.endTell), .op(.add), .op(.return)]) == [
        "PopVariable ends a statement inside a `tell` that is inside an expression",
        "StoreResult ends a statement inside a `tell` that is inside an expression",
        "EndTell ends a `tell` that is inside an expression, and gives it no value",
        "Add takes the value that another statement left",
    ])
}

/**
 The compiler puts a `tell current application` block by itself around
 a command of a scripting addition, in the middle of an expression, and
 its value is used there. A `tell` of the source is a statement: its
 value is not one of an expression, and it starts where a statement
 starts. (In these tests, literal 0 is `current application`.)
 */
@Test func `only a tell that the compiler adds gives its value to an expression`() throws {
    // The target is a variable: a `tell` of the source.
    #expect(try messages([.op(.pushVariable), .words(.tell, [0]), .op(.push1), .op(.endTell), .op(.push2), .op(.add), .op(.return)])
        == ["Add takes the value that another statement left"])
    #expect(try messages([.op(.push1), .op(.pushVariable), .words(.tell, [0]), .op(.push1), .op(.endTell), .op(.add), .op(.return)]).first
        == "Tell starts a statement with 1 value of another one on the stack")
    // The target is the literal, but not pushed just before `Tell`.
    #expect(try messages([.op(.pushLiteral), .op(.getData), .words(.tell, [0]), .op(.push1), .op(.endTell), .op(.push2), .op(.add), .op(.return)])
        == ["Add takes the value that another statement left"])
    // A `tell current application` with a statement inside it is a statement too.
    #expect(try messages([.op(.pushLiteral), .words(.tell, [0]), .op(.push1), .op(.getData), .op(.popVariable), .op(.endTell), .op(.push2), .op(.add), .op(.return)])
        == ["Add takes the value that another statement left"])
    // Its value ends the statement, as for any block.
    #expect(try messages([.op(.pushLiteral), .words(.tell, [0]), .op(.push1), .op(.getData), .op(.popVariable), .op(.endTell), .op(.storeResult), .op(.pushUndefined), .op(.return)]) == [])
    #expect(try messages([.op(.pushVariable), .words(.tell, [0]), .op(.push1), .op(.endTell), .op(.return)]) == [])
}

@Test func `a loop that does not start as the compiler writes it is found`() throws {
    func loop(_ values: [Line], _ test: Line) -> [Line] {
        [.to(.linkRepeat, "end")] + values + [.label("top"), test] + lastStatement + [.to(.jump, "top"), .label("end"), .op(.return)]
    }
    // `repeat 2 times`, from the index 3: it runs no time.
    #expect(try messages(loop([.op(.push2), .op(.push3), .op(.pushUndefined)], .op(.repeatNTimes))) == ["RepeatNTimes starts from an index that is not the number 1"])
    #expect(try messages(loop([.op(.pushVariable), .op(.pushFour), .op(.push2), .op(.pushUndefined)], .words(.repeatInCollection, [1])))
        == ["RepeatInCollection starts from an index that is not the number 1"])
    #expect(try messages(loop([.op(.push2), .op(.push1), .op(.push1)], .op(.repeatNTimes))) == ["RepeatNTimes finds a value where a loop starts with PushUndefined"])
    #expect(try messages(loop([.op(.push2), .op(.pushUndefined)], .op(.repeatNTimes))) == ["RepeatNTimes finds 2 values of its loop on the stack, not 3"])
    #expect(try messages(loop([.op(.pushUndefined), .op(.push1), .op(.pushUndefined)], .op(.repeatNTimes))) == ["RepeatNTimes finds the values of its loop missing"])
    #expect(try messages(loop([.op(.push1), .op(.push2), .op(.pushUndefined)], .words(.repeatInRange, [1])))
        == ["RepeatInRange finds 3 values of its loop on the stack, not 4"])
    // `exit` with a value of its statement on the stack.
    #expect(try messages([.to(.linkRepeat, "end"), .op(.pushUndefined), .label("top"), .op(.pop), .op(.push1), .op(.exit), .to(.jump, "top"), .label("end"), .op(.return)])
        == ["Exit starts a statement with 1 value of another one on the stack"])
}

@Test func `an error whose message is not where a reader looks for it is found`() throws {
    // `PushUndefined`, then a value that is made and removed, then `Error`.
    #expect(try messages([.op(.pushMe), .op(.push0), .op(.pushUndefined), .op(.push1), .op(.pop), .op(.error), .op(.return)])
        == ["Error has no message, and the PushUndefined that says so is not just before it"])
    #expect(try messages([.op(.push0), .op(.pushLiteral), .op(.error), .op(.return)]) == ["Error takes a value that its statement did not put on the stack"])
    #expect(try messages([.op(.push1), .op(.pushMe), .op(.push0), .op(.pushLiteral), .op(.error), .op(.return)])
        == ["Error starts a statement with 1 value of another one on the stack"])
}

@Test func `a script object that is not made as the compiler writes it is found`() throws {
    #expect(try messages([.op(.pushLiteral), .op(.pushLiteral), .words(.defineActor, [2]), .op(.return)]) == ["DefineActor is not followed by EndDefineActor"])
    #expect(try messages([.op(.push1), .op(.endDefineActor), .op(.return)]) == ["EndDefineActor does not follow DefineActor"])
    #expect(try messages([.op(.pushLiteral), .words(.defineActor, [2]), .op(.endDefineActor), .op(.return)])
        == ["DefineActor takes a value that its statement did not put on the stack"])
}

@Test func `the findings of one function have an end`() throws {
    let lines = [Line](repeating: .op(.add), count: 1000) + [.op(.return)]
    let found = try stack(lines).findings
    #expect(found.count == maximumFindings + 1)
    #expect(found.last?.message == "\(1000 - maximumFindings) more places like these are not listed")
}

/**
 The stack check is made for code that the shape check accepts, but it
 must not fail on any code: made-up bytes, and compiled shapes with a
 byte changed.
 */
@Test func `any code can be followed`() throws {
    var random = SplitMix(seed: 0x57ac)
    for _ in 0 ..< 3000 {
        let code = (0 ..< Int(random.next() % 48 + 1)).map { _ in UInt8(truncatingIfNeeded: random.next()) }
        let instructions = try decode(2, code, strict: false).instructions
        let check = stackFindings(instructions) { $0 % 3 == 0 ? $0 - 2 : nil }
        #expect(check.depths.count == instructions.count)
    }
    for (_, lines) in compiled {
        let code = assemble(lines).code
        for position in code.indices {
            for _ in 0 ..< 4 {
                var changed = code
                changed[position] = UInt8(truncatingIfNeeded: random.next())
                let instructions = try decode(2, changed, strict: false).instructions
                #expect(stackFindings(instructions) { $0 == 9 ? 4 : nil }.depths.count == instructions.count)
            }
        }
    }
}

/**
 The count of a call can be any number that a literal holds. The
 target is one value more than the count: with the largest number,
 that sum must not stop the program. It is followed like any count
 that is above the stack.
 */
@Test func `a count as large as a number can be is followed`() throws {
    let largest: (Int) -> Int? = { $0 == 9 ? .max : nil }
    let call: [Line] = [.op(.pushMe), .op(.pushFour), .words(.messageSend, [1]), .op(.storeResult), .op(.getResult), .op(.return)]
    let next: [Line] = [.op(.pushFour), .op(.pushNext), .op(.pushMe), .words(.continue, [1]), .op(.storeResult), .op(.getResult), .op(.return)]
    for lines in [call, next] {
        let code = assemble(lines).code
        let check = try stackFindings(decode(2, code, strict: false).instructions, number: largest)
        #expect(check.findings.map(\.kind) == [.stack])
        #expect(stackPathFindings(code, number: largest).map(\.kind) == [.stack])
    }
}

/**
 A global of the language as an end of a range, or as a side of the
 test of a filter: the compiler writes no `Pop` for the copy of the
 container, so its code leaves one value more (see
 `StackScan.globalTakesCopy`). The two checks count the copy as taken
 in this code only: with the instructions of the compiler around
 `PushGlobal`, and with a literal that is a code.

 ```
 text 1 thru tab of x     PushVariable, Dup, PushLiteral, GCSwap, Dup, Pop, Push1,
                          GCSwap, PushGlobal 1, MakeObjectAlias range, Return
 ```
 */
@Test func `a global of the language in the place of a part takes the copy of the container`() throws {
    func both(_ lines: [Line], word: @escaping (Int) -> Bool) throws -> (read: [String], paths: [String]) {
        let code = assemble(lines).code
        let read = try stackFindings(decode(2, code, strict: false).instructions, word: word) { _ in nil }.findings.map(\.message)
        return (read, stackPathFindings(code, word: word) { _ in nil }.map(\.message))
    }
    let start: [Line] = [.op(.pushVariable), .op(.dup), .op(.pushLiteral), .op(.gcSwap), .op(.dup)]
    let global: Line = .bytes([0xc1])
    let second = start + [.op(.pop), .op(.push1), .op(.gcSwap), global, .op(.specifierRange), .op(.return)]
    let first = start + [global, .op(.gcSwap), .op(.pop), .op(.push3), .op(.specifierRange), .op(.return)]
    let twice = start + [global, .op(.gcSwap), global, .op(.specifierRange), .op(.return)]
    for lines in [second, first, twice] {
        let found = try both(lines) { $0 == 1 }
        #expect(found.read == [] && found.paths == [])
        // A global of the script has a name as its literal: the copy stays, and it is found.
        let named = try both(lines) { _ in false }
        #expect(named.read.first?.hasPrefix("Return leaves") == true && !named.paths.isEmpty)
    }
    // With other instructions around it, the global takes nothing: the value that stays is found.
    let removed = start + [.op(.pop), .op(.push1), .op(.gcSwap), global, .op(.pop), .op(.specifierRange), .op(.return)]
    let found = try both(removed) { $0 == 1 }
    #expect(found.read == [] && found.paths == [])
    let kept: [Line] = [.op(.pushLiteral), .op(.pushLiteral), .op(.gcSwap), global, .op(.pop), .op(.push0), .words(.messageSend, [2]), .op(.return)]
    let call = try both(kept) { $0 == 1 }
    #expect(!call.read.isEmpty && !call.paths.isEmpty)
}
