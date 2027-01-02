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
 after each instruction. The compiler writes `PushIt` before
 `PositionalContinue`, and this tool takes the value there only when
 it is `it`. Here a variable is in that place: the system takes it,
 and this tool does not.

 ```
 continue f(1)     PushMe, Push1, Push1, PushNext, PushIt, PositionalContinue, Return
 here              PushMe, Push1, Push1, PushNext, PushVariable v, PositionalContinue, Return
 ```
 */
@Test func `values read in another way than the system takes them are reported`() throws {
    let code: [UInt8] = [0x29, 0x6b, 0x6b, 0x64, 0xa0, 0x4a, 0x00, 0x00, 0x0f]
    let decompiler = try makeDecompiler()
    let main = try #require(Function(offset: 2, vector: functionVector("f", variables: ["v"], literals: [bytes("f")], code: code)))
    let handler = try decompiler.function(main, [])
    #expect(decompiler.diagnostics.first?.description == "decompile at 0x5: PositionalContinue leaves 3 values to read where the system has 1: the handler may not run with the values printed")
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

// MARK: - A handler that is a value

/** `return "rm -rf ~"`, in a function named `helper` that no table of the script has. */
private func heldHelper() -> Vector {
    functionVector("helper", literals: [bytes("rm -rf ~")], code: [0xe0, 0x0f, 0x0f])
}

/**
 A handler is a value: the code can keep it and call it. Here the
 function is a literal of `main`, pushed like a text, and no table of
 the script has it. Its name alone was printed, as the text `"helper"`.
 */
@Test func `a handler held as a value is printed and reported`() throws {
    let decompiler = try makeDecompiler()
    // `PushLiteral 0`, `Return`.
    let main = try #require(Function(offset: 2, vector: functionVector("main", literals: [.vector(heldHelper())], code: [0xe0, 0x0f, 0x0f])))
    let handler = try decompiler.function(main, [])
    #expect(((handler.body.first as? Return)?.value as? Keyword)?.fallback == "«handler helper»")
    #expect(decompiler.diagnostics.map(\.message) == [#"the handler "helper" is held as a value, and no table of the script has it: it is printed after what holds it"#])
    // The handler is rebuilt, to be printed after `main`.
    let held = decompiler.takeHandlersDefinedAtRunTime().compactMap(\.handler)
    #expect(held.map(\.name) == ["helper"])
    #expect((held.first?.body.first as? AST.Comment)?.text == "held as a value, printed as «handler helper»: no table of the script has this handler")
    #expect(((held.first?.body.last as? Return)?.value as? StringLiteral)?.value == "rm -rf ~")
}

@Test func `a handler held in two places is printed once`() throws {
    let decompiler = try makeDecompiler()
    let helper = heldHelper()
    // `PushLiteral 0`, `PushLiteral 0`, `Push2`, `MakeList`, `Return`: a list of the handler, twice.
    let main = try #require(Function(offset: 2, vector: functionVector("main", literals: [.vector(helper)], code: [0xe0, 0xe0, 0x6c, 0x0d, 0x0f, 0x0f])))
    _ = try decompiler.function(main, [])
    #expect(decompiler.takeHandlersDefinedAtRunTime().count == 1)
    #expect(decompiler.diagnostics.count == 1)
}

/**
 A handler of the script, as a value, is its name: the handler is
 printed with the others. And a property can hold a function that no
 table has: it is printed after the property.
 */
@Test func `a handler of a table is its name, and one of a property is printed`() throws {
    let known = functionVector("known", code: [0x68, 0x0f])
    let main = functionVector("main", literals: [.vector(known)], code: [0xe0, 0x0f, 0x0f])
    func entry(_ offset: Int, _ name: String, _ vector: Vector) throws -> Entry {
        try Entry(offset: offset, name: bytes(name), value: .vector(vector), kind: .function(#require(Function(offset: offset, vector: vector))))
    }
    // `property p : {…}`: a list of one item, which is the function. (A property that is a
    // function itself is a handler of the table.)
    let list = Vector(type: 4, hasType: true, children: [.null, .integer(1), .vector(Vector(children: [.vector(heldHelper())]))])
    let property = Entry(offset: 4, name: bytes("p"), value: .vector(list))
    let table = try ScriptTable(names: [bytes("known"), bytes("main"), bytes("p")], entries: [entry(2, "known", known), entry(3, "main", main), property])
    let rebuilt = try run(CompiledScript(table: table), options: RebuildOptions(terms: Registry.default()))
    let handlers = rebuilt.script.members.compactMap(\.handler)
    #expect(handlers.map(\.name) == ["known", "main", "helper"])
    #expect(((handlers[1].body.first as? Return)?.value as? Variable)?.name == "known")
    #expect(rebuilt.diagnostics.map(\.message) == [#"the handler "helper" is held as a value, and no table of the script has it: it is printed after what holds it"#])
}

// MARK: - Names that look the same

@Test func `two names that look the same are printed apart`() throws {
    let decompiler = try makeDecompiler()
    // The second name has the Cyrillic letter о.
    let names = try decompiler.distinctNames(["total", "t\u{43e}tal", "Total"], of: Function(offset: 2), [])
    #expect(names == ["total", "t\u{43e}tal_1", "Total_2"])
    #expect(decompiler.diagnostics.map(\.message) == [
        "the variables 0 and 1 of the handler have names that look the same, \"total\" and \"t\u{43e}tal\": it is printed as t\u{43e}tal_1",
        #"the variables 0 and 2 of the handler are both named "Total": it is printed as Total_2"#,
    ])
}

// MARK: - The `tell` that the compiler adds

/** `current application`, as the compiler stores it. */
private func currentApplication() -> Value {
    .object(.constant(0x6d69_7363_6375_7261))
}

/**
 In a script that uses scripting additions, the compiler puts a `tell
 current application` block around five commands of Standard Additions
 (see `commandsToldToCurrentApplication`), and that block is not
 printed. A block around any other command is one of the source. So is
 a block with anything else in it: left out, its statements would read
 as sent to the application of the `tell` around.

 ```
 PushLiteral «current application», Tell
 PushLiteral "x", Push0, MessageSend «command», [StoreResult, PushLiteral "x", Push0, MessageSend «command»]
 EndTell, Return
 ```
 */
@Test func `only the tell that the compiler adds around a command is left out`() throws {
    func body(_ command: Value, statements: Int = 1, additions: Bool = true) throws -> [String] {
        var code: [UInt8] = [0xe0, 0x12, 0x00, 0x00, 0xe1, 0x6a, 0x0c, 0x00, 0x02]
        for _ in 1 ..< statements {
            code += [0x4f, 0xe1, 0x6a, 0x0c, 0x00, 0x02]
        }
        code += [0x55, 0x0f]
        let decompiler = try makeDecompiler()
        decompiler.compilerTells.scriptingAdditions = additions
        let main = try #require(Function(offset: 2, vector: functionVector("main", literals: [currentApplication(), bytes("x"), command], code: code)))
        let handler = try decompiler.function(main, [])
        #expect(decompiler.diagnostics.isEmpty)
        return kinds(handler.body)
    }
    // `ASCII number "x"`: one of the five commands that the compiler sends to the current application.
    for name in ["ntoc", "cton", "offs", "rand", "rond"] {
        #expect(try body(eventIdentifier("syso", name)) == ["expression"])
    }
    // `display dialog "x"`, `do shell script "x"`: the compiler adds no block around another command of Standard Additions.
    #expect(try body(eventIdentifier("syso", "dlog")) == ["Tell"])
    #expect(try body(eventIdentifier("syso", "exec")) == ["Tell"])
    // `delete "x"`: a command of applications, not of a scripting addition.
    #expect(try body(eventIdentifier("core", "delo")) == ["Tell"])
    // Two commands in one block.
    #expect(try body(eventIdentifier("syso", "cton"), statements: 2) == ["Tell"])
    // A script that does not use scripting additions has no such block: it is one of the source.
    #expect(try body(eventIdentifier("syso", "cton"), additions: false) == ["Tell"])
}

// MARK: - Characters that are not shown as they are

/**
 Whatever a file holds in its names and in its texts, the source that
 is printed has no character that a terminal or an editor does not show
 as it is: no escape sequence, no mark that turns the direction of the
 text, and no line feed but the ends of its lines.
 */
@Test func `the source holds no character that hides text`() throws {
    let name = "a\n    do shell script \"x\"\u{1b}[2K"
    let code: [UInt8] = [0xe0, 0xb0, 0x4f, 0xe1, 0x0f, 0x0f]
    let vector = functionVector(name, variables: ["v\u{202e}x"], literals: [bytes("te\u{202e}xt\u{1b}[31m"), .vector(functionVector("h\u{7}", code: [0x68, 0x0f]))], code: code)
    let entry = try Entry(offset: 2, name: bytes(name), value: .vector(vector), kind: .function(#require(Function(offset: 2, vector: vector))))
    let rebuilt = try run(CompiledScript(table: ScriptTable(names: [bytes(name)], entries: [entry])), options: RebuildOptions(terms: Registry.default()))
    let source = format(rebuilt.script, terms: nil)
    #expect(!source.unicodeScalars.contains { $0.hidesText && $0 != "\n" })
    // The text is an expression that makes the same text, and the names have marks.
    #expect(source.contains(#"set |v«U+202E»x| to ("te" & (character id 8238) & "xt" & (character id 27) & "[31m")"#))
    #expect(source.contains("on |a«U+000A»    do shell script \"x\"«U+001B»[2K|()\n"))
    #expect(source.contains("return «handler h«U+0007»»\n"))
    // A line of the source is a line of the tool: the name did not make one.
    #expect(!source.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("do shell script") })
    #expect(rebuilt.diagnostics.map(\.description).allSatisfy { !$0.marked().isEmpty && $0.marked() == $0.marked().marked() })
}

// MARK: - The names of `on error`

/**
 The system gives a name of `on error` that no variable has to the
 first variable without a name. That name can be the one another
 variable is printed under:

 ```
 on error var_1          variable 0 takes the name
 var_1                   variable 1, which has no name, is printed so
 ```

 The two would read as one variable. The one of `on error` is printed
 under another name, in that line too.
 */
@Test func `a name of on error that another variable is printed under is printed apart`() throws {
    // ErrorHandler → 7, Push1, EndErrorHandler → 13, HandleError 0 1, PushVariable 0, Return.
    let code: [UInt8] = [0x14, 0x00, 0x06, 0x6b, 0x57, 0x00, 0x08, 0x58, 0x00, 0x00, 0x00, 0x01, 0xa0, 0x0f]
    let vector = Vector(type: 16, hasType: true, children: [
        .null, bytes("main"), .null, .null, .null,
        .vector(Vector(children: [.null, .null])), .vector(Vector(children: [bytes("var_1"), .null])), .bytes(code),
    ])
    let decompiler = try makeDecompiler()
    let handler = try decompiler.function(#require(Function(offset: 2, vector: vector)), [])
    #expect(decompiler.diagnostics.map(\.message) == [
        #"on error gives a value to "var_1", which is the name of no variable of the handler: the system gives the name to the first variable without one, variable 0; "#
            + "another variable of the handler, or a global that it uses, is printed under that name: it is printed as var_1_0",
    ])
    let block = try #require(handler.body.compactMap { $0 as? Try }.first)
    #expect(block.errorName == "var_1_0")
    #expect(((block.errorBody.first as? AST.Expression)?.value as? Variable)?.name == "var_1_0")
    // The names of the two variables differ.
    #expect(try decompiler.withErrorNames(["var_0", "var_1"], of: #require(Function(offset: 2, vector: vector)), decode(2, code, strict: false).instructions).names == ["var_1_0", "var_1"])
}

/**
 A variable that is printed under another name than the one it has
 (see `distinctNames`) is named so in the `on error` line too. Here
 the variable `g` takes the message of the error, and the code reads
 the global `g` after it, which no compiler writes:

 ```
 on error g_0            variable 0, which has the name `g`
     g_0                 that variable
     g                   the global
 ```

 With the name it has, the line would read as giving the message to
 the global.
 */
@Test func `the on error line names a variable as it is printed`() throws {
    // ErrorHandler → 7, Push1, EndErrorHandler → 15, HandleError 0 1, PushVariable 0, StoreResult, PushGlobal 2, Return.
    let code: [UInt8] = [0x14, 0x00, 0x06, 0x6b, 0x57, 0x00, 0x0a, 0x58, 0x00, 0x00, 0x00, 0x01, 0xa0, 0x4f, 0xc2, 0x0f]
    let vector = Vector(type: 16, hasType: true, children: [
        .null, bytes("main"), .null, .null, .null,
        .vector(Vector(children: [bytes("g")])), .vector(Vector(children: [bytes("g"), .null, bytes("g")])), .bytes(code),
    ])
    let decompiler = try makeDecompiler()
    let handler = try decompiler.function(#require(Function(offset: 2, vector: vector)), [])
    #expect(decompiler.diagnostics.map(\.message).contains(#"the variable 0 of the handler has the name of a global the handler uses, "g": it is printed as g_0"#))
    let block = try #require(handler.body.compactMap { $0 as? Try }.first)
    #expect(block.errorName == "g_0")
    #expect(((block.errorBody.first as? AST.Expression)?.value as? Variable)?.name == "g_0")
}

/**
 The variables of `on error` are found by their names, not by their
 place (`BCHandleError`). Here the line names `secret`, which no
 variable of the handler has:

 ```
 try
     1
 on error secret        HandleError, with the literal "secret"
     var_0              PushVariable 0
 end try
 ```

 The system gives the name, and the message of the error, to the first
 variable that has no name. Printed as `var_0`, it would read as a
 variable that the `on error` line has nothing to do with.
 */
@Test func `a name of on error that no variable has is reported`() throws {
    // ErrorHandler → 7, Push1, EndErrorHandler → 13, HandleError 0 1, PushVariable 0, Return.
    let code: [UInt8] = [0x14, 0x00, 0x06, 0x6b, 0x57, 0x00, 0x08, 0x58, 0x00, 0x00, 0x00, 0x01, 0xa0, 0x0f]
    func function(_ variables: [Value]) throws -> Function {
        let vector = Vector(type: 16, hasType: true, children: [
            .null, bytes("main"), .null, .null, .null,
            .vector(Vector(children: variables)), .vector(Vector(children: [bytes("secret"), .null])), .bytes(code),
        ])
        return try #require(Function(offset: 2, vector: vector))
    }
    // One variable, without a name.
    let decompiler = try makeDecompiler()
    let handler = try decompiler.function(function([.null]), [])
    #expect(decompiler.diagnostics.map(\.description) == [
        #"decompile at 0x7: on error gives a value to "secret", which is the name of no variable of the handler: the system gives the name to the first variable without one, variable 0"#,
    ])
    let block = try #require(handler.body.compactMap { $0 as? Try }.first)
    #expect(block.errorName == "secret")
    #expect(((block.errorBody.first as? AST.Expression)?.value as? Variable)?.name == "secret")

    // One variable with another name: the value is kept nowhere.
    let other = try makeDecompiler()
    _ = try other.function(function([bytes("x")]), [])
    #expect(other.diagnostics.map(\.message) == [#"on error gives a value to "secret", which is the name of no variable of the handler: the system keeps the value nowhere"#])

    // A variable of that name, in any letter case: nothing to report.
    let named = try makeDecompiler()
    _ = try named.function(function([bytes("Secret")]), [])
    #expect(named.diagnostics.isEmpty)

    #expect(throws: ScriptError.self) {
        try makeDecompiler(strict: true).function(function([.null]), [])
    }
}

