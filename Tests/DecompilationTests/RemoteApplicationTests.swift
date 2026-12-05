@testable import Decompilation
import Testing

/**
 The data of `application "name" of machine "address"` is the address,
 a `/`, and the name. It is cut at its last `/`. Data that the two
 texts would not give again is not read: it is printed as data.
 */
@Test func `the data of an application of another machine is cut at its last slash`() {
    func read(_ text: String) -> String? {
        Array(text.utf8).remoteApplication.map { "\($0.name) @ \($0.machine)" }
    }
    #expect(read("eppc://example.invalid/Finder") == "Finder @ eppc://example.invalid")
    #expect(read("eppc://example.invalid/My%20App") == "My App @ eppc://example.invalid")
    #expect(read("eppc://example.invalid/Caf%C3%A9") == "Café @ eppc://example.invalid")
    #expect(read("eppc://user:pwd@example.invalid:3031/Fin/der") == "der @ eppc://user:pwd@example.invalid:3031/Fin")
    #expect(read("eppc://example.invalid/") == " @ eppc://example.invalid")
    // No name after the machine.
    #expect(read("eppc://example.invalid") == nil)
    #expect(read("eppc:///Finder") == nil)
    // The compiler takes a last `/` away from the address.
    #expect(read("eppc://example.invalid//Finder") == nil)
    // It writes `eppc://` before another address.
    #expect(read("afp://example.invalid/Finder") == nil)
    // Not a byte written with `%`, or not UTF-8.
    #expect(read("eppc://example.invalid/100%") == nil)
    #expect(read("eppc://example.invalid/%zz") == nil)
    #expect(read("eppc://example.invalid/%ff") == nil)
    #expect(read("eppc://example.invalid/a%00b") == nil)
}
