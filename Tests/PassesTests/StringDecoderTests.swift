import AST
@testable import Passes
import Testing

private func number(_ value: Int64) -> NumberLiteral {
    NumberLiteral(integer: value)
}

private func numbers(_ values: Int64...) -> List {
    List(elements: values.map(number))
}

/** `character id x`, with `it`: text where `it` is the script. */
private func character(_ input: any Expr) -> Specifier {
    Specifier(kind: .key, object: Keyword(code: .four("cha ")), container: It(), from: input, keyName: "id")
}

/** The text of a string literal, or `nil` for any other expression. */
private func text(_ expression: any Expr?) -> String? {
    (expression as? StringLiteral)?.value
}

/** `"a" & "b"`: two pieces that the pass joins. */
private func pieces() -> any Expr {
    concatenate(StringLiteral(value: "a"), StringLiteral(value: "b"))
}

/**
 A handler that builds a text from numbers:

 ```
 on letters(valuesList, offsetValue)
     set s to ""
     repeat with n in valuesList
         set s to s & character id (n - offsetValue)
     end repeat
     return s
 end letters
 ```
 */
private func decoder() -> Handler {
    let point = Binary(op: .subtract, left: Variable(name: "n"), right: Variable(name: "offsetValue"))
    let append = concatenate(Variable(name: "s"), character(point))
    return Handler(name: "letters", parameters: [Parameter(name: "valuesList"), Parameter(name: "offsetValue")], body: [
        SetStmt(target: Variable(name: "s"), value: StringLiteral()),
        Repeat(kind: .in, variable: "n", collection: Variable(name: "valuesList"), body: [
            SetStmt(target: Variable(name: "s"), value: append),
        ]),
        Return(value: Variable(name: "s")),
    ])
}

/** A call to the handler of `decoder`. With no argument given it is `letters({80, 76}, 1)`, which is "OK". */
private func letters(_ input: any Expr = numbers(80, 76), offset: any Expr = number(1)) -> HandlerCall {
    HandlerCall(name: "letters", arguments: [input, offset])
}

/**
 The value of `return value` after the pass, at the end of a handler
 named `caller`.

 - `lines`: the statements of that handler before the `return` line.
 - `helpers`: the other handlers of the script.
 - `objects`: the script objects of the script.
 - `barred`: the names that the file stores with a capital letter: see
   `Script.barredNames`.
 */
private func rewritten(
    _ value: any Expr, after lines: [any Stmt] = [], helpers: [Handler] = [decoder()], objects: [ScriptObject] = [],
    barred: Set<String> = [],
) -> any Expr? {
    let last = Return(value: value)
    let caller = Handler(name: "caller", body: lines + [last])
    let script = Script(objects: objects, handlers: [caller] + helpers)
    script.barredNames = barred
    _ = Strings().rewrite(script)
    return last.value
}

/**
 The number that the handler subtracts is the second argument of the
 call: a constant expression, or a variable with a known whole number.
 A list with no item gives `""`: the loop does not run.
 */
@Test func `a call to a handler that builds text is replaced by the text`() {
    let offset = Binary(op: .add, left: number(1), right: number(2))
    let point = Unary(op: .negate, value: number(-65))
    let ascii = standardCommand("ASCII character", "sysontoc", DirectArgument(value: Variable(name: "a")))
    let chain = concatenate(letters(numbers(82, 78, 0x1f603), offset: Variable(name: "d")), character(point), ascii)
    // `D` and `d` are one variable, which holds 3. Then `a` holds 36 - 3.
    let result = rewritten(chain, after: [
        SetStmt(target: Variable(name: "D"), value: offset),
        Copy(source: Binary(op: .subtract, left: number(36), right: Variable(name: "d")), target: Variable(name: "a")),
    ])
    #expect(text(result) == "OK😀A!")
    #expect(text(rewritten(letters(numbers()))) == "")
    // The same handler with `n + offsetValue`.
    let plus = decoder()
    let loop = plus.body[1] as? Repeat
    let append = (loop?.body.first as? SetStmt)?.value as? Binary
    ((append?.right as? Specifier)?.from as? Binary)?.op = .add
    #expect(text(rewritten(letters(numbers(78, 74)), helpers: [plus])) == "OK")
}

