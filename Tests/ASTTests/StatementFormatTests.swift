@testable import AST
import Extensions
import Terminology
import Testing

@Test func `every repeat header`() throws {
    let f = try contractFormatter()
    let cases: [(node: Repeat, want: String)] = [
        (Repeat(kind: .forever), "repeat\nend repeat"),
        (Repeat(kind: .while, condition: BooleanLiteral(value: true), body: [ExitRepeat()]), "repeat while true\n    exit repeat\nend repeat"),
        (Repeat(kind: .until, condition: BooleanLiteral()), "repeat until false\nend repeat"),
        (Repeat(kind: .times, times: NumberLiteral(integer: 3)), "repeat 3 times\nend repeat"),
        (Repeat(kind: .range, variable: "i", from: NumberLiteral(integer: 1), to: NumberLiteral(integer: 4)), "repeat with i from 1 to 4\nend repeat"),
        (Repeat(kind: .range, variable: "i", from: NumberLiteral(integer: 1), to: NumberLiteral(integer: 5), by: NumberLiteral(integer: 2)), "repeat with i from 1 to 5 by 2\nend repeat"),
        (Repeat(kind: .in, variable: "i", collection: List(elements: [NumberLiteral(integer: 1)])), "repeat with i in {1}\nend repeat"),
    ]
    for test in cases {
        let got = f.stmt(test.node, 0)
        #expect(got == test.want, "repeat = \(got), want \(test.want)")
    }
}

@Test func `transaction continue and opaque rendering`() throws {
    let f = try contractFormatter()
    let transaction = Transaction(body: [Continue(call: HandlerCall(
        name: "nextHandler", arguments: [NumberLiteral(integer: 7)],
    ))])
    let want = "with transaction\n    continue nextHandler(7)\nend transaction"
    let got = f.stmt(transaction, 0)
    try #require(got == want, "transaction = \(got), want \(want)")
    let opaque = f.expr(OpaqueLiteral(runtimeType: 254, data: [0xaa, 0xbb]))
    try #require(opaque == "«unsupported runtime data type 254: aabb»", "opaque literal = \(opaque)")
}

@Test func `if try and error binding rendering`() throws {
    let node = Try(
        body: [If(
            condition: BooleanLiteral(value: true),
            then: [SetStmt(target: Variable(name: "answer"), value: NumberLiteral(integer: 1))],
            else: [Return(value: NumberLiteral(), explicit: true)],
        )],
        errorName: "messageText",
        parameters: [ErrorParameter(.number, Variable(name: "numberValue"))],
        errorBody: [Return(value: Variable(name: "numberValue"), explicit: true)],
    )
    let want = "try\n" +
        "    if true then\n" +
        "        set answer to 1\n" +
        "    else\n" +
        "        return 0\n" +
        "    end if\n" +
        "on error messageText number numberValue\n" +
        "    return numberValue\n" +
        "end try"
    let got = try contractFormatter().stmt(node, 0)
    try #require(got == want, "try =\n\(got)\nwant:\n\(want)")
}

@Test func `extended error binding rendering`() throws {
    let node = Try(
        errorName: "messageText",
        parameters: [
            ErrorParameter(.number, Variable(name: "numberValue")), ErrorParameter(.from, Variable(name: "fromValue")),
            ErrorParameter(.to, Variable(name: "toValue")), ErrorParameter(.partialResult, Variable(name: "partialValue")),
        ],
        errorBody: [Return(value: Variable(name: "numberValue"), explicit: true)],
    )
    let got = try contractFormatter().stmt(node, 0)
    // The parts are printed in the order they have, which is the one of the source.
    let want = "on error messageText number numberValue from fromValue to toValue partial result partialValue"
    try #require(got.text.contains(want), "try does not contain \(want):\n\(got)")
    // A number in place of a variable: only that error is handled.
    let filter = Try(parameters: [ErrorParameter(.number, NumberLiteral(integer: -128))])
    #expect(try contractFormatter().stmt(filter, 0) == "try\non error number -128\nend try")
}

@Test func `top level expression omits redundant parentheses`() throws {
    let f = try contractFormatter()
    let command = f.expr(CommandCall(name: "path to", arguments: [
        DirectArgument(value: Me()),
    ]), .statement)
    #expect(command == "path to me", "top-level command = \(command)")
    let coercion = f.expr(Coerce(
        value: StringLiteral(value: "value"),
        type: Keyword(fallback: "string"),
    ), .statement)
    #expect(coercion == #""value" as string"#, "top-level coercion = \(coercion)")
}

