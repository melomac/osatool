import AST
import Extensions
@testable import Passes
import Terminology
import Testing

/**
 A text made from code points: `character id 65`, `string id {104, 105}`.

 - `className`: the code of the class: 'cha ', 'TEXT' or 'utxt'.
 - `container`: the object that is asked. The compiler writes `me` for
   one number that is written in the source, and `it` for every other
   form.
 */
private func textID(_ className: String, _ key: any Expr, of container: any Expr? = It()) -> Specifier {
    Specifier(kind: .key, object: Keyword(code: KeywordCode(bytes: Array(className.utf8))), container: container, from: key, keyName: "id")
}

private func number(_ value: Int64) -> NumberLiteral {
    NumberLiteral(integer: value)
}

private func numbers(_ values: Int64...) -> List {
    List(elements: values.map(number))
}

/** `string id {104, 105}`, with `it`: text only where `it` is the script. */
private func hi() -> Specifier {
    textID("TEXT", numbers(104, 105))
}

/** `character id 65`, with `me`: text in every block. */
private func letterA() -> Specifier {
    textID("cha ", number(65), of: Me())
}

/** The text of a string literal, or `nil` for any other expression. */
private func text(_ expression: any Expr?) -> String? {
    (expression as? StringLiteral)?.value
}

/**
 The value of `return expression` after the pass.

 - `wrap`: gives the statements of the handler, from that `return` line.
 - `uses`: the `use` lines of the script.
 */
private func rewritten(_ expression: any Expr, uses: [Use] = [], in wrap: (any Stmt) -> [any Stmt] = { [$0] }) -> any Expr? {
    let last = Return(value: expression)
    _ = Strings().rewrite(Script(uses: uses, handlers: [Handler(name: "t", body: wrap(last))]))
    return last.value
}

/** A short text for an expression, with every `&` in parentheses, so that a test can compare shapes. */
private func shape(_ expression: any Expr?) -> String {
    switch expression {
    case let node as StringLiteral:
        "\"\(node.value)\""
    case let node as Variable:
        node.name.text
    case let node as Binary:
        "(\(shape(node.left)) & \(shape(node.right)))"
    case is Specifier:
        "id"
    default:
        "?"
    }
}

@Test func `a text made from code points is folded`() {
    #expect(text(rewritten(letterA())) == "A")
    #expect(text(rewritten(textID("TEXT", number(65), of: Me()))) == "A")
    #expect(text(rewritten(hi())) == "hi")
    #expect(text(rewritten(textID("utxt", numbers(104, 105)))) == "hi")
    #expect(text(rewritten(textID("cha ", numbers(65, 66)))) == "AB")
    // `my string id {104, 105}`
    #expect(text(rewritten(textID("TEXT", numbers(104, 105), of: Me()))) == "hi")
    // The first and the last code points, and one that needs two UTF-16 units.
    #expect(text(rewritten(textID("TEXT", numbers(0, 0x1f600, 0x10ffff)))) == "\u{0}\u{1F600}\u{10FFFF}")
    // A keyword without a code is read by its name.
    let named = Specifier(kind: .key, object: Keyword(fallback: "string"), container: It(), from: numbers(104, 105))
    #expect(text(rewritten(named)) == "hi")
}

/** The pieces of a chain are joined, and a variable keeps the text. */
@Test func `a text made from code points is a piece of a chain`() throws {
    let chain = concatenate(StringLiteral(value: "x"), letterA(), textID("TEXT", numbers(66, 67)))
    #expect(text(rewritten(chain)) == "xABC")

    let script = Script(handlers: [Handler(name: "t", body: [
        SetStmt(target: Variable(name: "a"), value: textID("TEXT", numbers(99, 117))),
        SetStmt(target: Variable(name: "b"), value: concatenate(Variable(name: "a"), StringLiteral(value: "rl"))),
    ])])
    _ = Strings().rewrite(script)
    let value = try #require(script.handlers[0].body[1] as? SetStmt).value
    #expect(text(value) == "curl")
}

