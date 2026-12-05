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
 The compiler keeps a copy of the container for each end of a range.
 A number does not use its copy, so `Pop` removes it. For a global of
 the language the compiler writes no `Pop`, as for a part of the
 container, and then it writes the global:

 ```
 text 1 thru 3 of x        …, GCSwap, Pop, Push3, MakeObjectAlias
 text 1 thru tab of x      …, GCSwap, PushGlobal 'tab ', MakeObjectAlias
 ```

 The instructions leave one value more than they take. It is the code
 of the compiler, so it is no finding, and the word is printed alone:
 `osacompile` gives the same code for it. The bytes of each line are
 those of `osacompile`.
 */
@Test func `a global of the language as an end of a range takes the copy of the container`() throws {
    let literals = [code("ctxt"), code("tab ")]
    // PushVariable x, Dup, PushLiteral 'ctxt', GCSwap, Dup, Pop, Push1, GCSwap, PushGlobal 'tab ', MakeObjectAlias range.
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0xc1, 0x32, 0x45, 0x0f, 0x0f]) == "return text 1 thru tab of x")
    // The first end: Dup, PushGlobal 'tab ', GCSwap, Pop, Push3.
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0xc1, 0x5c, 0x5a, 0x6d, 0x32, 0x45, 0x0f, 0x0f]) == "return text tab thru 3 of x")
    // The two ends: two values more.
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0xc1, 0x5c, 0xc1, 0x32, 0x45, 0x0f, 0x0f]) == "return text tab thru tab of x")
    // In `set`, the range is read the same way.
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0xc1, 0x32, 0x45, 0xb1, 0x0f]) == "set y to text 1 thru tab of x")
}

/**
 The word `return` has its `Pop` in an end of a range, like a
 variable. Its raw form has none, like the other globals. So the raw
 form is printed for the code with no `Pop`.
 */
@Test func `the global return as an end of a range keeps its code when the copy stays`() throws {
    let literals = [code("ctxt"), code("ret ")]
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0xc1, 0x32, 0x45, 0x0f, 0x0f]) == "return text 1 thru «property ret » of x")
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0x5a, 0xc1, 0x32, 0x45, 0x0f, 0x0f]) == "return text 1 thru (return) of x")
}

/**
 A global of the script has its `Pop`: its literal is a name. Without
 the `Pop`, the code is not the one of a compiler, and one value stays
 on the stack: the check refuses it.
 */
@Test func `a global of the script as an end of a range has its Pop`() throws {
    let literals = [code("ctxt"), bytes("g")]
    // The handler has a `global` line for the name.
    let lines = try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0x5a, 0xc1, 0x32, 0x45, 0x0f, 0x0f])
    #expect(lines == "global g\nreturn text 1 thru g of x")
    #expect(throws: (any Error).self) {
        try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0xc1, 0x32, 0x45, 0x0f, 0x0f])
    }
}

/**
 Each side of a comparison in the test of a filter gets a copy of the
 tested object, in the same way as an end of a range. A global of the
 language takes the copy there too:

 ```
 every item of x whose name = tab     …, GCSwap, PushGlobal 'tab ', MakeComp, MakeObjectAlias
 every item of x whose tab = pi       …, Dup, PushGlobal 'tab ', GCSwap, PushGlobal 'pi  ', MakeComp, …
 ```
 */
@Test func `a global of the language as a side of a test takes the copy of the tested object`() throws {
    // PushVariable x, PushLiteral 'cobj', MakeObjectAlias every, PushLiteral it, Dup, PushLiteral 'pnam',
    // MakeObjectAlias property, GCSwap, PushGlobal 'tab ', MakeComp, MakeObjectAlias whose.
    let named = [code("cobj"), tested, code("pnam"), code("tab ")]
    #expect(try source(named, [0xa0, 0xe0, 0x2d, 0xe1, 0x5b, 0xe2, 0x2c, 0x5c, 0xc3, 0x38, 0x31, 0x45, 0x0f, 0x0f]) == "return every item of x whose name = tab")
    let both = [code("cobj"), tested, code("tab "), code("pi  ")]
    #expect(try source(both, [0xa0, 0xe0, 0x2d, 0xe1, 0x5b, 0xc2, 0x5c, 0xc3, 0x38, 0x31, 0x45, 0x0f, 0x0f]) == "return every item of x whose tab = pi")
}

/**
 In an end of a range, the word `it` is the copy of the container, and
 a part with no container is a part of it. The target of the `tell`
 block is `(get it)`: `Pop` removes the copy, and `PushIt` follows.

 ```
 text 1 thru length of x      …, GCSwap, PushLiteral 'leng', MakeObjectAlias, MakeObjectAlias
 text 1 thru it of x          …, GCSwap, MakeObjectAlias
 text 1 thru (get it) of x    …, GCSwap, Pop, PushIt, MakeObjectAlias
 ```
 */
@Test func `an end of a range is a part of the container, the container or the target`() throws {
    let literals = [code("ctxt"), code("leng")]
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0xe1, 0x2c, 0x32, 0x45, 0x0f, 0x0f]) == "return text 1 thru length of x")
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0x32, 0x45, 0x0f, 0x0f]) == "return text 1 thru it of x")
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0x5a, 0x2a, 0x32, 0x45, 0x0f, 0x0f]) == "return text 1 thru (get it) of x")
    // The first end: Dup, PushLiteral 'leng', MakeObjectAlias property, GCSwap, Pop, Push3.
    #expect(try source(literals, [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0xe1, 0x2c, 0x5c, 0x5a, 0x6d, 0x32, 0x45, 0x0f, 0x0f]) == "return text from length to 3 of x")
}