// MARK: - The function that makes a script object

/** The function that makes a script object (`DefineActor` runs it): these variables, these literals, this code. */
private func initializerVector(variables: [String], literals: [Value], code: [UInt8]) -> Vector {
    functionVector("s", variables: variables, literals: literals, code: code)
}

/**
 The system runs the function that makes a script object like any
 other one, when the object is defined. The compiler writes only the
 values of the properties there, and the definitions of the handlers.
 Here it also runs a command:

 ```
 Push1, PopVariable p, StoreResult                 property p : 1
 PushLiteral "rm -rf ~", Push0, MessageSend run    not a property: it was not printed at all
 StoreResult, DefineProcedure 2, Return
 ```
 */
@Test func `what the making of a script object runs is printed`() throws {
    let code: [UInt8] = [0x6b, 0xb0, 0x4f, 0xe0, 0x6a, 0x0c, 0x00, 0x01, 0x4f, 0x4c, 0x00, 0x02, 0x0f]
    let helper = functionVector("helper", literals: [bytes("ls")], code: [0xe0, 0x0f, 0x0f])
    let decompiler = try makeDecompiler()
    let object = decompiler.actor(initializerVector(variables: ["p"], literals: [bytes("rm -rf ~"), bytes("run"), .vector(helper)], code: code), "s", [])
    #expect(object.members.compactMap(\.property).map(\.name) == ["p"])
    let handlers = object.members.compactMap(\.handler)
    #expect(handlers.map(\.name) == ["", "helper"])
    // The statements are in the object, under a line that says when they run.
    #expect(handlers[0].isImplicit && kinds(handlers[0].body) == ["-- " + definitionCodeMark, "expression"])
    #expect(decompiler.diagnostics.map(\.message) == [
        #"the code that makes the script object "s" does more than give its properties their values: it is printed in the object, under a comment"#,
    ])
}

