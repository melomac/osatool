@testable import AST
@testable import Decompilation
import Extensions
import FAS
import Model
import Testing

// MARK: - Records of the stored source, made by hand

/** A record of the stored source, with its three unused slots first. `at` is the two offsets of its code. */
private func record(_ tag: UInt8, type: UInt16 = 0, at range: (UInt16, UInt16) = (0, 0), _ children: Value...) -> Value {
    .statement(Statement(tag: tag, typeInfo: type, start: range.0, end: range.1, children: [.null, .null, .null] + children))
}

/** A line record: what it holds, and the text of its comment in UTF-16. */
private func line(type: UInt16, at range: (UInt16, UInt16) = (0, 0), holds held: Value = .null, _ text: String? = nil) -> Value {
    let wide: Value = text.map { text in
        .vector(Vector(type: 177, hasType: true, children: [.null, .bytes(text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] })]))
    } ?? .null
    return record(SourceTag.line, type: type, at: range, held, .null, wide)
}

/** A block record around some items. */
private func block(_ items: Value...) -> Value {
    var list = Value.pair(Pair(empty: true))
    for item in items.reversed() {
        list = .pair(Pair(head: item, tail: list))
    }
    return record(SourceTag.block, list)
}

/** A statement of the stored source that is no declaration: its tag says nothing to the tool. */
private func statement(at range: (UInt16, UInt16), _ children: Value...) -> Value {
    .statement(Statement(tag: 73, start: range.0, end: range.1, children: [.null, .null, .null] + children))
}

/** Each comment as one line of text: its place, its offsets, how it is printed. An empty line has its offsets only. */
private func described(_ lines: [PlacedLine]) -> [String] {
    lines.map { line in
        line.comment.map { "\($0.place) \(line.start)-\(line.end) \($0.printed)" } ?? "empty \(line.start)-\(line.end)"
    }
}

// MARK: - Reading

/** The type of a line record gives the kind of its comment, and whether it ends the first line of a block. */
@Test func `the comment of a line record`() {
    func comment(_ type: UInt16, _ text: String? = " x") -> String? {
        guard case let .statement(record) = line(type: type, text) else {
            return nil
        }
        return record.comment.map { $0.comment.printed + ($0.isHeader ? " (header)" : "") }
    }
    #expect(comment(0) == "(* x*)")
    #expect(comment(1) == "-- x")
    #expect(comment(6) == "# x")
    #expect(comment(3) == "-- x (header)")
    #expect(comment(4) == "(* x*) (header)")
    #expect(comment(7) == "# x (header)")
    // An empty comment has no text at all.
    #expect(comment(1, nil) == "--")
    // A line with no comment: an empty line, parentheses, a line that goes on.
    #expect(comment(2) == nil)
    #expect(comment(5) == nil)
    #expect(comment(9) == nil)
    // The low byte is the type: the other one says how a word was written.
    #expect(comment(0x101) == "-- x")
    // Another record is no line, whatever its type is.
    guard case let .statement(other) = record(73, type: 1, .null, .null, .null) else {
        return
    }
    #expect(other.comment == nil)
}

/** When the text in UTF-16 is not there, the other form of the text is read. */
@Test func `the text of a comment in its other form`() {
    let held = Value.object(.unicodeText(UnicodeText(text: Array(" caf\u{8e}".unicodeScalars.map { UInt8($0.value) }), style: [0, 0])))
    guard case let .statement(record) = record(SourceTag.line, type: 1, .null, held, .null) else {
        return
    }
    // The byte 0x8e is `é` in MacRoman.
    #expect(record.comment?.comment.text == " café")
}

