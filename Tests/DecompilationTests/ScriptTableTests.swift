import AST
import Bytecode
@testable import Decompilation
import Extensions
import FAS
import Foundation
import Model
import Terminology
import Testing

@Test func `run decompiles discovered actor table`() throws {
    let actorName = bytes("AppDelegate")
    let propertyName = bytes("ready")
    let handlerName = bytes("clicked_")
    let function = Function(offset: 4, name: handlerName, arguments: .null, code: [0x0f])
    let table = ScriptTable(
        path: "root[2].vector[4]", entryOffset: 2, name: actorName,
        names: [bytes("object"), propertyName, handlerName],
        entries: [
            Entry(offset: 2, name: bytes("object"), value: .null),
            Entry(offset: 3, name: propertyName, value: .special(Special.false)),
            Entry(offset: 4, name: handlerName, value: .vector(function.raw), kind: .function(function)),
        ],
    )
    // The script table has one entry: the script object.
    let entry = Entry(offset: 2, name: actorName, value: .null, kind: .scriptObjects([table]))
    let script = CompiledScript(table: ScriptTable(names: [actorName], entries: [entry]))

    let result = try Decompilation.run(script, options: RebuildOptions())
    try #require(result.script.properties.isEmpty, "actor placeholder leaked into root properties")
    try #require(result.script.objects.count == 1, "objects")
    let object = result.script.objects[0]
    // `object` is an ordinary name: a property with that name is kept.
    try #require(object.name == "AppDelegate" && object.properties.map(\.name) == ["object", "ready"], "object")
    try #require(object.handlers.count == 1 && object.handlers[0].name == "clicked_", "handlers")
}

/**
 A property that takes a date or raw data from another property by its
 name holds the same block of the file. The name is printed there. A
 block with the same bytes that is stored again was written again.
 */
@Test func `a property that holds the block of raw data of another property is its name`() throws {
    let date = RawData(Array("ldt ".utf8) + [0, 0, 0, 0, 0, 0, 0, 1])
    let data = RawData(Array("abcd".utf8) + [0, 255])
    let names = ["e", "f", "g", "h", "i", "j"].map(bytes)
    let list = Vector(type: 4, hasType: true, children: [.null, .integer(2), .vector(Vector(children: [.rawData(date), .rawData(data)]))])
    let values: [Value] = [.rawData(date), .rawData(date), .rawData(RawData(date.bytes)), .rawData(data), .vector(list), .rawData(data)]
    let table = ScriptTable(names: names, entries: names.indices.map { Entry(offset: $0 + 2, name: names[$0], value: values[$0]) })
    let result = try Decompilation.run(CompiledScript(table: table), options: RebuildOptions(strict: true))
    let properties = result.script.properties
    try #require(properties.count == 6)
    #expect(properties[0].value is DateLiteral)
    #expect((properties[1].value as? Variable)?.name == "e")
    // The same bytes in another block: the value was written again.
    #expect(properties[2].value is DateLiteral)
    #expect(properties[3].value is RawDataLiteral)
    #expect(((properties[4].value as? List)?.elements as? [Variable])?.map(\.name) == ["e", "h"])
    #expect((properties[5].value as? Variable)?.name == "h")
}

/**
 A property whose name is a code is kept, at the top level and in a
 script object. The codes `pimr` and `pare` are not property names.
 */
@Test func `properties named with a code are kept`() throws {
    let names = [code("ptsz"), code("pnam"), code("pare"), bytes("plain")]
    let values: [Value] = [.integer(3), bytes("top"), .null, .integer(1)]
    let table = ScriptTable(names: names, entries: names.indices.map { Entry(offset: $0 + 2, name: names[$0], value: values[$0]) })
    // The value of the parent is kept beside the table, not in it.
    table.parent = bytes("someone")
    let script = CompiledScript(table: table)
    let result = try Decompilation.run(script, options: RebuildOptions(strict: true))
    let properties = result.script.properties
    try #require(properties.count == 4)
    #expect(properties[0].keyword?.code == .four("ptsz"))
    #expect(properties[1].keyword?.fallback == "name")
    #expect(properties[2].keyword?.fallback == "parent")
    #expect((properties[2].value as? StringLiteral)?.value == "someone")
    #expect(properties[3].name == "plain")
}