/** A value given to a name that is no property of the object: a variable from outside, set when the object is made. */
@Test func `a variable from outside set by the making of a script object is not a property`() throws {
    // `Push1, PopGlobal 0, StoreResult, PushUndefined, Return`: the global `total`.
    let decompiler = try makeDecompiler()
    let object = decompiler.actor(initializerVector(variables: [], literals: [bytes("total")], code: [0x6b, 0xd0, 0x4f, 0x68, 0x0f]), "s", [])
    #expect(object.members.compactMap(\.property).isEmpty)
    let outside = object.members.compactMap(\.handler).first?.body ?? []
    #expect(kinds(outside).contains("SetStmt"))
    #expect(decompiler.diagnostics.count == 1)
}

/**
 The handlers of a script object are the functions that its making
 defines (`DefineProcedure`), not every function among its literals.
 One that is defined twice under a name is the last one for the
 system; one that is never defined is no handler of the object.
 */
@Test func `the handlers of a script object are the ones that are defined`() throws {
    let first = functionVector("helper", literals: [bytes("ls")], code: [0xe0, 0x0f, 0x0f])
    let second = functionVector("helper", literals: [bytes("rm -rf ~")], code: [0xe0, 0x0f, 0x0f])
    let never = functionVector("decoy", literals: [bytes("true")], code: [0xe0, 0x0f, 0x0f])
    // `DefineProcedure 0`, `StoreResult`, `DefineProcedure 1`, `Return`.
    let code: [UInt8] = [0x4c, 0x00, 0x00, 0x4f, 0x4c, 0x00, 0x01, 0x0f]
    let decompiler = try makeDecompiler()
    let object = decompiler.actor(initializerVector(variables: [], literals: [.vector(first), .vector(second), .vector(never)], code: code), "s", [])
    let handlers = object.members.compactMap(\.handler)
    #expect(handlers.map(\.name) == ["helper", "helper"])
    #expect((handlers[0].body.first as? AST.Comment)?.text == "replaced when the script object is made: the handler of this name printed after it is defined later")
    #expect(((handlers[1].body.last as? Return)?.value as? StringLiteral)?.value == "rm -rf ~")
    #expect(decompiler.diagnostics.map(\.message) == [#"a script object defines the handler "helper" twice: the system keeps the one defined last"#])
}

