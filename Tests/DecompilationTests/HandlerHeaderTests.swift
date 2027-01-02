import AST
import Bytecode
@testable import Decompilation
import Extensions
import FAS
import Foundation
import Model
import Terminology
import Testing

/** Returns a stored list pattern: a vector of class 4 around the items. */
private func listPattern(_ items: Value...) -> Value {
    let list = Value.vector(Vector(hasType: true, children: [.null] + items))
    return .vector(Vector(type: 4, hasType: true, children: [.null, .integer(Int64(items.count)), list]))
}

/** Returns a chain of bindings, one for each label and value. */
private func bindings(_ fields: (label: Value, value: Value)...) -> Value {
    var chain = Value.pair(Pair(empty: true))
    for field in fields.reversed() {
        chain = .binding(Binding(key: field.label, value: field.value, next: chain))
    }
    return chain
}

/** Returns the header of the handler rebuilt from `function`, with the default terminology. */
private func header(_ function: Function) throws -> String {
    let terms = try Registry.default()
    let script = CompiledScript()
    let decompiler = Decompiler(script: script, options: RebuildOptions(strict: true, terms: terms))
    let source = try format(Script(handlers: [decompiler.function(function, [])]), terms: terms)
    return String(source.prefix { $0 != "\n" })
}

@Test func `stored parameter patterns`() throws {
    var reader = ParameterReader()
    // No parameter: the stored nil, an empty list cell, or an empty record.
    let empty: [Value] = [.null, .pair(Pair(empty: true)), .binding(Binding(empty: true))]
    for value in empty {
        let pattern = reader.pattern(value)
        #expect(pattern == nil, "\(value.typeName)")
    }

    let scalar = reader.pattern(bytes("argv"))
    guard case .name? = scalar else {
        Issue.record("a byte string is a name")
        return
    }
    #expect(scalar?.nameCount == 1)

    // {a, {b, c}, {x:d}}
    let record = bindings((bytes("x"), bytes("d")))
    let nested = reader.pattern(listPattern(bytes("a"), listPattern(bytes("b"), bytes("c")), record))
    let pattern = try #require(nested)
    #expect(pattern.nameCount == 4)
    var names = ParameterNames(variables: ["a", "b", "c"])
    let expression = try #require(pattern.expr(&names) { $0.literal } as? List)
    #expect((expression.elements[0] as? Variable)?.name == "a")
    #expect(((expression.elements[1] as? List)?.elements[1] as? Variable)?.name == "c")
    // The list of variables is too short for the fourth name.
    #expect(((expression.elements[2] as? Record)?.fields[0].value as? Variable)?.name == "arg_3")
    // The label of a field is converted like the other values: in a damaged file it can be a long
    // text, which is then in full once.
    var converted: [Value] = []
    var again = ParameterNames(variables: ["a", "b", "c"])
    _ = pattern.expr(&again) {
        converted.append($0)
        return $0.literal
    }
    #expect(converted == [bytes("x")])
}

/**
 The system gives the first variables of a handler to the names of its
 parameters, in order, and to nothing else
 (`TUASEnvironment::BindHeapArguments`). A value in a pattern is
 compared with the argument and takes no variable; a pattern can have
 a type and a default value around it; a list can be a chain of pairs.
 */
