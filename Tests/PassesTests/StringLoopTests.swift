import AST
import Extensions
@testable import Passes
import Testing

private func number(_ value: Int64) -> NumberLiteral {
    NumberLiteral(integer: value)
}

private func numbers(_ values: Int64...) -> List {
    List(elements: values.map(number))
}

private func texts(_ values: String...) -> List {
    List(elements: values.map { StringLiteral(value: $0) })
}

private func named(_ name: String) -> Variable {
    Variable(name: Name(name))
}

private func set(_ name: String, _ value: any Expr) -> SetStmt {
    SetStmt(target: named(name), value: value)
}

/** `character id x`, with `it`: text where `it` is the script. */
private func character(_ input: any Expr) -> Specifier {
    Specifier(kind: .key, object: Keyword(code: .four("cha ")), container: It(), from: input, keyName: "id")
}

/** `ASCII number x`, as the compiler writes it: with no target. */
private func asciiNumber(_ value: any Expr) -> CommandCall {
    standardCommand("ASCII number", "sysocton", DirectArgument(value: value))
}

/** `ASCII character x`, with no target. */
private func asciiCharacter(_ value: any Expr) -> CommandCall {
    standardCommand("ASCII character", "sysontoc", DirectArgument(value: value))
}

/** The text of a string literal, or `nil` for any other expression. */
private func text(_ expression: any Expr?) -> String? {
    (expression as? StringLiteral)?.value
}

/**
 The value of `return value` after the pass, at the end of a handler
 named `caller`.

 - `lines`: the statements of that handler before the `return` line.
 - `helpers`: the other handlers of the script.
 - `members`: the other members of the script.
 */
private func rewritten(_ value: any Expr, after lines: [any Stmt] = [], helpers: [Handler] = [], members: [Member] = []) -> any Expr? {
    let last = Return(value: value)
    let script = Script(handlers: [Handler(name: "caller", body: lines + [last])] + helpers)
    script.members.append(contentsOf: members)
    _ = Strings().rewrite(script)
    return last.value
}

/** `s & "!"`: the pass writes the text of a variable only in a chain of `&`. */
private func mark(_ name: String = "s") -> any Expr {
    concatenate(named(name), StringLiteral(value: "!"))
}

/**
 A loop that appends to `s`:

 ```
 repeat with n in list
     set s to s & piece
 end repeat
 ```
 */
private func appending(_ list: any Expr, _ piece: any Expr, to name: String = "s") -> Repeat {
    Repeat(kind: .in, variable: "n", collection: list, body: [set(name, concatenate(named(name), piece))])
}

/**
 The variable of the loop is a reference to an item of the list. `&`
 and `character id` read the item itself:

 ```
 set s to "x"
 repeat with n in {104, 105}
     set s to s & character id n
 end repeat
 return s & "!"                       "xhi!"
 ```

 The answers were checked with `osascript`. With no item the loop does
 not run. What was known about the other variables stays known.
 */
@Test func `a loop that only appends the items of a list gives a known text`() {
    let plusOne = Binary(op: .add, left: named("n"), right: number(1))
    let loops: [(name: String, loop: Repeat, text: String)] = [
        ("a character from each number", appending(numbers(104, 105), character(named("n"))), "xhi!"),
        ("a number added to each one", appending(numbers(104, 105), character(plusOne)), "xij!"),
        ("each text", appending(texts("a", "bc", ""), named("n")), "xabc!"),
        ("no number", appending(numbers(), character(named("n"))), "x!"),
        ("no text", appending(texts(), named("n")), "x!"),
    ]
    for test in loops {
        let body = test.loop.body[0] as? SetStmt
        let result = rewritten(mark(), after: [set("s", StringLiteral(value: "x")), test.loop])
        #expect(text(result) == test.text, "\(test.name)")
        // The loop stays as it is written.
        #expect(body?.value is Binary, "\(test.name): the statement of the loop was changed")
    }
    // The list is in a variable that no other name can reach yet.
    let fromVariable = rewritten(mark(), after: [
        set("s", StringLiteral()),
        set("codes", numbers(104, 105)),
        appending(named("codes"), character(named("n"))),
    ])
    #expect(text(fromVariable) == "hi!")
    // The other facts stay, in a `try` block too.
    let last = Return(value: concatenate(named("other"), named("s")))
    let block = Try(body: [appending(numbers(104, 105), character(named("n"))), last])
    _ = rewritten(StringLiteral(), after: [set("other", StringLiteral(value: "o")), set("s", StringLiteral()), block])
    #expect(text(last.value) == "ohi")
}