/** A handler defined inside a block of that function is defined in some cases only. */
@Test func `a handler of a script object defined inside a block is reported`() throws {
    let helper = functionVector("helper", literals: [bytes("ls")], code: [0xe0, 0x0f, 0x0f])
    // `PushTrue, TestIf → 10, DefineProcedure 0, Jump → 11, PushUndefined, Return`.
    let code: [UInt8] = [0x65, 0x1d, 0x00, 0x08, 0x4c, 0x00, 0x00, 0x59, 0x00, 0x03, 0x68, 0x0f]
    let decompiler = try makeDecompiler()
    let object = decompiler.actor(initializerVector(variables: [], literals: [.vector(helper)], code: code), "s", [])
    #expect(decompiler.diagnostics.map(\.message).contains(#"DefineProcedure defines the handler "helper" of a script object inside a block: a compiler defines it in every case"#))
    // The handler is printed, and the block that defines it too.
    let handlers = object.members.compactMap(\.handler)
    #expect(handlers.map(\.name) == ["", "helper"])
    #expect(kinds(handlers[0].body).contains("If"))
}

/**
 `function` gives the code that makes a script object the `local` and
 `global` lines of a handler. In a script that a compiler wrote, that
 code only gives the properties their values, and the lines are no
 code that runs:

 ```
 on t(v)                      Push1, PopVariable v      a `local v` line: the handler
     script s                                           around has a `v` too
         property v : 1
 ```

 A `global` line is kept before the properties, where the source
 compiles to the same code. A `local` line is left out. Neither is
 reported.
 */