/** Returns the body of the handler rebuilt from some bytecode, as source lines. */
private func body(_ code: [UInt8], literals: [Value] = [], variables: [String] = [], name: Value? = nil, isTopLevel: Bool = false) throws -> [String] {
    let terms = try Registry.default()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(strict: true, terms: terms))
    let function = Function(
        offset: 2, name: name ?? bytes("f"), variables: variables.map { bytes($0) }, literals: literals, code: code,
    )
    let handler = try decompiler.function(function, [], isTopLevel: isTopLevel)
    let source = format(Script(handlers: [handler]), terms: terms)
    return source.split(separator: "\n").dropFirst().dropLast().map { $0.trimmingCharacters(in: .whitespaces) }
}

/**
 In a handler a name is local, and a global is read with `PushGlobal`.
 So a name read that way was declared with `global`.

 ```
 PushGlobal "g"   PopVariable 0   StoreResult   PushVariable 0   Return
 ```
 */
@Test func `a handler declares the globals it uses`() throws {
    let code: [UInt8] = [0xc0, 0xb0, 0x4f, 0xa0, 0x0f, 0x0f]
    #expect(try body(code, literals: [bytes("g")], variables: ["x"]) == ["global g", "set x to g", "return x"])
    // A global named by a code (`result`, `text item delimiters`) is not a variable.
    #expect(try body([0xc0, 0x0f, 0x0f], literals: [.object(.constant(0x7273_6c74))]) == ["return result"])
    // The same code in the run handler of a script object is a handler like another.
    let run = Value.object(.eventIdentifier(EventIdentifier(fields: ["aevt", "oapp", "null", Code4(), "****", Code4()])))
    #expect(try body(code, literals: [bytes("g")], variables: ["x"], name: run) == ["global g", "set x to g", "return x"])
}

/**
 In the run handler of the script it is the other way: a name is global,
 and a local was declared with `local`.
 */
@Test func `the run handler of the script declares its locals`() throws {
    let run = Value.object(.eventIdentifier(EventIdentifier(fields: ["aevt", "oapp", "null", Code4(), "****", Code4()])))
    let code: [UInt8] = [0xc0, 0xb0, 0x4f, 0xa0, 0x0f, 0x0f]
    let lines = try body(code, literals: [bytes("g")], variables: ["x"], name: run, isTopLevel: true)
    #expect(lines == ["local x", "set x to g", "return x"])
}

/** The variable of a `repeat`, the variables of `on error` and the parameters are local without a line. */
@Test func `bound variables need no declaration`() throws {
    let terms = try Registry.default()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    let function = Function(offset: 2, variables: [bytes("argv"), bytes("i"), bytes("msg"), bytes("kept")], code: [0x0f])
    let state = State(decompiler: decompiler, function: function, handler: Handler(), variables: ["argv", "i", "msg", "kept"])
    for index in 0 ..< 4 {
        _ = state.local(index)
    }
    let handler = Handler(
        name: "run", parameters: [Parameter(name: "argv")],
        body: [Repeat(kind: .range, variable: "i", body: [Try(errorName: "msg")])], isRunHandler: true,
    )
    let declarations = decompiler.declarations(of: handler, state, isTopLevelRun: true)
    #expect((declarations.first as? Declaration)?.names == ["kept"])
    #expect((declarations.first as? Declaration)?.global == false)
    // In another handler, the same locals need no line at all.
    #expect(decompiler.declarations(of: handler, state, isTopLevelRun: false).isEmpty)
}

/**
 A script object linked to the script around it, with no property or
 script object read anywhere: a `global` line outside the handlers
 explains the link.
 */