@Test func `control and copy statement contracts`() throws {
    let node = Considering(options: ["numeric strings"], body: [
        Timeout(seconds: NumberLiteral(integer: 10), body: [
            Copy(source: Variable(name: "originalValues"), target: Variable(name: "clonedValues")),
        ]),
    ])
    let want = "considering numeric strings\n" +
        "    with timeout of 10 seconds\n" +
        "        copy originalValues to clonedValues\n" +
        "    end timeout\n" +
        "end considering"
    let got = try contractFormatter().stmt(node, 0)
    try #require(got == want, "control statement =\n\(got)\nwant:\n\(want)")
}

/**
 The word of a command as the target of `copy` and of `set` (see
 `CommandWord`). Each line was compiled: it gives the same code as the
 probe it comes from.
 */
@Test func `a target named by the word of a command`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    func word(_ code: EventCode, _ name: String = "", of container: any Expr? = nil) -> Specifier {
        Specifier(kind: .property, object: CommandWord(code: code, name: name), container: container)
    }
    let y = Variable(name: "y")
    #expect(f.stmt(Copy(source: x, target: word("coreclon", "duplicate")), 0) == "copy x to duplicate")
    #expect(f.stmt(Copy(source: x, target: word("coreclon", "duplicate", of: y)), 0) == "copy x to duplicate of y")
    // The compiler stores `it` as a container only when the source names it: it is printed.
    #expect(f.stmt(Copy(source: x, target: word("coreclon", "duplicate", of: It())), 0) == "copy x to duplicate of it")
    #expect(f.stmt(Copy(source: x, target: word("coreclon", "duplicate", of: CommandCall(code: "corecnte", name: "count", arguments: [DirectArgument(value: y)]))), 0)
        == "copy x to duplicate of (count y)")
    // The word comes from the dictionary when the node has none; with no word, the raw form.
    #expect(f.stmt(Copy(source: x, target: word("corecnte")), 0) == "copy x to count")
    #expect(f.stmt(Copy(source: x, target: word("abcdefgh", of: y)), 0) == "copy x to «event abcdefgh» of y")
    // In `set` the target has parentheses; in a pattern it has none.
    #expect(f.stmt(SetStmt(target: word("coreclon", "duplicate"), value: x), 0) == "set (duplicate) to x")
    #expect(f.stmt(SetStmt(target: word("coreclon", "duplicate", of: y), value: x), 0) == "set (duplicate of y) to x")
    #expect(f.stmt(SetStmt(target: List(elements: [word("coreclon", "duplicate"), word("corecnte", "count", of: y)]), value: x), 0)
        == "set {duplicate, count of y} to x")
    // The word is a command for the tokens of the source.
    #expect(f.line(Copy(source: x, target: word("coreclon", "duplicate"))).pieces.last?.kind == .command)
    // An event identifier that names no target is another node: no word of a source.
    let event = Keyword(fallback: "«unsupported event-identifier»")
    event.event = "coreclon"
    #expect(f.expr(Specifier(kind: .property, object: event, container: x)) == "«unsupported event-identifier» of x")
}