/**
 A handler is read only when its whole body is one of the known forms.
 The result and the variable of the loop must be locals: another
 handler can change a name of the script.
 */
@Test func `a handler with another form is not read`() throws {
    let extra = decoder()
    let loop = try #require(extra.body[1] as? Repeat)
    loop.body.append(Expression(value: HandlerCall(name: "observe")))
    let changed = decoder()
    (changed.body.last as? Return)?.value = Variable(name: "n")
    let shared = decoder()
    shared.body.insert(Declaration(names: ["s"], global: true), at: 0)
    let irregular = decoder()
    irregular.isUnstructured = true
    let wrongParameter = decoder()
    wrongParameter.parameters[1].pattern = List(elements: [Variable(name: "offsetValue")])
    let forms: [(name: String, helpers: [Handler])] = [
        ("one more statement in the loop", [extra]),
        ("another value is returned", [changed]),
        ("the result is declared global", [shared]),
        ("code that may not run in order", [irregular]),
        ("a parameter that is a pattern", [wrongParameter]),
        ("no handler", []),
    ]
    for form in forms {
        let call = letters()
        #expect(rewritten(call, helpers: form.helpers) === call, "\(form.name): replaced")
    }
    let members: [(name: String, member: Member)] = [
        ("the result is a property", .property(Property(name: "s"))),
        ("the result is a global of the script", .globals(Declaration(names: ["s"], global: true))),
    ]
    for test in members {
        let last = Return(value: letters())
        let script = Script(handlers: [decoder(), Handler(name: "caller", body: [last])])
        script.members.append(test.member)
        _ = Strings().rewrite(script)
        #expect(last.value is HandlerCall, "\(test.name): replaced")
    }
}

/**
 The tool prints a `local` line at the start of a handler where a
 variable has the name of a property or of a global of the script, and
 where the source had one that the table of the variables shows. The
 line only makes its names locals:

 ```
 property s : "kept"

 on letters(valuesList, offsetValue)
     local s
     set s to ""                 the property keeps its value
     …
 ```

 This was checked with `osascript`. So the line is no statement of the
 form, and a name of the line can be a name of the script. A `local`
 line that names a parameter changes nothing. A `global` line is
 another thing: the handler then writes a variable that other code can
 reach.
 */
@Test func `a handler that starts with a local line is read`() {
    func handler(_ lines: [any Stmt], at index: Int = 0) -> Handler {
        let handler = decoder()
        handler.body.insert(contentsOf: lines, at: index)
        return handler
    }
    func local(_ names: Name...) -> Declaration {
        Declaration(names: names, global: false)
    }
    // The value after the pass, in a script with these members.
    func result(_ helper: Handler, with members: [Member] = []) -> any Expr? {
        let last = Return(value: letters())
        let script = Script(handlers: [helper, Handler(name: "caller", body: [last])])
        script.members.append(contentsOf: members)
        _ = Strings().rewrite(script)
        return last.value
    }
    let property = Member.property(Property(name: "s"))
    let loopProperty = Member.property(Property(name: "N"))
    let read: [(name: String, helper: Handler, members: [Member])] = [
        ("a `local` line", handler([local("s")]), []),
        ("two `local` lines", handler([local("s"), local("n")]), []),
        ("a line that names a parameter", handler([local("valuesList", "x")]), []),
        ("the result is also a property", handler([local("S")]), [property]),
        ("the result is also a global of the script", handler([local("s")]), [.globals(Declaration(names: ["s"], global: true))]),
        ("the variable of the loop is also a property", handler([local("s", "n")]), [property, loopProperty]),
    ]
    for test in read {
        #expect(text(result(test.helper, with: test.members)) == "OK", "\(test.name)")
    }
    let kept: [(name: String, helper: Handler, members: [Member])] = [
        ("the line names another variable", handler([local("x")]), [property]),
        ("the line does not name the variable of the loop", handler([local("s")]), [property, loopProperty]),
        ("a `global` line after the `local` line", handler([local("s"), Declaration(names: ["k"], global: true)]), []),
        ("a `local` line after the first statement", handler([local("s")], at: 1), []),
    ]
    for test in kept {
        #expect(result(test.helper, with: test.members) is HandlerCall, "\(test.name): replaced")
    }
    // The form with one statement.
    let ids = Handler(name: "letters", parameters: [Parameter(name: "x")], body: [local("y"), Return(value: character(Variable(name: "x")))])
    let last = Return(value: HandlerCall(name: "letters", arguments: [numbers(79, 75)]))
    _ = Strings().rewrite(Script(handlers: [ids, Handler(name: "caller", body: [last])]))
    #expect(text(last.value) == "OK")
}

