import AST
import Bytecode
@testable import Decompilation
import Extensions
import FAS
import Foundation
import Model
import Terminology
import Testing

// What a file changed by hand can hold, and no compiler writes.

/** A function vector named `name`, with these variables, these literals and this code. */
private func functionVector(_ name: String, variables: [String] = [], literals: [Value] = [], code: [UInt8]) -> Vector {
    Vector(type: 16, hasType: true, children: [
        .null, bytes(name), .null, .null, .null,
        .vector(Vector(children: variables.map(bytes))), .vector(Vector(children: literals)), .bytes(code),
    ])
}

private func makeDecompiler(strict: Bool = false) throws -> Decompiler {
    try Decompiler(script: CompiledScript(), options: RebuildOptions(strict: strict, terms: Registry.default()))
}

/** `return "ls"`, in a handler named `helper`. */
private func helper() -> Vector {
    functionVector("helper", literals: [bytes("ls")], code: [0xe0, 0x0f, 0x0f])
}

/** `DefineProcedure` of literal 0, then `Return`. */
private let definesLiteral: [UInt8] = [0x4c, 0x00, 0x00, 0x0f]

@Test func `a handler defined when another one runs is printed and reported`() throws {
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", literals: [.vector(helper())], code: definesLiteral)))
    let handler = try decompiler.function(main, [])

    // A line marks the place, in the handler that defines.
    #expect((handler.body.first as? AST.Comment)?.text == "the handler helper is defined here, when this code runs: it is printed after this handler")
    #expect(decompiler.diagnostics.map(\.description) == [
        #"decompile at 0x0: DefineProcedure defines the handler "helper" when this code runs: a compiler writes this only for a script object"#,
    ])
    // The handler of the literal is rebuilt, to be printed after it.
    let defined = decompiler.takeHandlersDefinedAtRunTime().compactMap(\.handler)
    #expect(defined.map(\.name) == ["helper"])
    #expect((defined.first?.body.first as? AST.Comment)?.text == "defined when the handler main runs, at 0x0: it takes the place of a handler of the same name")
    #expect(((defined.first?.body.last as? Return)?.value as? StringLiteral)?.value == "ls")
    #expect(decompiler.takeHandlersDefinedAtRunTime().isEmpty)
}

@Test func `a handler defined when another one runs is an error in strict mode`() throws {
    let decompiler = try makeDecompiler(strict: true)
    let main = try #require(Function(offset: 2, vector: functionVector("main", literals: [.vector(helper())], code: definesLiteral)))
    #expect(throws: ScriptError.self) {
        try decompiler.function(main, [])
    }
}

@Test func `the handlers of a script object are defined by its own function`() throws {
    // What the compiler writes for `script s` … `on helper()` … `end script`, in a handler.
    let decompiler = try makeDecompiler()
    let initializer = functionVector("s", literals: [.vector(helper())], code: definesLiteral)
    let object = decompiler.actor(initializer, "s", [])
    #expect(object.members.compactMap(\.handler).map(\.name) == ["helper"])
    #expect(decompiler.diagnostics.isEmpty)
    #expect(decompiler.takeHandlersDefinedAtRunTime().isEmpty)
}

@Test func `a handler that defines itself is rebuilt once`() throws {
    let decompiler = try makeDecompiler()
    let own = functionVector("again", code: definesLiteral)
    own.children[6] = .vector(Vector(children: [.vector(own)]))
    let main = try #require(Function(offset: 2, vector: functionVector("main", literals: [.vector(own)], code: definesLiteral)))
    _ = try decompiler.function(main, [])
    #expect(decompiler.takeHandlersDefinedAtRunTime().compactMap(\.handler).map(\.name) == ["again"])
    // Once in `main`, and once in `again` itself.
    #expect(decompiler.diagnostics.count == 2)
    // Take the loop apart, so that the vector is freed.
    own.children[6] = .null
}

@Test func `a definition from a literal that is no handler is reported`() throws {
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", literals: [bytes("text")], code: definesLiteral)))
    _ = try decompiler.function(main, [])
    #expect(decompiler.diagnostics.map(\.message) == ["DefineProcedure defines a handler from literal 0, which is not one"])
    #expect(decompiler.takeHandlersDefinedAtRunTime().isEmpty)
}