/**
 What AppleScript does with each of these forms was checked with
 `osascript`. An empty list stops it with a crash. A real number is
 rounded. A text or a list in the list is made a number first. The
 other numbers give an error.
 */
@Test func `a text made from code points is not folded when its value is not proven`() {
    let tests: [(name: String, expression: Specifier)] = [
        ("empty list", textID("TEXT", List())),
        ("real", textID("cha ", NumberLiteral(real: 65.5, isReal: true), of: Me())),
        ("real with a whole value", textID("cha ", NumberLiteral(integer: 65, real: 65, isReal: true), of: Me())),
        ("half of a pair", textID("cha ", number(0xd800), of: Me())),
        ("two halves of a pair", textID("TEXT", numbers(0xd83d, 0xde00))),
        ("too large", textID("cha ", number(0x110000), of: Me())),
        ("negative", textID("cha ", number(-1), of: Me())),
        ("list in the list", textID("TEXT", List(elements: [number(104), numbers(105)]))),
        ("text in the list", textID("TEXT", List(elements: [number(104), StringLiteral(value: "105")]))),
        ("variable", textID("cha ", Variable(name: "n"))),
        ("variable in the list", textID("TEXT", List(elements: [Variable(name: "n"), number(66)]))),
        ("no key", Specifier(kind: .key, object: Keyword(code: .four("TEXT")), container: It(), keyName: "id")),
        // The compiler refuses `text id {104, 105}`.
        ("text", textID("ctxt", numbers(104, 105))),
        ("another class", textID("cwin", number(65), of: Me())),
        ("named", Specifier(kind: .key, object: Keyword(code: .four("TEXT")), container: Me(), from: number(65), keyName: "named")),
        ("index", Specifier(kind: .index, object: Keyword(code: .four("cha ")), container: Me(), from: number(65))),
        ("no object", textID("TEXT", numbers(104, 105), of: nil)),
        ("another object", textID("TEXT", numbers(104, 105), of: Variable(name: "x"))),
        ("the application", textID("TEXT", numbers(104, 105), of: CurrentApplication())),
    ]
    for test in tests {
        #expect(rewritten(test.expression) === test.expression, "\(test.name): folded")
    }
}

/**
 Inside a `tell` block, `it` is the target of the block. An application
 answers `string id {104, 105}` with an error. The form with `me` asks
 the script in every block.
 */
@Test func `a tell block keeps the forms with me only`() {
    func inTell(_ target: any Expr) -> (any Stmt) -> [any Stmt] {
        { [Tell(target: target, body: [$0])] }
    }
    for target in [Variable(name: "finder"), CurrentApplication(), StringLiteral(value: "abc")] as [any Expr] {
        let form = hi()
        #expect(rewritten(form, in: inTell(target)) === form)
        #expect(text(rewritten(letterA(), in: inTell(target))) == "A")
        #expect(text(rewritten(textID("TEXT", numbers(104, 105), of: Me()), in: inTell(target))) == "hi")
    }
    // `tell me` and `tell it` do not change `it`.
    #expect(text(rewritten(hi(), in: inTell(Me()))) == "hi")
    #expect(text(rewritten(hi(), in: inTell(It()))) == "hi")
    // Inside a block the pass only takes forms away: `tell me` gives none back.
    let inner = hi()
    #expect(rewritten(inner) { [Tell(target: Variable(name: "finder"), body: [Tell(target: Me(), body: [$0])])] } === inner)
    // The blocks inside the `tell` block are at the same place.
    for block in [
        { If(condition: BooleanLiteral(value: true), then: [$0]) },
        { If(condition: BooleanLiteral(value: true), else: [$0]) },
        { Repeat(body: [$0]) },
        { Try(body: [$0]) },
        { Try(errorBody: [$0]) },
        { Considering(body: [$0]) },
    ] as [(any Stmt) -> any Stmt] {
        let form = hi()
        #expect(rewritten(form) { [Tell(target: Variable(name: "finder"), body: [block($0)])] } === form)
        #expect(text(rewritten(hi()) { [block($0)] }) == "hi")
    }
    // After the block, `it` is the script again.
    #expect(text(rewritten(hi()) { [Tell(target: Variable(name: "finder"), body: [Expression(value: hi())]), $0] }) == "hi")
}

