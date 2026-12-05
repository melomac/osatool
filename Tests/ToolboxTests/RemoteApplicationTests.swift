import FAS
import OSAToolbox
import Testing
import TestSupport

// An application on another computer:
//
//     application "Finder" of machine "eppc://example.invalid"
//
// When the two texts are in the source, the compiler stores one value
// of the type `aprl`: the address of the machine, a `/`, and the name.
//
// The file of `Tests/testdata/remote` was compiled once, run-only. No
// test compiles it again, and nothing in it is a `tell` block: for such
// a block the compiler asks the machine for the words of the
// application. The address is one that no machine has.

/** The two texts are printed, and the text compiles to the same file: the compiler was asked for each form. */
@Test func `an application of another machine is printed with its machine`() throws {
    let result = try decompile(TestData.bytes("remote/remote-application.scpt"), options: DecompileOptions(strict: true))
    #expect(try result.source == (TestData.text("remote/remote-application.expected.applescript")))
    #expect(result.diagnostics.isEmpty)
    #expect(!result.source.contains("«data aprl"))
    // The name is stored with `%` and two digits for a byte that an address cannot have.
    #expect(result.source.contains(#"application "Café %41 #1?x" of machine "eppc://example.invalid/Other""#))
    // A `/` of the address stays in the address: the data is cut at its last `/`.
    #expect(result.source.contains(#"application "der" of machine "eppc://example.invalid/Fin""#))
}
