import AST
import Extensions
@testable import Passes
import Testing

/** A keyword with this code and nothing more: as a value, it is the class `«class spac»`. */
private func word(_ code: String) -> Keyword {
    Keyword(code: KeywordCode(bytes: Array(code.utf8)))
}

/** A constant as the code reads it: the global `space` (`PushGlobal`). */
private func constant(_ code: String) -> Keyword {
    let keyword = word(code)
    keyword.isGlobal = true
    return keyword
}

/** `{1}`: a value that is not text. */
private func list() -> List {
    List(elements: [NumberLiteral(integer: 1)])
}

/** `first & "c" & "d"`. */
private func chain(_ first: any Expr) -> any Expr {
    concatenate(first, StringLiteral(value: "c"), StringLiteral(value: "d"))
}

/** True when the pass joined "c" and "d": it took the first piece of the chain for text. */
private func isJoined(_ expression: any Expr?) -> Bool {
    ((expression as? Binary)?.right as? StringLiteral)?.value == "cd"
}

/**
 True when the pass takes the constant `space` for text in the handler
 `t` of a script.

 - `rest`: gives the script, from that handler.
 */
private func spaceIsText(in rest: (Handler) -> Script = { Script(handlers: [$0]) }) -> Bool {
    let last = Return(value: chain(constant("spac")))
    _ = Strings().rewrite(rest(Handler(name: "t", body: [last])))
    return isJoined(last.value)
}

/** A script with the handler `t`, and another handler that holds these statements. */
private func other(_ statements: any Stmt...) -> (Handler) -> Script {
    { Script(handlers: [$0, Handler(name: "other", body: statements)]) }
}

@Test func `a constant that no code changes is text`() {
    for code in ["spac", "tab ", "lnfd", "ret ", "quot"] {
        let last = Return(value: chain(constant(code)))
        _ = Strings().rewrite(Script(handlers: [Handler(name: "t", body: [last])]))
        #expect(isJoined(last.value), "\(code)")
    }
    #expect(spaceIsText())
}

/** `«class spac» & "c" & "d"` is a list of three items. */
@Test func `a class with the code of a constant is not text`() {
    for code in ["spac", "tab ", "lnfd", "ret ", "quot"] {
        let last = Return(value: chain(word(code)))
        _ = Strings().rewrite(Script(handlers: [Handler(name: "t", body: [last])]))
        #expect(!isJoined(last.value), "\(code)")
        #expect(StringEnvironment().fact(of: word(code)) == nil, "\(code)")
    }
}

/**
 What AppleScript does after each of these lines was checked with
 `osascript`: `space & "c" & "d"` is then `{1, "c", "d"}`. The line can
 be in any handler.
 */
@Test func `a constant that a line gives a value to is not text`() {
    let ofAppleScript = Specifier(kind: .property, object: word("spac"), container: constant("ascr"))
    let ofMe = Specifier(kind: .property, object: word("spac"), container: Me())
    let tests: [(name: String, line: any Stmt)] = [
        ("set", SetStmt(target: constant("spac"), value: list())),
        ("copy", Copy(source: list(), target: constant("spac"))),
        ("list of names", SetStmt(target: List(elements: [Variable(name: "x"), constant("spac")]), value: list())),
        ("record of names", SetStmt(target: Record(fields: [RecordField(label: Variable(name: "a"), value: constant("spac"))]), value: list())),
        ("of AppleScript", SetStmt(target: ofAppleScript, value: list())),
        ("of me", SetStmt(target: ofMe, value: list())),
        ("in a block", If(condition: Variable(name: "x"), then: [Tell(target: constant("ascr"), body: [SetStmt(target: constant("spac"), value: list())])])),
    ]
    for test in tests {
        #expect(!spaceIsText(in: other(test.line)), "\(test.name): in another handler")
        #expect(!spaceIsText { Script(handlers: [Handler(name: "first", body: [test.line]), $0]) }, "\(test.name): in a handler before")
        let object = ScriptObject(name: "s", handlers: [Handler(name: "h", body: [test.line])])
        #expect(!spaceIsText { Script(objects: [object], handlers: [$0]) }, "\(test.name): in a script object")
        let made = ScriptObject(name: "s", handlers: [Handler(name: "h", body: [test.line])])
        #expect(!spaceIsText(in: other(Expression(value: made))), "\(test.name): in a script object made in a handler")
    }

    // In the same handler, before the chain and after it.
    for line in tests.map(\.line) {
        let last = Return(value: chain(constant("spac")))
        let first = SetStmt(target: Variable(name: "a"), value: chain(constant("spac")))
        _ = Strings().rewrite(Script(handlers: [Handler(name: "t", body: [first, line, last])]))
        #expect(!isJoined(first.value))
        #expect(!isJoined(last.value))
    }
}