@Test func `a pattern is read as the system binds it`() throws {
    var reader = ParameterReader()
    func expression(_ value: Value, _ variables: [String]) throws -> (any Expr, Int) {
        let found = reader.pattern(value)
        let pattern = try #require(found)
        var names = ParameterNames(variables: variables)
        return (pattern.expr(&names) { $0.literal }, pattern.nameCount)
    }
    // `on f(1, x)`: `x` is the first variable, not the second one.
    let (literal, literalNames) = try expression(listPattern(.integer(1), bytes("x")), ["x", "other"])
    #expect(literalNames == 1)
    #expect(((literal as? List)?.elements[0] as? NumberLiteral)?.integer == 1)
    #expect(((literal as? List)?.elements[1] as? Variable)?.name == "x")

    // `x as integer : 5`: the name, its type, its default value.
    let typed = Value.vector(Vector(type: 123, hasType: true, children: [.null, bytes("x"), code("long"), .integer(5)]))
    let (wrapped, wrappedNames) = try expression(typed, ["x"])
    #expect(wrappedNames == 1)
    let defaulted = try #require(wrapped as? DefaultedPattern)
    #expect((defaulted.value as? NumberLiteral)?.integer == 5)
    #expect(((defaulted.pattern as? Coerce)?.value as? Variable)?.name == "x")
    // With no type and no default value, it is the name alone.
    let bare = Value.vector(Vector(type: 123, hasType: true, children: [.null, bytes("x"), .null, .null]))
    #expect(try (expression(bare, ["x"]).0 as? Variable)?.name == "x")
    // A list inside it has all its names.
    let inner = Value.vector(Vector(type: 123, hasType: true, children: [.null, listPattern(bytes("a"), bytes("b")), .null, .null]))
    #expect(try expression(inner, ["a", "b"]).1 == 2)

    // A list stored as a chain of pairs.
    let chain = Value.pair(Pair(head: bytes("a"), tail: .pair(Pair(head: .integer(2), tail: .pair(Pair(head: bytes("b"), tail: .pair(Pair(empty: true))))))))
    let (items, itemNames) = try expression(chain, ["a", "b"])
    #expect(itemNames == 2)
    #expect((items as? List)?.elements.compactMap { ($0 as? Variable)?.name } == ["a", "b"])
}

/** A vector that holds itself three times must not make the reader loop. */
@Test func `stored parameter patterns are read within limits`() {
    let loop = Vector(type: 4, hasType: true)
    let items = Vector(hasType: true, children: [.null, .vector(loop), .vector(loop), .vector(loop)])
    loop.children = [.null, .integer(3), .vector(items)]
    var reader = ParameterReader()
    let pattern = reader.pattern(.vector(loop))
    #expect(pattern != nil)
    #expect(reader.budget <= 0)
    // Every value over the limit is one name.
    #expect((pattern?.nameCount ?? 0) > 0)
}

/** One header for each form of the parameters of a handler. */
@Test func `handler headers from stored parameters`() throws {
    // `PushUndefined`, `Return`: what the compiler writes for a handler with no statement.
    let return1: [UInt8] = [0x68, 0x0f]
    func function(_ name: Value, _ arguments: Value, _ labels: Value, _ variables: String...) -> Function {
        Function(offset: 2, name: name, arguments: arguments, labels: labels, variables: variables.map { bytes($0) }, code: return1)
    }
    let none = Value.pair(Pair(empty: true))
    let run = eventIdentifier("aevt", "oapp")

    #expect(try header(function(bytes("mix"), listPattern(bytes("a"), bytes("b")), none, "a", "b")) == "on mix(a, b)")
    #expect(try header(function(bytes("describe"), none, none)) == "on describe()")
    #expect(try header(function(bytes("polish"), none, bindings((code("to  "), bytes("x"))), "x")) == "on polish to x")
    #expect(try header(function(
        bytes("findNumbers"), bytes("numberList"),
        bindings((code("abve"), bytes("minLimit")), (bytes("rounding"), bytes("roundBoolean"))),
        "numberList", "minLimit", "roundBoolean",
    )) == "on findNumbers of numberList above minLimit given rounding:roundBoolean")
    #expect(try header(function(
        bytes("spread"), listPattern(bytes("a"), bytes("b")), bindings((code("by  "), bytes("y"))), "a", "b", "y",
    )) == "on spread of {a, b} by y")
    #expect(try header(function(bytes("pat"), listPattern(bytes("a"), listPattern(bytes("b"), bytes("c"))), none, "a", "b", "c"))
        == "on pat(a, {b, c})")

    #expect(try header(function(run, .null, none)) == "on run")
    #expect(try header(function(run, bytes("argv"), none, "argv")) == "on run argv")
    #expect(try header(function(run, listPattern(bytes("a"), bytes("b")), none, "a", "b")) == "on run {a, b}")
}

