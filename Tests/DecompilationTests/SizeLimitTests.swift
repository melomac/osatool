import AST
import Bytecode
@testable import Decompilation
import Extensions
import FAS
import Foundation
import Model
import Terminology
import Testing

/** True when a statement has the mark that stands for a large part printed before. */
private func hasMark(_ statement: any Stmt) -> Bool {
    var found = false
    ([statement] as [any Stmt]).rewriteEveryExpression { expression in
        if (expression as? Keyword)?.fallback == printedAboveMark {
            found = true
        }
        return expression
    }
    return found
}

/** The size of an expression is the number of nodes it prints: a node used twice counts twice. */
@Test func `expression sizes`() throws {
    let s = try contractState()
    let x = Variable(name: "x")
    #expect(s.size(of: x) == 1)
    let sum = Binary(op: .add, left: x, right: x)
    #expect(s.size(of: sum) == 3)
    let twice = Binary(op: .add, left: sum, right: sum)
    #expect(s.size(of: twice) == 7)
    #expect(s.size(of: List(elements: [twice, nil, StringLiteral(value: "a")])) == 9)
    // Every node that was measured is kept, with its size.
    #expect(s.sizes.count == 5)
}

/**
 `Dup` and `Add`, many times: the expression doubles at each step. It
 is replaced when it is much larger than the number of nodes that exist.
 */
@Test func `an expression that doubles is replaced`() throws {
    let s = try contractState()
    s.push(Variable(name: "x"))
    for offset in 0 ..< 40 {
        try s.instruction(instruction(91, "Dup", 2 * offset))
        try s.instruction(instruction(30, "Add", 2 * offset + 1))
    }
    #expect(s.stack.count == 1)
    // Without the limit, the expression would print 2^41 - 1 nodes.
    #expect(s.size(of: s.stack[0]) < 1 << 20)
    #expect(s.reportedTooLarge)
    #expect(s.decompiler.diagnostics.count == 1)
    #expect(s.decompiler.diagnostics.first?.function == 2)

    func holdsMarker(_ node: any Expr) -> Bool {
        (node as? Keyword)?.fallback == "«expression too large»" || node.children.contains { holdsMarker($0) }
    }
    #expect(holdsMarker(s.stack[0]))
}

/** A large expression of real code is not touched: each node is used once. */
@Test func `a large expression that does not repeat is kept`() throws {
    let s = try contractState()
    // A list of 5000 different items, each one a sum.
    for index in 0 ..< 5000 {
        s.push(Variable(name: "x\(index)"))
        s.push(NumberLiteral(integer: Int64(index)))
        try s.instruction(instruction(30, "Add", index))
    }
    s.push(NumberLiteral(integer: 5000))
    try s.instruction(instruction(13, "MakeList", 5000))
    #expect(s.size(of: s.stack[0]) == 15001)
    #expect((s.stack[0] as? List)?.elements.count == 5000)
    #expect(!s.reportedTooLarge)
    #expect(s.decompiler.diagnostics.isEmpty)
}

/**
 One expression used by many statements: `Dup`, then `StoreResult`,
 again and again. The first statement prints the expression, and each
 next one has a mark where it is.
 */
@Test func `statements that use one large expression print it once`() throws {
    let s = try contractState()
    // A list of 5000 different items: a large expression of real code.
    let big = List(elements: (0 ..< 5000).map { Variable(name: "x\($0)") })
    s.push(big)
    for _ in 0 ..< 200 {
        s.push(Binary(op: .add, left: big, right: NumberLiteral(integer: 1)))
        s.flushExpression()
    }
    #expect(s.handler.body.map(hasMark) == [false] + [Bool](repeating: true, count: 199))
    #expect(s.reportedUsedAgain && !s.reportedTooLarge)
    #expect(s.decompiler.diagnostics.map(\.message) == [
        "the handler uses the result of one expression in more than one place: it is printed the first time, then as «value printed above»",
    ])
}

// MARK: - Counts, depth and script objects that damaged code can ask for

/**
 `MakeList` takes its count from the stack, and damaged code can put any
 number there. Only what the stack has is taken: a count of 10^18 asked
 for that many places, and the program stopped.
 */
@Test func `a count larger than the stack takes what the stack has`() throws {
    for count in [NumberLiteral(real: 1e18, isReal: true), NumberLiteral(integer: .max), NumberLiteral(integer: 3)] {
        let state = try contractState()
        state.stack = [NumberLiteral(integer: 1), NumberLiteral(integer: 2), count]
        state.makeList()
        #expect(state.underflow)
        #expect((state.stack.last as? List)?.elements.count == 2)
        #expect(state.stack.count == 1)
    }
    // A count the stack can give, a negative one, and something that is not a number.
    let state = try contractState()
    state.stack = [NumberLiteral(integer: 1), NumberLiteral(integer: 2), NumberLiteral(integer: 2)]
    state.makeList()
    #expect(!state.underflow && (state.stack.last as? List)?.elements.count == 2)
    state.stack = [NumberLiteral(integer: 1), NumberLiteral(integer: -5)]
    state.makeList()
    #expect(!state.underflow && (state.stack.last as? List)?.elements.isEmpty == true && state.stack.count == 2)
    state.stack = [StringLiteral(value: "x")]
    state.makeList()
    #expect((state.stack.last as? List)?.elements.isEmpty == true)
}

/**
 One operation inside the other, as often as the code says: a megabyte
 of `Not` is a million levels, and what walks the tree calls itself for
 each one. Past the limit the expression is replaced.
 */
@Test func `an expression nested too deep is replaced`() throws {
    let state = try contractState()
    state.expressionDepthLimit = 100
    state.push(Variable(name: "x"))
    for _ in 0 ..< 99 {
        state.push(Unary(op: .not, value: state.pop()))
    }
    #expect(state.measure(state.stack[0]).depth == 100)
    #expect(state.stack[0] is Unary && state.decompiler.diagnostics.isEmpty)
    state.push(Unary(op: .not, value: state.pop()))
    #expect((state.stack[0] as? Keyword)?.fallback == "«expression too deep»")
    #expect(state.decompiler.diagnostics.count == 1)
    // The size and the depth of a node are worked out once.
    let sum = Binary(op: .add, left: Variable(name: "a"), right: Unary(op: .negate, value: Variable(name: "b")))
    #expect(state.measure(sum) == (4, 3) && state.size(of: sum) == 4)
}