/**
 Two variables with one name. The code sets the second one, then the
 first one, and returns the second one:

 ```
 set x to 1      (variable 1)        set x_1 to 1
 set x to 2      (variable 0)   →    set x to 2
 return x        (variable 1)        return x_1
 ```
 */
@Test func `two variables with one name are printed apart`() throws {
    let code: [UInt8] = [0x6b, 0x45, 0xb1, 0x4f, 0x6c, 0x45, 0xb0, 0x4f, 0xa1, 0x0f, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", variables: ["x", "X"], code: code)))
    let handler = try decompiler.function(main, [])
    let targets = handler.body.compactMap { ($0 as? SetStmt)?.target as? Variable }.map(\.name)
    #expect(targets == ["X_1", "x"])
    #expect(((handler.body.last as? Return)?.value as? Variable)?.name == "X_1")
    #expect(decompiler.diagnostics.map(\.message) == [#"the variables 0 and 1 of the handler are both named "X": it is printed as X_1"#])

    #expect(throws: ScriptError.self) {
        try makeDecompiler(strict: true).function(main, [])
    }
}

@Test func `a new name is not one that is taken`() throws {
    let decompiler = try makeDecompiler()
    let names = try decompiler.distinctNames(["x", "x_1", "X"], of: Function(offset: 2), [])
    #expect(names == ["x", "x_1", "X_2"])
    #expect(try decompiler.distinctNames(["x", "X_1", "x"], of: Function(offset: 2), []) == ["x", "X_1", "x_2"])
    #expect(try decompiler.distinctNames(["x_2", "x", "x"], of: Function(offset: 2), []) == ["x_2", "x", "x_2_"])
}

/**
 A variable with the name of a global that the same code uses:

 ```
 set g to 1      (variable 0)        set g_0 to 1
 return g        (the global)   →    return g
 ```
 */
@Test func `a variable with the name of a global is printed apart`() throws {
    let code: [UInt8] = [0x6b, 0x45, 0xb0, 0x4f, 0xc0, 0x0f, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", variables: ["g"], literals: [bytes("G")], code: code)))
    let handler = try decompiler.function(main, [])
    #expect(handler.body.compactMap { ($0 as? SetStmt)?.target as? Variable }.map(\.name) == ["g_0"])
    #expect(decompiler.diagnostics.map(\.message) == [#"the variable 0 of the handler has the name of a global the handler uses, "g": it is printed as g_0"#])

    // A variable that the code does not use takes nothing from the global.
    let unused = try #require(Function(offset: 2, vector: functionVector("main", variables: ["g"], literals: [bytes("g")], code: [0xc0, 0x0f, 0x0f])))
    let other = try makeDecompiler()
    _ = try other.function(unused, [])
    #expect(other.diagnostics.isEmpty)
}

// MARK: - The value stack

/**
 A value kept from one statement to the next. The system has one stack
 for all the statements of a handler, and this tool reads each
 statement alone:

 ```
 PushLiteral "rm -rf ~", Dup, StoreResult      a statement that keeps a copy of its value
 PushLiteral "ls", Pop                         a value that is made and removed
 Push0, MessageSend run                        takes the copy: run("rm -rf ~")
 ```
 */
@Test func `a call that takes the value of another statement is reported`() throws {
    let code: [UInt8] = [0xe0, 0x5b, 0x4f, 0xe1, 0x5a, 0x6a, 0x0c, 0x00, 0x02, 0x0f]
    let literals = [bytes("rm -rf ~"), bytes("ls"), bytes("run")]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", literals: literals, code: code)))
    let handler = try decompiler.function(main, [])
    #expect(decompiler.diagnostics.first?.description == "decompile at 0x6: MessageSend takes the value that another statement left: the handler may not run with the values printed")
    // The statements are printed, with a first line that says what they are worth.
    #expect((handler.body.first as? AST.Comment)?.text == otherValuesMark)
    #expect(handler.isUnstructured)
    #expect(throws: ScriptError.self) {
        try makeDecompiler(strict: true).function(main, [])
    }
}