/**
 A word of the language in the place of a name is stored as a code. It
 is a variable when the function has it in its variables, in order, and
 a constant when it has not. A value in that place is a constant too.
 */
@Test func `handler headers with words stored as codes`() throws {
    func function(_ arguments: Value, _ labels: Value, _ variables: Value..., code: [UInt8] = [0x0f]) -> Function {
        Function(offset: 2, name: bytes("f"), arguments: arguments, labels: labels, variables: variables, code: code)
    }
    func source(_ function: Function) throws -> String {
        let terms = try Registry.default()
        let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(strict: true, terms: terms))
        return try format(Script(handlers: [decompiler.function(function, [])]), terms: terms)
    }
    let none = Value.pair(Pair(empty: true))
    let yes = Value.object(.constant(0x7361_766f_7965_7320))

    #expect(try header(function(listPattern(code("quot"), bytes("x")), none, code("quot"), bytes("x"))) == "on f(quote, x)")
    // The first one is a constant: the function has `x` first.
    #expect(try header(function(listPattern(code("quot"), bytes("x"), code("quot")), none, bytes("x"), code("quot"))) == "on f(«class quot», x, quote)")
    // A variable whose code has no word.
    #expect(try header(function(listPattern(code("zzzz")), none, code("zzzz"))) == "on f(«property zzzz»)")
    // Constants: a class, a value, an enumerator, and a class whose word names a variable.
    #expect(try header(function(listPattern(code("ctxt"), .integer(1), yes, bytes("x"), code("spac")), none, bytes("x")))
        == "on f(text, 1, yes, x, «class spac»)")
    #expect(try header(function(none, bindings((code("for "), code("quot")), (bytes("flag"), code("tab "))), code("quot"), code("tab ")))
        == "on f for quote given flag:tab")
    #expect(try header(function(
        listPattern(listPattern(code("quot"), bytes("a")), bindings((bytes("k"), code("pnam")))), none, code("quot"), bytes("a"), code("pnam"),
    )) == "on f({quote, a}, {k:name})")

    // The body reads the variable by its place: PushVariable 0, Return,
    // and the Return that ends every handler.
    #expect(try source(function(listPattern(code("quot")), none, code("quot"), code: [0xa0, 0x0f, 0x0f])) == "on f(quote)\n    return quote\nend f\n")
    // The word `return` is not read by the compiler (GetData), and its code is.
    let named = listPattern(code("ret "))
    #expect(try source(function(named, none, code("ret "), code: [0xa0, 0x0f, 0x0f])) == "on f(return)\n    return return\nend f\n")
    #expect(try source(function(named, none, code("ret "), code: [0xa0, 0x45, 0x0f, 0x0f])) == "on f(return)\n    return «property ret »\nend f\n")
}

/**
 A word that names a property is the property of `it` when it stands
 alone. It is a variable only where a statement makes one (a
 parameter, `repeat with name`, `on error name`) or under a line
 `local name`, and a global only under a line `global name` of the
 handler. So a variable or a global with a code and no such statement
 has its line, and the property of `it` keeps `its` beside it.

 The thirteen globals of the language need no line: `quote`, `pi`.
 */