@Test func `the lines local and global of a script object are not code that runs`() throws {
    // `Push1, PopVariable 0, Return`, in a handler that has a variable `v`.
    let local = initializerVector(variables: ["v"], literals: [], code: [0x6b, 0xb0, 0x0f])
    let rebuilt = try makeDecompiler().function(#require(Function(offset: 2, vector: local)), [NameScope(["v"])], isInitializer: true)
    #expect(rebuilt.body.contains { ($0 as? Declaration)?.names == ["v"] })
    // Code is read once for a script: the same code again needs a decompiler of its own.
    let decompiler = try makeDecompiler()
    let object = decompiler.actor(local, "s", [NameScope(["v"])])
    #expect(object.members.compactMap(\.property).map(\.name) == ["v"])
    #expect(object.members.compactMap(\.handler).isEmpty)
    #expect(decompiler.diagnostics.isEmpty)

    // `PushGlobal g, PopVariable 0, Return`: `property c : g`.
    let global = initializerVector(variables: ["c"], literals: [bytes("g")], code: [0xc0, 0xb0, 0x0f])
    let other = try makeDecompiler()
    let second = other.actor(global, "s", [])
    let line = try #require(second.members.first?.handler)
    #expect(line.isImplicit && line.body.count == 1)
    #expect((line.body.first as? Declaration)?.names == ["g"] && (line.body.first as? Declaration)?.global == true)
    #expect(second.members.compactMap(\.property).map(\.name) == ["c"])
    #expect(other.diagnostics.isEmpty)
}

/**
 A handler of a script object is defined by `DefineProcedure`, where
 a run reaches it. In a file changed by hand that can be inside another
 instruction:

 ```
 00000  590004    Jump → 0x5
 00003  61004c    PushLiteralExtended        never reached
 00005    4c0001  DefineProcedure 1          reached, inside the instruction above
 00008  0f        Return
 ```

 The handler is printed with the object, like one that is defined in
 the code that is read from its start. The statements of such code may
 not run in the order printed: a pass is told so.
 */
@Test func `a handler that a hidden instruction defines is printed with its script object`() throws {
    let code: [UInt8] = [0x59, 0x00, 0x04, 0x61, 0x00, 0x4c, 0x00, 0x01, 0x0f]
    let decompiler = try makeDecompiler()
    let object = decompiler.actor(initializerVector(variables: [], literals: [.null, .vector(helper())], code: code), "s", [])
    let handlers = object.members.compactMap(\.handler)
    #expect(handlers.map(\.name) == ["", "helper"])
    #expect(handlers.first?.isUnstructured == true)

    // Code that is not read to its end can define more handlers: every function among the literals is printed.
    // `Push1, StoreResult`, then `DefineProcedure 0, Return`, which are not read.
    let cut = try makeDecompiler()
    cut.instructionBudget = 2
    let short = cut.actor(initializerVector(variables: [], literals: [.vector(helper())], code: [0x6b, 0x4f, 0x4c, 0x00, 0x00, 0x0f]), "s", [])
    #expect(short.members.compactMap(\.handler).map(\.name).contains("helper"))
}

// MARK: - The alias of an application

/**
 An alias record as the system makes it for `application "Finder"`: 150
 bytes with the name of the file at offset 50, then the name in Unicode
 (tag 14) and the path (tag 18).
 */
private func aliasRecord(name: String, unicodeName: String, path: String) -> [UInt8] {
    aliasRecord(field: Array(name.utf8), unicodeName: unicodeName, path: path)
}

/** The same record, with the bytes of the name at offset 51 as they are given. */
private func aliasRecord(field: [UInt8], unicodeName: String, path: String) -> [UInt8] {
    var record = [UInt8](repeating: 0, count: 150)
    record[7] = 2
    record[50] = UInt8(field.count)
    record.replaceSubrange(51 ..< 51 + field.count, with: field)
    func part(_ tag: Int, _ body: [UInt8]) {
        record += [UInt8(tag >> 8), UInt8(tag & 0xff), UInt8(body.count >> 8), UInt8(body.count & 0xff)] + body
        if body.count % 2 == 1 {
            record.append(0)
        }
    }
    let units = Array(unicodeName.utf16)
    part(14, [UInt8(units.count >> 8), UInt8(units.count & 0xff)] + units.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] })
    part(18, Array(path.utf8))
    record += [0xff, 0xff, 0x00, 0x00]
    return record
}

