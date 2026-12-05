import AST
@testable import Decompilation
import Extensions
import FAS
import Model
import Terminology
import Testing

/**
 The source of a handler `f(x, y)` with these literals and this code.
 The handler is read with `strict`: a finding of the stack check is an
 error.
 */
private func source(_ literals: [Value], _ opcodes: [UInt8]) throws -> String {
    let vector = Vector(type: 16, hasType: true, children: [
        .null, bytes("f"), .null, .vector(Vector(children: [.null, .null, .vector(Vector(children: [bytes("x"), bytes("y")]))])), .null,
        .vector(Vector(children: [bytes("x"), bytes("y")])),
        .vector(Vector(children: literals)), .bytes(opcodes),
    ])
    let function = try #require(Function(offset: 2, vector: vector))
    let terms = try Registry.default()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(strict: true, terms: terms))
    let text = try format(Script(handlers: [decompiler.function(function, [])]), terms: terms)
    return text.split(separator: "\n").dropFirst().dropLast().map { $0.drop { $0 == " " } }.joined(separator: "\n")
}

/** The literal for the object that the test of a filter is about: a block of class 19. */
private var tested: Value {
    .vector(Vector(type: 19, hasType: true))
}

/**
 For several parts of one object, the compiler works the object out
 once. Each item is made from a copy of it (`Dup`), and `Pop` removes
 the object before the count of the list:

 ```
 {length, it} of x
   PushVariable x                                     x
   Dup, PushLiteral 'leng', MakeObjectAlias, GCSwap   length of x, x
   Dup, GCSwap                                        length of x, x, x
   Pop, Push2, MakeVector
 ```

 The word `it` is the copy itself. A part of a part has the copy at
 the end of its containers.
 */
@Test func `an item of a list of parts is the object or a part of a part`() throws {
    #expect(try source([code("leng")], [0xa0, 0x5b, 0xe0, 0x2c, 0x5c, 0x5b, 0x5c, 0x5a, 0x6c, 0x76, 0x45, 0x0f, 0x0f]) == "return {length, it} of x")
    #expect(try source([], [0xa0, 0x5b, 0x5c, 0x5a, 0x6b, 0x76, 0x45, 0x0f, 0x0f]) == "return {it} of x")
    // Dup, PushLiteral 'cwor', Push1, MakeObjectAlias index, PushLiteral 'pnam', MakeObjectAlias property, GCSwap.
    let deep: [UInt8] = [0xa0, 0x5b, 0xe0, 0x2c, 0x5c, 0x5b, 0xe1, 0x6b, 0x2f, 0xe2, 0x2c, 0x5c, 0x5a, 0x6c, 0x76, 0x45, 0x0f, 0x0f]
    #expect(try source([code("leng"), code("cwor"), code("pnam")], deep) == "return {length, name of word 1} of x")
    // The object is `word 1 of x`, and each item is that object: they are not two parts of `x`.
    #expect(try source([code("cwor")], [0xa0, 0xe0, 0x6b, 0x2f, 0x5b, 0x5c, 0x5b, 0x5c, 0x5a, 0x6c, 0x76, 0x45, 0x0f, 0x0f]) == "return {it, it} of word 1 of x")
}

/**
 Two references written one by one have no object in common, and a
 `Pop` that removes another value tells nothing about the list after
 it.
 */
@Test func `values with no object in common are a plain list`() throws {
    #expect(try source([code("leng")], [0xa0, 0xe0, 0x2c, 0x45, 0xa0, 0x6c, 0x76, 0x0f, 0x0f]) == "return {length of x, x}")
    // PushVariable x, Dup, PushLiteral 'leng', MakeObjectAlias, GCSwap, Pop: `x` is removed. Then
    // PushVariable y, PushVariable y, Pop removes a `y`: the list is not parts of `x`, and not parts of `y`.
    let other: [UInt8] = [0xa0, 0x5b, 0xe0, 0x2c, 0x5c, 0x5a, 0xa1, 0xa1, 0x5a, 0x6c, 0x76, 0x0f, 0x0f]
    #expect(try source([code("leng")], other) == "return {length of x, y}")
}

/**
 A record has the same form, with a label before each copy:

 ```
 {a:length, b:it} of x
   PushVariable x
   PushLiteral "a", GCSwap, Dup, PushLiteral 'leng', MakeObjectAlias, GCSwap
   PushLiteral "b", GCSwap, Dup, GCSwap
   Pop, PushLiteral 4, MakeRecord
 ```
 */
@Test func `the values of a record are parts of one object`() throws {
    let literals = [bytes("a"), code("leng"), bytes("b"), Value.integer(4)]
    let opcodes: [UInt8] = [0xa0, 0xe0, 0x5c, 0x5b, 0xe1, 0x2c, 0x5c, 0xe2, 0x5c, 0x5b, 0x5c, 0x5a, 0xe3, 0x0e, 0x45, 0x0f, 0x0f]
    #expect(try source(literals, opcodes) == "return {a:length, b:it} of x")
}

/**
 An item can be a record, a range or a filter. Each one is made from
 the copy of the object, and none of them names it:

 ```
 {length, {a:it}, text 1 thru it, word 1 whose length > 2} of x
 ```

 The second end of the range is a copy of the container of the range,
 which is the copy of `x`: it is `it` there too.
 */