/**
 Every other loop tells nothing, as before: the pass forgets what it
 knew. An item of another type is not read: `&` makes a text of a
 number with the rules of the system, and `character id` rounds a real
 number.
 */
@Test func `a loop of another form gives no text`() {
    let two = appending(numbers(104, 105), character(named("n")))
    two.body.append(Expression(value: HandlerCall(name: "observe")))
    let before = appending(numbers(104, 105), character(named("n")))
    (before.body[0] as? SetStmt)?.value = concatenate(character(named("n")), named("s"))
    let other = appending(numbers(104, 105), character(named("n")))
    (other.body[0] as? SetStmt)?.target = named("t")
    let linked = numbers(104, 105)
    linked.isLinked = true
    let linkedTexts = texts("a", "b")
    linkedTexts.isLinked = true
    let counted = appending(numbers(104, 105), character(named("n")))
    counted.kind = .times
    let loops: [(name: String, loop: Repeat)] = [
        ("one more statement", two),
        ("the piece is on the left", before),
        ("another variable is set", other),
        ("a real number", appending(List(elements: [NumberLiteral(real: 104.5, isReal: true)]), character(named("n")))),
        ("a text after `id`", appending(texts("104"), character(named("n")))),
        ("a number that `&` makes a text of", appending(numbers(5), named("n"))),
        ("half of a pair", appending(numbers(0xd800), character(named("n")))),
        ("a linked list", appending(linked, character(named("n")))),
        ("a linked list of texts", appending(linkedTexts, named("n"))),
        ("a list that is not written here", appending(named("unknown"), character(named("n")))),
        ("the variable of the loop is the text", appending(texts("a"), named("s"), to: "n")),
        ("a loop of another kind", counted),
    ]
    for test in loops {
        let result = rewritten(mark(), after: [set("s", StringLiteral(value: "x")), set("n", StringLiteral()), test.loop])
        #expect(result is Binary, "\(test.name): a text was given")
    }
    // The text is not known before the loop.
    #expect(rewritten(mark(), after: [appending(numbers(104), character(named("n")))]) is Binary)
    // In a `tell` block, `it` is not the script: `character id n` is a request to the application.
    let told = Return(value: mark())
    let block = Tell(target: named("app"), body: [appending(numbers(104), character(named("n"))), told])
    _ = rewritten(StringLiteral(), after: [set("s", StringLiteral()), block])
    #expect(told.value is Binary)
    // The text is a property: another handler can change it.
    let property = rewritten(
        mark(),
        after: [set("s", StringLiteral()), appending(texts("a"), named("n"))],
        members: [.property(Property(name: "s"))],
    )
    #expect(property is Binary)
}

/**
 After the loop, its variable is a reference to the last item of the
 list. So the variable is not known, and the list has another name:

 ```
 set codes to {104, 105}
 repeat with n in codes
     set s to s & character id n
 end repeat
 set contents of n to 72
 return string id codes               "hH"
 ```

 The answer was checked with `osascript`.
 */
@Test func `after a loop that appends, its variable and its list are not known`() {
    let lines: [any Stmt] = [
        set("s", StringLiteral()),
        set("n", StringLiteral(value: "q")),
        set("codes", numbers(104, 105)),
        appending(named("codes"), character(named("n"))),
    ]
    let result = rewritten(List(elements: [mark(), mark("n"), character(named("codes"))]), after: lines)
    let items = (result as? List)?.elements ?? []
    #expect(items.count == 3)
    #expect(text(items.first ?? nil) == "hi!")
    #expect(items.dropFirst().first is Binary)
    #expect(items.last is Specifier)
}

