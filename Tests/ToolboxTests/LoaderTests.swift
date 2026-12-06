import FAS
import Foundation
import Model
@testable import osatool
@testable import OSAToolbox
import Testing
import TestSupport

/**
 `seccon.scpt` is a loader: it runs the compiled script that it carries
 as data, and does nothing else.

 ```
 set res to run script «data scpt…»
 return res
 ```

 The script inside is printed in its place. That is right only for a
 loader: in any other script, the code around the data would not be
 printed at all, and a file could keep what it really does there,
 beside a harmless script that it never runs.
 */
@Test func `a loader is opened, and that is told`() throws {
    let data = try TestData.bytes("seccon.scpt")
    let result = try decompile(data)
    #expect(result.embedded && !result.holdsUnopenedScript)

    let tool = runTool(["decompile", "--builtin-terminology", "-"], input: data)
    #expect(tool.code == 0 && tool.output == result.source)
    #expect(tool.error == "note: the script only runs a compiled script that it carries: that one is printed (--no-unwrap prints the loader)\n")

    let outer = runTool(["decompile", "--builtin-terminology", "--no-unwrap", "-"], input: data)
    #expect(outer.output.hasPrefix("set res to run script «data scpt"))
    #expect(outer.error.isEmpty)
}

/**
 The same file, with one code changed in the outer script: `run script`
 (`sysodsct`) becomes `do shell script` (`sysoexec`). The outer script
 now does something else with the data, so it is the one that is
 printed.
 */
func scriptThatDoesMore() throws -> [UInt8] {
    var data = try TestData.bytes("seccon.scpt")
    let code = Array("sysodsct".utf8)
    let places = data.indices.filter { data[$0...].starts(with: code) }
    // The only place is in the outer script: the script inside runs no script.
    let place = try #require(places.count == 1 ? places.first : nil)
    data.replaceSubrange(place ..< place + 8, with: Array("sysoexec".utf8))
    return data
}

@Test func `a script that does more than run its data is not opened`() throws {
    let data = try scriptThatDoesMore()

    let result = try decompile(data)
    #expect(!result.embedded && result.holdsUnopenedScript)
    #expect(result.source.hasPrefix("set res to do shell script «data scpt4661736455415320"))
    #expect(result.source.hasSuffix("»\nreturn res\n"))
    // It is a script like any other one: nothing to report, also in strict mode.
    #expect(result.diagnostics.isEmpty)
    #expect(try decompile(data, options: DecompileOptions(strict: true)).source == result.source)
    // Nothing is said about the data when the caller asked for the outer script.
    #expect(try !decompile(data, options: DecompileOptions(disableEmbeddedUnwrap: true)).holdsUnopenedScript)

    let tool = runTool(["decompile", "--builtin-terminology", "-"], input: data)
    #expect(tool.code == 0)
    #expect(tool.error == "note: the script carries a compiled script as data and does more than run it: the data is printed as it is, not opened (--unwrap opens it)\n")
}

/**
 `outer` with the script that it carries replaced by `script`. In both
 fixtures the data is a short block: kind 15, a reference and a size of
 two bytes each, class 13, then the data, which is `scpt` and the script.
 */
func carrying(_ script: [UInt8], in outer: [UInt8]) throws -> [UInt8] {
    let start = Array("scptFasd".utf8)
    let places = outer.indices.filter { outer[$0...].starts(with: start) }
    let place = try #require(places.count == 1 ? places.first : nil)
    let old = Int(outer[place - 3]) << 8 | Int(outer[place - 2])
    let new = script.count + 4
    try #require(new <= 0xffff)
    return outer[..<(place - 3)] + [UInt8(new >> 8), UInt8(new & 0xff)] + outer[(place - 1) ..< (place + 4)] + script + outer[(place + old)...]
}

/**
 `forceEmbeddedUnwrap` (`--unwrap`) is for the reader who has seen the
 outer script and wants the one in its data. That one is printed in
 place of the outer script, and the result says that code is left out.
 */
@Test func `a script that does more than run its data is opened when asked`() throws {
    let data = try scriptThatDoesMore()
    let inner = try decompile(TestData.bytes("seccon.scpt")).source

    let result = try decompile(data, options: DecompileOptions(forceEmbeddedUnwrap: true))
    #expect(result.embedded && result.omitsOuterCode && !result.holdsUnopenedScript)
    #expect(result.source == inner)
    #expect(try decompile(data, options: DecompileOptions(strict: true, forceEmbeddedUnwrap: true)).source == inner)
    // Without it, and when the caller asked for the outer script, nothing changes.
    #expect(try !decompile(data).omitsOuterCode)
    let outer = try decompile(data, options: DecompileOptions(disableEmbeddedUnwrap: true, forceEmbeddedUnwrap: true))
    #expect(!outer.embedded && !outer.omitsOuterCode && outer.source.hasPrefix("set res to do shell script «data scpt"))

    let tool = runTool(["decompile", "--builtin-terminology", "--unwrap", "-"], input: data)
    #expect(tool.code == 0 && tool.output == inner)
    #expect(tool.error == "note: the script does more than run the compiled script that it carries: that one is printed, and the code of the script is not\n")

    let both = runTool(["decompile", "--unwrap", "--no-unwrap", "-"], input: data)
    #expect(both.code == 64 && both.output.isEmpty)
    #expect(both.error.contains("--unwrap and --no-unwrap cannot be used together"))
}