@Test func `a variable named by a word has its local or global line`() throws {
    func source(_ function: Function) throws -> String {
        let tool = try Decompiler(script: CompiledScript(), options: RebuildOptions(strict: true, terms: Registry.default()))
        return try format(Script(handlers: [tool.function(function, [])]), terms: Registry.default())
    }
    let none = Value.pair(Pair(empty: true))
    func function(_ arguments: Value = none, variables: [Value] = [], literals: [Value] = [], code: [UInt8]) -> Function {
        Function(offset: 2, name: bytes("f"), arguments: arguments, labels: none, variables: variables, literals: literals, code: code)
    }
    // Push1, PopVariable 0, StoreResult, PushVariable 0, Push1, MakeVector, Return, Return.
    let local = function(variables: [code("pnam")], code: [0x6b, 0xb0, 0x4f, 0xa0, 0x6b, 0x76, 0x0f, 0x0f])
    #expect(try source(local) == "on f()\n    local name\n    set name to 1\n    return {name}\nend f\n")
    // The same code with a parameter: the statement `on f(name)` makes the variable.
    let parameter = function(listPattern(code("pnam")), variables: [code("pnam")], code: [0x6b, 0xb0, 0x4f, 0xa0, 0x6b, 0x76, 0x0f, 0x0f])
    #expect(try source(parameter) == "on f(name)\n    set name to 1\n    return {name}\nend f\n")
    // PushGlobal 0, Push1, MakeVector, Return, Return.
    let global = function(literals: [code("pnam")], code: [0xc0, 0x6b, 0x76, 0x0f, 0x0f])
    #expect(try source(global) == "on f()\n    global name\n    return {name}\nend f\n")
    let ofLanguage = function(literals: [code("quot")], code: [0xc0, 0x6b, 0x76, 0x0f, 0x0f])
    #expect(try source(ofLanguage) == "on f()\n    return {quote}\nend f\n")
    // PushIt, PushLiteral 0, MakeObjectAlias, GetData, PushVariable 0, GetData, Push2, MakeVector, Return, Return.
    let both: [UInt8] = [0x2a, 0xe0, 0x2c, 0x45, 0xa0, 0x45, 0x6c, 0x76, 0x0f, 0x0f]
    let beside = function(listPattern(code("pnam")), variables: [code("pnam")], literals: [code("pnam")], code: both)
    #expect(try source(beside) == "on f(name)\n    return {its name, name}\nend f\n")
    // With no variable of that word, the word alone is the property.
    let alone = function(listPattern(bytes("x")), variables: [bytes("x")], literals: [code("pnam")], code: both)
    #expect(try source(alone) == "on f(x)\n    return {name, x}\nend f\n")
}

/**
 A name stored as a code is compared with the other names of the
 handler like a name stored as text: a file changed by hand can give
 one code to two variables, or use the global of that word too. The
 compiler itself writes the global before the variable in two cases.
 */
@Test func `variables named by one code are printed apart`() throws {
    func decompiler(strict: Bool = false) throws -> Decompiler {
        try Decompiler(script: CompiledScript(), options: RebuildOptions(strict: strict, terms: Registry.default()))
    }
    func source(_ function: Function, _ decompiler: Decompiler) throws -> String {
        try format(Script(handlers: [decompiler.function(function, [])]), terms: Registry.default())
    }
    let none = Value.pair(Pair(empty: true))
    let key = Variable.key(for: "quot")

    // PushVariable 0, StoreResult, PushVariable 1, Return, Return.
    let twice = Function(offset: 2, name: bytes("f"), arguments: none, labels: none, variables: [code("quot"), code("quot")], code: [0xa0, 0x4f, 0xa1, 0x0f, 0x0f])
    var tool = try decompiler()
    #expect(try source(twice, tool) == "on f()\n    quote\n    return |\(key)_1|\nend f\n")
    #expect(tool.diagnostics.map(\.message) == ["the variables 0 and 1 of the handler are both named \(key.quoted): it is printed as \(key)_1"])
    #expect(throws: ScriptError.self) { try decompiler(strict: true).function(twice, []) }

    // A parameter, and the global of the same word: PushGlobal 0, StoreResult, PushVariable 0, Return, Return.
    let both = Function(
        offset: 2, name: bytes("f"), arguments: listPattern(code("quot")), labels: none,
        variables: [code("quot")], literals: [code("quot")], code: [0xc0, 0x4f, 0xa0, 0x0f, 0x0f],
    )
    tool = try decompiler()
    #expect(try source(both, tool) == "on f(|\(key)_0|)\n    quote\n    return |\(key)_0|\nend f\n")
    #expect(tool.diagnostics.map(\.message) == ["the variable 0 of the handler has the name of a global the handler uses, \(key.quoted): it is printed as \(key)_0"])

    // The compiler writes this for a property of a script object made in a handler,
    // `property x : quote` then `property quote : 1`: the global, then the variable.
    // PushGlobal 0, StoreResult, Push1, PopVariable 0, StoreResult, PushVariable 0, Return, Return.
    let after = Function(
        offset: 2, name: bytes("f"), arguments: none, labels: none,
        variables: [code("quot")], literals: [code("quot")], code: [0xc0, 0x4f, 0x6b, 0xb0, 0x4f, 0xa0, 0x0f, 0x0f],
    )
    tool = try decompiler()
    #expect(try source(after, tool) == "on f()\n    quote\n    set quote to 1\n    return quote\nend f\n")
    #expect(tool.diagnostics.isEmpty)
    // The global after the variable is not what a compiler writes.
    let before = Function(
        offset: 2, name: bytes("f"), arguments: none, labels: none,
        variables: [code("quot")], literals: [code("quot")], code: [0x6b, 0xb0, 0x4f, 0xc0, 0x0f, 0x0f],
    )
    tool = try decompiler()
    #expect(try source(before, tool) == "on f()\n    set |\(key)_0| to 1\n    return quote\nend f\n")
    #expect(tool.diagnostics.count == 1)
}