/**
 A call is replaced only when it is sure which handler the call runs.

 A handler is a value: `set letters to f` gives the name another
 handler. A script object inherits the handlers of the script, and in
 such a handler `me` is the script object. So with the script object
 `child` below, `child's caller()` runs the `letters` of `child`, where
 `caller` is a handler of the script that calls `my letters(…)`:

 ```
 script child
     on letters(valuesList, offsetValue)
         return "other"
     end letters
 end script
 ```

 A property of `child` that holds a handler does the same. The answers
 were checked with `osascript`, on small scripts that only build text.
 */
@Test func `a name that is not the name of one handler only is not read`() {
    func child(_ handler: String) -> ScriptObject {
        ScriptObject(name: "child", handlers: [Handler(name: Name(handler))])
    }
    let other = decoder()
    other.name = "LETTERS"
    let maker = Handler(name: "maker", body: [Return(value: child("letters"))])
    let tests: [(name: String, helpers: [Handler], objects: [ScriptObject])] = [
        ("two handlers with the name", [decoder(), other], []),
        ("a handler of a script object", [decoder()], [child("letters")]),
        ("a handler of a script object, in another letter case", [decoder()], [child("Letters")]),
        ("a property of a script object", [decoder()], [ScriptObject(name: "child", properties: [Property(name: "letters")])]),
        ("a script object in a script object", [decoder()], [ScriptObject(name: "outer", objects: [child("letters")])]),
        ("a script object that a handler makes", [decoder(), maker], []),
    ]
    for test in tests {
        let call = letters()
        #expect(rewritten(call, helpers: test.helpers, objects: test.objects) === call, "\(test.name): replaced")
    }
    // A script object with other names changes nothing.
    #expect(text(rewritten(letters(), objects: [child("other")])) == "OK")

    let property = Return(value: letters())
    let script = Script(properties: [Property(name: "letters")], handlers: [decoder(), Handler(name: "caller", body: [property])])
    _ = Strings().rewrite(script)
    #expect(property.value is HandlerCall)

    let shadowed = letters()
    #expect(rewritten(shadowed, after: [SetStmt(target: Variable(name: "letters"), value: Variable(name: "f"))]) === shadowed)
}

/**
 A call reaches a handler when the file stores one name for the two.
 The compiler stores a name without bars in lower case, and a name
 between bars as it is typed. So `my foo(x)` does not reach
 `on |Foo|(x)`: the answer is error -1708. This was checked with
 `osascript`.

 The tree has one name for a call and its handler when the file has
 one. With two names in the tree, the call stays.
 */