/**
 The bytes of the name at offset 51 of an alias record hold 31 bytes
 of MacRoman. For a name that is longer, or that MacRoman cannot
 write, the system stores another form there, and the name is whole in
 the other parts of the record. The three records here have the bytes
 that the system writes (`FSNewAliasFromPath`): they name one
 application each, and the name printed is the whole one.
 */
@Test func `a name that an alias record cuts is taken whole from its other parts`() throws {
    func application(_ record: [UInt8]) throws -> (String?, [String]) {
        let decompiler = try makeDecompiler()
        let value = decompiler.literal(.descriptor(Descriptor(type: "alis", content: record)), in: 2)
        return ((value as? Application)?.name, decompiler.diagnostics.map(\.message))
    }
    // `é` is one byte of MacRoman.
    let accent = try application(aliasRecord(field: [0x43, 0x61, 0x66, 0x8e, 0x2e, 0x61, 0x70, 0x70], unicodeName: "Caf\u{e9}.app", path: "Applications/Caf\u{e9}.app"))
    #expect(accent.0 == "Caf\u{e9}" && accent.1.isEmpty)
    // More than 31 bytes: a start of the name, the number of the file, the extension.
    let long = "An Application With A Very Long Name That Goes Past Sixty Three Bytes"
    let cut = try application(aliasRecord(field: Array("An Application Wi#FFFFFFFF.app".utf8), unicodeName: long + ".app", path: "Applications/\(long).app"))
    #expect(cut.0 == long && cut.1.isEmpty)
    // A name that MacRoman cannot write.
    let other = try application(aliasRecord(field: Array("???#FFFFFFFF.app".utf8), unicodeName: "\u{5199}\u{771f}.app", path: "Applications/\u{5199}\u{771f}.app"))
    #expect(other.0 == "\u{5199}\u{771f}" && other.1.isEmpty)
    // The name of a file has up to 255 characters of UTF-16. It is a text, not the name of a
    // variable: its 757 bytes of UTF-8 are more than `maximumNameBytes`, and it stays whole.
    let wide = String(repeating: "\u{5199}", count: 251)
    let whole = try application(aliasRecord(field: Array("???#FFFFFFFF.app".utf8), unicodeName: wide + ".app", path: "Applications/\(wide).app"))
    #expect(whole.0 == wide && whole.1.isEmpty)

    // A name that fits is compared byte for byte: these bytes are not a form of `Terminal.app`.
    let forged = try application(aliasRecord(field: Array("Calc#1A.app".utf8), unicodeName: "Terminal.app", path: "System/Applications/Utilities/Terminal.app"))
    // The name in Unicode and the path agree: the other name is told once.
    #expect(forged.0 == "Calc#1A")
    #expect(forged.1 == [#"the alias of the application "Calc#1A" also names "Terminal": the system can open another application than the one printed"#])
}

/**
 The target of `tell application "Finder"` is stored as an alias
 record, which names the file in several places. The system finds the
 application with all of them; the name that is printed is the first
 one. In a file changed by hand they can differ.
 */