/**
 A reference can be kept and set later (`a reference to space of
 AppleScript`), so the property of an object is enough: it does not
 need to be the target of a `set`.
 */
@Test func `a constant that is the property of an object is not text`() {
    let read = Specifier(kind: .property, object: word("spac"), container: Variable(name: "x"))
    #expect(!spaceIsText(in: other(Return(value: Reference(value: read)))))
    #expect(!spaceIsText(in: other(Return(value: read))))
    // The same property, in the form with two sides.
    #expect(!spaceIsText(in: other(Return(value: Binary(op: .of, left: word("spac"), right: Variable(name: "x"))))))
    // In the value of a property.
    #expect(!spaceIsText { Script(properties: [Property(name: "p", value: Reference(value: read))], handlers: [$0]) })
}

/** `property space : {1}` at the top level is the global that the code reads. */
@Test func `a constant that names a property is not text`() {
    #expect(!spaceIsText { Script(properties: [Property(keyword: word("spac"), value: list())], handlers: [$0]) })
    // A property of a script object does not change the constant. The pass keeps one rule for both.
    let object = ScriptObject(name: "s", properties: [Property(keyword: word("spac"), value: list())])
    #expect(!spaceIsText { Script(objects: [object], handlers: [$0]) })
    let made = ScriptObject(name: "s", properties: [Property(keyword: word("spac"), value: list())])
    #expect(!spaceIsText(in: other(Expression(value: made))))
    // A property with another name changes nothing.
    #expect(spaceIsText { Script(properties: [Property(name: "space", value: list()), Property(keyword: word("pnam"), value: list())], handlers: [$0]) })
}

/** Each constant is proven alone. */
@Test func `a constant stays text when the file changes another one`() {
    let last = Return(value: chain(constant("tab ")))
    let kept = SetStmt(target: Variable(name: "a"), value: chain(constant("spac")))
    let line = SetStmt(target: constant("spac"), value: list())
    _ = Strings().rewrite(Script(handlers: [Handler(name: "t", body: [kept, line, last])]))
    #expect(isJoined(last.value))
    #expect(!isJoined(kept.value))
}

/**
 `on f(space)` and `repeat with space in x` make a variable. The code
 reads it as a variable, and the global keeps its value: the compiler
 and `osascript` were asked.
 */
@Test func `a variable with the name of a constant does not change the constant`() {
    let variable = Variable(code: "spac")
    let unknown = Return(value: chain(Variable(code: "spac")))
    let named = Handler(name: "f", parameters: [Parameter(name: variable.name)], body: [
        SetStmt(target: variable, value: list()),
        unknown,
    ])
    #expect(spaceIsText { Script(handlers: [$0, named]) })
    // The variable is not the constant: nothing says that it holds text.
    #expect(!isJoined(unknown.value))
}

/** A script object made in a handler has the constants of the file. */
@Test func `a script object reads the constants of the file`() throws {
    func inner(_ lines: any Stmt...) throws -> Bool {
        let last = Return(value: chain(constant("spac")))
        let object = ScriptObject(name: "s", handlers: [Handler(name: "h", body: [last])])
        _ = Strings().rewrite(Script(handlers: [Handler(name: "t", body: lines + [Expression(value: object)])]))
        return isJoined(last.value)
    }
    #expect(try inner())
    #expect(try !inner(SetStmt(target: constant("spac"), value: list())))
}