@Test func `a call with another spelling of the name stays`() {
    let capital = letters()
    capital.name = "Letters"
    #expect(rewritten(capital) === capital)

    // The same letter in two forms: one code point, then `e` and an accent.
    let accent = decoder()
    accent.name = "\u{e9}"
    let same = HandlerCall(name: "\u{e9}", arguments: [numbers(80, 76), number(1)])
    let other = HandlerCall(name: "e\u{301}", arguments: [numbers(80, 76), number(1)])
    #expect(text(rewritten(same, helpers: [accent])) == "OK")
    #expect(rewritten(other, helpers: [accent]) === other)
}

/**
 The file stores a name between bars with its capital letters, and a
 name without bars in lower case: `|Foo|` and `foo` are two names for
 the system. The pass has one key for the two. So it tracks no
 variable with a key that two names of the file have, and it does not
 read a handler that has such a key for one of its names.

 Checked with `osascript`, on a file made by `osacompile` and then
 changed by hand to store the two names:

 ```
 set |Foo| to "first"
 set foo to "second"
 return |Foo| & "!"          "first!"
 ```
 */
@Test func `a key that two names of the file have is not tracked`() {
    func value() -> any Expr {
        concatenate(Variable(name: "Foo"), StringLiteral(value: "!"))
    }
    func lines() -> [any Stmt] {
        [
            SetStmt(target: Variable(name: "Foo"), value: StringLiteral(value: "first")),
            SetStmt(target: Variable(name: "foo"), value: StringLiteral(value: "second")),
        ]
    }
    // The file stores `foo` for the two: one variable.
    #expect(text(rewritten(value(), after: lines())) == "second!")
    // The file stores `Foo` and `foo`: two variables.
    let kept = value()
    #expect(rewritten(kept, after: lines(), barred: ["Foo"]) === kept)
    // Another name between bars changes nothing.
    #expect(text(rewritten(value(), after: lines(), barred: ["Bar"])) == "second!")

    // A handler whose parameter has such a key: the name in its loop can be the other name.
    func handler() -> Handler {
        let handler = decoder()
        handler.parameters[0].name = "Values"
        (handler.body[1] as? Repeat)?.collection = Variable(name: "values")
        return handler
    }
    #expect(text(rewritten(letters(), helpers: [handler()])) == "OK")
    let call = letters()
    #expect(rewritten(call, helpers: [handler()], barred: ["Values"]) === call)
    // The names of the handler are not the ones that the file stores twice: it is read.
    #expect(text(rewritten(letters(), after: lines(), barred: ["Foo"])) == "OK")
}

/**
 The compiler takes two names for one variable when only the case of
 the letters A to Z differs. It changes no other letter. Each pair
 below was checked with `osascript`, but the last one, which is about
 the form of the keys.
 */
@Test func `two names are one variable only when the case of the letters A to Z differs`() {
    let tests: [(name: String, first: String, second: String, same: Bool)] = [
        ("ASCII letters", "Total", "TOTAL", true),
        ("a letter with an accent", "\u{e9}t\u{e9}", "\u{c9}t\u{e9}", false),
        ("an accent in two forms", "\u{e9}", "e\u{301}", false),
        ("k and the kelvin sign", "k", "\u{212a}", false),
        ("K and the kelvin sign", "K", "\u{212a}", false),
        ("a Greek letter", "\u{3c9}", "\u{3a9}", false),
        ("a name that is written like a key", "\\u{e9}", "\u{e9}", false),
    ]
    for test in tests {
        #expect((test.first.variableKey == test.second.variableKey) == test.same, "\(test.name): the keys")
        // `set first to "a"`, `set second to "b"`, `return first & "!"`.
        let result = rewritten(concatenate(Variable(name: Name(test.first)), StringLiteral(value: "!")), after: [
            SetStmt(target: Variable(name: Name(test.first)), value: StringLiteral(value: "a")),
            SetStmt(target: Variable(name: Name(test.second)), value: StringLiteral(value: "b")),
        ])
        #expect(text(result) == (test.same ? "b!" : "a!"), "\(test.name): the text")
    }
}