/** The parts of a handler that changes the ASCII number of each character: see `shifter`. */
private struct ShiftParts {
    var parameters = [Parameter(name: "source")]
    /** The statements before the loop, after `set out to ""`. */
    var constants: [any Stmt] = [
        set("span", Binary(
            op: .add,
            left: Binary(op: .subtract, left: asciiNumber(StringLiteral(value: "~")), right: asciiNumber(StringLiteral(value: " "))),
            right: number(1),
        )),
    ]
    var from: any Expr = number(1)
    var to: any Expr = Specifier(kind: .property, object: Keyword(code: .four("leng")), container: named("source"))
    var by: any Expr? = number(1)
    /** The first statement of the loop. */
    var first: any Stmt = set("c", Specifier(kind: .index, object: Keyword(code: .four("cha ")), container: named("source"), from: named("i")))
    var read: any Stmt = set("n", asciiNumber(named("c")))
    /** The statements between the read of the number and the statement that appends. */
    var steps: [any Stmt] = [
        set("m", Binary(op: .subtract, left: named("n"), right: number(8))),
        If(
            condition: Binary(op: .less, left: named("m"), right: asciiNumber(StringLiteral(value: " "))),
            then: [set("m", Binary(op: .add, left: named("m"), right: named("span")))],
        ),
    ]
    var append: any Stmt = set("out", concatenate(named("out"), asciiCharacter(named("m"))))
    /** False for a loop with no `try` block. */
    var hasTry = true
    var errorName = ""
    /** The statements after `on error`. */
    var caught: [any Stmt] = [set("out", concatenate(named("out"), named("c")))]
    var result: any Expr = named("out")
}

/**
 A handler that takes 8 from the ASCII number of each character, and
 adds 95 to a result under 32:

 ```
 on unshift(source)
     set out to ""
     set span to (ASCII number "~") - (ASCII number " ") + 1
     repeat with i from 1 to length of source
         set c to character i of source
         try
             set n to ASCII number c
             set m to n - 8
             if m < (ASCII number " ") then
                 set m to m + span
             end if
             set out to out & (ASCII character m)
         on error
             set out to out & c
         end try
     end repeat
     return out
 end unshift
 ```

 - `change`: changes the parts before the handler is made.
 */
private func shifter(_ change: (inout ShiftParts) -> Void = { _ in }) -> Handler {
    var parts = ShiftParts()
    change(&parts)
    let code = [parts.read] + parts.steps + [parts.append]
    let block: [any Stmt] = parts.hasTry ? [Try(body: code, errorName: Name(parts.errorName), errorBody: parts.caught)] : code
    let loop = Repeat(kind: .range, variable: "i", from: parts.from, to: parts.to, by: parts.by, body: [parts.first] + block)
    let start: [any Stmt] = [set("out", StringLiteral())]
    return Handler(name: "unshift", parameters: parts.parameters, body: start + parts.constants + [loop, Return(value: parts.result)])
}

/** A call to the handler of `shifter`, with a text written in the code. */
private func unshift(_ value: String, _ more: any Expr...) -> HandlerCall {
    HandlerCall(name: "unshift", arguments: [StringLiteral(value: value)] + more)
}

/**
 The handler was compiled and run with `osascript`: it gives "osatool
 works!" for this text. The space of the text is the number 32: 24
 after the first step, then 119, the letter `w`.

 The steps can have other numbers and other tests, and the number can
 be the second parameter of the handler.
 */