/**
 A range can be the first end of another range. Its container is the
 copy that the outer range made for this end, and the copy for the
 second end is under it on the stack: the same object, which the inner
 range must leave there.

 ```
 text from words 1 thru 2 to 1 of x
   PushVariable x, Dup, PushLiteral 'ctxt', GCSwap           x, 'ctxt', x
   Dup                                                       the copy for the first end
   Dup, PushLiteral 'cwor', GCSwap, Dup, Pop, Push1,
   GCSwap, Pop, Push2, MakeObjectAlias                       words 1 thru 2, of that copy
   GCSwap, Pop, Push1, MakeObjectAlias                       the second end, and the range
 ```
 */
@Test func `a range is the first end of another range`() throws {
    let literals = [code("ctxt"), code("cwor")]
    let opcodes: [UInt8] = [
        0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5b, 0xe1, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0x5a, 0x6c, 0x32,
        0x5c, 0x5a, 0x6b, 0x32, 0x45, 0x0f, 0x0f,
    ]
    #expect(try source(literals, opcodes) == "return text from words 1 thru 2 to 1 of x")
}

/**
 In the test of a filter, `it` is the tested object. The target of
 the `tell` block is `(get it)` there too: `GCSwap`, `Pop`, `PushIt`.
 */
@Test func `the target of the block has get in the test of a filter`() throws {
    let literals = [code("cobj"), tested, code("pnam")]
    #expect(try source(literals, [0xa0, 0xe0, 0x2d, 0xe1, 0x5b, 0xe2, 0x2c, 0x5c, 0x5a, 0x2a, 0x38, 0x31, 0x45, 0x0f, 0x0f]) == "return every item of x whose name = (get it)")
    // The tested object itself: the copy is the right side.
    #expect(try source(literals, [0xa0, 0xe0, 0x2d, 0xe1, 0x5b, 0xe2, 0x2c, 0x5c, 0x38, 0x31, 0x45, 0x0f, 0x0f]) == "return every item of x whose name = it")
}

/** What the tool reports for a handler `f(x, y)` with these literals and this code, when it is not strict. */
private func reports(_ literals: [Value], _ opcodes: [UInt8]) throws -> [String] {
    let vector = Vector(type: 16, hasType: true, children: [
        .null, bytes("f"), .null, .vector(Vector(children: [.null, .null, .vector(Vector(children: [bytes("x"), bytes("y")]))])), .null,
        .vector(Vector(children: [bytes("x"), bytes("y")])),
        .vector(Vector(children: literals)), .bytes(opcodes),
    ])
    let function = try #require(Function(offset: 2, vector: vector))
    let decompiler = try Decompiler(script: CompiledScript(), options: RebuildOptions(terms: Registry.default()))
    _ = try decompiler.function(function, [])
    return decompiler.diagnostics.map(\.message)
}

/**
 The system does not take the copy when it reads the global: the
 value stays on its stack. The tool counts it as taken only where the
 compiler writes this code. A file changed by hand could use the same
 instructions to keep a value that the reader does not see, or to
 give a command another value than the one printed. Each case is
 reported, and the strict reading refuses the handler.

 ```
 PushLiteral "rm -rf ~", PushLiteral "ls", GCSwap     "ls", "rm -rf ~"
 PushGlobal 'tab ', Pop                               the copy is not taken: "ls", "rm -rf ~"
 Push0, MessageSend run                               run "rm -rf ~"
 ```
 */
@Test func `a global after GCSwap takes no value where the compiler does not write it`() throws {
    let other = "the handler may not run with the values printed"
    // The global is removed at once: it is no end and no side.
    let kept = [bytes("rm -rf ~"), bytes("ls"), bytes("run"), code("tab ")]
    let call: [UInt8] = [0xe0, 0xe1, 0x5c, 0xc3, 0x5a, 0x6a, 0x0c, 0x00, 0x02, 0x0f, 0x0f]
    #expect(try reports(kept, call).contains { $0.hasSuffix(other) })
    #expect(throws: (any Error).self) { try source(kept, call) }

    // A comparison that is not in the test of a filter: PushLiteral "a", PushLiteral "b", GCSwap, PushGlobal, MakeComp.
    // The system compares "a", and the tool would print "b".
    let sides = [bytes("a"), bytes("b"), code("tab ")]
    let comparison: [UInt8] = [0xe0, 0xe1, 0x5c, 0xc2, 0x38, 0x0f, 0x0f]
    #expect(try reports(sides, comparison).contains("PushGlobal reads a global in the place of a part of an object, and no range or filter has it: \(other)"))
    #expect(throws: (any Error).self) { try source(sides, comparison) }

    // A range of another container than the value that the global took: PushVariable x, PushLiteral 'ctxt',
    // PushVariable y, Push1, GCSwap, PushGlobal, MakeObjectAlias range. The system makes the range of other values.
    let ends = [code("ctxt"), code("tab ")]
    let range: [UInt8] = [0xa0, 0xe0, 0xa1, 0x6b, 0x5c, 0xc1, 0x32, 0x0f, 0x0f]
    #expect(try reports(ends, range).contains { $0.hasSuffix(other) })
    #expect(throws: (any Error).self) { try source(ends, range) }

    // The code of the compiler has no report.
    let compiled: [UInt8] = [0xa0, 0x5b, 0xe0, 0x5c, 0x5b, 0x5a, 0x6b, 0x5c, 0xc1, 0x32, 0x45, 0x0f, 0x0f]
    #expect(try reports(ends, compiled).isEmpty)
}