/**
 The argument and the number to subtract must be known. Each step of a
 calculation must fit in a signed integer of 32 bits: `2147483647 + 1`
 is a real number for AppleScript, and so is what is made from it.
 */
@Test func `a call stays when an argument is not proven`() {
    let overflow = Binary(op: .add, left: number(2_147_483_647), right: number(1))
    let recovered = Binary(op: .subtract, left: overflow, right: number(2_147_483_647))
    let missing = letters()
    missing.arguments.removeLast()
    let extra = letters()
    extra.arguments.append(HandlerCall(name: "unrelated"))
    let linked = numbers(80, 76)
    linked.isLinked = true
    let tests: [(name: String, call: HandlerCall)] = [
        ("one argument", missing),
        ("three arguments", extra),
        ("a linked list", letters(linked)),
        ("a variable with no known value", letters(Variable(name: "unknown"))),
        ("a result below zero", letters(numbers(80, 0))),
        ("half of a pair", letters(numbers(80, 0xd801))),
        ("too large for a code point", letters(numbers(0x110001))),
        ("too large for 32 bits", letters(numbers(.max))),
        ("a call in the list", letters(List(elements: [number(80), HandlerCall(name: "observe")]))),
        ("a real number", letters(offset: NumberLiteral(real: 1.0, isReal: true))),
        ("a step that does not fit", letters(offset: recovered)),
        ("a difference that does not fit", letters(offset: number(.min))),
        ("an offset with no known value", letters(offset: Variable(name: "unknown"))),
    ]
    for test in tests {
        #expect(rewritten(test.call) === test.call, "\(test.name): replaced")
    }
    #expect(rewritten(character(recovered)) is Specifier)
    // 127 + 1 is no ASCII character.
    let ascii = standardCommand("ASCII character", "sysontoc", DirectArgument(value: Binary(op: .add, left: number(127), right: number(1))))
    #expect(rewritten(ascii) === ascii)
}

/**
 The script must be the target of the call: `my letters(…)`, or
 `letters(…)` where `it` is the script. In a `tell` block, `it` is the
 target of the block. In a script object, the call can reach a handler
 of the object. Code that may not run in order can run with other
 values than the ones that are read.
 */
@Test func `a call that can reach another handler stays`() {
    let foreign = letters()
    foreign.target = Variable(name: "other")
    #expect(rewritten(foreign) === foreign)
    let mine = letters()
    mine.target = Me()
    let implicit = Return(value: letters())
    let explicit = Return(value: mine)
    let nested = Return(value: letters())
    let irregular = Handler(name: "irregular", body: [nested])
    irregular.isUnstructured = true
    let call = Return(value: letters())
    let object = ScriptObject(handlers: [Handler(name: "test", body: [call])])
    let block = Tell(target: CurrentApplication(), body: [implicit, explicit])
    _ = Strings().rewrite(Script(objects: [object], handlers: [decoder(), irregular, Handler(name: "test", body: [block])]))
    #expect(implicit.value is HandlerCall)
    #expect(text(explicit.value) == "OK")
    #expect(nested.value is HandlerCall)
    #expect(call.value is HandlerCall)
}

/**
 A list is an object that code can change, and a second name can reach
 it. So the list of a variable is known up to the first read of the
 name, among statements that run one time and in order. `result` is a
 second name too: an assignment stores its value there, and a handler
 that is called can read it.
 */
