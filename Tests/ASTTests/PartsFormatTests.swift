@testable import AST
import Extensions
import Terminology
import Testing

private func word(_ index: Int64, of container: any Expr) -> Specifier {
    Specifier(kind: .index, object: Keyword(code: .four("cwor")), container: container, from: NumberLiteral(integer: index))
}

private func property(_ code: Code4, of container: any Expr) -> Specifier {
    Specifier(kind: .property, object: Keyword(code: .four(code)), container: container)
}

private func parts(_ items: [any Expr], of container: any Expr) -> Specifier {
    Specifier(kind: .property, object: List(elements: items), container: container)
}

/**
 The items of a list of parts of one object are made from that
 object, which is the same object in each item. The source names it
 once, after the list:

 ```
 {length, it, name of word 1} of x
 ```

 So the object itself is `it`, and a part of it has no ` of x`.
 Another object that is written the same way is named.
 */
@Test func `the items of a list of parts do not name the object`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    #expect(f.expr(parts([property("leng", of: x), x, property("pnam", of: word(1, of: x))], of: x)) == "{length, it, name of word 1} of x")
    #expect(f.expr(parts([x, property("leng", of: Variable(name: "x"))], of: x)) == "{it, length of x} of x")
    // The words that name a place in the object need it: `beginning` alone is not a reference.
    let place = Specifier(kind: .beginning, container: x)
    let before = Specifier(kind: .before, object: Keyword(code: .four("cwor")), container: x)
    #expect(f.expr(parts([place, before], of: x)) == "{beginning of it, word before it} of x")
    // A range has its ends in the object, and the end that is the object is `it`.
    let range = Specifier(kind: .range, object: Keyword(code: .four("ctxt")), container: x, from: NumberLiteral(integer: 1), to: x)
    #expect(f.expr(parts([range, property("leng", of: x)], of: x)) == "{text 1 thru it, length} of x")
    // A list of parts can be an end of a range. Its object is the container of the range.
    let end = Specifier(kind: .range, object: Keyword(code: .four("ctxt")), container: x, from: NumberLiteral(integer: 1), to: parts([property("leng", of: x), x], of: x))
    #expect(f.expr(end) == "text 1 thru {length, it} of x")
}

/** A record of parts is written the same way, and so is a list or a record in the list. */
@Test func `the values of a record of parts do not name the object`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    func record(_ fields: [(String, any Expr)], of container: any Expr) -> Specifier {
        let fields = fields.map { RecordField(label: Variable(name: Name($0.0)), value: $0.1) }
        return Specifier(kind: .property, object: Record(fields: fields), container: container)
    }
    #expect(f.expr(record([("a", property("leng", of: x)), ("b", x)], of: x)) == "{a:length, b:it} of x")
    let inner = record([("a", x)], of: x)
    #expect(f.expr(parts([property("leng", of: x), inner, parts([x], of: x)], of: x)) == "{length, {a:it}, {it}} of x")
}

/**
 The target of a `tell` block is named after the list. Without
 `of it`, the compiler reads each item by itself, and the object is
 not worked out once:

 ```
 {length, it} of it      PushIt, Dup, …
 {length, it}            PushIt, …, PushIt
 ```

 The tested object of a filter is not named: a list that is a side
 of the test has its items in that object already.
 */
@Test func `a list of parts of the target has of it`() throws {
    let f = try contractFormatter()
    let target = It()
    #expect(f.expr(parts([property("leng", of: target), target], of: target)) == "{length, it} of it")
    // A list in the list has the same object: it is named once.
    #expect(f.expr(parts([property("leng", of: target), parts([target], of: target)], of: target)) == "{length, {it}} of it")
    let tested = It(isTested: true)
    #expect(f.expr(parts([property("leng", of: tested), tested], of: tested)) == "{length, it}")
}

/**
 A call in the list gets the object. A command has it in the place of
 its direct parameter, and a handler has it as its owner. The owner
 is `it` also when the object is `me`: `my f(1)` does not compile as
 an item.

 ```
 {(count it), it's f(1)} of x
 {it's f(1), it} of me
 ```
 */
@Test func `a call in a list of parts gets the object as it`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    let count = try CommandCall(code: EventCode(parsing: "corecnte"), name: "count", arguments: [DirectArgument(value: x)])
    let call = HandlerCall(name: "f", target: x, arguments: [NumberLiteral(integer: 1)])
    #expect(f.expr(parts([count, call], of: x)) == "{(count it), it's f(1)} of x")
    let me = Me()
    #expect(f.expr(parts([HandlerCall(name: "f", target: me, arguments: [NumberLiteral(integer: 1)]), me], of: me)) == "{it's f(1), it} of me")
    // Outside such a list, the handler of the script is `my f(1)`.
    #expect(f.expr(HandlerCall(name: "f", target: Me(), arguments: [NumberLiteral(integer: 1)])) == "my f(1)")
}