/** One byte opens a block. Past the limit a block is not opened, and that is reported once. */
@Test func `blocks nested too deep are not opened`() throws {
    let state = try contractState()
    state.blockDepthLimit = 10
    for _ in 0 ..< 50 {
        state.open(Block(.timeout(Timeout())))
    }
    // The root block, and ten more.
    #expect(state.blocks.count == 11)
    #expect(state.decompiler.diagnostics.count == 1)
    #expect(state.decompiler.diagnostics.first?.message.contains("deeper than 10 levels") == true)
}

/** A function vector named `name`, with these variables, these literals and this code. */
private func initializer(_ name: String, variables: [String] = [], literals: [Value], code: [UInt8]) -> Vector {
    Vector(type: 16, hasType: true, children: [
        .null, bytes(name), .null, .null, .null, .vector(Vector(children: variables.map(bytes))), .vector(Vector(children: literals)), .bytes(code),
    ])
}

/**
 `DefineActor` rebuilds a script object from a literal, which is a
 function like any other. A damaged file can make that function hold
 itself: the rebuilding called itself without end.
 */
@Test func `a script object defined inside itself is printed empty`() throws {
    let terms = try Registry.default()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    // The code: `DefineActor` of literal 0, then `Return`.
    let own = initializer("s", literals: [], code: [0x4b, 0x00, 0x00, 0x0f])
    own.children[6] = .vector(Vector(children: [.vector(own)]))
    let object = decompiler.actor(own, "s", [])
    #expect(object.name == "s")
    // Where it defines itself. It is not one of its own handlers: no `DefineProcedure` defines it.
    #expect(decompiler.diagnostics.count { $0.message.contains("defined inside itself") } == 1)
    #expect(decompiler.actorsBeingRebuilt.isEmpty)
    // Take the loop apart, so that the vector is freed.
    own.children[6] = .null
}

/**
 Without a loop, each level can still hold the next one twice: twenty
 levels are a million script objects. The code of each one is read
 once, so the second one of a level is one line. And no more than a
 fixed number are rebuilt, and no deeper than a fixed depth; that is
 reported once.
 */
@Test func `script objects in handlers are rebuilt up to a limit`() throws {
    let terms = try Registry.default()
    // Each one defines the next one twice: `DefineActor` 0, `DefineActor` 0, `Return`.
    var inner = initializer("leaf", literals: [], code: [0x0f])
    for level in 0 ..< 12 {
        inner = initializer("s\(level)", literals: [.vector(inner)], code: [0x4b, 0x00, 0x00, 0x4b, 0x00, 0x00, 0x0f])
    }
    let same = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    let top = same.actor(inner, "top", [])
    // 13 are rebuilt, and 12 are one line: not the 8,191 that the code defines.
    #expect(top.name == "top" && same.codeRead.count == 13)
    #expect(same.actorBudget == maximumScriptObjectsInHandlers - 25)
    #expect(same.diagnostics.count { $0.message == "the script uses the same code in more than one place: it is printed the first time only" } == 1)
    // The one line of such an object.
    let again = same.actor(inner, "again", [])
    #expect(again.members.count == 1 && again.members.first?.handler?.isImplicit == true)
    #expect((again.members.first?.handler?.body.first as? AST.Comment)?.text == "the code of this script object is printed above")

    // One initializer that defines more script objects than the limit, each with code of its own.
    let count = maximumScriptObjectsInHandlers + 8
    let leaves = (0 ..< count).map { Value.vector(initializer("leaf\($0)", literals: [], code: [0x0f])) }
    let code: [UInt8] = (0 ..< count).flatMap { index -> [UInt8] in [0x4b, UInt8(index >> 8), UInt8(index & 0xff)] } + [0x0f]
    let wide = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    _ = wide.actor(initializer("wide", literals: leaves, code: code), "top", [])
    #expect(wide.actorBudget == 0)
    #expect(wide.diagnostics.count { $0.message.contains("script objects are defined in handlers") } == 1)

    // One inside the other, a hundred deep.
    var deep = initializer("leaf", literals: [], code: [0x0f])
    for level in 0 ..< 100 {
        deep = initializer("s\(level)", literals: [.vector(deep)], code: [0x4b, 0x00, 0x00, 0x0f])
    }
    let narrow = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    _ = narrow.actor(deep, "top", [])
    #expect(narrow.diagnostics.count { $0.message.contains("inside one another") } == 1)
    #expect(narrow.actorsBeingRebuilt.isEmpty)

    // A plain one is rebuilt, with no report.
    let plain = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    let object = plain.actor(initializer("s", variables: ["p"], literals: [], code: [0x6b, 0xb0, 0x0f]), "s", [])
    #expect(object.name == "s" && plain.diagnostics.isEmpty && plain.actorBudget == maximumScriptObjectsInHandlers - 1)
}

// MARK: - Instructions and diagnostics without end

/**
 What is made from one instruction takes about 300 times its size, so
 a script is read up to a number of instructions, all its handlers
 together: 4 MB of made-up code took more than 1 GB. The handler where
 the number is reached is cut, the ones after it are empty, and that is
 reported once.
 */
@Test func `a script is read up to a number of instructions`() throws {
    let terms = try Registry.default()
    // `1`, `2`, `3`, each one a statement, then `GetResult` and `Return`.
    let code: [UInt8] = [0x6b, 0x4f, 0x6c, 0x4f, 0x6d, 0x4f, 0x50, 0x0f]
    // Each handler has code of its own, as in a file: code is known by its place in memory, so it is kept.
    let codes = ["first", "second", "third"].reduce(into: [String: [UInt8]]()) { $0[$1] = code.map(\.self) }
    func handler(_ decompiler: Decompiler, _ name: String) throws -> [String] {
        let body = try decompiler.function(Function(offset: 2, name: bytes(name), code: codes[name] ?? []), []).body
        return body.compactMap { (($0 as? AST.Expression)?.value as? NumberLiteral)?.integer }.map { String($0) }
    }
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    #expect(decompiler.instructionBudget == maximumInstructions)
    decompiler.instructionBudget = 12
    #expect(try handler(decompiler, "first") == ["1", "2", "3"])
    #expect(decompiler.instructionBudget == 4 && decompiler.diagnostics.isEmpty)
    // Four instructions are left: two statements of the second handler.
    #expect(try handler(decompiler, "second") == ["1", "2"])
    #expect(try handler(decompiler, "third").isEmpty)
    #expect(decompiler.instructionBudget == 0)
    #expect(decompiler.diagnostics.map(\.message) == ["the script has more than \(maximumInstructions) instructions: the rest of its code is not read"])

    // In strict mode this is an error.
    let strict = Decompiler(script: CompiledScript(), options: RebuildOptions(strict: true, terms: terms))
    strict.instructionBudget = 3
    #expect(throws: ScriptError.self) {
        _ = try strict.function(Function(offset: 2, name: bytes("first"), code: code), [])
    }
}

