@testable import AST
import Extensions
import Terminology
import Testing

private var x: Variable {
    Variable(name: "x")
}

private var y: Variable {
    Variable(name: "y")
}

private func property(_ code: Code4) -> Specifier {
    Specifier(kind: .property, object: Keyword(code: .four(code)), container: x)
}

private func item(_ code: Code4) -> Specifier {
    Specifier(kind: .index, object: Keyword(code: .four(code)), container: x, from: NumberLiteral(integer: 1))
}

private func formatter(for application: String) throws -> SourceFormatter {
    try SourceFormatter(terms: Registry.default().scoped(to: application))
}

/**
 The lexer of the compiler keeps the longest word that it knows, also
 after a keyword. `return key` is an enumerator of the language, so
 `return key of x` is not the property `key` of x. The compiler says
 "Can’t get return key of x. Access not allowed.", and for
 `return key kind of x` it says "Expected end of line but found
 property." The property keeps its code after `return`, and it has its
 word in every other place.
 */
@Test func `a term that the compiler reads with the keyword before it keeps its code`() throws {
    let plain = try contractFormatter()
    #expect(plain.stmt(Return(value: property("kMsg"), explicit: true), 0) == "return «class kMsg» of x")
    #expect(plain.stmt(Return(value: property("kknd"), explicit: true), 0) == "return «class kknd» of x")
    #expect(plain.stmt(SetStmt(target: y, value: property("kMsg")), 0) == "set y to key of x")
    #expect(plain.stmt(Return(value: List(elements: [property("kMsg")]), explicit: true), 0) == "return {key of x}")
    #expect(plain.stmt(Return(value: property("pnam"), explicit: true), 0) == "return name of x")
    // The second print changes every such word of the statement: both forms are the same code.
    let both = Return(value: Binary(op: .concatenate, left: property("kMsg"), right: property("kMsg")), explicit: true)
    #expect(plain.stmt(both, 0) == "return «class kMsg» of x & «class kMsg» of x")
}

/**
 `key` and `key kind` name a variable, as every property of the
 language does. After `return`, the compiler reads the word with the
 keyword: `return key` is the enumerator, and `return key kind` is
 refused. `delete key` is an enumerator too. The variable keeps its
 code there, and it has its word in every other place.
 */
@Test func `a variable named key keeps its code after return and delete`() throws {
    let plain = try contractFormatter()
    let key = Variable(code: "kMsg")
    let kind = Variable(code: "kknd")
    #expect(plain.stmt(SetStmt(target: key, value: Binary(op: .concatenate, left: key, right: kind)), 0) == "set key to key & key kind")
    #expect(plain.stmt(Return(value: List(elements: [key, kind]), explicit: true), 0) == "return {key, key kind}")
    #expect(plain.stmt(Return(value: key, explicit: true), 0) == "return «property kMsg»")
    #expect(plain.stmt(Return(value: kind, explicit: true), 0) == "return «property kknd»")
    #expect(plain.stmt(Return(value: Binary(op: .concatenate, left: key, right: x), explicit: true), 0) == "return «property kMsg» & x")
    let delete = CommandCall(code: "coredelo", name: "delete", arguments: [DirectArgument(value: key)])
    #expect(plain.stmt(Expression(value: delete), 0) == "delete «property kMsg»")
    // A variable named by another word is read alone after `return`.
    #expect(plain.stmt(Return(value: Variable(code: "pnam"), explicit: true), 0) == "return name")
}

/**
 A name of the user is read the same way. `to nearest` is an
 enumerator of Standard Additions, for `round`. The compiler refuses
 `set y to nearest`: "A application constant or consideration can’t go
 after this identifier." It refuses `copy x to nearest` too. With
 bars, the name is a name again.
 */
@Test func `a name that the compiler reads with the keyword before it gets bars`() throws {
    let plain = try contractFormatter()
    let nearest = Variable(name: "nearest")
    #expect(plain.stmt(SetStmt(target: y, value: nearest), 0) == "set y to |nearest|")
    #expect(plain.stmt(Copy(source: x, target: nearest), 0) == "copy x to |nearest|")
    #expect(plain.stmt(SetStmt(target: nearest, value: nearest), 0) == "set |nearest| to |nearest|")
    // In another place the name is read alone.
    #expect(plain.stmt(Return(value: nearest, explicit: true), 0) == "return nearest")
    #expect(plain.stmt(SetStmt(target: nearest, value: y), 0) == "set nearest to y")
}

/**
 The words of an application are read the same way inside its `tell`
 block. `not arranged` is an enumerator of Finder, so a variable named
 `arranged` gets bars after `not` there. `to recipient` is a class of
 Mail, and `message id` a property: the class before `id` keeps its
 code for the same reason.

 Only a whole word counts. `new window target` is a property of
 Finder, but `new window` alone is no word: `make new window` stays.
 */