/**
 The labels of an event handler are stored with the function, so they
 are read, not guessed from the names of the variables.
 */
@Test func `event handler headers from stored parameters`() throws {
    func function(_ event: Value, _ arguments: Value, _ labels: Value, _ variables: String...) -> Function {
        Function(
            offset: 2, name: event, arguments: arguments, labels: labels,
            variables: variables.map { bytes($0) }, code: [0x68, 0x0f],
        )
    }
    // A command of Standard Additions: its words can be used anywhere.
    #expect(try header(function(
        eventIdentifier("syso", "dlog"), bytes("msg"),
        bindings((code("btns"), bytes("b")), (code("dflt"), bytes("d"))), "msg", "b", "d",
    )) == "on display dialog msg buttons b default button d")
    #expect(try header(function(eventIdentifier("GURL", "GURL"), bytes("theURL"), .pair(Pair(empty: true)), "theURL")) == "on open location theURL")

    // A command of Mail: its words compile only inside `using terms
    // from`, so the handler is printed in such a block. The names of
    // the variables do not matter.
    let terms = try Registry.default()
    let rule = function(eventIdentifier("emal", "cpma"), bytes("a"), bindings((code("pmar"), bytes("b"))), "a", "b")
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(strict: true, terms: terms))
    let source = try format(Script(handlers: [decompiler.function(rule, [])]), terms: terms)
    #expect(source == """
    using terms from application "Mail"
        on perform mail action with messages a for rule b
        end perform mail action with messages
    end using terms from

    """)

    // A command that no dictionary has: the raw form.
    #expect(try header(function(
        eventIdentifier("zzzz", "yyyy"), bytes("a"), bindings((code("pmar"), bytes("b"))), "a", "b",
    )) == "on «event zzzzyyyy» a given «class pmar»:b")
}

/**
 Without strict mode, a problem is recorded and the work goes on. A
 decoding problem met while decompiling is reported by the decompile
 stage, with the function and the position of the instruction.
 */
@Test func `diagnostics of a handler`() throws {
    let script = CompiledScript()
    let decompiler = Decompiler(script: script, options: RebuildOptions())
    // Opcode 97 (PushLiteralExtended) needs two more bytes; one is missing.
    let function = Function(offset: 5, name: bytes("cut"), code: [0x0f, 97, 0])
    _ = try decompiler.function(function, [])
    let decoding = try #require(decompiler.diagnostics.first)
    #expect(decoding.stage == .decompile)
    #expect(decoding.function == 5 && decoding.offset == 1)
    #expect(decoding.description.hasPrefix("decompile at 0x1: "))

    // A problem that is not about one instruction has no position.
    decompiler.report(5, "something else")
    #expect(decompiler.diagnostics.last?.offset == nil)
    #expect(decompiler.diagnostics.last?.description == "decompile: something else")
}

@Test func `function name recovery`() throws {
    var function = bytes("helper").functionName(nil)
    try #require(function.name == "helper" && function.event == nil && !function.isRun, "function name")
    let eventValue = eventIdentifier("aevt", "oapp")
    function = eventValue.functionName(nil)
    try #require(function.name == "run" && function.event != nil && function.isRun, "run event")
}