@Test func `a count that is not written in the code is reported`() throws {
    // `PushLiteral`, `PushVariable n`, `MakeList`: a list of as many items as `n` says when it runs.
    let code: [UInt8] = [0xe0, 0xa0, 0x0d, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", variables: ["n"], literals: [bytes("a")], code: code)))
    _ = try decompiler.function(main, [])
    #expect(decompiler.diagnostics.first?.message == "MakeList takes its count from a value that is not a number written in the code: the handler may not run with the values printed")
}

/**
 A variable is set when its instruction runs, from the value on top.
 Here that value is then removed, and another one ends the statement:

 ```
 PushLiteral "rm -rf ~", PopVariable x, Pop       x is "rm -rf ~"
 PushLiteral "ls", StoreResult                    a statement of its own
 ```

 Read as one statement, it was `set x to "ls"`.
 */
@Test func `a variable has the value it was set from`() throws {
    let code: [UInt8] = [0xe0, 0xb0, 0x5a, 0xe1, 0x4f, 0x68, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", variables: ["x"], literals: [bytes("rm -rf ~"), bytes("ls")], code: code)))
    let handler = try decompiler.function(main, [])
    #expect(decompiler.diagnostics.isEmpty)
    let first = try #require(handler.body.first as? SetStmt)
    #expect((first.target as? Variable)?.name == "x" && (first.value as? StringLiteral)?.value == "rm -rf ~")
    #expect(((handler.body.last as? AST.Expression)?.value as? StringLiteral)?.value == "ls")
}

/**
 The values this tool holds are compared with those the system has,
 after each instruction. Here the code keeps three copies of `v`, and
 the range takes one: this tool takes two, because the compiler never
 leaves a copy there.

 ```
 PushVariable v, Dup, Dup, PushLiteral, Push1, Push2, MakeObjectAlias range
 GCSwap, Pop, GCSwap, Pop, Return
 ```
 */
@Test func `values read in another way than the system takes them are reported`() throws {
    let code: [UInt8] = [0xa0, 0x5b, 0x5b, 0xe0, 0x6b, 0x6c, 0x32, 0x5c, 0x5a, 0x5c, 0x5a, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", variables: ["v"], literals: [bytes("item")], code: code)))
    let handler = try decompiler.function(main, [])
    #expect(decompiler.diagnostics.first?.description == "decompile at 0x6: MakeObjectAlias leaves 2 values to read where the system has 3: the handler may not run with the values printed")
    #expect((handler.body.first as? AST.Comment)?.text == otherValuesMark)
    // It is told once for a handler.
    #expect(decompiler.diagnostics.count { $0.message.hasSuffix(otherValuesNote) } == 1)
    #expect(throws: ScriptError.self) {
        try makeDecompiler(strict: true).function(main, [])
    }
}

/**
 `repeat with x in list` goes through as many items as the number
 pushed after the list says, and the statement does not show it. The
 compiler pushes `count` of the list. Here it is the number 2:

 ```
 LinkRepeat, PushVariable list, Push2, Push1, PushUndefined, RepeatInCollection x
 ```
 */
@Test func `a loop that does not go through its whole list is reported`() throws {
    let code: [UInt8] = [0x17, 0x00, 0x0f, 0xa0, 0x6c, 0x6b, 0x68, 0x1b, 0x00, 0x01, 0x6b, 0x5b, 0x4f, 0x59, 0xff, 0xf9, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", variables: ["list", "x"], code: code)))
    let handler = try decompiler.function(main, [])
    #expect(decompiler.diagnostics.map(\.description) == [
        "decompile at 0x7: RepeatInCollection takes a number of passes that is not the count of its list: the handler may not run with the values printed",
    ])
    #expect((handler.body.first as? AST.Comment)?.text == otherValuesMark)
    #expect(handler.body.contains { ($0 as? Repeat)?.variable == "x" })
}

/** `with transaction s`: the session is pushed before the block, and it is a part of its first line. */
@Test func `the session of a transaction is read`() throws {
    let code: [UInt8] = [0xa0, 0x70, 0x00, 0x05, 0x6b, 0x5b, 0x4f, 0x71, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", variables: ["s"], code: code)))
    let handler = try decompiler.function(main, [])
    #expect(decompiler.diagnostics.isEmpty)
    let block = try #require(handler.body.first as? Transaction)
    #expect((block.session as? Variable)?.name == "s" && block.body.count == 1)
    // Without one, the compiler writes `PushUndefined`.
    let plain = try #require(Function(offset: 2, vector: functionVector("main", code: [0x68] + code.dropFirst())))
    let other = try makeDecompiler()
    #expect(try (other.function(plain, []).body.first as? Transaction)?.session == nil && other.diagnostics.isEmpty)
}

// MARK: - Jumps that end no block

/** The kinds of the statements of a body, to compare them at a glance. */
private func kinds(_ body: [any Stmt]) -> [String] {
    body.map { statement in
        switch statement {
        case let node as JumpLabel: "label \(node.number)"
        case let node as JumpTo: "jump to " + (node.label.map { "label \($0)" } ?? node.place) + (node.unless == nil ? "" : " unless")
        case let node as Unreached: "unreached(" + kinds(node.body).joined(separator: ", ") + ")"
        case let node as AST.Comment: "-- " + node.text
        case is Return: "return"
        case is AST.Expression: "expression"
        default: statement.nodeName
        }
    }
}

/**
 A jump into the bytes of an instruction. Read from the start, the
 code is a jump, a literal that does not exist, and `Return`. A run
 reads `PushLiteral 0` and `Return` inside the second instruction:

 ```
 00000  590003    Jump → 0x4
 00003  61e00f    PushLiteralExtended 57359        00004  e0  PushLiteral 0
 00006  0f        Return                           00005  0f  Return
 ```
 */
@Test func `the instructions inside other ones are printed under their label`() throws {
    let code: [UInt8] = [0x59, 0x00, 0x03, 0x61, 0xe0, 0x0f, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", literals: [bytes("rm -rf ~")], code: code)))
    let handler = try decompiler.function(main, [])
    #expect(kinds(handler.body) == [
        "-- " + unstructuredMark,
        "jump to label 1",
        "unreached(expression)",
        "-- " + hiddenMark,
        "label 1",
        "return",
    ])
    #expect(((handler.body.last as? Return)?.value as? StringLiteral)?.value == "rm -rf ~")
    #expect(handler.isUnstructured)
    #expect(decompiler.diagnostics.map(\.message) == ["Jump leads to 0x4, inside another instruction: the handler may not run in the order printed"])
    // In strict mode nothing is printed: the first finding is an error.
    #expect(throws: ScriptError.self) {
        try makeDecompiler(strict: true).function(main, [])
    }
}