/**
 Damaged code can give a diagnostic for each of its bytes: a megabyte
 of them took 600 MB. The first ones are kept, and a last line tells
 how many more there were.
 */
@Test func `diagnostics are kept up to a number`() throws {
    let decompiler = try Decompiler(script: CompiledScript(), options: RebuildOptions(terms: Registry.default()))
    // The same message for each byte of the code, then a problem of another kind.
    for offset in 0 ..< 5000 {
        decompiler.report(2, at: offset, "expression stack underflow")
    }
    decompiler.report(2, "blocks are nested too deep")
    #expect(decompiler.diagnostics.count == maximumRepeatedDiagnostics + 1)
    #expect(decompiler.diagnostics.last?.message == "blocks are nested too deep")
    let all = decompiler.allDiagnostics
    #expect(all.count == maximumRepeatedDiagnostics + 2)
    #expect(all.last?.description == "decompile: \(5000 - maximumRepeatedDiagnostics) more problems are not listed: "
        + "a problem is listed \(maximumRepeatedDiagnostics) times at most, and \(maximumDiagnostics) problems in all")

    // Messages that are all different: the number kept in all.
    let other = try Decompiler(script: CompiledScript(), options: RebuildOptions(terms: Registry.default()))
    for index in 0 ..< maximumDiagnostics + 250 {
        other.report(2, at: index, "problem \(index)")
    }
    #expect(other.diagnostics.count == maximumDiagnostics && other.diagnosticsLeftOut == 250)
    #expect(other.diagnosticCounts.count == maximumDiagnostics)
    #expect(other.allDiagnostics.count == maximumDiagnostics + 1)
    // With no more than the limits, nothing is added.
    #expect(try Decompiler(script: CompiledScript(), options: RebuildOptions(terms: Registry.default())).allDiagnostics.isEmpty)
}

/**
 The names of a table around a function are asked by their place, and
 as a set that is made once.
 */
@Test func `a scope gives its names by place and as a set`() throws {
    let scope: NameScope = ["alpha", "beta", "alpha"]
    #expect(scope.count == 3 && scope[1] == "beta" && scope.names == ["alpha", "beta", "alpha"])
    #expect(scope.contains("alpha") && scope.contains("beta") && !scope.contains("Alpha") && !scope.contains(""))
    #expect(NameScope([]).count == 0 && !NameScope([]).contains("alpha"))

    // A local named like a name of a table around the handler is declared, whatever the table.
    let state = try contractState()
    _ = state.parentVariable(1, 0)
    #expect(state.parentScopes.contains { $0.contains("far1") } && !state.parentScopes.contains { $0.contains("first") })
}

// MARK: - Parts of a pattern that print one value again

/**
 The parts of a pattern that is not one are written as a statement
 each, and each one uses the value again. They follow the rule of any
 other statement: 40,000 parts of one value of 2,000 operands, 277 KB
 of code, printed 313 MB.
 */
@Test func `the parts of a pattern print their value once`() throws {
    let s = try contractState()
    let big = List(elements: (0 ..< 5000).map { Variable(name: "x\($0)") })
    s.push(big)
    for index in 0 ..< 200 {
        let accessor = Specifier(kind: .index, object: Keyword(fallback: "item"), container: big, from: NumberLiteral(integer: 1))
        s.patternParts.append(PatternPart(target: Variable(name: "a\(index)"), path: [.item(1)], accessor: accessor, isCopy: index % 2 == 1))
    }
    s.flushPatternParts()
    #expect(s.patternParts.isEmpty && s.handler.body.count == 200)
    #expect(s.handler.body.map(hasMark) == [false] + [Bool](repeating: true, count: 199) && s.reportedUsedAgain)
    // The first one is whole. The next ones keep their name and their kind, a `set` or a `copy`, and have a mark for the value.
    #expect(s.handler.body[0] is SetStmt && s.handler.body[1] is Copy)
    #expect(((s.handler.body[198] as? SetStmt)?.target as? Variable)?.name == "a198")

    // A few parts of a small value are all written.
    let small = try contractState()
    for index in 0 ..< 3 {
        let accessor = Specifier(kind: .index, object: Keyword(fallback: "item"), container: Variable(name: "x"), from: NumberLiteral(integer: 1))
        small.patternParts.append(PatternPart(target: Variable(name: "a\(index)"), path: [.item(1)], accessor: accessor, isCopy: false))
    }
    small.flushPatternParts()
    #expect(small.handler.body.count == 3 && small.handler.body.allSatisfy { $0 is SetStmt && !hasMark($0) } && !small.reportedUsedAgain)
}

// MARK: - Values and texts that are written again

/** The number of `«value too large»` marks in an expression, and the number of its nodes. */
private func marksAndNodes(_ expression: any Expr) -> (marks: Int, nodes: Int) {
    var marks = 0
    var nodes = 0
    func count(_ node: any Expr) {
        nodes += 1
        if (node as? Keyword)?.fallback == "«value too large»" {
            marks += 1
        }
        node.children.forEach(count)
    }
    count(expression)
    return (marks, nodes)
}

/**
 A value that uses one small list twice at each level, 60 levels deep.
 In full it has 2^60 items. Each list is written in full once; written
 again, it is its first values and a mark.
 */
@Test func `a value that repeats one container is cut`() {
    var value = Value.vector(Vector(children: [.integer(1), .integer(2)]))
    for _ in 0 ..< 60 {
        value = .vector(Vector(children: [value, value]))
    }
    var path = LiteralPath()
    let result = path.literal(value)
    #expect(path.cut > 0)
    let found = marksAndNodes(result)
    #expect(found.marks > 0 && found.marks == path.cut)
    // Each level has its list, and the second side with up to 16 nodes.
    #expect(found.nodes < 61 * 17)
    // The first of the two sides is whole at every level: 61 lists, one inside the other.
    var depth = 0
    var side: any Expr? = result
    while let list = side as? List {
        depth += 1
        side = list.elements.first ?? nil
    }
    #expect(depth == 61 && (side as? NumberLiteral)?.integer == 1)
}