@Test func `a global line explains a linked script object`() {
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    let outer = Vector()
    let linked = ScriptTable(raw: Vector(children: [.vector(outer), .null]))
    let table = ScriptTable(raw: outer, entries: [Entry(offset: 2, name: nil, value: .null, kind: .scriptObjects([linked]))])
    let reader = Handler(name: "reader")
    let inside = Handler(name: "inside")
    let object = ScriptObject(name: "worker", handlers: [inside])
    decompiler.tableOfObject[ObjectIdentifier(object)] = (linked, ["inside"])
    let members: [Member] = [.object(object), .handler(reader)]
    func line(reaching: Set<String> = []) -> [String]? {
        guard case let .globals(declaration)? = decompiler.globalsLine(for: members, of: table, names: ["worker", "reader"], reaching: reaching) else {
            return nil
        }
        return declaration.names.map(\.text)
    }

    // No global is used: nothing to declare.
    #expect(line() == nil)
    // The globals used inside the script object come first.
    decompiler.handlerUse[ObjectIdentifier(reader)] = (["shared", "other"], [], 0)
    #expect(line() == ["shared", "other"])
    decompiler.handlerUse[ObjectIdentifier(inside)] = (["shared"], ["mine"], 0)
    #expect(line() == ["shared"])
    // A line further out that gives one of these names explains the link: no line here.
    #expect(line(reaching: ["shared"]) == nil)
    #expect(line(reaching: ["unused"]) == ["shared"])
    // A handler that has a variable of that name keeps it with a `local` line.
    func locals(_ handler: Handler) -> [String]? {
        guard let declaration = handler.body.first as? Declaration, !declaration.global else {
            return nil
        }
        return declaration.names.map(\.text)
    }
    decompiler.handlerUse[ObjectIdentifier(inside)] = ([], ["shared", "mine"], 0)
    #expect(line() == ["shared", "other"])
    #expect(locals(inside) == ["shared"] && locals(reader) == nil)
    // The line is asked again: the handler has the name once.
    #expect(line() == ["shared", "other"])
    #expect(locals(inside) == ["shared"])
    inside.body = []
    decompiler.handlerUse[ObjectIdentifier(inside)] = (["shared"], [], 0)
    decompiler.handlerUse[ObjectIdentifier(reader)] = ([], ["shared"], 0)
    #expect(line() == ["shared"])
    #expect(locals(reader) == ["shared"] && locals(inside) == nil)
    reader.body = []
    // A parameter of that name stays a parameter, with no line.
    reader.parameters = [Parameter(name: "shared")]
    #expect(line() == ["shared"])
    #expect(locals(reader) == nil)
    reader.parameters = []
    // The statements of a script have no `local` line: the name stays out of the line.
    let run = Handler(name: "run", isRunHandler: true)
    decompiler.handlerUse[ObjectIdentifier(run)] = ([], ["shared"], 0)
    guard case nil = decompiler.globalsLine(for: members + [.handler(run)], of: table, names: ["worker", "reader"], reaching: []) else {
        Issue.record("a variable of the statements of the script is not declared as a global")
        return
    }
    #expect(run.body.isEmpty)
    // A script object made by a statement stays a variable of its handler under the line, and it accepts no `local` line.
    reader.body = [Expression(value: ScriptObject(name: "shared"))]
    #expect(line() == ["shared"])
    #expect(locals(reader) == nil)
    reader.body = []
    // A name of the table read somewhere explains the link: no line.
    decompiler.handlerUse[ObjectIdentifier(reader)] = (["shared"], [], 1)
    #expect(line() == nil)
    decompiler.handlerUse[ObjectIdentifier(reader)] = (["shared"], [], 0)
    decompiler.handlerUse[ObjectIdentifier(inside)] = ([], [], 2)
    #expect(line() == nil)
    // Depth 1 inside the script object is its own table, not the one around.
    decompiler.handlerUse[ObjectIdentifier(inside)] = ([], [], 1)
    #expect(line() == ["shared"])
    // A name of the script object is that name inside it, not the global.
    decompiler.handlerUse[ObjectIdentifier(inside)] = (["inside", "deep"], [], 0)
    #expect(line() == ["deep"])
    // A script object without the link needs no line.
    let free = ScriptTable(entries: [Entry(offset: 2, name: nil, value: .null, kind: .scriptObjects([ScriptTable()]))])
    #expect(decompiler.globalsLine(for: members, of: free, names: [], reaching: []) == nil)
}

/**
 A handler finds a global through the line outside the handlers, and
 that makes the link. With a line of its own for the name, it would
 not. So a handler under the line loses the name, and a handler that
 the line cannot reach keeps it.
 */