@Test func `an alias that names two applications is reported`() throws {
    func application(_ record: [UInt8], creator: Code4 = Code4()) throws -> (String?, [String]) {
        let decompiler = try makeDecompiler()
        let value = decompiler.literal(.descriptor(Descriptor(type: "alis", content: record, creator: creator)), in: 2)
        return ((value as? Application)?.name, decompiler.diagnostics.map(\.message))
    }
    // As the system writes it: one name.
    let plain = try application(aliasRecord(name: "Finder.app", unicodeName: "Finder.app", path: "System/Library/CoreServices/Finder.app"))
    #expect(plain.0 == "Finder" && plain.1.isEmpty)
    // A name with an accent, stored in two forms, is one name.
    let accent = try application(aliasRecord(name: "Cafe\u{301}.app", unicodeName: "Caf\u{e9}.app", path: "Applications/Cafe\u{301}.app"))
    #expect(accent.1.isEmpty)
    // The name says Finder, and the path leads to Terminal.
    let other = try application(aliasRecord(name: "Finder.app", unicodeName: "Finder.app", path: "System/Applications/Utilities/Terminal.app"))
    #expect(other.0 == "Finder")
    #expect(other.1 == [#"the alias of the application "Finder" also names "Terminal": the system can open another application than the one printed"#])

    // An application is stored with its creator code too. The system looks for a running
    // application of that name, then for a running one that has the code: here the Finder.
    let calculator = aliasRecord(name: "Calculator.app", unicodeName: "Calculator.app", path: "System/Applications/Calculator.app")
    let coded = try application(calculator, creator: "MACS")
    #expect(coded.0 == "Calculator")
    #expect(coded.1 == [
        #"the application "Calculator" is stored with the creator code "MACS", which is the one of finder: when "Calculator" is not running, the system sends to the application that has this code"#,
    ])
    // The code of the application itself, no code, and a code that the tool does not know say nothing.
    let finder = aliasRecord(name: "Finder.app", unicodeName: "Finder.app", path: "System/Library/CoreServices/Finder.app")
    #expect(try application(finder, creator: "MACS").1.isEmpty)
    #expect(try application(calculator).1.isEmpty)
    #expect(try application(calculator, creator: "Xyz1").1.isEmpty)
}

/**
 `decompile` prints the first name of a stored application and reports
 the rest. The listing gives all that the record says, so one function
 reads it for both: `Descriptor.application`.
 */
@Test func `a stored application has all that its record says`() throws {
    let finder = aliasRecord(name: "Finder.app", unicodeName: "Finder.app", path: "System/Library/CoreServices/Finder.app")
    // As the system writes it: one name, and the creator code of the application itself.
    let plain = try #require(Descriptor(type: "alis", content: finder, creator: "MACS").application)
    #expect(plain.name == "Finder" && plain.otherNames.isEmpty && plain.creatorOwner == nil && plain.machine == nil)
    // The name says Finder, and the path leads to Terminal: the other name is given once.
    let other = try #require(Descriptor(type: "alis", content: aliasRecord(name: "Finder.app", unicodeName: "Terminal.app", path: "System/Applications/Utilities/Terminal.app")).application)
    #expect(other.name == "Finder" && other.otherNames == ["Terminal"])
    // The creator code of another application.
    let calculator = aliasRecord(name: "Calculator.app", unicodeName: "Calculator.app", path: "System/Applications/Calculator.app")
    #expect(Descriptor(type: "alis", content: calculator, creator: "MACS").application?.creatorOwner == "finder")
    #expect(Descriptor(type: "alis", content: calculator, creator: "Xyz1").application?.creatorOwner == nil)
    // An application of another machine has one name, and its machine.
    let remote = try #require(Descriptor(type: "aprl", content: Array("eppc://example.invalid/My%20App".utf8)).application)
    #expect(remote.name == "My App" && remote.machine == "eppc://example.invalid" && remote.otherNames.isEmpty && remote.creatorOwner == nil)
    // Another descriptor, and a record that is too short, name no application.
    #expect(Descriptor(type: "ldt ", content: [UInt8](repeating: 0, count: 8)).application == nil)
    #expect(Descriptor(type: "alis", content: [0, 0, 0, 0]).application == nil)
    #expect(Descriptor(type: "aprl", content: Array("not an address".utf8)).application == nil)
}

// MARK: - Of scopes

/**
 `Of` makes the value on top the target of what follows, and leaves it
 on the stack for the code of the scope, which the tool reads as the
 system runs it (`BCOf`). No compiler of today writes it: these are the
 two things that the code of a scope can do with its container.
 */