@Test func `statement forms`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    func number(_ value: Int64) -> NumberLiteral {
        NumberLiteral(integer: value)
    }

    // A call that is a whole statement has no parentheses around it.
    #expect(f.stmt(Expression(value: CommandCall(name: "beep")), 0) == "beep")
    #expect(f.stmt(Expression(value: LabeledCall(name: "polish", arguments: [LabeledArgument(label: .code("to  "), value: x)])), 0) == "polish to x")
    #expect(f.expr(List(elements: [CommandCall(name: "beep")])) == "{(beep)}")

    // An `else` part that is one `if` is written `else if`.
    let chain = If(
        condition: Binary(op: .equal, left: x, right: number(1)), then: [Return(value: number(1), explicit: true)],
        else: [If(
            condition: Binary(op: .equal, left: x, right: number(2)), then: [Return(value: number(2), explicit: true)],
            else: [Return(value: number(3), explicit: true)],
        )],
    )
    #expect(f.stmt(chain, 0) == """
    if x = 1 then
        return 1
    else if x = 2 then
        return 2
    else
        return 3
    end if
    """)
    // Two statements in the `else` part stay a block.
    let block = If(condition: x, then: [ExitRepeat()], else: [If(condition: x), ExitRepeat()])
    #expect(f.stmt(block, 0) == "if x then\n    exit repeat\nelse\n    if x then\n    end if\n    exit repeat\nend if")

    // A step of 1 is what the compiler stores when the source has none.
    func loop(_ step: any Expr?) -> String {
        f.stmt(Repeat(kind: .range, variable: "i", from: number(1), to: number(3), by: step), 0).text
    }
    #expect(loop(number(1)) == "repeat with i from 1 to 3\nend repeat")
    #expect(loop(number(2)) == "repeat with i from 1 to 3 by 2\nend repeat")
    #expect(loop(x) == "repeat with i from 1 to 3 by x\nend repeat")
    #expect(loop(nil) == "repeat with i from 1 to 3\nend repeat")
}

/** What is printed for code changed by hand, where a jump ends no block: see `JumpTo`. */
@Test func `jumps, labels and statements that no run reaches`() throws {
    let f = try contractFormatter()
    #expect(f.stmt(JumpLabel(number: 2), 1) == "    «label 2»")
    #expect(f.stmt(JumpTo(label: 2, place: "label 2"), 0) == "«jump to label 2»")
    #expect(f.stmt(JumpTo(place: "0x40, outside the code"), 0) == "«jump to 0x40, outside the code»")
    let test = Binary(op: .greater, left: Variable(name: "x"), right: NumberLiteral(integer: 5))
    #expect(f.stmt(JumpTo(label: 1, place: "label 1", unless: test), 0) == "«jump to label 1 unless x > 5»")

    // Each line is a comment, at the margin of the block, under a line that says what they are.
    let unreached = Unreached(body: [
        SetStmt(target: Variable(name: "x"), value: NumberLiteral(integer: 10)),
        If(condition: test, then: [Blank(), ExitRepeat()]),
    ])
    #expect(f.stmt(unreached, 1) == """
        -- never reached:
        --     set x to 10
        --     if x > 5 then
        --         exit repeat
        --     end if
    """)
    // The session of a transaction is on its first line.
    #expect(f.stmt(Transaction(session: Variable(name: "s")), 0) == "with transaction s\nend transaction")
}

/**
 A text or a name of the file can hold characters that are not shown
 as they are: an escape sequence, a mark that turns the direction of
 the text, a line feed in a name. Printed raw, they could make the
 source read as another one.
 */
@Test func `characters that are not shown as they are have a visible form`() throws {
    let f = try contractFormatter()
    // A text is cut around each one: AppleScript has an expression for a character, and no escape.
    #expect(f.expr(StringLiteral(value: "\u{1b}[31mred")) == "((character id 27) & \"[31mred\")")
    #expect(f.expr(StringLiteral(value: "a\u{202e}b\u{0}")) == "(\"a\" & (character id 8238) & \"b\" & (character id 0))")
    #expect(f.expr(StringLiteral(value: "\u{7}")) == "((character id 7))")
    // Line feed, return and tab have an escape, and the letters that are joined stay as they are.
    #expect(f.expr(StringLiteral(value: "a\n\tb")) == "\"a\\n\\tb\"")
    #expect(f.expr(StringLiteral(value: "👨\u{200d}👩 é")) == "\"👨\u{200d}👩 é\"")
    // A name has no such form: the character is a mark, between bars.
    #expect(f.name("a\n    do shell script \"x\"") == "|a«U+000A»    do shell script \"x\"|")
    #expect(f.name("x\u{1b}[2K") == "|x«U+001B»[2K|")
    // So has a place where only a literal can be, and a comment stays one line.
    #expect("Fin\u{202e}der".stringLiteral == "\"Fin«U+202E»der\"")
    #expect(f.stmt(Comment(text: "the handler a\nreturn 1 is defined here"), 0) == "-- the handler a«U+000A»return 1 is defined here")
}

/**
 The limits of the decompiler count what a text prints, and a text
 with such characters prints much more than it stores. The count is
 made without the printed text, and it is the size of that text.
 */
@Test func `the printed size of a text is counted without printing it`() throws {
    let f = try contractFormatter()
    let texts = [
        "", "curl", "a\"b\\c\n\r\td", "\u{1b}[31mred", "a\u{202e}b\u{0}", "\u{7}", "\u{7}\u{7}a\u{7}", "\n\u{7}\t", "a\u{9f}b\u{7f}",
        "👨\u{200d}👩 é", "\u{feff}\u{10ffff}x\u{2028}",
    ]
    for text in texts {
        #expect(text.printedByteCount == f.expr(StringLiteral(value: text)).text.utf8.count, "\(text.unicodeScalars.map(\.value))")
    }
    // One byte of the file prints as 20: `(character id 17) & `.
    #expect(String(repeating: "\u{11}", count: 1000).printedByteCount == 19999)
}

/**
 Which words are known in a `using terms from` block. Inside one for an
 application, a command of that application has its word. Inside
 `using terms from scripting additions`, no application gives its
 words, whatever block is around: the compiler refuses `reveal` there,
 also in a `tell` block for the Finder. A command that has no word is
 printed by its code.
 */
@Test func `words inside using terms blocks`() throws {
    let f = try contractFormatter()
    func reveal() throws -> Expression {
        try Expression(value: CommandCall(code: EventCode(parsing: "miscmvis"), arguments: [DirectArgument(value: Variable(name: "x"))]))
    }
    let finder = Application(name: "Finder")
    let block = try UsingTerms(application: finder, body: [reveal(), UsingTerms(body: [reveal()]), reveal()])
    #expect(try f.statements([block, reveal()], 0) == """
    using terms from application "Finder"
        reveal x
        using terms from scripting additions
            «event miscmvis» x
        end using terms from
        reveal x
    end using terms from
    «event miscmvis» x

    """)
    let told = try Tell(target: finder, body: [reveal(), UsingTerms(body: [reveal(), UsingTerms(application: finder, body: [reveal()])])])
    #expect(f.stmt(told, 0) == """
    tell application "Finder"
        reveal x
        using terms from scripting additions
            «event miscmvis» x
            using terms from application "Finder"
                reveal x
            end using terms from
        end using terms from
    end tell
    """)
}

/**
 A statement that the source has on one line is printed on one line,
 when its block is one statement and nothing else. The compiler takes
 any one statement there, also a block.
 */
@Test func `if and tell on one line`() throws {
    let f = try contractFormatter()
    let a = Variable(name: "a")
    func oneLine(_ then: [any Stmt], else other: [any Stmt] = []) -> String {
        let node = If(condition: a, then: then, else: other)
        node.isOnOneLine = true
        return f.stmt(node, 1).text
    }
    #expect(oneLine([ExitRepeat()]) == "    if a then exit repeat")
    #expect(oneLine([Repeat(kind: .forever, body: [ExitRepeat()])]) == "    if a then repeat\n        exit repeat\n    end repeat")
    // The source does not have it on one line.
    #expect(f.stmt(If(condition: a, then: [ExitRepeat()]), 1) == "    if a then\n        exit repeat\n    end if")
    // What cannot be on one line is printed as a block.
    #expect(oneLine([]) == "    if a then\n    end if")
    #expect(oneLine([ExitRepeat(), ExitRepeat()]) == "    if a then\n        exit repeat\n        exit repeat\n    end if")
    #expect(oneLine([ExitRepeat()], else: [ExitRepeat()]) == "    if a then\n        exit repeat\n    else\n        exit repeat\n    end if")
    #expect(oneLine([SourceComment(text: " why")]) == "    if a then\n        -- why\n    end if")
    #expect(oneLine([Blank()]) == "    if a then\n\n    end if")
    #expect(oneLine([SourceComment(text: " first", place: .header), ExitRepeat()]) == "    if a then -- first\n        exit repeat\n    end if")

    let tell = Tell(target: Variable(name: "x"), body: [ExitRepeat()])
    tell.isOnOneLine = true
    #expect(f.stmt(tell, 0) == "tell x to exit repeat")
    // One inside the other, and the comment that ends the line.
    let inner = If(condition: a, then: [ExitRepeat()])
    inner.isOnOneLine = true
    tell.body = [inner]
    #expect(f.statements([tell, SourceComment(text: " both", place: .endOfLine)], 0) == "tell x to if a then exit repeat -- both\n")
    tell.body = [ExitRepeat(), ExitRepeat()]
    #expect(f.stmt(tell, 0) == "tell x\n    exit repeat\n    exit repeat\nend tell")
}

/** Inside `tell application "X" to …`, the words of X are known, as in the block. */
@Test func `the words of a tell on one line`() throws {
    let f = try contractFormatter()
    let reveal = try Expression(value: CommandCall(code: EventCode(parsing: "miscmvis"), arguments: [DirectArgument(value: Variable(name: "x"))]))
    let tell = Tell(target: Application(name: "Finder"), body: [reveal])
    tell.isOnOneLine = true
    #expect(f.stmt(tell, 0) == "tell application \"Finder\" to reveal x")
}

/** `get x` as a statement: the source has the word, and the code does not. */
@Test func `get before a statement`() throws {
    let f = try contractFormatter()
    let x = Expression(value: Variable(name: "x"))
    #expect(f.stmt(x, 0) == "x")
    x.hasGet = true
    #expect(f.stmt(x, 0) == "get x")
    let sum = Expression(value: Binary(op: .add, left: NumberLiteral(integer: 1), right: Variable(name: "a")))
    sum.hasGet = true
    #expect(f.stmt(sum, 0) == "get 1 + a")
}