@Test func `a handler under a global line does not declare the name again`() {
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    func handler(_ name: String, _ globals: [String]) -> Handler {
        let handler = Handler(name: Name(name), body: [Declaration(names: globals.map { Name($0) }, global: true)])
        decompiler.handlerUse[ObjectIdentifier(handler)] = (globals, [], 0)
        return handler
    }
    func declared(_ handler: Handler) -> [String] {
        handler.body.compactMap { $0 as? Declaration }.flatMap(\.names).map(\.text)
    }
    // The script has `worker`, which has `deep` and `closed`. `closed` has `last`, with no link.
    let outer = Vector()
    let middle = Vector(children: [.vector(outer), .null])
    let deepTable = ScriptTable(raw: Vector(children: [.vector(middle), .null]))
    let lastTable = ScriptTable()
    let closedTable = ScriptTable(
        raw: Vector(children: [.vector(middle), .null]),
        entries: [Entry(offset: 2, name: nil, value: .null, kind: .scriptObjects([lastTable]))],
    )
    let workerTable = ScriptTable(raw: middle, entries: [Entry(offset: 2, name: nil, value: .null, kind: .scriptObjects([deepTable, closedTable]))])
    let table = ScriptTable(raw: outer, entries: [Entry(offset: 2, name: nil, value: .null, kind: .scriptObjects([workerTable]))])

    let reader = handler("reader", ["shared", "other"])
    let inside = handler("inside", ["shared"])
    let below = handler("below", ["shared"])
    let apart = handler("apart", ["shared"])
    let hidden = handler("hidden", ["shared"])
    let deep = ScriptObject(name: "deep", handlers: [below])
    let last = ScriptObject(name: "last", handlers: [hidden])
    let closed = ScriptObject(name: "closed", handlers: [apart])
    closed.members.append(.object(last))
    let worker = ScriptObject(name: "worker", handlers: [inside])
    worker.members.append(.object(deep))
    worker.members.append(.object(closed))
    decompiler.tableOfObject[ObjectIdentifier(worker)] = (workerTable, ["inside", "deep", "closed"])
    decompiler.tableOfObject[ObjectIdentifier(deep)] = (deepTable, ["below"])
    decompiler.tableOfObject[ObjectIdentifier(closed)] = (closedTable, ["apart", "last"])
    decompiler.tableOfObject[ObjectIdentifier(last)] = (lastTable, ["hidden"])

    let members: [Member] = [.object(worker), .handler(reader)]
    guard case let .globals(line)? = decompiler.globalsLine(for: members, of: table, names: ["worker", "reader"], reaching: []) else {
        Issue.record("the script has no global line")
        return
    }
    #expect(line.names == ["shared"])
    // The handlers that find the name through the line.
    #expect(declared(reader) == ["other"])
    #expect(inside.body.isEmpty)
    #expect(below.body.isEmpty)
    // One line explains the link of `worker` and the link of `deep`.
    let lines = worker.members.filter { member in
        if case .globals = member {
            return true
        }
        return false
    }
    #expect(lines.isEmpty)
    // The script objects of `closed` have no link: nothing in it finds a name outside.
    #expect(declared(apart) == ["shared"])
    #expect(declared(hidden) == ["shared"])
}

/**
 `script s` … `end script` is a statement that names its variable
 itself. The compiler ends it with `PopVariable`, like an assignment.
 When a block or the handler ends right after it, the value is still
 waiting for its target: it must not become `set s to script s`, which
 does not compile.
 */
@Test func `a script object waiting for its variable is a statement`() throws {
    do {
        // The block ends: `tell x` … `script s` … `end tell`.
        let state = try contractState()
        let object = ScriptObject(name: "s")
        state.pending = Variable(name: "s")
        state.stack = [object]
        state.flushPendingExpression()
        #expect(state.pending == nil && state.stack.isEmpty)
        #expect(state.handler.body.count == 1 && (state.handler.body.first as? AST.Expression)?.value === object)
    }
    do {
        // The handler ends.
        let state = try contractState()
        let object = ScriptObject(name: "s")
        state.pending = Variable(name: "s")
        state.stack = [object]
        state.returnValue(isLast: true)
        #expect(state.pending == nil)
        #expect(state.handler.body.count == 1 && (state.handler.body.first as? AST.Expression)?.value === object)
    }
    do {
        // Any other value is assigned.
        let state = try contractState()
        state.pending = Variable(name: "s")
        state.stack = [NumberLiteral(integer: 1)]
        state.flushPendingExpression()
        let set = try #require(state.handler.body.first as? SetStmt)
        #expect((set.target as? Variable)?.name == "s" && (set.value as? NumberLiteral)?.integer == 1)
    }
}

