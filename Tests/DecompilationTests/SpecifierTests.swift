import AST
import Bytecode
@testable import Decompilation
import Extensions
import FAS
import Foundation
import Model
import Terminology
import Testing

@Test func `every prop canonicalizes to properties`() throws {
    let s = try contractState()
    s.stack = [
        Variable(name: "documentValue"),
        Keyword(code: .four("prop")),
    ]
    s.makeSpecifier(.every)
    let specifier = try #require(s.pop() as? Specifier, "properties alias")
    let keyword = specifier.object as? Keyword
    try #require(
        keyword != nil && specifier.kind == .property && keyword?.fallback == "properties",
        "properties alias",
    )
}

@Test func `specifier stack contracts`() throws {
    let f = try contractState()
    let container = Variable(name: "values")
    let object = Keyword(fallback: "item")

    f.stack = [container, object, NumberLiteral(integer: 2)]
    f.makeSpecifier(.index)
    let index = try #require(f.pop() as? Specifier)
    let indexFrom = try #require(index.from as? NumberLiteral)
    try #require(
        index.kind == .index && index.container === container && indexFrom.integer == 2,
        "index specifier",
    )

    f.stack = [container, object, NumberLiteral(integer: 7), Keyword(code: .four("ID  "))]
    f.makeSpecifier(.key)
    let key = try #require(f.pop() as? Specifier)
    try #require(key.kind == .key && key.keyName == "id", "key specifier")

    f.stack = [container, object, NumberLiteral(integer: 1), NumberLiteral(integer: 3)]
    f.makeSpecifier(.range)
    let ranged = try #require(f.pop() as? Specifier)
    let rangedFrom = try #require(ranged.from as? NumberLiteral)
    let rangedTo = try #require(ranged.to as? NumberLiteral)
    try #require(
        ranged.kind == .range && rangedFrom.integer == 1 && rangedTo.integer == 3,
        "range specifier",
    )

    let predicate = BooleanLiteral(value: true)
    f.stack = [object, predicate]
    f.makeSpecifier(.whose)
    let whose = try #require(f.pop() as? Whose)
    try #require(whose.object === object && whose.predicate === predicate, "whose")
}

@Test func `comparison contracts`() throws {
    let s = try contractState()
    let left = NumberLiteral(integer: 1)
    let right = NumberLiteral(integer: 2)
    let cases: [(UInt8, BinaryKind)] = [
        (0, .equal), (1, .notEqual), (2, .greater), (3, .greaterEqual),
        (4, .less), (5, .lessEqual), (6, .startsWith), (7, .endsWith), (8, .contains),
    ]
    for (opcode, want) in cases {
        s.stack = [left, right]
        try s.makeComparison(opcode)
        let got = try #require(s.pop() as? Binary).op
        #expect(got == want, "comparison \(opcode)")
    }
    s.stack = [left]
    try s.makeComparison(11)
    let got = try #require(s.pop() as? Unary).op
    #expect(got == .not, "not comparison")
    // The byte 68 is no operator the tool knows. The system takes two values for it, and so does the tool.
    s.stack = [left, left, right]
    #expect(throws: ScriptError.self) {
        try s.makeComparison(12)
    }
    #expect(s.stack.count == 2 && (s.stack.last as? Keyword)?.fallback == "«unsupported comparison»")
}

/** The form of a reference by key is a constant: `id`, or `named`. */
@Test func `key forms`() throws {
    func keyName(_ form: Keyword) throws -> String {
        let s = try contractState()
        s.stack = [Variable(name: "c"), Keyword(code: .four("cobj")), StringLiteral(value: "x"), form]
        s.makeSpecifier(.key)
        return try #require(s.stack.last as? Specifier).keyName
    }
    #expect(try keyName(Keyword(code: .eight("kfrmID  "))) == "id")
    #expect(try keyName(Keyword(code: .eight("kfrmname"))) == "named")
    #expect(try keyName(Keyword(code: .four("name"))) == "named")
    #expect(try keyName(Keyword(code: .eight("zzzzname"))) == "id")
}

/**
 `{name, size} of x`: the compiler works `x` out once, so each item of
 the list is made from the very same object. `Pop` removes this object
 when the items are made, and the count of the list follows.
 */
