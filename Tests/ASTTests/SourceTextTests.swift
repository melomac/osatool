@testable import AST
import Extensions
import Testing

/** The pieces of a text, each one as `kind:text`. */
func pieces(_ text: SourceText) -> [String] {
    var out: [String] = []
    var start = text.text.utf8.startIndex
    for piece in text.pieces {
        let end = text.text.utf8.index(start, offsetBy: Int(piece.length))
        out.append("\(piece.kind):\(text.text[start ..< end])")
        start = end
    }
    #expect(start == text.text.utf8.endIndex, "the pieces are not all of the text: \(text.text)")
    return out
}

/**
 A text literal in the code of the printer is syntax: its words are
 keywords, its signs are operators, and the spaces are plain.
 */
@Test func `a text literal of the printer is syntax`() {
    #expect(pieces("set ") == ["keyword:set", "plain: "])
    #expect(pieces(" is not equal to ") == ["plain: ", "keyword:is", "plain: ", "keyword:not", "plain: ", "keyword:equal", "plain: ", "keyword:to", "plain: "])
    #expect(pieces("'s ") == ["keyword:'s", "plain: "])
    #expect(pieces(" ≠ ") == ["plain: ", "operator:≠", "plain: "])
    #expect(pieces("{}") == ["operator:{}"])
    #expect(pieces(SourceText()).isEmpty)

    // The parts of a text that are not literals keep their kinds.
    let target = SourceText("x", .variable)
    let value = SourceText("12", .number)
    let line: SourceText = "set \(target) to \(value)"
    #expect(line == "set x to 12")
    #expect(pieces(line) == ["keyword:set", "plain: ", "variable:x", "plain: ", "keyword:to", "plain: ", "number:12"])
    #expect(pieces("(" + value + ", " + value + ")") == ["operator:(", "number:12", "operator:,", "plain: ", "number:12", "operator:)"])
}

@Test func `two pieces of one kind that follow each other are one piece`() {
    var text = SourceText("display", .command)
    text.append(" dialog", .command)
    text.append("", .string)
    #expect(pieces(text) == ["command:display dialog"])
    #expect(text.lastKind == .command)

    let words = [SourceText("a", .variable), SourceText("b", .variable)]
    #expect(pieces(words.joined(separator: ", ")) == ["variable:a", "operator:,", "plain: ", "variable:b"])
    #expect(pieces(words.joined()) == ["variable:ab"])

    // A hidden character is always a piece of its own.
    var hidden = SourceText("\u{a0}", .hidden)
    hidden.append("\u{a0}", .hidden)
    #expect(hidden.pieces.count == 2)
}

@Test func `a text keeps its pieces when a part of it is taken away`() {
    let text: SourceText = "\(SourceText("\"é\"", .string)) & \(SourceText("name", .property))"
    #expect(pieces(text) == ["string:\"é\"", "plain: ", "operator:&", "plain: ", "property:name"])

    #expect(pieces(text.dropLast()) == ["string:\"é\"", "plain: ", "operator:&", "plain: ", "property:nam"])
    #expect(pieces(text.dropFirst(2)) == ["string:\"", "plain: ", "operator:&", "plain: ", "property:name"])
    #expect(pieces(text.dropFirst(4)) == ["operator:&", "plain: ", "property:name"])
    #expect(pieces(text.dropFirst(40)).isEmpty)

    var cut = text
    cut.removeLast(utf8: 6)
    #expect(pieces(cut) == ["string:\"é\"", "plain: "])
    cut.removeLast(utf8: 40)
    #expect(cut.isEmpty && cut.pieces.isEmpty && cut.lastKind == nil)
}

/**
 The last thing done to what the printer writes: a character that
 hides text becomes a mark, and a character that draws nothing stays,
 as a piece of its own.
 */
@Test func `the hidden characters of a text are pieces`() {
    let text = SourceText("\"a\u{a0}b\u{1b}c\"", .string) + " & " + SourceText("\"👨\u{200d}👩 cu\u{200d}rl\"", .string)
    let marked = text.marked()
    #expect(marked == "\"a\u{a0}b«U+001B»c\" & \"👨\u{200d}👩 cu\u{200d}rl\"")
    #expect(pieces(marked) == [
        "string:\"a", "hidden:\u{a0}", "string:b", "mark:«U+001B»", "string:c\"", "plain: ", "operator:&", "plain: ",
        "string:\"👨\u{200d}👩 cu", "hidden:\u{200d}", "string:rl\"",
    ])

    // Two hidden characters are two pieces.
    #expect(pieces(SourceText("a\u{a0}\u{a0}b", .variable).marked()) == ["variable:a", "hidden:\u{a0}", "hidden:\u{a0}", "variable:b"])

    // A line feed is the end of a line of the tool. A tab is not written by the tool.
    #expect(pieces(SourceText("a\n\tb", .comment).marked()) == ["comment:a\n", "mark:«U+0009»", "comment:b"])

    // A text with nothing hidden is not changed.
    let plain: SourceText = "set \(SourceText("café", .variable)) to \(SourceText("\"✓\"", .string))"
    #expect(pieces(plain.marked()) == pieces(plain))
}