@Test func `a word of an application is read with the word before it too`() throws {
    let finder = try formatter(for: "Finder")
    let arranged = Variable(name: "arranged")
    #expect(finder.stmt(Return(value: Unary(op: .not, value: arranged), explicit: true), 0) == "return not |arranged|")
    #expect(finder.stmt(Return(value: arranged, explicit: true), 0) == "return arranged")
    let block = If(condition: Unary(op: .not, value: arranged), then: [SetStmt(target: y, value: arranged)])
    #expect(finder.stmt(block, 0) == "if not |arranged| then\n    set y to |arranged|\nend if")
    // Outside the block, the two words are two words.
    #expect(try contractFormatter().stmt(Return(value: Unary(op: .not, value: arranged), explicit: true), 0) == "return not arranged")

    let mail = try formatter(for: "Mail")
    #expect(mail.stmt(SetStmt(target: y, value: item("rcpt")), 0) == "set y to «class rcpt» 1 of x")
    #expect(mail.stmt(Return(value: item("rcpt"), explicit: true), 0) == "return recipient 1 of x")
    #expect(finder.stmt(Return(value: item("cwin"), explicit: true), 0) == "return window 1 of x")
}

/**
 The words that the compiler reads as one word, from the words of a
 line. `count` words of the list are in front of the word that is
 asked.
 */
@Test func `the registry says when words make a longer word`() throws {
    let plain = try Registry.default()
    #expect(plain.readsLonger(["return", "key"], than: 1) && plain.readsLonger(["return", "key", "kind"], than: 1))
    #expect(plain.readsLonger(["to", "nearest"], than: 1) && !plain.readsLonger(["to", "nearest"], than: 2))
    #expect(!plain.readsLonger(["return", "name"], than: 1) && !plain.readsLonger(["return"], than: 1))
    // A word of three parts, with two of them in front.
    #expect(plain.readsLonger(["out", "of", "bounds"], than: 2) == plain.readsLonger(["out", "of", "bounds"], than: 1))
    let finder = plain.scoped(to: "Finder")
    #expect(finder.readsLonger(["not", "arranged"], than: 1) && !plain.readsLonger(["not", "arranged"], than: 1))
    // `new window target` is a word, `new window` is not.
    #expect(!finder.readsLonger(["new", "window"], than: 1) && finder.readsLonger(["new", "window", "target"], than: 1))
}

/**
 A line that is no statement is read the same way. `on styles` and
 `script code` are properties of the language. For `on styles()` the
 compiler says "A “(” can’t go after this property.", and it reads
 `script code` as an expression. So the name gets bars in the first
 line, and in the `end` line of the handler.
 */
@Test func `a name in the first line of a handler or of a script object gets bars`() throws {
    let plain = try contractFormatter()
    let call = Expression(value: HandlerCall(name: "styles"))
    #expect(plain.handler(Handler(name: "styles", body: [call]), 0) == "on |styles|()\n    styles()\nend |styles|")
    #expect(plain.handler(Handler(name: "shapes"), 0) == "on shapes()\nend shapes")
    #expect(plain.scriptObject(ScriptObject(name: "code"), 0) == "script |code|\nend script")
    #expect(plain.scriptObject(ScriptObject(name: "codes"), 0) == "script codes\nend script")
    // `to nearest` is an enumerator of Standard Additions.
    let nearest = Handler(name: "nearest")
    #expect(plain.handler(nearest, 0) == "on nearest()\nend nearest")
    nearest.startsWithTo = true
    #expect(plain.handler(nearest, 0) == "to |nearest|()\nend |nearest|")
    // A property of the script, and a `global` line.
    let property = Property(name: "styles", value: Unary(op: .not, value: Variable(name: "arranged")))
    #expect(plain.member(.property(property), 0)?.text == "property styles : not arranged")
    #expect(try formatter(for: "Finder").member(.property(property), 0)?.text == "property styles : not |arranged|")
}

/**
 The word of a command is read the same way. `key code` is a command
 of System Events, and `return key` is an enumerator of the language:
 for `return key code 36` the compiler says "Expected end of line but
 found identifier." A command has no other word, so its call is in
 parentheses, which change nothing in the code.
 */
@Test func `a call to a command that the compiler reads with the keyword before it has parentheses`() throws {
    let events = try formatter(for: "System Events")
    let call = try CommandCall(code: EventCode(parsing: "prcskcod"), arguments: [DirectArgument(value: NumberLiteral(integer: 36))])
    #expect(events.stmt(Return(value: call, explicit: true), 0) == "return (key code 36)")
    #expect(events.stmt(Return(value: Binary(op: .concatenate, left: call, right: call), explicit: true), 0) == "return (key code 36) & (key code 36)")
    // In another place the word is read alone.
    #expect(events.stmt(Expression(value: call), 0) == "key code 36")
    #expect(events.stmt(SetStmt(target: y, value: call), 0) == "set y to key code 36")
    // Another command after `return` stays as it is.
    let keystroke = try CommandCall(code: EventCode(parsing: "prcskprs"), arguments: [DirectArgument(value: StringLiteral(value: "a"))])
    #expect(events.stmt(Return(value: keystroke, explicit: true), 0) == "return keystroke \"a\"")
    // After `'s`, the call has its own parentheses, and the word follows a sign.
    let asked = try CommandCall(code: EventCode(parsing: "prcskcod"), target: x, arguments: [DirectArgument(value: NumberLiteral(integer: 36))])
    #expect(events.stmt(Return(value: asked, explicit: true), 0) == "return x's (key code 36)")
}
