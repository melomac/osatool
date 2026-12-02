import Foundation
import OSAToolbox
import Testing
import TestSupport

private let noTrailer = "the file does not end with the trailer of a compiled script: the system reads such a file as source text, not as a compiled script"

/**
 A file that starts as a compiled AppleScript and does not end with the
 trailer of one is source text for the system. The library still gives
 the compiled script that the file holds, and it says first what is
 wrong with the end of the file. The check itself is tested with the
 target `FAS`.
 */
@Test func `a compiled AppleScript with no trailer is printed and told`() throws {
    let script = try TestData.bytes("demo.scpt")
    let whole = try decompile(script)
    #expect(!whole.diagnostics.map(\.message).contains(noTrailer))

    let cut = Array(script.dropLast(12))
    let result = try decompile(cut)
    #expect(result.source == whole.source)
    #expect(result.language == .appleScript)
    #expect(result.diagnostics.map(\.message) == [noTrailer] + whole.diagnostics.map(\.message))
    #expect(result.diagnostics.first?.stage == .parse)

    // In strict mode the source is made, and the report is an error.
    #expect {
        try decompile(cut, options: DecompileOptions(strict: true))
    } throws: { error in
        guard let strict = error as? StrictDecompilationError else {
            return false
        }
        return strict.source == whole.source && strict.diagnostics.first?.message == noTrailer
    }
}

@Test func `a listing tells of a file with no trailer`() throws {
    let script = try TestData.bytes("demo.scpt")
    let whole = try disassemble(script)
    let cut = Array(script.dropLast(12))
    let listing = try disassemble(cut)
    #expect(listing.diagnostics.map(\.message) == [noTrailer] + whole.diagnostics.map(\.message))
    #expect(listing.functions.count == whole.functions.count)
    #expect {
        try disassemble(cut, options: DisassembleOptions(strict: true))
    } throws: { error in
        error.localizedDescription == noTrailer
    }
}

/**
 The end of the file is checked for the file itself. A script that
 another script carries as data is not a file: nothing is told of its
 own end.
 */
@Test func `the trailer is checked for the file and not for a script that it carries`() throws {
    // A loader: the script that is printed is the one that it carries.
    let loader = try TestData.bytes("seccon.scpt")
    let opened = try decompile(loader)
    #expect(opened.embedded)
    #expect(!opened.diagnostics.map(\.message).contains(noTrailer))

    let cut = try decompile(Array(loader.dropLast(12)))
    #expect(cut.embedded)
    #expect(cut.source == opened.source)
    #expect(cut.diagnostics.map(\.message) == [noTrailer] + opened.diagnostics.map(\.message))

    // The outer script is told of in the same way when it is the one that is printed.
    let outer = try decompile(Array(loader.dropLast(12)), options: DecompileOptions(disableEmbeddedUnwrap: true))
    #expect(!outer.embedded)
    #expect(outer.diagnostics.first?.message == noTrailer)
}

@Test func `the command tells of a file with no trailer`() throws {
    let cut = try Array(TestData.bytes("demo.scpt").dropLast(12))
    let tool = runTool(["decompile", "--builtin-terminology", "-"], input: cut)
    #expect(tool.code == 0)
    #expect(tool.error.hasPrefix("parse: \(noTrailer)\n"))
    #expect(!tool.output.isEmpty)

    let strict = runTool(["decompile", "--builtin-terminology", "--strict", "-"], input: cut)
    #expect(strict.code == 1)
    #expect(strict.output.isEmpty)

    let listing = runTool(["disassemble", "--builtin-terminology", "--strict", "-"], input: cut)
    #expect(listing.code == 1)
    #expect(listing.error == "\(noTrailer)\n")
}