/** A script object that is defined in a `tell` block is at the place of that block. */
@Test func `a script object in a tell block keeps the forms with me only`() throws {
    func handlerValues(inTell: Bool) throws -> [any Expr?] {
        let object = ScriptObject(handlers: [Handler(name: "h", body: [Return(value: hi()), Return(value: letterA())])])
        let line = SetStmt(target: Variable(name: "o"), value: object)
        let body: [any Stmt] = inTell ? [Tell(target: Variable(name: "finder"), body: [line])] : [line]
        _ = Strings().rewrite(Script(handlers: [Handler(name: "t", body: body)]))
        return try object.handlers[0].body.map { try #require($0 as? Return).value }
    }
    let inside = try handlerValues(inTell: true)
    #expect(inside[0] is Specifier)
    #expect(text(inside[1]) == "A")
    let outside = try handlerValues(inTell: false)
    #expect(text(outside[0]) == "hi")
    #expect(text(outside[1]) == "A")
}

/**
 In a script with the line `use scripting additions`, the compiler puts
 a `tell current application` block around five commands of Standard
 Additions (see `commandsToldToCurrentApplication`). The values given
 to such a command are read inside that block. Every other command has
 no block: `it` is the script in its values.
 */
@Test func `a command that a use line sends to the current application keeps the forms with me only`() throws {
    let uses = [Use(scriptingAdditions: true)]
    func told(_ value: any Expr) -> CommandCall {
        standardCommand("ASCII number", "sysocton", DirectArgument(value: value))
    }
    func shell(_ value: any Expr) -> CommandCall {
        standardCommand("do shell script", "sysoexec", DirectArgument(value: value))
    }
    func direct(_ call: any Expr?) throws -> any Expr? {
        let command = try #require(call as? CommandCall)
        return try #require(command.arguments[0] as? DirectArgument).value
    }

    let form = hi()
    #expect(try direct(rewritten(told(form), uses: uses)) === form)
    #expect(try text(direct(rewritten(told(letterA()), uses: uses))) == "A")
    // A chain in the value is read inside the block too.
    let chain = concatenate(StringLiteral(value: "x"), hi())
    #expect(try direct(rewritten(told(chain), uses: uses)) === chain)
    // So is the value of a command that is inside the value.
    let innerForm = hi()
    let outer = try direct(rewritten(told(told(innerForm)), uses: uses))
    #expect(try direct(outer) === innerForm)
    // Outside a command, `it` is the script.
    #expect(text(rewritten(hi(), uses: uses)) == "hi")
    let beside = try #require(rewritten(concatenate(hi(), told(StringLiteral(value: "a"))), uses: uses) as? Binary)
    #expect(text(beside.left) == "hi")
    // A script object is in the same script.
    let nested = hi()
    let object = ScriptObject(handlers: [Handler(name: "h", body: [Expression(value: told(nested))])])
    _ = Strings().rewrite(Script(uses: uses, objects: [object]))
    let call = try #require(object.handlers[0].body[0] as? Expression).value
    #expect(try direct(call) === nested)

    // The five commands, and no other one.
    for (name, code) in [("ASCII character", "sysontoc"), ("offset", "sysooffs"), ("random number", "sysorand"), ("round", "sysorond")] as [(String, String)] {
        let kept = hi()
        #expect(try direct(rewritten(standardCommand(name, code, DirectArgument(value: kept)), uses: uses)) === kept)
    }
    #expect(try text(direct(rewritten(shell(hi()), uses: uses))) == "hi")
    #expect(try text(direct(rewritten(shell(concatenate(StringLiteral(value: "x"), hi())), uses: uses))) == "xhi")
    #expect(try text(direct(rewritten(standardCommand("display dialog", "sysodlog", DirectArgument(value: hi())), uses: uses))) == "hi")

    // Another `use` line, or no `use` line: the compiler adds no block.
    for other in [[], [Use(name: "Foundation", framework: true)]] as [[Use]] {
        #expect(try text(direct(rewritten(told(hi()), uses: other))) == "hi")
    }
}

/** The application reads the test of a filter: nothing is folded there. */
@Test func `the test of a filter keeps no form`() throws {
    let (withIt, withMe) = (hi(), letterA())
    let test = Binary(op: .and, left: Binary(op: .equal, left: Variable(name: "a"), right: withIt), right: Binary(op: .equal, left: Variable(name: "b"), right: withMe))
    let filter = Whose(object: Specifier(kind: .every, object: Keyword(fallback: "file"), container: hi()), predicate: test)
    _ = rewritten(filter)
    #expect((test.left as? Binary)?.right === withIt)
    #expect((test.right as? Binary)?.right === withMe)
    // The object of the filter is read by the script.
    #expect(try text(#require(filter.object as? Specifier).container) == "hi")
}

/** `a reference to character id 65` is a reference to an object. Its contents are the text. */
@Test func `a reference to a text made from code points is not folded`() throws {
    let form = letterA()
    let reference = try #require(rewritten(Reference(value: form)) as? Reference)
    #expect(reference.value === form)
    // A value that is not such a text is rewritten as before.
    let other = try #require(rewritten(Reference(value: concatenate(StringLiteral(value: "a"), letterA()))) as? Reference)
    #expect(text(other.value) == "aA")
}

@Test func `the target of set and of copy is not folded`() {
    let (first, second) = (letterA(), hi())
    let set = SetStmt(target: first, value: letterA())
    let copy = Copy(source: hi(), target: second)
    _ = Strings().rewrite(Script(handlers: [Handler(name: "t", body: [set, copy])]))
    #expect(set.target === first)
    #expect(text(set.value) == "A")
    #expect(copy.target === second)
    #expect(text(copy.source) == "hi")
}

/**
 In a handler whose code may not run in the order printed, the code can
 run inside a `tell` block that is not printed around it. The form with
 `me` does not depend on the block.
 */
@Test func `code that may not run in order keeps the forms with me only`() {
    let (withIt, withMe) = (Return(value: hi()), Return(value: letterA()))
    let form = withIt.value
    let handler = Handler(name: "t", body: [withIt, withMe])
    handler.isUnstructured = true
    _ = Strings().rewrite(Script(handlers: [handler]))
    #expect(withIt.value === form)
    #expect(text(withMe.value) == "A")
}

/**
 With a value that is not known, the form is still text, or it stops
 with an error. So the pieces around it are joined:

 ```
 "a" & character id n & "b" & "c"      →  "a" & character id n & "bc"
 ```
 */
@Test func `a text made from an unknown code point is text`() {
    func chain(_ form: any Expr) -> any Expr {
        concatenate(StringLiteral(value: "a"), form, StringLiteral(value: "b"), StringLiteral(value: "c"))
    }
    let unknown = { textID("cha ", Variable(name: "n")) }
    #expect(shape(rewritten(chain(unknown()))) == #"(("a" & id) & "bc")"#)
    // Where `it` is not the script, it is not known to be text.
    #expect(shape(rewritten(chain(unknown())) { [Tell(target: Variable(name: "finder"), body: [$0])] }) == #"((("a" & id) & "b") & "c")"#)
    #expect(shape(rewritten(chain(textID("cha ", Variable(name: "n"), of: Me()))) { [Tell(target: Variable(name: "finder"), body: [$0])] }) == #"(("a" & id) & "bc")"#)
    // A variable that is set to such a form holds text.
    let last = Return(value: chain(Variable(name: "s")))
    _ = Strings().rewrite(Script(handlers: [Handler(name: "t", body: [SetStmt(target: Variable(name: "s"), value: unknown()), last])]))
    #expect(shape(last.value) == #"(("a" & s) & "bc")"#)
}