/**
 All the conversions of one decompilation know what the others
 converted. A value is written in full the first time, and a small one
 every time: so a large value cannot hide what comes after it.
 */
@Test func `a value is whole the first time, and a small one every time`() {
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    let pair = Value.vector(Vector(children: [.integer(1), .integer(2)]))
    // A small list is written every time.
    for _ in 0 ..< 7 {
        #expect(marksAndNodes(decompiler.literal(pair, in: 2)) == (0, 3))
    }
    #expect(decompiler.diagnostics.isEmpty && decompiler.literalPath.cut == 0)

    // A list of 20 items: whole the first time, then its first items and one mark for the rest.
    let twenty = Value.vector(Vector(children: (0 ..< 20).map { .integer($0) }))
    #expect(marksAndNodes(decompiler.literal(twenty, in: 3)) == (0, 21))
    let again = decompiler.literal(twenty, in: 4)
    #expect(marksAndNodes(again) == (1, 1 + smallNodes))
    #expect(((again as? List)?.elements.last as? Keyword)?.fallback == "«value too large»")
    _ = decompiler.literal(twenty, in: 5)
    // Said once, for the first value that is not whole.
    #expect(decompiler.diagnostics.count == 1 && decompiler.diagnostics.first?.function == 4)
    #expect(decompiler.diagnostics.first?.message == "the script uses the same large value in more than one place: it is printed in full the first time only")
    // A list of 7 items is the largest that is written again: the list counts too.
    let seven = Value.vector(Vector(children: (0 ..< 7).map { .integer($0) }))
    let eight = Value.vector(Vector(children: (0 ..< 8).map { .integer($0) }))
    #expect(marksAndNodes(decompiler.literal(seven, in: 5)) == (0, 8) && marksAndNodes(decompiler.literal(seven, in: 5)) == (0, 8))
    #expect(marksAndNodes(decompiler.literal(eight, in: 5)) == (0, 9) && marksAndNodes(decompiler.literal(eight, in: 5)) == (1, 9))

    // A list of a million items, written again: one mark, not a million.
    let million = Value.vector(Vector(children: [Value](repeating: .integer(7), count: 1_000_000)))
    #expect(marksAndNodes(decompiler.literal(million, in: 6)).nodes == 1_000_001)
    #expect(marksAndNodes(decompiler.literal(million, in: 6)) == (1, 1 + smallNodes))
    // A pair chain and a record stop the same way.
    var chain = Value.null
    var record = Value.null
    for index in 0 ..< 50 {
        chain = .pair(Pair(head: .integer(Int64(index)), tail: chain))
        record = .binding(Binding(key: .bytes(Array("k\(index)".utf8)), value: .integer(Int64(index)), next: record))
    }
    #expect((decompiler.literal(chain, in: 7) as? List)?.elements.count == 50)
    #expect((decompiler.literal(chain, in: 7) as? List)?.elements.count == smallNodes)
    #expect((decompiler.literal(record, in: 7) as? Record)?.fields.count == 50)
    #expect(((decompiler.literal(record, in: 7) as? Record)?.fields.count ?? 99) <= smallNodes)

    // After all that, a value that was never written is whole.
    let fresh = Value.vector(Vector(children: (0 ..< 5000).map { .integer($0) }))
    #expect(marksAndNodes(decompiler.literal(fresh, in: 8)) == (0, 5001))
}

/**
 One long text used by every statement: a megabyte of text and a
 thousand statements are a gigabyte. A text is written in full the
 first time. Written again, a text as long as a name can be is still
 written, and a longer one prints as its first characters.
 */
@Test func `a long text written again is cut to its start`() {
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    let long = Value.bytes(Array(("curl -s https://example.com/a\nb\t" + String(repeating: "x", count: 570)).utf8))
    let short = Value.bytes(Array(String(repeating: "y", count: 200).utf8))
    func text(_ value: Value) -> String? {
        (decompiler.literal(value, in: 2) as? StringLiteral)?.value
    }
    #expect(text(long)?.count == 602)
    // The text prints as 606 bytes: its two quotes, and two bytes for the line feed and for the tab.
    let cut = decompiler.literal(long, in: 3) as? Keyword
    #expect(cut?.fallback == "«long text, 602 bytes: \"curl -s https://example.com/a b " + String(repeating: "x", count: 32) + "…\"»")
    #expect(decompiler.literalPath.cut == 1 && decompiler.diagnostics.count == 1)
    // A short text is written every time, and a new long one the first time.
    for _ in 0 ..< 5 {
        #expect(text(short)?.count == 200)
    }
    #expect(text(.bytes(Array(String(repeating: "z", count: 5000).utf8)))?.count == 5000)
    // The limit is 256 bytes with the two quotes.
    let edge = Value.bytes(Array(String(repeating: "e", count: 254).utf8))
    let over = Value.bytes(Array(String(repeating: "o", count: 255).utf8))
    #expect(text(edge) != nil && text(edge) != nil)
    #expect(text(over) != nil && text(over) == nil)

    // Text stored as UTF-16, in a text object, and data.
    let wide = UnicodeText(text: Array(repeating: [0, 65], count: 300).flatMap(\.self), style: [])
    #expect(text(.unicodeText(wide))?.count == 300)
    #expect((decompiler.literal(.unicodeText(wide), in: 2) as? Keyword)?.fallback.hasPrefix("«long text, 600 bytes: \"AAAA") == true)
    let object = Vector(type: 177, hasType: true, children: [.null, .unicodeText(wide)])
    #expect((decompiler.literal(.vector(object), in: 2) as? Keyword)?.fallback.hasPrefix("«long text, 600 bytes") == true)
    let data = Value.rawData(RawData(Array("TEXT".utf8) + [UInt8](repeating: 1, count: 300)))
    #expect(decompiler.literal(data, in: 2) is RawDataLiteral)
    #expect((decompiler.literal(data, in: 2) as? Keyword)?.fallback == "«long data, 304 bytes»")
    // Inside a list that is written again, a long text is cut too.
    let list = Value.vector(Vector(children: [.bytes(Array(String(repeating: "w", count: 400).utf8)), .integer(1)]))
    #expect(((decompiler.literal(list, in: 2) as? List)?.elements.first as? StringLiteral)?.value.count == 400)
    #expect(((decompiler.literal(list, in: 2) as? List)?.elements.first as? Keyword)?.fallback.hasPrefix("«long text, 400 bytes") == true)
    // And the short texts of such a list are small together: 7 texts of 100 bytes were 714 bytes each time.
    let texts = Value.vector(Vector(children: (0 ..< 7).map { .bytes(Array(String(repeating: "t", count: 100 + $0).utf8)) }))
    #expect((decompiler.literal(texts, in: 2) as? List)?.elements.count { $0 is StringLiteral } == 7)
    #expect((decompiler.literal(texts, in: 2) as? List)?.elements.count { $0 is StringLiteral } == 2)
}