@Test func `a call to a handler that changes ASCII numbers is replaced by the text`() {
    let hidden = "w{i|wwt( wzs{)"
    #expect(text(rewritten(unshift(hidden), helpers: [shifter()])) == "osatool works!")
    #expect(text(rewritten(unshift(""), helpers: [shifter()])) == "")
    let plusEight = Binary(op: .add, left: named("n"), right: number(8))
    let forms: [(name: String, input: String, text: String, change: (inout ShiftParts) -> Void)] = [
        ("no `try` block", hidden, "osatool works!", { $0.hasTry = false }),
        ("nothing after `on error`", hidden, "osatool works!", { $0.caught = [] }),
        ("no `by` in the loop", hidden, "osatool works!", { $0.by = nil }),
        ("no constant and no test", "ijk", "abc", { parts in
            parts.constants = []
            parts.steps.removeLast()
        }),
        ("no step", "abc", "abc", { parts in
            parts.steps = []
            parts.append = set("out", concatenate(named("out"), asciiCharacter(named("n"))))
        }),
        ("the same variable is set again", "ijk", "abc", { parts in
            parts.steps = [set("n", Binary(op: .subtract, left: named("n"), right: number(8)))]
            parts.append = set("out", concatenate(named("out"), asciiCharacter(named("n"))))
        }),
        ("a test with `>`", "osatool works!", hidden, { parts in
            parts.steps = [
                set("m", plusEight),
                If(
                    condition: Binary(op: .greater, left: named("m"), right: number(126)),
                    then: [set("m", Binary(op: .subtract, left: named("m"), right: named("span")))],
                ),
            ]
        }),
        ("a test with `≥`", "osatool works!", hidden, { parts in
            parts.steps = [
                set("m", plusEight),
                If(
                    condition: Binary(op: .greaterEqual, left: named("m"), right: number(127)),
                    then: [set("m", Binary(op: .subtract, left: named("m"), right: named("span")))],
                ),
            ]
        }),
        ("a test with `≤`", hidden, "osatool works!", { parts in
            (parts.steps[1] as? If)?.condition = Binary(op: .lessEqual, left: named("m"), right: number(31))
        }),
    ]
    for form in forms {
        #expect(text(rewritten(unshift(form.input), helpers: [shifter(form.change)])) == form.text, "\(form.name)")
    }
    // The number is the second parameter: a constant expression in the call, or a variable with a known number.
    let withParameter = shifter { parts in
        parts.parameters.append(Parameter(name: "amount"))
        parts.steps[0] = set("m", Binary(op: .subtract, left: named("n"), right: named("amount")))
    }
    #expect(text(rewritten(unshift(hidden, number(8)), helpers: [withParameter])) == "osatool works!")
    #expect(text(rewritten(unshift(hidden, named("k")), after: [set("k", number(8))], helpers: [withParameter])) == "osatool works!")
    #expect(rewritten(unshift(hidden, named("unknown")), helpers: [withParameter]) is HandlerCall)
    #expect(rewritten(unshift(hidden), helpers: [withParameter]) is HandlerCall)
    // A `local` line at the start makes its names locals, also the name of a property of the script.
    let withLine = shifter()
    withLine.body.insert(Declaration(names: ["out", "span"], global: false), at: 0)
    let properties: [Member] = [.property(Property(name: "out")), .property(Property(name: "span"))]
    #expect(text(rewritten(unshift(hidden), helpers: [withLine], members: properties)) == "osatool works!")
    #expect(rewritten(unshift(hidden), helpers: [withLine], members: properties + [.property(Property(name: "m"))]) is HandlerCall)
}

/**
 The pass copies the handler only where its two commands work on code
 points. For a character that is not ASCII, `ASCII number` gives the
 number of the character in Mac OS Roman (142 for `é`). For a number
 that is not from 0 to 127, `ASCII character` gives a character of Mac
 OS Roman, or stops with error -1720, and the `try` block then appends
 the character as it is. The pass copies none of this: the call stays.
 */
@Test func `a call to a handler that changes ASCII numbers stays when a character is not ASCII`() {
    let plain = shifter { parts in
        parts.constants = []
        parts.steps.removeLast()
    }
    let calls: [(name: String, call: HandlerCall, helper: Handler)] = [
        ("a character that is not ASCII", unshift("w{i\u{e9}"), shifter()),
        // The code point of `é` is 233, and its number for the command is 142.
        ("a code point that gives an ASCII number", unshift("\u{e9}"), shifter { parts in
            parts.constants = []
            parts.steps = [set("m", Binary(op: .subtract, left: named("n"), right: number(200)))]
        }),
        ("a result under 0", unshift("i\u{5}"), plain),
        ("a result over 127", unshift("ab"), shifter { $0.steps = [set("m", Binary(op: .add, left: named("n"), right: number(40)))] }),
        ("one more argument", unshift("ijk", number(8)), plain),
        ("a text that is not known", HandlerCall(name: "unshift", arguments: [named("unknown")]), plain),
    ]
    for test in calls {
        #expect(rewritten(test.call, helpers: [test.helper]) === test.call, "\(test.name): replaced")
    }
    // A step that does not fit in a signed integer of 32 bits gives a real number.
    let large = shifter { parts in
        parts.constants = []
        parts.steps = [
            set("m", Binary(op: .add, left: named("n"), right: number(2_147_483_647))),
            set("m", Binary(op: .subtract, left: named("m"), right: number(2_147_483_647))),
        ]
    }
    #expect(rewritten(unshift("a"), helpers: [large]) is HandlerCall)
    // The work for one character has a limit: a handler with more than 16 steps is not read.
    func stepped(_ count: Int) -> Handler {
        shifter { parts in
            parts.constants = []
            parts.steps = (0 ..< count).map { _ in set("n", Binary(op: .add, left: named("n"), right: number(1))) }
            parts.append = set("out", concatenate(named("out"), asciiCharacter(named("n"))))
        }
    }
    #expect(text(rewritten(unshift("a"), helpers: [stepped(16)])) == "q")
    #expect(rewritten(unshift("a"), helpers: [stepped(17)]) is HandlerCall)
}

