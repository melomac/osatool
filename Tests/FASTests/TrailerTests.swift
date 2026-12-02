import Extensions
@testable import FAS
import Testing
import TestSupport

/**
 The end of a compiled AppleScript, as the system reads it: see
 `appleScriptTrailerProblem`. Each kind of file below was given to
 `osadecompile`. It loads the files of the first test, and it reads the
 files of the second test as text, or gives them to another component.
 */
@Test func `a compiled AppleScript that the system loads has no problem at its end`() throws {
    let script = try TestData.bytes("demo.scpt")
    #expect(appleScriptTrailerProblem(script) == nil)

    let trailer = Array(script.suffix(12))
    // The loader of AppleScript does not use the size that the trailer gives.
    for size in [0, 12, 13, 0xffff] {
        var changed = script
        changed.replaceSubrange(script.count - 6 ..< script.count - 4, with: bigEndian16(size))
        #expect(appleScriptTrailerProblem(changed) == nil, "size \(size)")
    }
    // It does not read what follows the root object either.
    #expect(appleScriptTrailerProblem(Array(script.dropLast(12)) + [0x58, 0x59] + trailer) == nil)
    #expect(appleScriptTrailerProblem(script + trailer) == nil)
    // The size is counted after a `#!` line: this line has 21 bytes, and the whole file an odd size.
    #expect(appleScriptTrailerProblem(Array("#!/usr/bin/osascript\n".utf8) + script) == nil)

    for name in TestData.compiledFixtures {
        #expect(try appleScriptTrailerProblem(TestData.bytes("compiled/\(name).scpt")) == nil, "\(name)")
    }
}

@Test func `a compiled AppleScript that the system reads as text is told`() throws {
    let script = try TestData.bytes("demo.scpt")
    let body = Array(script.dropLast(12))
    let trailer = Array(script.suffix(12))
    let asText = "the system reads such a file as source text, not as a compiled script"
    let noTrailer = "the file does not end with the trailer of a compiled script: \(asText)"
    let odd = "the size of the file is odd: \(asText)"
    var damaged = script
    damaged[script.count - 1] = 0
    var versioned = script
    versioned[script.count - 7] = 2
    let named = body + Array("xxxx".utf8) + trailer.dropFirst(4)
    let cases: [(String, [UInt8], String)] = [
        ("no trailer", body, noTrailer),
        ("the magic and the versions alone", Array(script.prefix(16)), noTrailer),
        ("another magic", damaged, noTrailer),
        ("bytes after the trailer", script + [0, 0], noTrailer),
        ("another version", versioned, "the trailer of the file has the version 2, not 1: \(asText)"),
        ("one more byte before the trailer", body + [0] + trailer, odd),
        // The line has 21 bytes: the whole file has an even size, and the script after the line an odd one.
        ("an odd size after a #! line", Array("#!/usr/bin/osascript\n".utf8) + body + [0] + trailer, odd),
        ("another component", named, "the trailer of the file names the component \"xxxx\", not \"ascr\": the system does not give the file to AppleScript"),
    ]
    for (name, file, want) in cases {
        #expect(appleScriptTrailerProblem(file) == want, "\(name)")
    }
    // A `#!` line with no end: the parser says so.
    #expect(appleScriptTrailerProblem(Array("#!/usr/bin/osascript".utf8)) == nil)
}