@Test func `a record, a range and a filter are items of a list of parts`() throws {
    let literals = [code("leng"), bytes("a"), code("ctxt"), code("cwor"), tested, Value.integer(4)]
    let opcodes: [UInt8] = [
        0xa0, 0x5b, 0xe0, 0x2c, 0x5c,
        0x5b, 0xe1, 0x5c, 0x5b, 0x5c, 0x5a, 0x6c, 0x0e, 0x5c,
        0x5b, 0x5b, 0xe2, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0x32, 0x5c,
        0x5b, 0xe3, 0x6b, 0x2f, 0xe4, 0x5b, 0xe0, 0x2c, 0x5c, 0x5a, 0x6c, 0x3a, 0x31, 0x5c,
        0x5a, 0xe5, 0x76, 0x45, 0x0f, 0x0f,
    ]
    #expect(try source(literals, opcodes) == "return {length, {a:it}, text 1 thru it, word 1 whose length > 2} of x")
}

/**
 A call can be an item. The copy of the object is what a command
 gets, and it is the target of a handler:

 ```
 {count, length} of x         Dup, Push0, MessageSend «count», GCSwap
 {f(it, y), length} of x      Dup, PushIt, PushVariable y, Push2, PositionalMessageSend "f", GCSwap
 ```

 In the second line the `it` in the parentheses is the target of the
 `tell` block (`PushIt`), and the copy is the owner of the handler.
 */
@Test func `a call is an item of a list of parts`() throws {
    let count: [UInt8] = [0xa0, 0x5b, 0x6a, 0x0c, 0x00, 0x00, 0x5c, 0x5b, 0xe1, 0x2c, 0x5c, 0x5a, 0x6c, 0x76, 0x45, 0x0f, 0x0f]
    #expect(try source([eventIdentifier("core", "cnte"), code("leng")], count) == "return {(count it), length} of x")
    // A command with no direct parameter has no place for `it`: `current date`.
    #expect(try source([eventIdentifier("misc", "curd"), code("leng")], count) == "return {(current date), length} of x")
    let handler: [UInt8] = [0xa0, 0x5b, 0x2a, 0xa1, 0x6c, 0x2b, 0x00, 0x00, 0x5c, 0x5b, 0xe1, 0x2c, 0x5c, 0x5a, 0x6c, 0x76, 0x45, 0x0f, 0x0f]
    #expect(try source([bytes("f"), code("leng")], handler) == "return {it's f(it, y), length} of x")
    // A handler with labels: Dup, PushLiteral 'to  ', PushVariable y, Push2, MessageSend "g", GCSwap.
    let labeled: [UInt8] = [0xa0, 0x5b, 0xe0, 0xa1, 0x6c, 0x0c, 0x00, 0x01, 0x5c, 0x5b, 0xe2, 0x2c, 0x5c, 0x5a, 0x6c, 0x76, 0x45, 0x0f, 0x0f]
    #expect(try source([code("to  "), bytes("g"), code("leng")], labeled) == "return {(g of it to y), length} of x")
}

/**
 The object can be the target of a `tell` block. The source names it,
 because the list alone is other code. A call keeps no value for such
 a target, so a command in the list has no `it`:

 ```
 tell y
     {count, length, {it}} of it      PushIt, Dup, Push0, MessageSend «count», GCSwap, …
     {count, length, {it}}            PushIt, Push0, MessageSend «count», PushIt, …
 end tell
 ```
 */
@Test func `a list of parts of the target of a tell block names it`() throws {
    let opcodes: [UInt8] = [
        0xa1, 0x12, 0x00, 0x19, 0x2a,
        0x5b, 0x6a, 0x0c, 0x00, 0x00, 0x5c,
        0x5b, 0xe1, 0x2c, 0x5c,
        0x5b, 0x5b, 0x5c, 0x5a, 0x6b, 0x76, 0x5c,
        0x5a, 0x6d, 0x76, 0x45, 0x0f, 0x55, 0x0f,
    ]
    let printed = try source([eventIdentifier("core", "cnte"), code("leng")], opcodes)
    #expect(printed == "tell y\nreturn {(count), length, {it}} of it\nend tell")
}

/**
 A list of parts can be an end of a range. Its object is then the
 copy of the container that the range made for this end:

 ```
 text 1 thru {length} of x
   PushVariable x, Dup, PushLiteral 'ctxt', GCSwap
   Dup, Pop, Push1                                              the first end
   GCSwap
   Dup, PushLiteral 'leng', MakeObjectAlias, GCSwap, Pop        the list, of the copy
   Push1, MakeVector
   MakeObjectAlias                                              range
 ```
 */
@Test func `a list of parts is an end of a range`() throws {
    let opcodes: [UInt8] = [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0x5b, 0xe1, 0x2c, 0x5c, 0x5a, 0x6b, 0x76, 0x32, 0x45, 0x0f, 0x0f]
    #expect(try source([code("ctxt"), code("leng")], opcodes) == "return text 1 thru {length} of x")
}

/**
 A side of the test of a filter can be a list or a record. Its items
 are made from copies of the tested object, and a global of the
 language is written with no `Pop` for its copy, as when it is the
 side itself (see `State.pushGlobal`):

 ```
 every item of x whose name is in {tab, {a:pi}}
 ```

 The compiler stores `is in` as `contains`, with the two sides in the
 other order.
 */
@Test func `a global of the language is in a list that is a side of a test`() throws {
    let literals = [code("cobj"), tested, code("tab "), bytes("a"), code("pi  "), code("pnam")]
    let opcodes: [UInt8] = [
        0xa0, 0xe0, 0x2d, 0xe1, 0x5b,
        0x5b, 0xc2, 0x5c,
        0x5b, 0xe3, 0x5c, 0x5b, 0xc4, 0x5c, 0x5a, 0x6c, 0x0e, 0x5c,
        0x5a, 0x6c, 0x76, 0x5c,
        0xe5, 0x2c, 0x40, 0x31, 0x45, 0x0f, 0x0f,
    ]
    #expect(try source(literals, opcodes) == "return every item of x whose {tab, {a:pi}} contains name")
}