/** The comments of a handler, in the order of the source, with the offsets of their records. */
@Test func `the comments of the statements of a handler`() {
    // on f() -- F
    //     -- A
    //     set x to 1 -- B
    //     if x then -- C
    //         log 1
    //         -- D
    //     end if -- E
    // end f
    let then = line(type: 3, at: (12, 19), holds: block(statement(at: (12, 17)), line(type: 1, at: (18, 18), " D")), " C")
    let source = line(type: 3, at: (0, 23), holds: block(
        line(type: 1, at: (0, 0), " A"),
        line(type: 1, at: (0, 5), holds: statement(at: (0, 5)), " B"),
        line(type: 1, at: (6, 23), holds: statement(at: (6, 23), statement(at: (6, 9)), then), " E"),
    ), " F")
    let found = source.handlerComments
    #expect(found.opening?.printed == "-- F")
    #expect(described(found.placed) == [
        "ownLine 0-0 -- A",
        "endOfLine 0-5 -- B",
        "header 12-19 -- C",
        "ownLine 18-18 -- D",
        "endOfLine 6-23 -- E",
    ])
}

/** What a handler holds for its statements is a block, one item alone, or nothing. */
@Test func `a handler of one statement, of one comment, of nothing`() {
    #expect(described(line(type: 1, at: (0, 2), holds: statement(at: (0, 2)), " after").handlerComments.placed) == ["endOfLine 0-2 -- after"])
    #expect(described(line(type: 1, at: (0, 0), " alone").handlerComments.placed) == ["ownLine 0-0 -- alone"])
    #expect(Value.null.handlerComments.placed.isEmpty)
    // The comment of the first line, of a handler with no statement.
    let empty = line(type: 3, " first line").handlerComments
    #expect(empty.opening?.printed == "-- first line" && empty.placed.isEmpty)
}

/**
 A script object defined in a handler has its own comments, with
 offsets in other code: they are not read with those of the handler.
 The comment that ends its last line is one of the handler.
 */
@Test func `the comments of a script object are not those of its handler`() {
    let object = record(SourceTag.scriptObject, at: (0, 7), .bytes(Array("s".utf8)), block(line(type: 1, " inside")))
    let source = block(line(type: 1, at: (0, 7), holds: object, " after end script"))
    #expect(described(source.handlerComments.placed) == ["endOfLine 0-7 -- after end script"])
}

/** A file made by hand can have a record that holds itself: each record is read once. */
@Test func `a stored source that holds itself`() {
    let inner = Statement(tag: SourceTag.block, children: [.null, .null, .null, .null])
    let cell = Pair(head: line(type: 1, at: (4, 4), " once"), tail: .null)
    cell.tail = .pair(Pair(head: .statement(inner), tail: .pair(cell)))
    inner.children[3] = .pair(cell)
    #expect(described(Value.statement(inner).handlerComments.placed) == ["ownLine 4-4 -- once"])
    #expect(Value.statement(inner).sourceItems.count == 2)
}

// MARK: - Placing

/**
 A handler made by hand, with where its statements are in its code:

 ```
 set a to 1          made at 5
 if a then           made at 9; then: after 9, up to 21; else: after 21, up to 22
     log 1           made at 17
                     made at 18
 end if
 log 2               made at 27
 ```
 */
private func placedHandler() -> (handler: Handler, places: CodePlaces, block: If) {
    let first = SetStmt(target: Variable(name: "a"), value: NumberLiteral(integer: 1))
    let inner = Expression(value: NumberLiteral(integer: 1))
    let blank = Blank()
    let block = If(condition: Variable(name: "a"), then: [inner, blank])
    let last = Expression(value: NumberLiteral(integer: 2))
    var places = CodePlaces()
    places.note(first, at: 5)
    places.note(block, at: 9)
    places.note(inner, at: 17)
    places.note(blank, at: 18)
    places.note(last, at: 27)
    places.parts[ObjectIdentifier(block)] = [CodePlaces.Part(after: 9, last: 21), CodePlaces.Part(after: 21, last: 22)]
    return (Handler(name: "f", body: [first, block, last]), places, block)
}

/** A comment made by hand, at its offsets. */
private func placed(_ text: String, _ place: CommentPlace, _ start: Int, _ end: Int? = nil) -> PlacedLine {
    PlacedLine(comment: SourceComment(text: " " + text, place: place), start: start, end: end ?? start)
}

/** An empty line made by hand, at the offset of the code that follows it. */
private func emptyLine(_ start: Int) -> PlacedLine {
    PlacedLine(comment: nil, start: start, end: start)
}