/**
 A handler is read only when its whole body has the form. Each change
 here gives a handler that the system runs in another way, or that the
 pass cannot follow.
 */
@Test func `a handler that changes ASCII numbers in another form is not read`() {
    let characterClass = Keyword(code: .four("cha "))
    let lengthProperty = Keyword(code: .four("leng"))
    let changes: [(name: String, change: (inout ShiftParts) -> Void)] = [
        ("the loop starts at 2", { $0.from = number(2) }),
        ("the loop goes by 2", { $0.by = number(2) }),
        ("the loop ends at the length of another text", { $0.to = Specifier(kind: .property, object: lengthProperty, container: named("other")) }),
        ("the loop ends at a number", { $0.to = number(3) }),
        ("the character is at another index", { $0.first = set("c", Specifier(kind: .index, object: characterClass, container: named("source"), from: number(1))) }),
        ("the character is the one of another text", { $0.first = set("c", Specifier(kind: .index, object: characterClass, container: named("other"), from: named("i"))) }),
        ("the number is the one of another variable", { $0.read = set("n", asciiNumber(named("source"))) }),
        ("one more statement", { $0.steps.append(Expression(value: HandlerCall(name: "observe"))) }),
        ("a step reads the variable of an earlier step", { $0.steps.append(set("k", Binary(op: .add, left: named("n"), right: number(1)))) }),
        ("a step multiplies", { $0.steps[0] = set("m", Binary(op: .multiply, left: named("n"), right: number(2))) }),
        ("the number is on the right", { $0.steps[0] = set("m", Binary(op: .subtract, left: number(200), right: named("n"))) }),
        ("a number that is not constant", { $0.steps[0] = set("m", Binary(op: .subtract, left: named("n"), right: named("unknown"))) }),
        ("a real number", { $0.steps[0] = set("m", Binary(op: .subtract, left: named("n"), right: NumberLiteral(real: 8.5, isReal: true))) }),
        ("a test with an `else` part", { ($0.steps[1] as? If)?.else = [set("m", Binary(op: .add, left: named("m"), right: number(1)))] }),
        ("a test of equality", { ($0.steps[1] as? If)?.condition = Binary(op: .equal, left: named("m"), right: number(24)) }),
        ("a test of another variable", { ($0.steps[1] as? If)?.condition = Binary(op: .less, left: named("n"), right: number(40)) }),
        ("a test that sets another variable", { ($0.steps[1] as? If)?.then = [set("k", Binary(op: .add, left: named("m"), right: named("span")))] }),
        ("the character is made from another variable", { $0.append = set("out", concatenate(named("out"), asciiCharacter(named("n")))) }),
        ("the character is made from a code point", { $0.append = set("out", concatenate(named("out"), character(named("m")))) }),
        ("the character is put before the text", { $0.append = set("out", concatenate(asciiCharacter(named("m")), named("out"))) }),
        ("the `on error` line has a variable", { $0.errorName = "message" }),
        ("the `on error` block appends another text", { $0.caught = [set("out", concatenate(named("out"), StringLiteral(value: "?")))] }),
        ("another value is returned", { $0.result = named("c") }),
        ("a constant has the name of the result", { $0.constants.append(set("out", number(5))) }),
        ("a constant has the name of the parameter", { $0.constants.append(set("source", number(5))) }),
        ("a constant that is not a whole number", { $0.constants = [set("span", StringLiteral(value: "95"))] }),
        ("a step sets the variable of the character", { $0.steps[0] = set("c", Binary(op: .subtract, left: named("n"), right: number(8))) }),
        ("a statement before the loop that is not an assignment", { $0.constants.append(Declaration(names: ["out"], global: true)) }),
    ]
    for test in changes {
        let call = unshift("ijk")
        #expect(rewritten(call, helpers: [shifter(test.change)]) === call, "\(test.name): replaced")
    }
    // A name of the script is not a local of the handler.
    for name in ["out", "span", "c", "n", "m", "i"] {
        let call = unshift("ijk")
        #expect(rewritten(call, helpers: [shifter()], members: [.property(Property(name: Name(name)))]) === call, "property \(name): replaced")
    }
}