@Test func `a list is known only at its first use, before it can have an alias`() {
    func binding() -> SetStmt {
        SetStmt(target: Variable(name: "codes"), value: numbers(79, 75))
    }
    func codes() -> Variable {
        Variable(name: "codes")
    }
    let result = Keyword(code: .four("rslt"))
    result.isGlobal = true
    let element = Specifier(kind: .index, object: Keyword(code: .four("cobj")), container: codes(), from: number(1))
    let uses: [(name: String, line: any Stmt)] = [
        ("another variable gets the list", SetStmt(target: Variable(name: "other"), value: codes())),
        ("another variable gets the result", SetStmt(target: Variable(name: "other"), value: result)),
        ("an item is set", SetStmt(target: element, value: number(65))),
        ("a handler gets the list", Expression(value: HandlerCall(name: "change", arguments: [codes()]))),
        ("a handler is called", Expression(value: HandlerCall(name: "changePreviousResult"))),
        ("the handler of the parent is called", Expression(value: ContinueExpr(call: HandlerCall(name: "caller")))),
        ("a reference to the variable", Expression(value: Reference(value: codes()))),
        ("a branch", If(condition: BooleanLiteral(value: true))),
        ("a loop", Repeat(kind: .times, times: number(2))),
    ]
    for use in uses {
        #expect(rewritten(character(codes()), after: [binding(), use.line]) is Specifier, "\(use.name): folded")
    }
    #expect(text(rewritten(character(codes()), after: [binding()])) == "OK")
    // A list stays a list where no text is made from it.
    #expect(rewritten(concatenate(codes(), StringLiteral(value: "!")), after: [binding()]) is Binary)
    // With `result` in the file, no call is replaced: the handler that runs changes it.
    let pair = List(elements: [letters(), result])
    _ = rewritten(pair)
    #expect(pair.elements.first as? HandlerCall != nil)
    let linked = numbers(79, 75)
    linked.isLinked = true
    #expect(rewritten(character(linked)) is Specifier)
}

/**
 After `if` … `else`, a variable keeps a number or a text only when the
 two parts give the same one. Two texts are the same when they have
 the same code points: `é` in one code point is not `e` with an accent
 after it.
 */
@Test func `integer facts and Unicode scalar sequences must agree on every path`() {
    func branch(_ right: Int64) -> If {
        If(condition: Variable(name: "flag"),
           then: [SetStmt(target: Variable(name: "v"), value: number(65))],
           else: [SetStmt(target: Variable(name: "v"), value: number(right))])
    }
    #expect(text(rewritten(character(Variable(name: "v")), after: [branch(65)])) == "A")
    #expect(rewritten(character(Variable(name: "v")), after: [branch(66)]) is Specifier)
    let sameSpelling = If(condition: Variable(name: "flag"),
                          then: [SetStmt(target: Variable(name: "v"), value: StringLiteral(value: "é"))],
                          else: [SetStmt(target: Variable(name: "v"), value: StringLiteral(value: "e\u{301}"))])
    #expect(rewritten(concatenate(Variable(name: "v"), StringLiteral(value: "!")), after: [sameSpelling]) is Binary)
}

/**
 Each copy of the text of a variable takes its size from one allowance.
 Here 5 bytes remain: `v & v` takes 4 of them, and the next `v & v`
 needs 8.
 */
@Test func `repeated substitutions stop at the byte limit`() {
    let environment = StringEnvironment()
    environment.place.budget.remaining = 5
    let first = SetStmt(target: Variable(name: "v"), value: StringLiteral(value: "ab"))
    let twice = SetStmt(target: Variable(name: "v"), value: concatenate(Variable(name: "v"), Variable(name: "v")))
    let last = Return(value: concatenate(Variable(name: "v"), Variable(name: "v")))
    environment.rewrite([first, twice, last], StringScope(blocked: [], trackLocals: true))
    #expect(text(twice.value) == "abab")
    #expect(last.value is Binary)
    #expect(environment.place.budget.remaining == 1)
}

/**
 The handler changes the code points of a text:

 ```
 on shift(str)
     set points to id of str
     repeat with v in points
         set contents of v to v - 1
     end repeat
     return character id points
 end shift
 ```

 The list that the loop changes is the one that `id of` makes inside
 the handler, so no other code can reach it. `id of` a text of one
 character is a number, not a list, and the loop then fails: such a
 call stays.
 */
