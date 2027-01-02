import FAS
import OSAToolbox
import Testing
import TestSupport

/**
 Inputs that once made the tool crash, found by the fuzzer
 (`Scripts/fuzz.sh`) and kept under `testdata/fuzz`.

 Each file is run the way the fuzzer runs it. The test passes when the
 tool returns, with a result or with an error.
 */
@Test(arguments: (try? TestData.names(in: "fuzz", suffix: ".scpt")) ?? [])
func `fuzz finding does not crash`(name: String) throws {
    let input = try TestData.bytes("fuzz/\(name).scpt")
    let limits = OSAToolbox.Limits(maxInputBytes: 1 << 20, maxObjects: 10000, maxReferences: 10000, maxDepth: 128, maxBlobBytes: 1 << 20)
    if let listing = try? disassemble(input, options: DisassembleOptions(limits: limits)) {
        _ = listing.text()
        _ = listing.json()
    }
    _ = try? decompile(input, options: DecompileOptions(limits: limits, passes: [.strings]))
}

/** A record whose value contains the record itself: the loop is cut and shown. */
@Test func `cyclic literal is cut`() throws {
    let result = try decompile(TestData.bytes("fuzz/cyclic-literal.scpt"))
    #expect(result.source == "property ICON : {type:«cyclic reference»}\n")
}

/**
 Damaged bytecode that uses one expression twice in a larger one, again
 and again. Printed in full, the first file gave 210 MB of source and
 the second one 80 MB. The repeated part is now replaced, and a
 diagnostic says so.
 */
@Test(arguments: ["repeated-expression", "repeated-expression-2"])
func `an expression that repeats itself is cut`(name: String) throws {
    let result = try decompile(TestData.bytes("fuzz/\(name).scpt"))
    #expect(result.source.utf8.count < 1_000_000, "the source has \(result.source.utf8.count) bytes")
    #expect(result.source.contains("«expression too large»"))
    #expect(result.diagnostics.contains { $0.message.contains("repeats one expression too many times") })

    // In strict mode a diagnostic is an error, so the file is refused.
    #expect(throws: (any Error).self) {
        try decompile(TestData.bytes("fuzz/\(name).scpt"), options: DecompileOptions(strict: true))
    }
}

/**
 A handler that the script holds as a value, with a text of 4 KB in
 its name slot. One expression uses the handler 114 times, 23
 statements print that expression, and two handlers have that code:
 the 14 KB of the file gave 124 MB of source, in more than 10
 seconds. The name is now printed short.
 */
@Test func `a name longer than a compiler writes is printed short`() throws {
    let result = try decompile(TestData.bytes("fuzz/long-name.scpt"), options: DecompileOptions(passes: [.strings]))
    #expect(result.source.utf8.count < 4_000_000, "the source has \(result.source.utf8.count) bytes")
    #expect(result.source.contains("on |«long name d712b75b, 4369 bytes: \""))
    #expect(result.diagnostics.count { $0.message.contains("is longer than a compiler writes") } == 1)
}

/**
 A text of 4 KB with 1,727 control characters, which the code pushes
 276 times. A control character prints as `(character id 17)`, so the
 text prints as 41 KB, and the 11 KB of the file gave 11 MB of source.
 The text is now written in full once, and then as its first
 characters.
 */
@Test func `a text that is pushed again and again is printed as its start`() throws {
    let input = try TestData.bytes("fuzz/repeated-text.scpt")
    let result = try decompile(input)
    #expect(result.source.utf8.count < 200_000, "the source has \(result.source.utf8.count) bytes")
    #expect(result.source.utf8.count <= largestOutput(for: input.count))
    #expect(result.source.components(separatedBy: "(character id 0)").count == 742)
    // The text is in full once, in a line of its own under a comment that names its mark: 138 marks in the statements.
    // The file has the code of its handler in two places, and the second one is not printed again.
    #expect(result.source.components(separatedBy: "«long text, 4369 bytes: \"").count == 140)
    #expect(result.source.components(separatedBy: "-- in full, what is printed as «long text, 4369 bytes: \"").count == 2)
    #expect(result.diagnostics.count { $0.message.contains("uses the same large value in more than one place") } == 1)
    #expect(result.diagnostics.count { $0.message.contains("uses the same code in more than one place") } == 1)
}