/**
 The tool writes the text of a date with a narrow no-break space
 (U+202F) in front of `AM`, as Apple's tools write it. It is no hidden
 character there: the tool wrote it.
 */
@Test func `the space of a date is not a hidden character`() {
    let date = SourceFormatter().expr(DateLiteral(value: "1 January 2025 at 9:00:00\u{202f}AM"))
    #expect(pieces(date.marked()) == ["type:date", "plain: ", "date:\"1 January 2025 at 9:00:00\u{202f}AM\""])
    #expect(pieces(SourceFormatter().expr(StringLiteral(value: "9:00\u{202f}AM")).marked()) == ["string:\"9:00", "hidden:\u{202f}", "string:AM\""])
}

/** What each word of a small script is, as the printer writes it. */
@Test func `the printer gives a kind to each word`() {
    let script = Script(handlers: [Handler(
        name: "greet", parameters: [Parameter(name: "who")], body: [
            SourceComment(text: " says hello"),
            SetStmt(target: Variable(name: "answer"), value: Binary(op: .concatenate, left: StringLiteral(value: "Hello "), right: Variable(name: "who"))),
            AST.Expression(value: CommandCall(name: "beep", arguments: [DirectArgument(value: NumberLiteral(integer: 2))])),
            Comment(text: "a note of the tool"),
            Return(value: BooleanLiteral(value: true), explicit: true),
        ],
    )])
    let text = formatPieces(script, terms: nil)
    #expect(text == format(script, terms: nil))
    let found = pieces(text).filter { !$0.hasPrefix("plain:") }
    #expect(found == [
        "keyword:on", "function:greet", "operator:(", "variable:who", "operator:)",
        "comment:-- says hello",
        "keyword:set", "variable:answer", "keyword:to", "string:\"Hello \"", "operator:&", "variable:who",
        "command:beep", "number:2",
        "note:-- a note of the tool",
        "keyword:return", "constant:true",
        "keyword:end", "function:greet",
    ], "\(found)")
}

/** A statement of a text, with the code it was made from: the text after its margin. */
private func noted(_ text: String, code: Range<Int>, margin: Int = 0) -> SourceText {
    var line = SourceText.plain(String(repeating: " ", count: margin)) + SourceText(syntax: text)
    line.note(function: 100, code: code, from: margin)
    return line
}

@Test func `the places of a text follow what is done to the text`() {
    let line = noted("log 1", code: 0 ..< 4, margin: 4)
    #expect(line.places == [SourcePlace(start: 4, end: 9, function: 100, code: 0 ..< 4)])

    // After another text, a place is further in the text.
    var block: SourceText = "tell me\n"
    block += line + "\n"
    block += noted("log 2", code: 4 ..< 8, margin: 4) + "\n"
    #expect(block.places.map(\.start) == [12, 22] && block.places.map(\.end) == [17, 27])
    // The block is noted after its statements, and it ends after them.
    block += "end tell"
    block.note(function: 100, code: 0 ..< 9, from: 0)
    #expect(block.places.map(\.end) == [17, 27, 36])
    let joined = [block, block].joined(separator: "\n")
    #expect(joined.places.map(\.start) == [12, 22, 0, 49, 59, 37])

    // A text that is cut keeps what is left of its places.
    var cut = block
    cut.removeLast(utf8: 8)
    #expect(cut.places.map(\.end) == [17, 27, 28])
    cut.removeLast(utf8: 4)
    #expect(cut.places.map(\.end) == [17, 24, 24])
    cut.removeLast(utf8: 2)
    #expect(cut.places.map(\.end) == [17, 22])
    #expect(line.dropFirst(4).places == [SourcePlace(start: 0, end: 5, function: 100, code: 0 ..< 4)])
    #expect(line.dropFirst(6).places.map(\.end) == [3] && line.dropFirst(9).places.isEmpty)

    // Nothing is noted for no text, or for no code.
    var empty = SourceText.plain("    ")
    empty.note(function: 100, code: 0 ..< 4, from: 4)
    #expect(empty.places.isEmpty)
}

/** A mark is longer than the character it is written for: the places after it move with the text. */
@Test func `a mark moves the places that follow it`() {
    var text = noted("log 1", code: 0 ..< 4)
    text += "\n" + SourceText("-- a\tb\u{202e}c", .comment) + "\n"
    text += noted("log 2", code: 4 ..< 8)
    #expect(text.places.map(\.start) == [0, 17] && text.places.map(\.end) == [5, 22])
    let marked = text.marked()
    #expect(marked.text == "log 1\n-- a«U+0009»b«U+202E»c\nlog 2")
    // The first place is before the marks. The second one is after two marks: one for one byte, one for three.
    let size = marked.text.utf8.count
    #expect(marked.places.map(\.start) == [0, size - 5] && marked.places.map(\.end) == [5, size])
    #expect(size == text.text.utf8.count + 2 * 10 - 4)
    // A text with nothing to mark keeps its places.
    #expect(noted("log 1", code: 0 ..< 4).marked().places.count == 1)
}