@Test func `shifts of text use Unicode scalars and require the local list of IDs`() {
    func helper(_ code: KeywordCode) -> Handler {
        let start = Specifier(kind: .property, object: Keyword(code: .four("ID  ")), container: Variable(name: "str"))
        let target = Specifier(kind: .property, object: Keyword(code: code, fallback: "contents"), container: Variable(name: "v"))
        let change = Binary(op: .subtract, left: Variable(name: "v"), right: number(1))
        return Handler(name: "shift", parameters: [Parameter(name: "str")], body: [
            SetStmt(target: Variable(name: "points"), value: start),
            Repeat(kind: .in, variable: "v", collection: Variable(name: "points"), body: [SetStmt(target: target, value: change)]),
            Return(value: character(Variable(name: "points"))),
        ])
    }
    func shifted(_ value: String, _ code: KeywordCode = .four("pcnt")) -> any Expr? {
        let assign = SetStmt(target: Variable(name: "input"), value: StringLiteral(value: value))
        let call = HandlerCall(name: "shift", arguments: [Variable(name: "input")])
        return rewritten(call, after: [assign], helpers: [helper(code)])
    }
    #expect(text(shifted("😀C")) == "🗿B")
    #expect((shifted("b\u{302}") as? StringLiteral)?.value.unicodeScalars.map(\.value) == [97, 769])
    // `id of "B"` is the number 66.
    #expect(shifted("B") is HandlerCall)
    #expect(shifted("") is HandlerCall)
    // One less than U+E000 is half of a pair.
    #expect(shifted("B\u{e000}") is HandlerCall)
    // The property that the loop sets is not `contents`.
    #expect(shifted("BC", .four("bad!")) is HandlerCall)
}

/**
 `a reference to f(x)` is a reference to a call that is not made yet,
 and the target of `set` or of `copy` is no value. `continue f(x)` runs
 the handler of the parent, not the one of the script.
 */
@Test func `a reference, a destination and a call on the parent stay intact`() {
    let reference = Reference(value: letters())
    let parent = ContinueExpr(call: letters())
    let write = SetStmt(target: List(elements: [letters(), character(number(65))]), value: numbers(1, 2))
    let copy = Copy(source: number(1), target: letters())
    _ = rewritten(parent, after: [Expression(value: reference), write, copy])
    #expect(reference.value is HandlerCall)
    #expect(parent.call is HandlerCall)
    #expect((write.target as? List)?.elements[0] is HandlerCall)
    #expect((write.target as? List)?.elements[1] is Specifier)
    #expect(copy.target is HandlerCall)
}

/**
 A call that stays has arguments, and they are values like any other:

 ```
 continue show("a" & "b")        continue show("ab")
 ```
 */
@Test func `the arguments of a call that stays are rewritten`() throws {
    let parent = ContinueExpr(call: HandlerCall(name: "show", arguments: [pieces(), letters()]))
    let labeled = ContinueExpr(call: LabeledCall(name: "show", direct: pieces()))
    let command = ContinueExpr(call: standardCommand("display dialog", "sysodlog", DirectArgument(value: pieces())))
    let reference = Reference(value: HandlerCall(name: "show", arguments: [pieces()]))
    let write = SetStmt(target: HandlerCall(name: "show", arguments: [pieces()]), value: number(1))
    let list = List(elements: [parent, labeled, command, reference])
    _ = rewritten(list, after: [write])

    let call = try #require(parent.call as? HandlerCall)
    #expect(call.name == "show")
    #expect(text(call.arguments[0]) == "ab")
    // A call in the arguments is a call like any other.
    #expect(text(call.arguments[1]) == "OK")
    #expect(text((labeled.call as? LabeledCall)?.direct) == "ab")
    let direct = try #require((command.call as? CommandCall)?.arguments.first as? DirectArgument)
    #expect(text(direct.value) == "ab")
    #expect(text((reference.value as? HandlerCall)?.arguments[0]) == "ab")
    #expect(text((write.target as? HandlerCall)?.arguments[0]) == "ab")
}