/**
 A command with no target goes to the script first, and a handler with
 the name of the command answers it:

 ```
 ASCII character 65          "mine", not "A"

 on ASCII character n
     return "mine"
 end ASCII character
 ```

 A handler of a script object answers it for the code of the object,
 and for a handler of the script that is called through the object. So
 the pass reads such a command in no place of the file. The answers
 were checked with `osascript`: `{"child", "D", "child", "E"}` for a
 handler in a script object, and a list for `do shell script` with a
 handler that returns one.
 */
@Test func `a command that a handler of the file answers is not read`() {
    func own(_ name: String, _ code: String) -> Handler {
        Handler(name: Name(name), eventCode: EventCode(bytes: Array(code.utf8)), parameters: [Parameter(name: "x")], body: [
            Return(value: List(elements: [number(1)])),
        ])
    }
    func shell() -> CommandCall {
        standardCommand("do shell script", "sysoexec", DirectArgument(value: StringLiteral(value: "x")))
    }
    // With no such handler, the commands are the ones of the system.
    #expect(text(rewritten(asciiCharacter(number(65)))) == "A")
    let joined = rewritten(concatenate(shell(), StringLiteral(value: "a"), StringLiteral(value: "b")))
    #expect(text((joined as? Binary)?.right) == "ab")

    let ownCharacter = own("ASCII character", "sysontoc")
    #expect(rewritten(asciiCharacter(number(65)), helpers: [ownCharacter]) is CommandCall)
    // The result of the command can be a list: `{1} & "a" & "b"` is not `{1} & "ab"`.
    let kept = rewritten(concatenate(shell(), StringLiteral(value: "a"), StringLiteral(value: "b")), helpers: [own("do shell script", "sysoexec")])
    #expect(text((kept as? Binary)?.right) == "b")
    // The handler can be the one of a script object, for one of the two commands.
    for handler in [ownCharacter, own("ASCII number", "sysocton")] {
        let object = ScriptObject(name: "child", handlers: [handler])
        #expect(rewritten(unshift("ijk"), helpers: [shifter()], members: [.object(object)]) is HandlerCall, "\(handler.name)")
        #expect(rewritten(asciiCharacter(number(65)), members: [.object(object)]) is CommandCall == (handler.name == "ASCII character"))
    }
}

/**
 `ASCII number` is read only for one character of ASCII written in the
 code, and only where the caller asks for it. The command gives the
 number of the first character of a longer text, 0 for `""`, and 142
 for `é`: checked with `osascript`.
 */
@Test func `the number of an ASCII character is a constant only for one character of ASCII`() {
    let tilde = asciiNumber(StringLiteral(value: "~"))
    #expect(stringInteger(tilde, asciiNumbers: true) == 126)
    #expect(stringInteger(Binary(op: .subtract, left: tilde, right: Unary(op: .negate, value: tilde)), asciiNumbers: true) == 252)
    #expect(stringInteger(tilde) == nil)
    for value in ["", "AB", "\u{e9}", "\u{1f600}"] {
        #expect(stringInteger(asciiNumber(StringLiteral(value: value)), asciiNumbers: true) == nil, "\(value)")
    }
    #expect(stringInteger(asciiNumber(named("x")), ["x": .text(StringFact(value: "A", constant: true))], asciiNumbers: true) == nil)
    let told = asciiNumber(StringLiteral(value: "~"))
    told.target = named("app")
    #expect(stringInteger(told, asciiNumbers: true) == nil)
}