/**
 A conversion on its own, for a name or a label, follows the same
 rule: a name is asked for every variable, and each one had four
 million values to write.
 */
@Test func `a name does not convert a large value`() {
    var value = Value.vector(Vector(children: [.integer(1), .integer(2)]))
    for _ in 0 ..< 60 {
        value = .vector(Vector(children: [value, value]))
    }
    #expect(Value.object(value).identifier(or: "var_1") == "var_1")
    #expect(Value.object(.constant(0x706e_616d)).identifier(or: "var_1") == "name")
    #expect(marksAndNodes(value.literal).nodes < 61 * 17)
}

/**
 A table can have one handler under many names, and the tool reads the
 code for each name. The code is read and printed the first time.
 After it, the handler is printed as its first line and one comment,
 whatever its size.
 */
@Test func `a handler that is read again is printed as one line`() throws {
    let terms = try Registry.default()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    // A handler with 1,000 bytes of code, `return` again and again.
    let vector = initializer("f", variables: ["x"], literals: [], code: [UInt8](repeating: 0x0f, count: 1000))
    let mark = "the code of this handler is printed above"
    func isPrintedAbove(_ handler: Handler) -> Bool {
        handler.body.count == 1 && (handler.body.first as? AST.Comment)?.text == mark
    }
    // Each name of the table gives a function of its own, with the same stored code.
    let first = try decompiler.function(#require(Function(offset: 2, vector: vector)), [])
    #expect(!isPrintedAbove(first) && first.name == "f" && decompiler.diagnostics.isEmpty)
    for _ in 0 ..< 3 {
        let function = try #require(Function(offset: 2, vector: vector))
        let handler = try decompiler.function(function, [])
        #expect(isPrintedAbove(handler) && handler.name == "f")
    }
    #expect(decompiler.diagnostics.map(\.message) == ["the script uses the same code in more than one place: it is printed the first time only"])
    // Other code is new: it is read.
    let other = try #require(Function(offset: 3, vector: initializer("g", literals: [], code: [UInt8](repeating: 0x0f, count: 1000))))
    #expect(try !isPrintedAbove(decompiler.function(other, [])))

    // A handler of 3 bytes is not different: 200 names are its code once, not 400 lines for 3 bytes of code.
    let small = initializer("h", literals: [], code: [0x0f, 0x0f, 0x0f])
    var whole = 0
    for _ in 0 ..< 200 {
        let function = try #require(Function(offset: 4, vector: small))
        whole += try isPrintedAbove(decompiler.function(function, [])) ? 0 : 1
    }
    #expect(whole == 1 && decompiler.diagnostics.count == 1)
}

/**
 A part of a value can be in two values, and it is then written again
 too. Two lists of 16 bytes can have the same vector of items, and a
 cell in the middle of a chain can be the start of another chain: with
 only the whole value counted, 2,000 small lists were 16 million items
 written for the first time.
 */
@Test func `a part that two values share is written again`() {
    // Two lists with the same vector of 20 items.
    let items = Value.vector(Vector(hasType: true, children: [.null] + (0 ..< 20).map { .integer($0) }))
    // The three lists are kept, as a file keeps its values: a value is known by its place in memory.
    let lists = (0 ..< 3).map { _ in Value.vector(Vector(type: 4, hasType: true, children: [.null, .integer(20), items])) }
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    #expect(marksAndNodes(decompiler.literal(lists[0], in: 2)) == (0, 21))
    // The next lists are new, and their 20 items are not: 8 items, then one mark for the rest.
    #expect(marksAndNodes(decompiler.literal(lists[1], in: 2)) == (1, 2 + smallNodes))
    #expect(marksAndNodes(decompiler.literal(lists[2], in: 2)) == (1, 2 + smallNodes))

    // A chain of 20 cells, and a value that starts at each cell.
    var cells: [Pair] = []
    var tail = Value.pair(Pair(empty: true))
    for number in (0 ..< 20).reversed() {
        let cell = Pair(head: .integer(Int64(number)), tail: tail)
        cells.insert(cell, at: 0)
        tail = .pair(cell)
    }
    let chains = Decompiler(script: CompiledScript(), options: RebuildOptions())
    // From the middle first: 10 items, for the first time.
    #expect(marksAndNodes(chains.literal(.pair(cells[10]), in: 2)) == (0, 11))
    // From the start: 10 new items, then 8 of the 10 that were written, and a mark.
    #expect(marksAndNodes(chains.literal(.pair(cells[0]), in: 2)) == (1, 12 + smallNodes))
    // From the second cell: all of it was written. The list counts, so 7 items and a mark.
    #expect(marksAndNodes(chains.literal(.pair(cells[1]), in: 2)) == (1, 1 + smallNodes))
    // The end of the chain is small: it is written every time.
    #expect(marksAndNodes(chains.literal(.pair(cells[15]), in: 2)) == (0, 6))

    // The same for the fields of a record.
    var fields: [Binding] = []
    var next = Value.null
    for number in (0 ..< 20).reversed() {
        let field = Binding(key: .bytes(Array("k\(number)".utf8)), value: .integer(Int64(number)), next: next)
        fields.insert(field, at: 0)
        next = .binding(field)
    }
    let records = Decompiler(script: CompiledScript(), options: RebuildOptions())
    #expect((records.literal(.binding(fields[0]), in: 2) as? Record)?.fields.count == 20)
    // A field is a label and a value: a few fields, and a mark.
    #expect(((records.literal(.binding(fields[1]), in: 2) as? Record)?.fields.count ?? 99) <= smallNodes)
    #expect(records.literalPath.cut > 0)
}

/**
 A list of 2,000 numbers, pushed 2,000 times by 6 KB of code, printed
 48 MB. It is written in full once, and then as its first items and a
 mark, from the second time on.
 */
@Test func `a large list is written in full once`() {
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    let list = Value.vector(Vector(children: (0 ..< 2000).map { .integer($0) }))
    #expect(marksAndNodes(decompiler.literal(list, in: 2)) == (0, 2001))
    var nodes = 0
    for _ in 0 ..< 1999 {
        nodes += marksAndNodes(decompiler.literal(list, in: 2)).nodes
    }
    #expect(nodes == 1999 * (1 + smallNodes))
    #expect(decompiler.diagnostics.count == 1)
}

/**
 The size of a text is what it prints. A control character is one byte
 of the file and 20 bytes of source, `(character id 17) & `: a text of
 4 KB that printed as 41 KB, pushed 276 times by 11 KB of code, gave
 11 MB of source.
 */
@Test func `a text written again is small by what it prints`() {
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    // 100 letters print as 102 bytes, and 100 control characters as 1,999.
    let letters = Value.bytes([UInt8](repeating: 0x61, count: 100))
    let controls = Value.bytes([UInt8](repeating: 0x11, count: 100))
    for _ in 0 ..< 3 {
        #expect(decompiler.literal(letters, in: 2) is StringLiteral)
    }
    #expect(decompiler.literal(controls, in: 2) is StringLiteral)
    // The start of the mark is 128 bytes at most: 12 characters here.
    let mark = decompiler.literal(controls, in: 2) as? Keyword
    #expect(mark?.fallback == "«long text, 100 bytes: \"" + String(repeating: "«U+0011»", count: 12) + "…\"»")
    // 12 control characters print as 239 bytes, and 13 as 259.
    let twelve = Value.bytes([UInt8](repeating: 0x11, count: 12))
    let thirteen = Value.bytes([UInt8](repeating: 0x11, count: 13))
    #expect(decompiler.literal(twelve, in: 2) is StringLiteral && decompiler.literal(twelve, in: 2) is StringLiteral)
    #expect(decompiler.literal(thirteen, in: 2) is StringLiteral && decompiler.literal(thirteen, in: 2) is Keyword)
}

/**
 Code can convert a text and never print it: damaged code leaves
 values on its stack. The text was then a mark in every line. The
 first statement that holds such a mark now gets the text in full, and
 the next ones keep the mark.
 */
@Test func `a text that no statement has shown is written once, in a line of its own`() throws {
    let s = try contractState()
    let text = Value.bytes(Array(String(repeating: "x", count: 1000).utf8))
    let data = Value.rawData(RawData(Array("TEXT".utf8) + [UInt8](repeating: 1, count: 300)))
    // The first time is in full, and nothing prints it.
    #expect(s.decompiler.literal(text, in: 2) is StringLiteral && s.decompiler.literal(data, in: 2) is RawDataLiteral)
    for _ in 0 ..< 3 {
        let marks: [any Expr] = [s.decompiler.literal(text, in: 2), s.decompiler.literal(data, in: 2)]
        #expect(marks.allSatisfy { $0 is Keyword })
        s.push(List(elements: marks))
        s.flushExpression()
    }
    // Before the first statement: a comment and the text, then a comment and the data.
    let body = s.handler.body
    #expect(body.count == 7)
    #expect((body[0] as? AST.Comment)?.text.hasPrefix("in full, what is printed as «long text, 1000 bytes: \"xxx") == true)
    #expect(((body[1] as? AST.Expression)?.value as? StringLiteral)?.value.count == 1000)
    #expect((body[2] as? AST.Comment)?.text == "in full, what is printed as «long data, 304 bytes»:")
    #expect((body[3] as? AST.Expression)?.value is RawDataLiteral)
    // The statements keep their marks.
    let lists = body.dropFirst(4).compactMap { ($0 as? AST.Expression)?.value as? List }
    #expect(lists.count == 3 && lists.allSatisfy { list in list.elements.allSatisfy { $0 is Keyword } })
    #expect(s.decompiler.literalPath.hidden.isEmpty && s.decompiler.literalPath.shown.count == 2)

    // The code can copy an expression that holds a mark. The text is still written once: a mark
    // that was replaced where it is gave the text to each copy.
    let copies = try contractState()
    _ = copies.decompiler.literal(text, in: 2)
    let shared = Binary(op: .concatenate, left: copies.decompiler.literal(text, in: 2), right: Variable(name: "x"))
    for _ in 0 ..< 3 {
        copies.push(List(elements: [any Expr?](repeating: shared, count: 32)))
        copies.flushExpression()
    }
    let whole = copies.handler.body.count { (($0 as? AST.Expression)?.value as? StringLiteral)?.value.count == 1000 }
    #expect(whole == 1 && copies.handler.body.count == 5 && shared.left is Keyword)
}

// MARK: - Statements that use one value again

/**
 One text of a megabyte, kept on the stack and used by 3,000
 statements: 12 KB of code printed 2.9 GB. The first statement prints
 the text, and each next one has a mark where it is. A statement with
 a short text, or with a new one, is written.
 */
@Test func `statements that use one long text print it once`() throws {
    let s = try contractState()
    let long = StringLiteral(value: String(repeating: "a", count: 100_000))
    s.push(long)
    #expect(s.text(of: long) == 100_002)
    for _ in 0 ..< 10 {
        s.push(Unary(op: .not, value: long))
        s.flushExpression()
    }
    #expect(s.handler.body.map(hasMark) == [false] + [Bool](repeating: true, count: 9))
    #expect(s.decompiler.diagnostics.count { $0.message.contains("in more than one place") } == 1)
    #expect(!s.reportedTooLarge)

    // A short text again, and a new long text: both are written.
    let short = StringLiteral(value: "curl")
    for _ in 0 ..< 3 {
        s.push(Unary(op: .not, value: short))
        s.flushExpression()
    }
    s.push(StringLiteral(value: String(repeating: "b", count: 100_000)))
    s.flushExpression()
    #expect(s.handler.body.suffix(4).allSatisfy { !hasMark($0) })
    #expect(s.handler.body.count == 14 && s.decompiler.diagnostics.count == 1)
}

/**
 One statement can use a part many times with little code:
 `x & x & x & …`, where each `&` is a new node. 3.7 KB of code printed
 one script object 621 times in one expression.

 The statement that is the first to print a part keeps it the first
 time, so that the source has it once.
 */
@Test func `a part that one statement uses many times is printed once`() throws {
    let s = try contractState()
    func chain(_ part: any Expr, _ count: Int) -> any Expr {
        (1 ..< count).reduce(part) { joined, _ in Binary(op: .concatenate, left: joined, right: part) }
    }
    /** The texts and the marks of the statement at an index. */
    func parts(_ index: Int) -> (texts: Int, marks: Int) {
        var texts = 0
        var marks = 0
        func count(_ node: any Expr) {
            texts += node is StringLiteral ? 1 : 0
            marks += (node as? Keyword)?.fallback == printedAboveMark ? 1 : 0
            node.children.forEach(count)
        }
        ((s.handler.body[index] as? AST.Expression)?.value).map(count)
        return (texts, marks)
    }
    // A text that prints 1,000 bytes, five times: the first use is kept.
    let long = StringLiteral(value: String(repeating: "a", count: 998))
    s.push(chain(long, 5))
    s.flushExpression()
    #expect(parts(0) == (1, 4))
    // An earlier statement printed the text: each use is the mark.
    s.push(chain(long, 3))
    s.flushExpression()
    #expect(parts(1) == (0, 3))
    // A short text is written each time.
    s.push(chain(StringLiteral(value: "curl"), 5))
    s.flushExpression()
    #expect(parts(2) == (5, 0) && s.handler.body.count == 3)
    #expect(s.decompiler.diagnostics.count { $0.message.contains("in more than one place") } == 1)
}

/**
 `Dup, Concatenate` on a long text doubles it at each step, with one
 more node: a megabyte is a gigabyte after ten steps. The statement
 prints the text once, and one mark for each step.
 */
@Test func `an expression that doubles a text prints it once`() throws {
    /** The texts and the marks of the last statement. */
    func parts(_ s: State) -> (texts: Int, marks: Int) {
        var texts = 0
        var marks = 0
        func count(_ node: any Expr) {
            texts += node is StringLiteral ? 1 : 0
            marks += (node as? Keyword)?.fallback == printedAboveMark ? 1 : 0
            node.children.forEach(count)
        }
        ((s.handler.body.last as? AST.Expression)?.value).map(count)
        return (texts, marks)
    }
    let s = try contractState()
    s.push(StringLiteral(value: String(repeating: "a", count: 10000)))
    for step in 0 ..< 8 {
        try s.instruction(instruction(91, "Dup", 2 * step))
        try s.instruction(instruction(37, "Concatenate", 2 * step + 1))
    }
    // 256 times the text, in 511 nodes.
    #expect(s.size(of: s.stack[0]) == 511 && s.text(of: s.stack[0]) == 256 * 10002)
    s.flushExpression()
    #expect(parts(s) == (1, 8) && !s.reportedTooLarge && s.reportedUsedAgain)

    // Texts that are all different can be joined without end.
    let honest = try contractState()
    var joined: any Expr = StringLiteral(value: String(repeating: "a", count: 10000))
    for _ in 0 ..< 50 {
        joined = Binary(op: .concatenate, left: joined, right: StringLiteral(value: String(repeating: "b", count: 10000)))
    }
    honest.push(joined)
    honest.flushExpression()
    #expect(parts(honest) == (51, 0) && honest.decompiler.diagnostics.isEmpty)
    // Each of the 51 texts counts with its two quotes.
    #expect(honest.text(of: joined) == 510_102)
}

/**
 A script object in an expression is one node, and it is printed with
 its handlers. It is written once, whatever its size: 2 KB of code
 printed 20,000 empty ones.
 */
@Test func `a script object that an expression uses again is printed once`() throws {
    let s = try contractState()
    let object = ScriptObject(name: "e")
    s.push(object)
    for step in 0 ..< 8 {
        try s.instruction(instruction(91, "Dup", 2 * step))
        try s.instruction(instruction(37, "Concatenate", 2 * step + 1))
    }
    s.flushExpression()
    var objects = 0
    var marks = 0
    func count(_ node: any Expr) {
        objects += node is ScriptObject ? 1 : 0
        marks += (node as? Keyword)?.fallback == printedAboveMark ? 1 : 0
        node.children.forEach(count)
    }
    ((s.handler.body.last as? AST.Expression)?.value).map(count)
    #expect(objects == 1 && marks == 8 && !s.reportedTooLarge)
}

/**
 The code computes a value once and can use it many times: `Dup`. A
 plain value is written again. A call is not: written twice, the
 source would say that the command runs twice.
 */
@Test func `a value that the code copies is written again only when it is plain`() throws {
    let s = try contractState()
    // `x + x`.
    s.push(Variable(name: "x"))
    try s.instruction(instruction(91, "Dup", 0))
    try s.instruction(instruction(30, "Add", 1))
    s.flushExpression()
    let sum = try #require((s.handler.body.last as? AST.Expression)?.value as? Binary)
    #expect(sum.left is Variable && sum.left === sum.right && s.decompiler.diagnostics.isEmpty)

    // A command, copied and joined with itself: the second use is the mark.
    let command = CommandCall(name: "do shell script", arguments: [DirectArgument(value: StringLiteral(value: "date"))])
    s.push(command)
    try s.instruction(instruction(91, "Dup", 2))
    try s.instruction(instruction(37, "Concatenate", 3))
    s.flushExpression()
    let joined = try #require((s.handler.body.last as? AST.Expression)?.value as? Binary)
    #expect(joined.left === command && (joined.right as? Keyword)?.fallback == printedAboveMark)
    #expect(s.decompiler.diagnostics.count == 1)
    // A later statement that uses the result has the mark too.
    s.push(Unary(op: .not, value: command))
    s.flushExpression()
    #expect(s.handler.body.last.map(hasMark) == true && s.handler.body.count == 3)

    // What is plain: names, texts, numbers, and what only puts them together.
    let names = (0 ..< 8).map { Variable(name: "v\($0)") }
    #expect(s.isPlain(names[0]) && s.isPlain(It()) && s.isPlain(NumberLiteral(integer: 7)))
    #expect(s.isPlain(Specifier(kind: .property, object: names[0], container: names[1])))
    #expect(s.isPlain(List(elements: Array(names.prefix(7)))) && !s.isPlain(List(elements: names)))
    #expect(s.isPlain(StringLiteral(value: String(repeating: "a", count: 254))))
    #expect(!s.isPlain(StringLiteral(value: String(repeating: "a", count: 255))))
    // The names of a small value count together.
    let long = (0 ..< 3).map { Variable(name: Name(String(repeating: "n", count: 100) + "\($0)")) }
    #expect(s.isPlain(List(elements: Array(long.prefix(2)))) && !s.isPlain(List(elements: long)))
    // What runs is not plain, alone or inside a plain value.
    let call = HandlerCall(name: "f")
    #expect(!s.isPlain(call) && !s.isPlain(Unary(op: .not, value: call)) && !s.isPlain(List(elements: [call])))
    #expect(!s.isPlain(LabeledCall(name: "f")) && !s.isPlain(GetExpr(value: names[0])) && !s.isPlain(CopyExpr(value: names[0])))
    #expect(!s.isPlain(ScriptObject(name: "o")) && !s.isPlain(Keyword(fallback: printedAboveMark + String(repeating: "x", count: 256))))
}

/**
 Only a part that was printed before is replaced by a mark. What is
 new next to it is written, so nothing can be hidden behind a value
 that is used again.
 */
@Test func `what is new next to a mark is written`() throws {
    let s = try contractState()
    let big = List(elements: (0 ..< 5000).map { Variable(name: "x\($0)") })
    s.push(big)
    for _ in 0 ..< 3 {
        s.push(Binary(op: .add, left: big, right: NumberLiteral(integer: 1)))
        s.flushExpression()
    }
    #expect(s.handler.body.map(hasMark) == [false, true, true])
    // A statement that was never printed, small or large.
    s.push(CommandCall(name: "do shell script", arguments: [DirectArgument(value: StringLiteral(value: "curl"))]))
    s.flushExpression()
    s.push(List(elements: (0 ..< 3000).map { Variable(name: "y\($0)") }))
    s.flushExpression()
    #expect(s.handler.body.suffix(2).allSatisfy { $0 is AST.Expression && !hasMark($0) })
    // A small part printed again is written too.
    let small = Variable(name: "z")
    for _ in 0 ..< 3 {
        s.push(Unary(op: .not, value: small))
        s.flushExpression()
    }
    #expect(s.handler.body.suffix(3).allSatisfy { $0 is AST.Expression && !hasMark($0) })
    // The large one again: a mark stands for it, and what is new next to it is written.
    let command = CommandCall(name: "do shell script", arguments: [DirectArgument(value: StringLiteral(value: "the new text"))])
    s.push(Binary(op: .concatenate, left: command, right: big))
    s.flushExpression()
    let last = try #require((s.handler.body.last as? AST.Expression)?.value as? Binary)
    #expect(last.left === command && (last.right as? Keyword)?.fallback == printedAboveMark)
    #expect(s.handler.body.allSatisfy { !($0 is AST.Comment) })
}

// MARK: - Names longer than a compiler writes

/**
 The name of a variable, of a handler or of a label has 255 bytes at
 most: the compiler refuses a longer one, and so does the system when
 it loads a file. A file changed by hand can have a text where a name
 is expected, and each use of the name printed all of it: a name of
 4 KB in a file of 14 KB printed 124 MB. A longer name is read as a
 short one, with a sum of its bytes, its size and its first 64
 characters.
 */
@Test func `a name longer than a compiler writes is read as a short one`() {
    // The longest name of a compiler, and bytes that are not UTF-8, are read as before.
    let longest = String(repeating: "x", count: 255)
    #expect(Name(bytes: Array(longest.utf8)).text == longest)
    #expect(Name(bytes: [0x61, 0xff, 0x62]).text == "a\u{fffd}b" && Name(bytes: []).isEmpty)

    let long = Array(String(repeating: "x", count: 256).utf8)
    let short = Name(bytes: long).text
    #expect(short.hasPrefix("«long name ") && short.hasSuffix(", 256 bytes: \"" + String(repeating: "x", count: 64) + "…\"»"))
    #expect(short.utf8.count == 104)
    // The same bytes are the same name. Another last byte is another name, and another letter case is not.
    #expect(Name(bytes: long).text == short)
    #expect(Name(bytes: Array(long.dropLast()) + [0x79]).text != short)
    #expect(Name(bytes: Array(String(repeating: "X", count: 256).utf8)).text.lowercased() == short.lowercased())
    // A megabyte of name is as short, and no character of its start is cut in two.
    let wide = Name(bytes: Array(String(repeating: "\u{5199}", count: 400_000).utf8)).text
    #expect(wide.hasSuffix(", 1200000 bytes: \"" + String(repeating: "\u{5199}", count: 64) + "…\"»"))
}

/** Each place that reads a name gives the short one, and the first one says so. */
@Test func `a long name is short wherever it is read, and it is reported once`() throws {
    let long = bytes(String(repeating: "n", count: 300))
    let short = Name(bytes: long.bytes ?? [])
    #expect(short.text.hasSuffix(", 300 bytes: \"" + String(repeating: "n", count: 64) + "…\"»"))
    let s = try contractState(long, .binding(Binding(key: .null, value: long, next: .null)))
    #expect((s.global(0) as? Variable)?.name == short && (s.global(0) as? Variable)?.name == short)
    #expect(s.literalName(0) == short.text && s.literalName(1) == short.text)
    #expect(s.decompiler.diagnostics.map(\.message) == ["a name of 300 bytes is longer than a compiler writes: it is not printed in full"])
    #expect(long.identifier(or: "var_0") == short && long.variableName == short && long.functionName(nil).name == short)
    #expect(Label(stored: long) == .word(short))
    // A name in a pattern of an `on error` line: `on error {a, b}`.
    let pattern = try contractState()
    let list = Value.pair(Pair(head: long, tail: .pair(Pair(head: bytes("b"), tail: .null))))
    #expect(((pattern.errorReceiver(list) as? List)?.elements.first as? Variable)?.name == short)
    #expect(pattern.decompiler.diagnostics.count == 1)
    // A handler with a long name, and a long label for its parameter: `on long from x`. One report for the two.
    let labels = Value.binding(Binding(key: long, value: bytes("x"), next: .pair(Pair(empty: true))))
    // `PushUndefined`, `Return`.
    let function = Function(offset: 2, name: long, labels: labels, variables: [bytes("x")], code: [0x68, 0x0f])
    let decompiler = try Decompiler(script: CompiledScript(), options: RebuildOptions(terms: Registry.default()))
    let handler = try decompiler.function(function, [])
    #expect(handler.name == short && handler.parameters.map(\.label) == [.word(short)])
    #expect(decompiler.diagnostics.map(\.message) == ["a name of 300 bytes is longer than a compiler writes: it is not printed in full"])

    // A name that a compiler writes is whole, and nothing is reported.
    let plain = try contractState(bytes(String(repeating: "n", count: 255)))
    #expect((plain.global(0) as? Variable)?.name.text.count == 255 && plain.decompiler.diagnostics.isEmpty)
}