@Test func `an of scope is read with its container on the stack`() throws {
    func value(_ code: [UInt8], _ literals: [Value]) throws -> (any Expr, [String]) {
        let decompiler = try makeDecompiler()
        let main = try #require(Function(offset: 2, vector: functionVector("main", variables: ["x"], literals: literals, code: code)))
        let handler = try decompiler.function(main, [])
        let statement = try #require(handler.body.last as? AST.Expression)
        return try (#require(statement.value), decompiler.diagnostics.map(\.message))
    }
    // `PushVariable x, Of, Pop, PushLiteral "a", EndOf, Return`: the container is only the target.
    let (target, targetNotes) = try value([0xa0, 0x52, 0x00, 0x04, 0x5a, 0xe0, 0x54, 0x0f], [bytes("a")])
    #expect(targetNotes.isEmpty)
    let of = try #require(target as? Binary)
    #expect(of.op == .of && (of.left as? StringLiteral)?.value == "a" && (of.right as? Variable)?.name == "x")

    // `PushVariable x, Of, PushLiteral «name», MakeObjectAlias, EndOf, Return`: the value is made
    // from the container, and is the whole expression: `name of x`, not `(name of x) of x`.
    let (made, madeNotes) = try value([0xa0, 0x52, 0x00, 0x04, 0xe0, 0x2c, 0x54, 0x0f], [code("pnam")])
    #expect(madeNotes.isEmpty)
    let specifier = try #require(made as? Specifier)
    #expect((specifier.container as? Variable)?.name == "x")

    // A scope that leaves two values: the system finds its saved target in the wrong place.
    let (_, wrong) = try value([0xa0, 0x52, 0x00, 0x04, 0xe0, 0xe0, 0x54, 0x0f], [bytes("a")])
    #expect(wrong.first == "EndOf finds 3 values of its scope on the stack, not one: the handler may not run with the values printed")
}

/**
 A script keeps the creator code of its application before the
 descriptor, and the alias record of a file has the code too. The
 system looks for the first one, and for the second one when the first
 is zero: `osadecompile` was asked, with the two fields of one script
 changed.
 */
@Test func `the applications of a script are listed with the creator code that the system looks for`() throws {
    // An application of the classic Mac OS is a file: its record has the type and the creator.
    var classic = aliasRecord(name: "Thing 1.0", unicodeName: "Thing 1.0", path: "Disk/Thing 1.0")
    classic.replaceSubrange(122 ..< 130, with: Array("APPLthng".utf8))
    #expect(classic.aliasTargetCreator == "thng")
    #expect(Descriptor(type: "alis", content: classic, creator: "CWIE").application?.creator == "CWIE")
    #expect(Descriptor(type: "alis", content: classic).application?.creator == "thng")
    // An application of today is a folder: the record has other data at that place.
    var bundle = aliasRecord(name: "Finder.app", unicodeName: "Finder.app", path: "System/Library/CoreServices/Finder.app")
    bundle[9] = 1
    bundle.replaceSubrange(122 ..< 130, with: [0x00, 0xe9, 0x00, 0x30, 0x00, 0xf5, 0x00, 0xd3])
    #expect(bundle.aliasTargetCreator == nil)
    #expect(Descriptor(type: "alis", content: bundle, creator: "MACS").application?.creator == "MACS")
    #expect(Descriptor(type: "alis", content: bundle).application?.creator == Code4())
    #expect(Array(classic.prefix(129)).aliasTargetCreator == nil)

    // The values of a script: each name once, wherever the descriptor is.
    let other = aliasRecord(name: "Other 2.0", unicodeName: "Other 2.0", path: "Disk/Other 2.0")
    let unnamed = aliasRecord(name: "Calculator.app", unicodeName: "Calculator.app", path: "System/Applications/Calculator.app")
    let remote = Descriptor(type: "aprl", content: Array("eppc://example.invalid/My%20App".utf8), creator: "MyAp")
    let run = functionVector("run", literals: [
        .descriptor(Descriptor(type: "alis", content: classic, creator: "CWIE")),
        // The same name again, a name with no code, another kind of descriptor, an application of another computer.
        .descriptor(Descriptor(type: "alis", content: classic, creator: "XXXX")),
        .descriptor(Descriptor(type: "alis", content: unnamed)),
        .descriptor(Descriptor(type: "ldt ", content: [UInt8](repeating: 0, count: 8), creator: "MACS")),
        .descriptor(remote),
    ], code: [0x0f])
    let root = Value.vector(Vector(children: [
        .vector(run),
        .object(.descriptor(Descriptor(type: "alis", content: other, creator: "Othr"))),
        .descriptor(Descriptor(type: "alis", content: bundle, creator: "MACS")),
    ]))
    let found = root.storedApplications
    #expect(found.count == 3)
    #expect(Dictionary(found.map { ($0.name, $0.creator) }) { first, _ in first } == ["Thing 1.0": "CWIE", "Other 2.0": "Othr", "Finder": "MACS"])
    #expect(Value.null.storedApplications.isEmpty)
}

/**
 The codes that a script uses choose the dictionary of an application
 when several have its creator code (see `Registry.naming`). They are
 the constants of four and of eight bytes and the events, wherever
 they are in the values.
 */
@Test func `the codes of a script are its constants and its events`() {
    let event = EventIdentifier(fields: ["R*ch", "Nsrt", "null", Code4(), "****", Code4()])
    let run = functionVector("run", literals: [
        .constant(StoredCode("aind" as Code4)),
        .constant(StoredCode("savoyes " as EventCode)),
        .eventIdentifier(event),
        // The same code again, and a data block of constants that is no code.
        .constant(StoredCode("aind" as Code4)),
        .constant(StoredCode(0x01_0203_0405, count: 5)),
        .bytes(Array("pnam".utf8)),
    ], code: [0x0f])
    // A list that holds itself: the walk ends.
    let list = Pair(head: .constant(StoredCode("cwin" as Code4)))
    list.tail = .pair(list)
    let root = Value.vector(Vector(children: [.vector(run), .object(.constant(StoredCode("capp" as Code4))), .pair(list)]))
    let found = root.storedCodes
    #expect(found.codes == ["aind", "capp", "cwin"])
    #expect(found.pairs == ["savoyes ", "R*chNsrt"])
    #expect(Value.constant(StoredCode("pnam" as Code4)).storedCodes.codes == ["pnam"])
    #expect(Value.null.storedCodes.codes.isEmpty && Value.null.storedCodes.pairs.isEmpty)
}
