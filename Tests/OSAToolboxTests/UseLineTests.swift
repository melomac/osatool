import Extensions
import OSAToolbox
import Terminology
import Testing
import TestSupport

// The commands that a `use` line gives to a script, and the `tell`
// blocks that the compiler adds by itself around them.
//
// The files of `Tests/testdata/uses` were compiled once, run-only,
// with a script library named `Lib` beside them. Its dictionary has
// one command:
//
//     frobnicate x with twice over        event LibXFrob, parameter twic
//
// `library-parent` uses another library, `Lib2`, which has one handler
// and no dictionary.
//
// No test compiles them again: the library is not on every machine.
// The cases with an application are probes (`scopes`), which the
// compiler reads again.

/** The built-in terminology, with the dictionary of the script library `Lib`, as `learn` reads it from the bundle of the library. */
private func terminologyWithLibrary() throws -> ScriptingTerminology {
    var registry = try Registry.default()
    let frobnicate = try Command(
        code: EventCode(parsing: "LibXFrob"), name: "frobnicate",
        parameters: ["twic": CommandParameter(code: "twic", name: "twice over", type: "boolean")],
        parameterOrder: ["twic"], hasDirectParameter: true,
    )
    registry.add(ScriptingDictionary(name: "Lib", commands: [frobnicate.code: frobnicate]))
    return ScriptingTerminology(registry)
}

/**
 With the dictionary of the library, each command is printed alone, as
 the source has it: the compiler adds the same block again. That is
 also true in the middle of a statement, where the value of the block
 is one of the statement.
 */
@Test(arguments: ["library-commands", "library-terms"])
func `a command of a script library is printed alone when its word is known`(name: String) throws {
    var options = try DecompileOptions(strict: true, terminology: terminologyWithLibrary())
    options.comments = false
    let result = try decompile(TestData.bytes("uses/\(name).scpt"), options: options)
    #expect(try result.source == (TestData.text("uses/\(name).learned.applescript")))
    #expect(result.diagnostics.isEmpty)
}

/**
 Without the dictionary, the command has no word, and its raw form
 gets no block from the compiler. The block is then printed:

 ```
 frobnicate x                       tell script "Lib" … end tell
 set a to frobnicate x              the block, then `set a to result`
 set c to (count x) & (frobnicate 3)        (tell script "Lib" to «event LibXFrob» 3)
 repeat while (frobnicate x) > 0            the same form: it does not compile
 tools's (frobnicate 5)             tools's («event LibXFrob» 5): the code has no block there
 ```

 A value is never lost, and each form that is not the source is told.
 */
@Test func `a command of a script library keeps its block when its word is not known`() throws {
    let data = try TestData.bytes("uses/library-commands.scpt")
    let result = try decompile(data)
    #expect(try result.source == (TestData.text("uses/library-commands.expected.applescript")))
    let notes = result.diagnostics.map(\.message)
    #expect(notes.count == 5)
    #expect(notes.count(where: { $0.hasSuffix("the block is printed before the statement, which takes its value from `result`") }) == 3)
    #expect(notes.count(where: { $0.hasSuffix("the command is printed with `tell` before it, in a form that does not compile") }) == 2)
    #expect(notes.allSatisfy { $0.hasPrefix("the compiler sends a command to the script library \"Lib\" with a `tell` block of its own") })
    // Strict mode gives no source that is not the one that was compiled.
    #expect(throws: (any Error).self) {
        try decompile(data, options: DecompileOptions(strict: true))
    }
    // The listing follows the stack with the same blocks: it finds nothing.
    #expect(try disassemble(data).functions.allSatisfy(\.findings.isEmpty))
}

/** `using terms from script "Lib"` leaves the library, pushed and removed at once. The block is printed with or without the dictionary. */
@Test func `using terms from a script library is a block`() throws {
    let result = try decompile(TestData.bytes("uses/library-terms.scpt"), options: DecompileOptions(strict: true))
    #expect(try result.source == (TestData.text("uses/library-terms.expected.applescript")))
    #expect(result.source.contains("using terms from script \"Lib\"\n        «event LibXFrob» x\n"))
}

/**
 `property parent : tools`, after `use tools : script "Lib2"`: the
 parent is the value of the line, and its name is printed. With
 `script "Lib2"` in its place the compiler stores a copy of the
 library, which is another file.
 */
@Test func `a parent that is the name of a use line is printed with the name`() throws {
    let result = try decompile(TestData.bytes("uses/library-parent.scpt"), options: DecompileOptions(strict: true))
    #expect(try result.source == (TestData.text("uses/library-parent.expected.applescript")))
    #expect(result.source.contains("use tools : script \"Lib2\"\nproperty parent : tools\n"))
    #expect(result.source.contains("script s\n    property parent : tools\n"))
}