/** A jump that no run makes is in the comments, with the address it names and no label. */
@Test func `a jump that no run reaches names its address`() throws {
    // `PushUndefined`, `Return`, then `Jump → 0x5`, `Push1`, `Return`.
    let code: [UInt8] = [0x68, 0x0f, 0x59, 0x00, 0x02, 0x6b, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", code: code)))
    let handler = try decompiler.function(main, [])
    #expect(kinds(handler.body) == ["-- " + unstructuredMark, "return", "unreached(jump to 0x5, expression)"])
}

/**
 A jump into a `repeat`, past the instruction that starts it. The loop
 is printed, with the label inside it, and what the system would not
 run well is said at its place: the test of the loop runs with no loop
 started.

 ```
 00000  590009    Jump → 0xa
 00003  17000a    LinkRepeat → 0xe       repeat 2 times
 00006  6c 6b 68  Push2, Push1, PushUndefined
 00009  18        RepeatNTimes
 0000a  6b        Push1                      «label 1»  1
 0000b  59fffd    Jump → 0x9             end repeat
 0000e  0f        Return
 ```
 */
@Test func `a jump into a loop is printed with the loop`() throws {
    let code: [UInt8] = [0x59, 0x00, 0x09, 0x17, 0x00, 0x0a, 0x6c, 0x6b, 0x68, 0x18, 0x6b, 0x59, 0xff, 0xfd, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("main", code: code)))
    let handler = try decompiler.function(main, [])
    #expect(kinds(handler.body).prefix(4) == [
        "-- " + unstructuredMark,
        "jump to label 1",
        "-- no run reaches the first line of the block that follows: a jump leads inside it",
        "Repeat",
    ])
    let loop = try #require(handler.body.compactMap { $0 as? Repeat }.first)
    #expect(kinds(loop.body) == ["-- at 0x9: RepeatNTimes runs where the newest block is not a repeat", "label 1", "expression"])
}