/** The statements of the handler as text, with the default words. */
private func printed(_ handler: Handler) throws -> String {
    try SourceFormatter(terms: .default()).statements(handler.body, 0)
}

/** Each comment goes where its offsets say. */
@Test func `comments are placed by their offsets`() throws {
    let (handler, places, _) = placedHandler()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([
        placed("before the first statement", .ownLine, 0),
        placed("after the first statement", .endOfLine, 0, 5),
        placed("before the block", .ownLine, 6),
        placed("on the first line of the block", .header, 12, 19),
        placed("first in the block", .ownLine, 12),
        placed("last in the block", .ownLine, 18),
        placed("and one more", .ownLine, 18),
        placed("on the last line of the block", .endOfLine, 6, 23),
        placed("before the last statement", .ownLine, 24),
        placed("after everything", .ownLine, 28),
    ], in: handler, places)
    // The comments that end the block take the place of its empty last line.
    #expect(try printed(handler) == """
    -- before the first statement
    set a to 1 -- after the first statement
    -- before the block
    if a then -- on the first line of the block
        -- first in the block
        1
        -- last in the block
        -- and one more
    end if -- on the last line of the block
    -- before the last statement
    2
    -- after everything

    """)
}

/** An empty line of the source goes where a comment on a line of its own would, and as many as there are. */
@Test func `empty lines are placed by their offsets`() throws {
    let (handler, places, _) = placedHandler()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([emptyLine(0), emptyLine(6), emptyLine(6), emptyLine(12), emptyLine(24), emptyLine(28)], in: handler, places)
    #expect(try printed(handler) == """

    set a to 1


    if a then

        1

    end if

    2


    """)
}

/**
 The empty line that ends a block is in the code, and the source has
 it too, or a comment there. What the source has is printed once.
 */
@Test func `the lines of the source that end a block`() throws {
    func then(_ lines: [PlacedLine]) throws -> String {
        let (handler, places, block) = placedHandler()
        Decompiler(script: CompiledScript(), options: RebuildOptions()).placeComments(lines, in: handler, places)
        // The empty line of the code is kept when the source ends with one.
        #expect(block.then.count { ($0 as? Blank)?.hasCode == true } == (lines.last?.comment == nil ? 1 : 0))
        return try SourceFormatter(terms: .default()).statements(block.then, 0)
    }
    let comment = placed("last", .ownLine, 18)
    #expect(try then([emptyLine(18)]) == "1\n\n")
    #expect(try then([emptyLine(18), emptyLine(18)]) == "1\n\n\n")
    #expect(try then([comment]) == "1\n-- last\n")
    #expect(try then([comment, emptyLine(18)]) == "1\n-- last\n\n")
    #expect(try then([emptyLine(18), comment]) == "1\n\n-- last\n")
}

/** Without a comment there, the empty last line of a block stays. */
@Test func `an empty last line with no comment stays`() {
    let (handler, places, block) = placedHandler()
    Decompiler(script: CompiledScript(), options: RebuildOptions()).placeComments([placed("first", .ownLine, 12)], in: handler, places)
    #expect(block.then.count == 3 && block.then[2] is Blank)
}

/**
 A stored source that does not go with the code: offsets that no
 statement has, in any order. Every comment is still printed, as a
 comment on a line of its own, and no statement is lost or moved.
 */
@Test func `offsets that match no code only move the comments`() throws {
    let (handler, places, _) = placedHandler()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([
        placed("far after the code", .endOfLine, 60000, 60001),
        placed("the end of a line of no statement", .endOfLine, 6, 7),
        placed("the first line of no block", .header, 24, 26),
        placed("the first line of a block, after its statements", .header, 18, 20),
        placed("back at the start", .ownLine, 0),
        placed("a range that ends before it starts", .endOfLine, 17, 3),
    ], in: handler, places)
    #expect(try printed(handler) == """
    -- back at the start
    set a to 1
    -- the end of a line of no statement
    if a then
        -- a range that ends before it starts
        1
        -- the first line of a block, after its statements
    end if
    -- the first line of no block
    2
    -- far after the code

    """)
}

/** The comment of the first line of `using terms from` is put right after it, where `nestUsingTerms` makes it its first statement. */
@Test func `comments of a using terms block`() throws {
    let block = UsingTerms()
    let inner = Expression(value: NumberLiteral(integer: 1))
    var places = CodePlaces()
    places.note(block, at: 3)
    places.note(inner, at: 9)
    let handler = Handler(name: "f", body: [block, inner])
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([
        placed("on its first line", .header, 4, 10),
        placed("first inside", .ownLine, 4),
        placed("on its last line", .endOfLine, 0, 10),
    ], in: handler, places)
    handler.body = decompiler.nestUsingTerms(handler.body)
    #expect(try printed(handler) == """
    using terms from scripting additions -- on its first line
        -- first inside
        1
    end using terms from -- on its last line

    """)
}

// MARK: - Declarations

/** The comments around the declarations of a script: each one is found by its kind and its name. */
@Test func `comments around the declarations of a script`() throws {
    func name(_ text: String) -> Value {
        .bytes(Array(text.utf8))
    }
    let body = block(statement(at: (0, 2)))
    let run = line(type: 1, at: (0, 6), holds: statement(at: (0, 6)), " on the statement")
    var runItems: Set<ObjectIdentifier> = []
    if case let .statement(record) = run {
        runItems.insert(ObjectIdentifier(record))
    }
    let source = block(
        line(type: 1, " about p"),
        line(type: 6, holds: record(SourceTag.property, name("p"), .integer(1)), " one"),
        line(type: 2),
        line(type: 0, holds: record(73, .null), " on a line that is no declaration "),
        line(type: 1, " about f"),
        line(type: 1, holds: record(SourceTag.handler, record(73, name("f")), body), " after f"),
        record(SourceTag.scriptObject, name("s"), .null),
        line(type: 1, " about a handler that the script does not have"),
        record(SourceTag.handler, record(73, name("gone")), .null),
        line(type: 2),
        line(type: 1, " before the statement"),
        line(type: 2),
        run,
        line(type: 1, " the end"),
        line(type: 2),
    )
    let comments = DeclarationComments(source, runItems: runItems)
    let property = try #require(comments.take(SourceTag.property, DeclarationName(word: "p")))
    #expect(property.comments.before.map { $0.comment?.printed } == ["-- about p"])
    #expect(property.comments.closing?.printed == "# one")
    // The comment of a line that is no declaration goes with the declaration that follows.
    let handler = try #require(comments.take(SourceTag.handler, DeclarationName(name("f"))))
    // The empty line after `p` is kept: it sets the two declarations apart.
    #expect(handler.comments.before.map { $0.comment?.printed } == [nil, "(* on a line that is no declaration *)", "-- about f"])
    #expect(handler.comments.closing?.printed == "-- after f")
    #expect(handler.body == body)
    // A declaration gives its comments once, and only under its own kind.
    #expect(comments.take(SourceTag.handler, DeclarationName(name("f"))) == nil)
    #expect(comments.take(SourceTag.property, DeclarationName(word: "s")) == nil)
    #expect(comments.take(SourceTag.scriptObject, DeclarationName(word: "s"))?.comments.isEmpty == true)
    // The lines before a statement have the offset of that statement. The empty line after
    // the declaration before them is left out: the statements are a block of their own.
    #expect(described(comments.beforeStatements) == ["ownLine 0-0 -- before the statement", "empty 0-0"])
    // What no declaration took is not lost.
    #expect(comments.rest.map { $0.comment?.printed } == ["-- about a handler that the script does not have", "-- the end", nil])
}

/** A handler is found by its event too, and a property by the code of its name. */
@Test func `the name of a declaration`() {
    #expect(DeclarationName(bytes("f")) == DeclarationName(word: "f"))
    #expect(DeclarationName(eventIdentifier("aevt", "oapp")) == DeclarationName(eventIdentifier("aevt", "oapp")))
    #expect(DeclarationName(eventIdentifier("aevt", "oapp")) != DeclarationName(eventIdentifier("aevt", "odoc")))
    #expect(DeclarationName(code("pnam")) == DeclarationName(.constant(0x706e_616d)))
    #expect(DeclarationName(.null) == nil)
    #expect(DeclarationName(nil) == nil)
}