/** A loader, and a script that carries nothing, are printed the same with and without it. */
@Test func `asking changes nothing for a loader and for a plain script`() throws {
    for name in ["seccon.scpt", "demo.scpt"] {
        let data = try TestData.bytes(name)
        let plain = try decompile(data)
        let forced = try decompile(data, options: DecompileOptions(forceEmbeddedUnwrap: true))
        #expect(forced.source == plain.source && forced.embedded == plain.embedded, "\(name)")
        #expect(!forced.omitsOuterCode && !forced.holdsUnopenedScript, "\(name)")
        let tool = runTool(["decompile", "--builtin-terminology", "--unwrap", "-"], input: data)
        #expect(tool.error == runTool(["decompile", "--builtin-terminology", "-"], input: data).error, "\(name)")
    }
}

/**
 Only one script is opened that way. Here a script that does more than
 run its data carries a second one of the same kind, which carries the
 script of `seccon.scpt`:

 ```
 set res to do shell script «data scpt…»        left out, and that is told
   set res to do shell script «data scpt…»      printed, with its data
     use framework "Foundation" …               not opened, and that is told
 ```
 */
@Test func `one script is opened when asked, not the ones inside it`() throws {
    let middle = try scriptThatDoesMore()
    let data = try carrying(middle, in: middle)
    let result = try decompile(data, options: DecompileOptions(forceEmbeddedUnwrap: true))
    #expect(result.embedded && result.omitsOuterCode && result.holdsUnopenedScript)
    #expect(try result.source == decompile(middle).source)

    let tool = runTool(["decompile", "--builtin-terminology", "--unwrap", "-"], input: data)
    #expect(tool.output == result.source)
    #expect(tool.error == """
    note: the script does more than run the compiled script that it carries: that one is printed, and the code of the script is not
    note: more compiled scripts are carried as data: they are not opened

    """)
}

/** A loader around such a script is opened as always, then the script inside is opened because it was asked. */
@Test func `a loader is opened before the script that was asked for`() throws {
    let data = try carrying(scriptThatDoesMore(), in: TestData.bytes("seccon.scpt"))
    let plain = try decompile(data)
    #expect(plain.embedded && plain.holdsUnopenedScript && plain.source.hasPrefix("set res to do shell script «data scpt"))
    let result = try decompile(data, options: DecompileOptions(forceEmbeddedUnwrap: true))
    #expect(result.embedded && result.omitsOuterCode && !result.holdsUnopenedScript)
    #expect(try result.source == decompile(TestData.bytes("seccon.scpt")).source)
}

/** Of several scripts that one script carries, the first one of the file is the one opened. */
@Test func `the scripts that a file carries are found in the order of the file`() {
    func data(_ text: String) -> Value {
        .rawData(RawData(Array("scptFasd\(text)".utf8)))
    }
    let other = Value.rawData(RawData(Array("scptNot a script".utf8)))
    let graph = Value.vector(Vector(children: [other, .vector(Vector(children: [data("1"), other])), data("2"), data("1")]))
    #expect(graph.carriedScripts.map { String(decoding: $0, as: UTF8.self) } == ["Fasd1", "Fasd2"])
    #expect(other.carriedScripts.isEmpty)
}

/** A script with no compiled script inside says nothing about one. */
@Test func `a plain script holds no unopened script`() throws {
    let result = try decompile(TestData.bytes("demo.scpt"))
    #expect(!result.embedded && !result.holdsUnopenedScript)
}

/**
 A file can be the data of a compiled script alone, with no script
 around it. The script is opened like the one of a loader, but there
 is no loader to tell of.
 */
@Test func `a file that is the data of a script alone is told as that`() throws {
    let inner = try TestData.bytes("demo.scpt")
    let size = UInt32(inner.count + 4)
    let count = (0 ..< 4).map { UInt8(truncatingIfNeeded: size >> (24 - 8 * UInt32($0))) }
    let data = Array("FasdUAS 1.101.10".utf8) + [18, 0, 0, 0, 0, 13] + count + Array("scpt".utf8) + inner
    let result = try decompile(data)
    #expect(result.embedded && result.inputIsDataAlone)
    #expect(try result.source == decompile(inner).source)

    let tool = runTool(["decompile", "--builtin-terminology", "-"], input: data)
    #expect(tool.code == 0)
    #expect(tool.error.contains("note: the file is the data of a compiled script, with no script around it: that script is printed\n"))
    #expect(!tool.error.contains("--no-unwrap"))

    // A loader is a script around the data.
    #expect(try !decompile(TestData.bytes("seccon.scpt")).inputIsDataAlone)
}

/**
 `disassemble` lists the functions that other functions hold as
 literals: a script object defined in a handler is made by such a
 function, and its handlers are literals of that one. Before, their
 code was in no listing.
 */
@Test func `functions held as literals are listed`() throws {
    let listing = try disassemble(TestData.bytes("compiled/script_objects.scpt"))
    #expect(listing.functions.map(\.path) == [
        "",
        "function[2].literal[2]",
        "function[2].literal[2].literal[1]",
        "function[2].literal[2].literal[1].literal[2]",
        "function[2].literal[2].literal[1].literal[2].literal[3]",
    ])
    #expect(listing.functions.map(\.name).filter { $0.hasPrefix("\"") } == ["\"makeWorkflow\"", "\"newItem\"", "\"addItem\""])
    #expect(listing.functions.allSatisfy { !$0.instructions.isEmpty && $0.findings.isEmpty })
}

/**
 In a file changed by hand, a chain of functions, each one a literal
 of the one before, can be as long as the file allows. They are listed
 down to a depth, and a diagnostic says that the ones inside are not.
 */
@Test func `functions held as literals are listed down to a depth`() throws {
    // `PushUndefined, Return`: a handler with no statement.
    func function(_ name: String, holding inner: Vector?) -> Vector {
        Vector(type: 16, hasType: true, children: [
            .null, .bytes(Array(name.utf8)), .null, .null, .null,
            .vector(Vector()), .vector(Vector(children: inner.map { [.vector($0)] } ?? [])), .bytes([0x68, 0x0f]),
        ])
    }
    var chain = function("f0", holding: nil)
    for level in 1 ... maximumHeldFunctionDepth + 10 {
        chain = function("f\(level)", holding: chain)
    }
    let entry = try Entry(offset: 2, name: .bytes(Array("top".utf8)), value: .vector(chain), kind: .function(#require(Function(offset: 2, vector: chain))))
    var listing = Disassembly()
    try list(CompiledScript(table: ScriptTable(entries: [entry])), into: &listing, options: DisassembleOptions())
    #expect(listing.functions.count == maximumHeldFunctionDepth + 1)
    #expect(listing.diagnostics.count == 1)
    #expect(listing.diagnostics.first?.message.hasPrefix("functions are held as literals more than \(maximumHeldFunctionDepth) deep: the ones inside function[2].literal[0]") == true)
}

/**
 The compiler puts a `tell current application` block by itself around
 a command of a scripting addition, also in the middle of an
 expression, in a script that has the line `use scripting additions`
 and in no other one. Elsewhere such a block is not the code of a
 compiler, and `disassemble` says so, like `decompile` does.
 */
@Test func `a tell inside an expression is told where no compiler adds one`() throws {
    func code4(_ text: String) -> Value {
        .object(.constant(StoredCode(text.utf8.reduce(0) { $0 << 8 | UInt64($1) }, count: text.utf8.count)))
    }
    // `1 + (tell current application … 2 … end tell)`:
    // Push1, PushLiteral 0, Tell, Push2, EndTell, Add, StoreResult, GetResult, Return.
    let code: [UInt8] = [0x6b, 0xe0, 0x12, 0x00, 0x00, 0x6c, 0x55, 0x1e, 0x4f, 0x50, 0x0f]
    let function = Vector(type: 16, hasType: true, children: [
        .null, .bytes(Array("t".utf8)), .null, .null, .null,
        .vector(Vector()), .vector(Vector(children: [code4("misccura")])), .bytes(code),
    ])
    let handler = try Entry(offset: 2, name: .bytes(Array("t".utf8)), value: .vector(function), kind: .function(#require(Function(offset: 2, vector: function))))
    // The list of imports of a script with the line `use scripting additions`.
    let line = Vector(type: 22, hasType: true, children: [.null, .null, code4("osax")])
    let imports = Vector(children: [.null, .null, .vector(Vector(children: [.binding(Binding(value: .vector(Vector(children: [.null, .vector(line)]))))]))])
    let uses = Entry(offset: 3, name: code4("pimr"), value: .vector(imports), kind: .value)

    var plain = Disassembly()
    try list(CompiledScript(table: ScriptTable(entries: [handler])), into: &plain, options: DisassembleOptions())
    #expect(plain.functions.first?.findings.first?.kind == .values)
    #expect(plain.functions.first?.findings.first?.message.hasPrefix("Tell starts a statement") == true)

    var additions = Disassembly()
    try list(CompiledScript(table: ScriptTable(entries: [handler, uses])), into: &additions, options: DisassembleOptions())
    #expect(additions.functions.first?.findings.isEmpty == true)
}
