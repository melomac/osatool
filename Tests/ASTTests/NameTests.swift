@testable import AST
import Testing

/**
 A name has 255 bytes at most (`maximumNameBytes`): the compiler
 refuses a longer one, and so does the system when it loads a file. A
 longer text where a name is expected becomes a short form, which is a
 name too.
 */
@Test func `a name has 255 bytes at most`() {
    let longest = String(repeating: "x", count: 255)
    #expect(Name(longest).text == longest && Name(bytes: Array(longest.utf8)).text == longest)
    #expect(Name("").isEmpty && Name(bytes: []).isEmpty)

    let long = String(repeating: "x", count: 256)
    let short = Name(long)
    #expect(short.text.hasPrefix("«long name ") && short.text.hasSuffix(", 256 bytes: \"" + String(repeating: "x", count: 64) + "…\"»"))
    // A text and the bytes of that text are one name.
    #expect(Name(bytes: Array(long.utf8)) == short)
    // The short form is a name: it is not made short again.
    #expect(Name(short.text) == short && short.text.utf8.count <= maximumNameBytes)
}

/**
 The short form shows the first 64 characters, and fewer when it would
 be longer than a name. No character is cut in two.
 */
@Test func `the short form of a name is a name too`() {
    // 64 characters of 3 bytes have room.
    let wide = Name(String(repeating: "\u{5199}", count: 1000))
    #expect(wide.text.hasSuffix(", 3000 bytes: \"" + String(repeating: "\u{5199}", count: 64) + "…\"»"))
    // 64 characters of 4 bytes have not.
    let wider = Name(String(repeating: "\u{1f600}", count: 1000))
    let shown = wider.text.unicodeScalars.count { $0 == "\u{1f600}" }
    #expect(wider.text.hasSuffix("\u{1f600}…\"»") && shown < 64 && shown > 48)
    #expect(wider.text.utf8.count <= maximumNameBytes && Name(wider.text) == wider)
}

/**
 A byte of a stored name that is not UTF-8 is shown as the replacement
 character, which is 3 bytes of text. It counts as the one byte of the
 file, so the name of 255 such bytes is whole, and it stays whole when
 its text is made a name again.
 */
@Test func `a byte that is not UTF-8 counts as one byte of a name`() {
    let stored = Name(bytes: [UInt8](repeating: 0xff, count: 255))
    #expect(stored.text == String(repeating: "\u{fffd}", count: 255))
    #expect(Name(stored.text) == stored)
    #expect(Name(bytes: [UInt8](repeating: 0xff, count: 256)).text.hasPrefix("«long name "))
    #expect(Name(String(repeating: "\u{fffd}", count: 256)).text.hasPrefix("«long name "))
}

/**
 Every node holds its name as a `Name`, and the printer writes a name
 from a `Name` only. So no text is printed whole as a name when it is
 longer than a name can be, whatever made the node.
 */
@Test func `a node never has a name longer than a name can be`() {
    let long = String(repeating: "n", count: 4096)
    let short = Name(long)
    #expect(Variable(name: Name(long)).name == short && Handler(name: Name(long)).name == short)
    #expect(Label.word(Name(long)) == .word(short) && Parameter(name: Name(long)).name == short)
    let call = HandlerCall(name: Name(long), arguments: [Variable(name: Name(long))])
    let source = SourceFormatter().expr(call, .statement).text
    #expect(source == "|\(short)|(|\(short)|)")
    // A text between quotes and a text made with values are names too.
    let index = 3
    let made: Name = "var_\(index)"
    #expect(made == "var_3" && made.text == "var_3" && "\(made)" == "var_3")
}