@Test func `one object for the items of a list`() throws {
    let s = try contractState()
    let x = Variable(name: "x")
    func property(_ name: String, of container: any Expr) -> Specifier {
        Specifier(kind: .property, object: Keyword(fallback: name), container: container)
    }
    /** The list of these items, when `Pop` removes `object` above them and the count follows. */
    func list(_ items: [any Expr], removing object: any Expr) -> Specifier? {
        s.stack = items + [object]
        s.discard()
        s.beforePrevious = .pop
        return s.sharedContainer(s.stack) as? Specifier
    }
    let shared = try #require(list([property("name", of: x), property("size", of: x)], removing: x))
    #expect(shared.container === x)
    #expect((shared.object as? List)?.elements.count == 2)
    // The items keep the object. The printer does not name it in them.
    #expect(((shared.object as? List)?.elements.first as? Specifier)?.container === x)
    // One item alone, the object itself, and a part of a part.
    #expect(list([property("name", of: x)], removing: x) != nil)
    #expect(list([x, property("name", of: property("size", of: x))], removing: x) != nil)

    // Two references written one by one have two objects.
    #expect(list([property("name", of: x), property("size", of: Variable(name: "x"))], removing: x) == nil)
    // A value is not made from the object.
    #expect(list([NumberLiteral(integer: 1), property("name", of: x)], removing: x) == nil)
    // The `Pop` must be the instruction before the count.
    s.stack = [property("name", of: x), property("size", of: x), x]
    s.discard()
    s.beforePrevious = .dup
    #expect(s.sharedContainer(s.stack) == nil)
    // A `Pop` that removes another value tells nothing about the list.
    #expect(list([property("name", of: x), property("size", of: x)], removing: Variable(name: "x")) == nil)
}

/**
 The word of a command names the target of `copy` and of `set`. The
 compiler pushes its event identifier, and a container only when the
 source has one:

 ```
 copy x to duplicate          x, PushLiteral «duplicate», MakeObjectAlias, CopyData
 copy x to duplicate of y     x, y, PushLiteral «duplicate», MakeObjectAlias, CopyData
 ```
 */
@Test func `the word of a command is the target of copy and set`() throws {
    /** Pushes the word above `values`, and makes the property; `following` is the instruction after it. */
    func target(above values: [any Expr], before following: Opcode?) throws -> (state: State, made: Specifier) {
        let s = try contractState(eventIdentifier("core", "clon"))
        // The words of the script: the command has its word there.
        s.decompiler.scriptTerms = try Registry.default()
        s.stack = values
        try s.instruction(instruction(224, "PushLiteral", 0, Operand(kind: .literalIndex, value: 0)))
        // The literal is the node that it is in every other place: a value that the tool cannot write.
        #expect((s.stack.last as? Keyword)?.event == "coreclon" && (s.stack.last as? Keyword)?.fallback == "«unsupported event-identifier»")
        s.following = following
        try s.instruction(instruction(44, "MakeObjectAlias", 1))
        return try (s, #require(s.stack.last as? Specifier))
    }
    let x = Variable(name: "x")
    let y = Variable(name: "y")

    // The value that is assigned is under the word: no container.
    var (s, made) = try target(above: [x], before: .copyData)
    #expect(made.container == nil && s.stack.count == 2 && s.stack.first === x)
    #expect((made.object as? CommandWord)?.name == "duplicate" && (made.object as? CommandWord)?.code == "coreclon")
    try s.instruction(instruction(71, "CopyData", 2))
    let copy = try #require(s.handler.body.first as? Copy)
    #expect(copy.source === x && copy.target === made && !s.underflow)

    // One value more: the container.
    (s, made) = try target(above: [x, y], before: .setData)
    #expect(made.container === y && made.object is CommandWord && s.stack.count == 2 && s.stack.first === x)

    // A part of a pattern: the value under it is the one that `Dup` kept, not a container.
    let part = Specifier(kind: .index, object: Keyword(code: .four("cobj")), container: x, from: NumberLiteral(integer: 1))
    (s, made) = try target(above: [x, part], before: .setData)
    #expect(made.container == nil && s.stack.count == 3)
    try s.instruction(instruction(70, "SetData", 2))
    s.discard()
    #expect(s.patternParts.count == 1 && s.patternParts.first?.target === made && s.stack.count == 1)
    // The same part with a container above it.
    (_, made) = try target(above: [x, part, y], before: .setData)
    #expect(made.container === y)

    // Inside a block, the values of the statements around it do not count.
    s = try contractState(eventIdentifier("core", "clon"))
    s.stack = [y]
    s.open(Block(.tell(Tell(target: y))))
    s.stack.append(x)
    try s.instruction(instruction(224, "PushLiteral", 0, Operand(kind: .literalIndex, value: 0)))
    s.following = .copyData
    try s.instruction(instruction(44, "MakeObjectAlias", 1))
    #expect((s.stack.last as? Specifier)?.container == nil && s.stack.count == 3)

    // Not a target: the word takes the value under it, and it is not printed as a word of the source.
    (s, made) = try target(above: [x], before: .return)
    #expect(made.container === x && (made.object as? Keyword)?.fallback == "«unsupported event-identifier»" && s.stack.count == 1)
}