/**
 The name of a script object made by a statement is local with no
 `local` line: the compiler refuses `local s` before `script s`.
 */
@Test func `the name of a script statement needs no declaration`() throws {
    let terms = try Registry.default()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(terms: terms))
    let function = Function(offset: 2, variables: [bytes("s"), bytes("kept")], code: [0x0f])
    let state = State(decompiler: decompiler, function: function, handler: Handler(), variables: ["s", "kept"])
    _ = state.local(0)
    _ = state.local(1)
    let inside: [any Stmt] = [AST.Expression(value: ScriptObject(name: "s"))]
    let handler = Handler(name: "run", body: [Tell(target: Variable(name: "x"), body: inside)], isRunHandler: true)
    let declarations = decompiler.declarations(of: handler, state, isTopLevelRun: true)
    #expect((declarations.first as? Declaration)?.names == ["kept"])
}

/**
 `property parent : a` of a script object made inside a handler: the
 value, then `DefineProperty` with the code `pare`.
 */
@Test func `the parent of a script object made in a handler is kept`() throws {
    let state = try contractState(code("pare"))
    state.stack = [Variable(name: "a")]
    state.defineProperty(0)
    #expect(state.stack.isEmpty)
    let set = try #require(state.handler.body.first as? SetStmt)
    #expect((set.target as? Keyword)?.code == .four("pare") && (set.target as? Keyword)?.fallback == "parent")
    #expect((set.value as? Variable)?.name == "a")
    // With nothing on the stack there is nothing to define.
    let empty = try contractState(code("pare"))
    empty.defineProperty(0)
    #expect(empty.handler.body.isEmpty)

    // Damaged code can name a long text there. It is a value like any other, in full once: with a
    // conversion of its own, each instruction printed the text in full.
    let long = try contractState(.bytes([UInt8](repeating: 0x61, count: 1000)))
    for _ in 0 ..< 4 {
        long.stack = [Variable(name: "a")]
        long.defineProperty(0)
    }
    let targets = long.handler.body.compactMap { ($0 as? SetStmt)?.target }
    // The first time is in full. Then it is a mark.
    #expect(targets.count == 4 && targets.first is StringLiteral)
    #expect(targets.dropFirst().allSatisfy { ($0 as? Keyword)?.fallback.hasPrefix("«long text, 1000 bytes: ") == true })
}

/**
 The last statement of a block has no `StoreResult` before the block
 ends. `copy x to y` there must still be a copy: it was printed
 `set y to «copy» x`, which does not compile.
 */
@Test func `a copy waiting for its variable is a copy`() throws {
    func waiting() throws -> State {
        let state = try contractState()
        state.pending = Variable(name: "y")
        state.stack = [CopyExpr(value: Variable(name: "x"))]
        return state
    }
    func isCopy(_ state: State) -> Bool {
        guard let copy = state.handler.body.first as? Copy else {
            return false
        }
        return state.handler.body.count == 1 && state.pending == nil && (copy.source as? Variable)?.name == "x"
            && (copy.target as? Variable)?.name == "y"
    }
    // The end of a block, the end of a `try` body, the end of the handler, and `StoreResult`.
    var state = try waiting()
    state.flushPendingExpression()
    #expect(isCopy(state))
    state = try waiting()
    state.flushExpression()
    #expect(isCopy(state))
    state = try waiting()
    state.returnValue(isLast: true)
    #expect(isCopy(state))
    state = try waiting()
    state.storeResult()
    #expect(isCopy(state))
    // A script object at the end of a `try` body is a statement too.
    state = try contractState()
    let object = ScriptObject(name: "s")
    state.pending = Variable(name: "s")
    state.stack = [object]
    state.flushExpression()
    #expect((state.handler.body.first as? AST.Expression)?.value === object && state.pending == nil)
}
