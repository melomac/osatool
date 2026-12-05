@testable import AST
@testable import Decompilation
import Extensions
import FAS
import Model
import Terminology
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
        line.comment.map { "\($0.place) \(line.start)-\(line.end) \($0.printed.text)" } ?? "empty \(line.start)-\(line.end)"
    }
}

// MARK: - Reading

/** The type of a line record gives the kind of its comment, and whether it ends the first line of a block. */
@Test func `the comment of a line record`() {
    func comment(_ type: UInt16, _ text: String? = " x") -> String? {
        guard case let .statement(record) = line(type: type, text) else {
            return nil
        }
        return record.comment.map { $0.comment.printed.text + ($0.isHeader ? " (header)" : "") }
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
    // The word `the` before a value has the type 256 and no text: it is no `(**)`, which has the type 0.
    #expect(comment(0x100, nil) == nil)
    #expect(comment(0, nil) == "(**)")
    // No compiler puts a text there: it is still printed.
    #expect(comment(0x100) == "(* x*)")
    // Another record is no line, whatever its type is.
    guard case let .statement(other) = record(73, type: 1, .null, .null, .null) else {
        return
    }
    #expect(other.comment == nil)
}

/**
 The record of an object given by its place says how the source wrote
 the place, and where its code ends. The specifier that an instruction
 made there gets the form.
 */
@Test func `the form of an object given by its place`() {
    func spelling(_ type: UInt16) -> IndexSpelling? {
        guard case let .statement(found) = record(SourceTag.index, type: type) else {
            return nil
        }
        return found.indexSpelling
    }
    #expect(spelling(0) == nil)
    #expect(spelling(1) == .word)
    #expect(spelling(256) == .front)
    #expect(spelling(257) == .back)
    #expect(spelling(258) == .number)
    // The type is the whole number: no other one is a form.
    #expect(spelling(2) == nil)
    #expect(spelling(0x201) == nil)

    // `first item of last item of x`, then `2nd item`, read with `GetData`.
    let source = block(
        statement(at: (0, 8), record(SourceTag.index, type: 1, at: (4, 7), .null), record(SourceTag.index, type: 1, at: (1, 4), .null)),
        statement(at: (8, 14), record(SourceTag.index, type: 258, at: (8, 13), .null)),
        // No compiler writes two records that end at one offset.
        statement(at: (14, 20), record(SourceTag.index, type: 1, at: (15, 19), .null), record(SourceTag.index, type: 256, at: (16, 19), .null)),
    )
    let found = source.handlerSource.expressionForms
    #expect(found.map(\.end) == [7, 4, 13, 19, 19])
    #expect(found.map(\.form) == [.index(.word), .index(.word), .index(.number), .index(.word), .index(.front)])
    func made(_ end: Int, isRead: Bool = false, kind: SpecifierKind = .index) -> (node: any Expr, end: Int, isRead: Bool) {
        (Specifier(kind: kind, object: Keyword(fallback: "item"), container: Variable(name: "x"), from: NumberLiteral(integer: 1)), end, isRead)
    }
    func spellings(_ nodes: [(node: any Expr, end: Int, isRead: Bool)]) -> [IndexSpelling?] {
        Decompiler(script: CompiledScript(), options: RebuildOptions()).addForms(found, to: nodes)
        return nodes.map { ($0.node as? Specifier)?.indexSpelling }
    }
    // The record of the value of `return` ends after the `GetData` that reads the value.
    #expect(spellings([made(4), made(7), made(12, isRead: true), made(12), made(19), made(30), made(7, kind: .every)]) == [.word, .word, .number, nil, nil, nil, nil])
    // An expression that ends there has the record.
    #expect(spellings([made(12, isRead: true), made(13)]) == [nil, .number])
}

/**
 The records that say how the source wrote an expression: the type of
 each one is the form, and its second offset is where the code of the
 expression ends.
 */
@Test func `the form of an expression in its record`() {
    func forms(_ value: Value) -> [ExpressionForm] {
        guard case let .statement(found) = value else {
            return []
        }
        return found.expressionForms.map(\.form)
    }
    func ends(_ value: Value) -> [Int] {
        guard case let .statement(found) = value else {
            return []
        }
        return found.expressionForms.map(\.end)
    }
    // `every item of x`, `items of x`.
    #expect(forms(record(SourceTag.every, type: 0, at: (1, 4), .null)) == [.every(isPlural: false)])
    #expect(forms(record(SourceTag.every, type: 1, at: (1, 4), .null)) == [.every(isPlural: true)])
    #expect(ends(record(SourceTag.every, type: 1, at: (1, 4), .null)) == [4])
    #expect(forms(record(SourceTag.every, type: 2, at: (1, 4), .null)).isEmpty)
    // `name of x` (0), `name in x` (256), `x's name` (3).
    let property = record(49, at: (2, 4), .null)
    let owner = record(111, at: (1, 2))
    #expect(forms(record(SourceTag.container, type: 0, at: (1, 4), property, owner)).isEmpty)
    #expect(forms(record(SourceTag.container, type: 256, at: (1, 4), property, owner)) == [.container(.inside)])
    #expect(forms(record(SourceTag.container, type: 3, at: (1, 4), property, owner)) == [.container(.possessive)])
    #expect(forms(record(SourceTag.container, type: 4, at: (1, 4), property, owner)).isEmpty)
    // `my name` (1) and `its name` (2): the form is the one of `me`, of `it`, at the offset after its own instruction.
    let me = record(SourceTag.me, at: (1, 2))
    let it = record(SourceTag.it, at: (1, 2))
    #expect(forms(record(SourceTag.container, type: 1, at: (1, 4), property, me)) == [.possessive])
    #expect(ends(record(SourceTag.container, type: 1, at: (1, 4), property, me)) == [2])
    #expect(forms(record(SourceTag.container, type: 2, at: (1, 4), property, it)) == [.possessive])
    // The type and the owner must agree.
    #expect(forms(record(SourceTag.container, type: 1, at: (1, 4), property, it)).isEmpty)
    #expect(forms(record(SourceTag.container, type: 2, at: (1, 4), property, owner)).isEmpty)
    #expect(forms(record(SourceTag.container, type: 1, at: (1, 4), property)).isEmpty)
    // A comparison written with words.
    #expect(forms(record(61, type: 0, at: (1, 5), .null, .null)).isEmpty)
    #expect(forms(record(61, type: 1, at: (1, 5), .null, .null)) == [.comparison(.words)])
    #expect(forms(record(61, type: 3, at: (1, 5), .null, .null)) == [.comparison(.short)])
    #expect(forms(record(62, type: 256, at: (1, 5), .null, .null)) == [.comparison(.other)])
    #expect(forms(record(65, type: 257, at: (1, 5), .null, .null)) == [.comparison(.order)])
    #expect(forms(record(69, type: 1, at: (1, 5), .null, .null)) == [.comparison(.words)])
    #expect(forms(record(61, type: 2, at: (1, 5), .null, .null)).isEmpty)
    // `and` (70) and `&` (98) are no comparison.
    #expect(forms(record(70, type: 1, at: (1, 5), .null, .null)).isEmpty)
    #expect(forms(record(98, type: 1, at: (1, 5), .null, .null)).isEmpty)
    // `a does not contain b`: `not` directly around the test. With parentheses in the source, a line record is between.
    let contains = record(69, at: (1, 5), .null, .null)
    #expect(forms(record(SourceTag.not, at: (1, 6), contains)) == [.joinedNot])
    #expect(ends(record(SourceTag.not, at: (1, 6), contains)) == [6])
    #expect(forms(record(SourceTag.not, at: (1, 6), record(67, at: (1, 5), .null, .null))) == [.joinedNot])
    #expect(forms(record(SourceTag.not, at: (1, 6), line(type: 5, at: (1, 5), holds: contains))).isEmpty)
    #expect(forms(record(SourceTag.not, at: (1, 6), record(61, at: (1, 5), .null, .null))).isEmpty)
    #expect(forms(record(SourceTag.not, at: (1, 6))).isEmpty)

    // The word `the` is a line record of type 256 with no text around what it holds.
    func isArticle(_ value: Value) -> Bool {
        guard case let .statement(found) = value else {
            return false
        }
        return found.isArticle
    }
    #expect(isArticle(line(type: 256, holds: owner)))
    #expect(!isArticle(line(type: 256, holds: owner, " x")))
    #expect(!isArticle(line(type: 0, holds: owner)))
    #expect(!isArticle(line(type: 257, holds: owner)))
    #expect(!isArticle(record(73, type: 256, .null, .null, .null)))

    // The offset where the code ends: the one of the record, or the one of what it holds when it has none.
    func codeEnd(_ value: Value) -> Int {
        guard case let .statement(found) = value else {
            return -1
        }
        return found.codeEnd
    }
    #expect(codeEnd(owner) == 2)
    #expect(codeEnd(line(type: 256, at: (1, 2), holds: owner)) == 2)
    // `set the name of the x to y`: the target and its container record have no offsets, and the property has them.
    let target = line(type: 256, holds: record(SourceTag.container, record(49, at: (78, 80), .null), line(type: 256, at: (77, 78), holds: record(111, at: (77, 78)))))
    #expect(codeEnd(target) == 80)
    // `set the x to y`: a variable has no code of its own.
    #expect(codeEnd(line(type: 256, holds: record(111))) == 0)
    #expect(codeEnd(record(73)) == 0)
}

/** The forms of a handler, read from its stored source, and given to the expressions that the code makes. */
@Test func `the forms of the expressions of a handler`() {
    let source = block(
        // set the z to the x's name
        record(
            SourceTag.set, at: (0, 6),
            line(type: 256, at: (1, 4), holds: record(SourceTag.container, type: 3, at: (1, 4), record(49, at: (2, 4), .null), record(111, at: (1, 2)))),
            line(type: 256, holds: record(111)),
        ),
        // copy my q to the name of x: the target has code of its own, so its word is found like the one of a value.
        record(
            SourceTag.copy, at: (6, 20),
            record(SourceTag.container, type: 1, at: (6, 9), record(49, at: (7, 9), .null), record(SourceTag.me, at: (6, 7))),
            line(type: 256, holds: record(SourceTag.container, record(49, at: (11, 13), .null), record(111, at: (10, 11)))),
        ),
        // if a is not b then …, with `x does not contain every item of y`.
        statement(
            at: (20, 40),
            record(62, type: 256, at: (20, 24), record(111, at: (20, 21)), record(111, at: (21, 22))),
            record(SourceTag.not, at: (24, 32), record(69, at: (24, 31), record(111, at: (24, 25)), record(SourceTag.every, type: 1, at: (25, 30), .null))),
        ),
    )
    let found = source.handlerSource
    #expect(found.forms.map(\.form) == [.targetArticle])
    #expect(found.forms.map(\.start) == [0])
    #expect(found.forms.map(\.end) == [6])
    let forms = found.expressionForms
    func ends(_ form: ExpressionForm) -> [Int] {
        forms.filter { $0.form == form }.map(\.end)
    }
    #expect(ends(.article) == [4, 13])
    #expect(ends(.container(.possessive)) == [4])
    #expect(ends(.possessive) == [7])
    #expect(ends(.comparison(.other)) == [24])
    #expect(ends(.joinedNot) == [32])
    #expect(ends(.every(isPlural: true)) == [30])
    #expect(forms.count == 7)

    // Each expression takes the forms at its offset, when it is of the kind that the form is for.
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    let name = Specifier(kind: .property, object: Keyword(fallback: "name"), container: Variable(name: "x"))
    let owner = Me()
    let test = Binary(op: .notEqual, left: Variable(name: "a"), right: Variable(name: "b"))
    let items = Specifier(kind: .every, object: Keyword(fallback: "item"), container: Variable(name: "y"))
    let not = Unary(op: .not, value: Binary(op: .contains, left: Variable(name: "x"), right: items))
    let other = Variable(name: "z")
    decompiler.addForms(forms, to: [(name, 4, true), (owner, 7, false), (other, 13, false), (test, 24, false), (items, 30, false), (not, 32, false)])
    #expect(name.hasArticle)
    #expect(name.containerForm == .possessive)
    #expect(owner.isPossessive)
    #expect(!owner.hasArticle)
    #expect(other.hasArticle)
    #expect(test.wording == .other)
    #expect(items.isPlural == true)
    #expect(items.containerForm == nil)
    #expect(not.isJoined)

    // A form for another kind of expression does nothing.
    let minus = Unary(op: .negate, value: Variable(name: "a"))
    let sum = Binary(op: .add, left: Variable(name: "a"), right: Variable(name: "b"))
    let some = Specifier(kind: .some, object: Keyword(fallback: "item"), container: Variable(name: "y"))
    let plain = Variable(name: "v")
    decompiler.addForms(
        [(.joinedNot, 1), (.comparison(.short), 2), (.every(isPlural: true), 3), (.index(.word), 3), (.possessive, 4), (.container(.inside), 4)],
        to: [(minus, 1, false), (sum, 2, false), (some, 3, false), (plain, 4, false)],
    )
    #expect(!minus.isJoined)
    // The wording is kept on any operation, and only a comparison is printed with it.
    #expect(sum.wording == .short)
    #expect(some.isPlural == nil)
    #expect(some.indexSpelling == nil)
    #expect(!plain.hasArticle)

    // Two records of one kind at one offset that say two forms give no form of that kind: no compiler
    // writes them. The other kinds stay.
    let twice = Binary(op: .equal, left: Variable(name: "a"), right: Variable(name: "b"))
    decompiler.addForms([(.comparison(.short), 9), (.comparison(.words), 9), (.article, 9)], to: [(twice, 9, false)])
    #expect(twice.wording == nil)
    #expect(twice.hasArticle)
    let thrice = Binary(op: .equal, left: Variable(name: "a"), right: Variable(name: "b"))
    decompiler.addForms([(.comparison(.short), 9), (.comparison(.words), 9), (.comparison(.short), 9)], to: [(thrice, 9, false)])
    #expect(thrice.wording == nil)
    // Two that say the same form are one: `the x's the name` has two records for `the` at the end of the name.
    let same = Specifier(kind: .property, object: Keyword(fallback: "name"), container: Variable(name: "x"))
    decompiler.addForms([(.article, 5), (.container(.possessive), 5), (.article, 5)], to: [(same, 5, false)])
    #expect(same.hasArticle)
    #expect(same.containerForm == .possessive)

    // The record of the value of `return` ends after the `GetData` that reads the value.
    let result = Keyword(fallback: "result")
    let after = Variable(name: "w")
    decompiler.addForms([(.article, 13)], to: [(result, 12, true)])
    #expect(result.hasArticle)
    // An expression that ends there has the record.
    let read = Keyword(fallback: "result")
    decompiler.addForms([(.article, 13)], to: [(read, 12, true), (after, 13, false)])
    #expect(!read.hasArticle)
    #expect(after.hasArticle)
    // With no `GetData` after it, an expression takes nothing from the next offset.
    let unread = Variable(name: "u")
    decompiler.addForms([(.article, 13)], to: [(unread, 12, false)])
    #expect(!unread.hasArticle)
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
    let found = source.handlerSource
    #expect(found.opening?.printed.text == "-- F")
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
    #expect(described(line(type: 1, at: (0, 2), holds: statement(at: (0, 2)), " after").handlerSource.placed) == ["endOfLine 0-2 -- after"])
    #expect(described(line(type: 1, at: (0, 0), " alone").handlerSource.placed) == ["ownLine 0-0 -- alone"])
    #expect(Value.null.handlerSource.placed.isEmpty)
    // The comment of the first line, of a handler with no statement.
    let empty = line(type: 3, " first line").handlerSource
    #expect(empty.opening?.printed.text == "-- first line" && empty.placed.isEmpty)
}

/**
 A script object defined in a handler has its own comments, with
 offsets in other code: they are not read with those of the handler.
 The comment that ends its last line is one of the handler.
 */
@Test func `the comments of a script object are not those of its handler`() {
    let object = record(SourceTag.scriptObject, at: (0, 7), .bytes(Array("s".utf8)), block(line(type: 1, " inside")))
    let source = block(line(type: 1, at: (0, 7), holds: object, " after end script"))
    #expect(described(source.handlerSource.placed) == ["endOfLine 0-7 -- after end script"])
}

/** A file made by hand can have a record that holds itself: each record is read once. */
@Test func `a stored source that holds itself`() {
    let inner = Statement(tag: SourceTag.block, children: [.null, .null, .null, .null])
    let cell = Pair(head: line(type: 1, at: (4, 4), " once"), tail: .null)
    cell.tail = .pair(Pair(head: .statement(inner), tail: .pair(cell)))
    inner.children[3] = .pair(cell)
    #expect(described(Value.statement(inner).handlerSource.placed) == ["ownLine 4-4 -- once"])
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

 The first statement starts at 0, and each other one at the offset
 after the one where the statement before it was made.
 */
private func placedHandler() -> (handler: Handler, places: CodePlaces, block: If) {
    let first = SetStmt(target: Variable(name: "a"), value: NumberLiteral(integer: 1))
    let inner = Expression(value: NumberLiteral(integer: 1))
    let blank = Blank()
    let block = If(condition: Variable(name: "a"), then: [inner, blank])
    let last = Expression(value: NumberLiteral(integer: 2))
    var places = CodePlaces()
    places.note(first, at: 5, from: 0)
    places.note(block, at: 9, from: 6)
    places.note(inner, at: 17, from: 10)
    places.note(blank, at: 18, from: 18)
    places.note(last, at: 27, from: 23)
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
    try SourceFormatter(terms: .default()).statements(handler.body, 0).text
}

/** Each comment goes where its offsets say. */
@Test func `comments are placed by their offsets`() throws {
    var (handler, places, _) = placedHandler()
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
    ], in: handler, &places)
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
    var (handler, places, _) = placedHandler()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([emptyLine(0), emptyLine(6), emptyLine(6), emptyLine(12), emptyLine(24), emptyLine(28)], in: handler, &places)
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
        var (handler, places, block) = placedHandler()
        Decompiler(script: CompiledScript(), options: RebuildOptions()).placeComments(lines, in: handler, &places)
        // The empty line of the code is kept when the source ends with one.
        #expect(block.then.count { ($0 as? Blank)?.hasCode == true } == (lines.last?.comment == nil ? 1 : 0))
        return try SourceFormatter(terms: .default()).statements(block.then, 0).text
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
    var (handler, places, block) = placedHandler()
    Decompiler(script: CompiledScript(), options: RebuildOptions()).placeComments([placed("first", .ownLine, 12)], in: handler, &places)
    #expect(block.then.count == 3 && block.then[2] is Blank)
}

/**
 A stored source that does not go with the code: offsets that no
 statement has, in any order. Every comment is still printed, as a
 comment on a line of its own, and no statement is lost or moved.
 */
@Test func `offsets that match no code only move the comments`() throws {
    var (handler, places, _) = placedHandler()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([
        placed("far after the code", .endOfLine, 60000, 60001),
        placed("the end of a line of no statement", .endOfLine, 6, 7),
        placed("the first line of no block", .header, 24, 26),
        placed("the first line of a block, after its statements", .header, 18, 20),
        placed("back at the start", .ownLine, 0),
        placed("a range that ends before it starts", .endOfLine, 17, 3),
    ], in: handler, &places)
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
    places.note(block, at: 3, from: 0)
    places.note(inner, at: 9, from: 4)
    let handler = Handler(name: "f", body: [block, inner])
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([
        placed("on its first line", .header, 4, 10),
        placed("first inside", .ownLine, 4),
        placed("on its last line", .endOfLine, 0, 10),
    ], in: handler, &places)
    handler.body = decompiler.nestUsingTerms(handler.body, places)
    #expect(try printed(handler) == """
    using terms from scripting additions -- on its first line
        -- first inside
        1
    end using terms from -- on its last line

    """)
}

/**
 A handler made by hand with two `using terms from` blocks, one inside
 the other, and where its statements are in its code:

 ```
 using terms from scripting additions          made at 3
     1                                         starts at 4, made at 9
     using terms from scripting additions      starts at 10, made at 13
         2                                     starts at 14, made at 19
     end using terms from                      the stored source ends it at 19
     3                                         starts at 20, made at 25
                                               starts at 26, made at 26
 end using terms from                          the stored source ends it at 27
 4                                             starts at 27, made at 33
 ```
 */
private func usingTermsHandler() -> (handler: Handler, places: CodePlaces, outer: UsingTerms, inner: UsingTerms) {
    let outer = UsingTerms()
    let inner = UsingTerms()
    var statements: [any Stmt] = [outer]
    var places = CodePlaces()
    places.note(outer, at: 3, from: 0)
    for (number, offsets) in [(1, (4, 9)), (2, (14, 19)), (3, (20, 25)), (4, (27, 33))] {
        let statement = Expression(value: NumberLiteral(integer: Int64(number)))
        places.note(statement, at: offsets.1, from: offsets.0)
        statements.append(statement)
    }
    statements.insert(inner, at: 2)
    places.note(inner, at: 13, from: 10)
    let blank = Blank()
    statements.insert(blank, at: 5)
    places.note(blank, at: 26, from: 26)
    return (Handler(name: "f", body: statements), places, outer, inner)
}

/** A `using terms from` block gets the statements that start before the offset where the stored source ends it. */
@Test func `a using terms block ends where the stored source ends it`() throws {
    var (handler, places, outer, inner) = usingTermsHandler()
    places.ends[ObjectIdentifier(outer)] = 27
    places.ends[ObjectIdentifier(inner)] = 19
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([
        placed("on the last line of the inner block", .endOfLine, 10, 19),
        placed("after the inner block", .ownLine, 20),
        placed("ends the outer block", .ownLine, 26),
        placed("on the last line of the outer block", .endOfLine, 0, 27),
        placed("after the outer block", .ownLine, 28),
    ], in: handler, &places)
    handler.body = decompiler.nestUsingTerms(handler.body, places)
    #expect(try printed(handler) == """
    using terms from scripting additions
        1
        using terms from scripting additions
            2
        end using terms from -- on the last line of the inner block
        -- after the inner block
        3
        -- ends the outer block
    end using terms from -- on the last line of the outer block
    -- after the outer block
    4

    """)
}

/** Without a stored source, a `using terms from` block lasts to the end of the block around it. */
@Test func `a using terms block with no end lasts to the end`() throws {
    let (handler, places, outer, _) = usingTermsHandler()
    handler.body = Decompiler(script: CompiledScript(), options: RebuildOptions()).nestUsingTerms(handler.body, places)
    #expect(handler.body.count == 1 && outer.body.count == 2)
    #expect(try printed(handler) == """
    using terms from scripting additions
        1
        using terms from scripting additions
            2
            3

            4
        end using terms from
    end using terms from

    """)
}

/**
 The stored source ends a block at the first instruction at its offset,
 or after it, where no statement is being read. An end in the middle of
 a statement, or of a block inside, is not used.
 */
@Test func `the end of a using terms block is the end of a statement`() throws {
    func opened(end: Int) throws -> (state: State, node: UsingTerms) {
        let s = try contractState()
        let node = UsingTerms()
        s.openUsingTerms = [OpenUsingTerms(node: node, block: s.blocks[0], application: nil, end: end)]
        s.places.ends[ObjectIdentifier(node)] = end
        return (s, node)
    }
    // The last statement of the block ends with `StoreResult` at 9: its value is still to store there.
    var (s, node) = try opened(end: 9)
    s.endUsingTerms(at: 8)
    s.stack = [NumberLiteral(integer: 1)]
    s.endUsingTerms(at: 9)
    #expect(s.openUsingTerms.count == 1 && s.openUsingTerms[0].end == 9)
    s.stack = []
    s.endUsingTerms(at: 10)
    #expect(s.openUsingTerms.isEmpty && s.places.ends[ObjectIdentifier(node)] == 9)
    // A block of no statement, or one that ends with an empty line: nothing is being read at its end.
    (s, node) = try opened(end: 9)
    s.endUsingTerms(at: 9)
    #expect(s.openUsingTerms.isEmpty && s.places.ends[ObjectIdentifier(node)] == 9)
    // An end in the middle of a statement.
    (s, node) = try opened(end: 9)
    s.stack = [NumberLiteral(integer: 1)]
    s.endUsingTerms(at: 10)
    #expect(s.openUsingTerms.count == 1 && s.openUsingTerms[0].end == nil && s.places.ends[ObjectIdentifier(node)] == nil)
    // An end in a block inside this one.
    (s, node) = try opened(end: 9)
    s.blocks.append(Block(.repeat(Repeat(kind: .forever))))
    s.endUsingTerms(at: 10)
    #expect(s.openUsingTerms.count == 1 && s.openUsingTerms[0].end == nil && s.places.ends[ObjectIdentifier(node)] == nil)
    // The block around this one is closed: this one is closed with it.
    (s, node) = try opened(end: 9)
    s.openUsingTerms[0] = OpenUsingTerms(node: node, block: Block(.repeat(Repeat(kind: .forever))), application: nil, end: 9)
    s.endUsingTerms(at: 10)
    #expect(s.openUsingTerms.isEmpty && s.places.ends[ObjectIdentifier(node)] == 9)
}

/**
 The words that the decompiler reads a command with are those of the
 innermost `using terms from` block that is open: those of its
 application, or of no application for `using terms from scripting
 additions`. When the block is ended, the one around it counts again.
 */
@Test func `the words of the innermost using terms block`() throws {
    let s = try contractState()
    s.decompiler.scriptTerms = try Registry.default()
    let reveal = try EventCode(parsing: "miscmvis")
    #expect(s.terms != nil && s.terms?.command(reveal) == nil)
    s.openUsingTerms = [OpenUsingTerms(node: UsingTerms(), block: s.blocks[0], application: .name("Finder"), end: 30)]
    #expect(s.terms?.command(reveal)?.name == "reveal")
    s.openUsingTerms.append(OpenUsingTerms(node: UsingTerms(), block: s.blocks[0], application: nil, end: 19))
    #expect(s.terms?.command(reveal) == nil)
    // The inner block ends at 19: the next statement is read with the words of the Finder again.
    s.endUsingTerms(at: 20)
    #expect(s.openUsingTerms.count == 1)
    #expect(s.terms?.command(reveal)?.name == "reveal")
    s.endUsingTerms(at: 31)
    #expect(s.terms?.command(reveal) == nil)
}

/**
 Reads `GetResult` then `StoreResult`, as `Decompiler.read` does: the
 second one knows the instruction before it.
 */
private func readEmptyLine(_ s: State, at offset: Int) throws {
    s.offset = offset
    try s.instruction(instruction(80, "GetResult", offset))
    s.previous = .getResult
}

private func readStoreResult(_ s: State, at offset: Int) throws {
    s.offset = offset
    try s.instruction(instruction(79, "StoreResult", offset))
    s.previous = .storeResult
}

/** Two `using terms from` blocks that are open in the statements of the handler, with no end known. */
private func twoOpenBlocks() throws -> (state: State, outer: UsingTerms, inner: UsingTerms) {
    let s = try contractState()
    let (outer, inner) = (UsingTerms(), UsingTerms())
    s.openUsingTerms = [outer, inner].map { OpenUsingTerms(node: $0, block: s.blocks[0], application: nil, end: nil) }
    return (s, outer, inner)
}

/**
 The code has one trace of the end of a `using terms from` block: when
 its last line is empty, or a comment, and a statement follows the
 block, the compiler writes `GetResult` then `StoreResult`. The
 innermost block of the list ends there.
 */
@Test func `an empty last line ends a using terms block`() throws {
    let (s, outer, inner) = try twoOpenBlocks()
    try readEmptyLine(s, at: 10)
    try readStoreResult(s, at: 11)
    #expect(s.openUsingTerms.count == 1 && s.openUsingTerms[0].node === outer)
    #expect(s.places.ends[ObjectIdentifier(inner)] == 11 && s.places.ends[ObjectIdentifier(outer)] == nil)
    // The empty line is a statement of the block: it starts before the end.
    let blank = try #require(s.handler.body.first as? Blank)
    #expect(s.handler.body.count == 1 && blank.hasCode)
    // The next one ends the block around it.
    try readEmptyLine(s, at: 20)
    try readStoreResult(s, at: 21)
    #expect(s.openUsingTerms.isEmpty && s.places.ends[ObjectIdentifier(outer)] == 21)
}

/** Any other `StoreResult` ends no block. */
@Test func `what does not end a using terms block`() throws {
    // Another instruction is between the two.
    var (s, _, _) = try twoOpenBlocks()
    try readEmptyLine(s, at: 10)
    s.previous = .pushMe
    try readStoreResult(s, at: 12)
    #expect(s.openUsingTerms.count == 2 && s.places.ends.isEmpty)
    // The empty line ends another block, which is closed between the two: `else … end if`.
    (s, _, _) = try twoOpenBlocks()
    s.blocks.append(Block(.if(If(condition: BooleanLiteral(value: true)))))
    try readEmptyLine(s, at: 10)
    s.blocks.removeLast()
    try readStoreResult(s, at: 11)
    #expect(s.openUsingTerms.count == 2 && s.places.ends.isEmpty)
    // A value is there to store: the instruction ends a statement.
    (s, _, _) = try twoOpenBlocks()
    try readEmptyLine(s, at: 10)
    s.stack = [NumberLiteral(integer: 1)]
    try readStoreResult(s, at: 11)
    #expect(s.openUsingTerms.count == 2 && s.places.ends.isEmpty)
    // The stored source ended the inner block at this place already: the block around it stays.
    let (state, outer, inner) = try twoOpenBlocks()
    state.openUsingTerms[1].end = 11
    state.places.ends[ObjectIdentifier(inner)] = 11
    try readEmptyLine(state, at: 10)
    state.endUsingTerms(at: 11)
    try readStoreResult(state, at: 11)
    #expect(state.openUsingTerms.count == 1 && state.openUsingTerms[0].node === outer && state.places.ends[ObjectIdentifier(outer)] == nil)
    // No block is open.
    let none = try contractState()
    try readEmptyLine(none, at: 10)
    try readStoreResult(none, at: 11)
    #expect(none.places.ends.isEmpty)
}

/** Of two blocks of the stored source, one inside the other, the inner one has the instruction. */
@Test func `the stored block of a using terms line`() throws {
    let s = try contractState()
    s.usingTermsEnds = [(0, 30), (10, 19), (40, 44)]
    #expect(s.usingTermsEnd(at: 3) == 30)
    #expect(s.usingTermsEnd(at: 13) == 19)
    #expect(s.usingTermsEnd(at: 19) == 30)
    #expect(s.usingTermsEnd(at: 30) == nil)
    #expect(s.usingTermsEnd(at: 43) == 44)
}

/** The stored source of a handler says where each `using terms from` block is, when the block has code. */
@Test func `the using terms blocks of a handler`() {
    let inner = record(SourceTag.usingTerms, at: (10, 19), statement(at: (14, 19)), .null)
    let outer = record(SourceTag.usingTerms, at: (0, 27), block(statement(at: (4, 9)), inner, statement(at: (20, 25))), .null)
    // Outside the handlers such a block has no code: its offsets are both 0.
    let noCode = record(SourceTag.usingTerms, statement(at: (0, 5)), .null)
    let found = block(outer, noCode).handlerSource.usingTerms
    #expect(found.map(\.start) == [0, 10] && found.map(\.end) == [27, 19])
}

// MARK: - Forms

/** The stored source says which statements are written in a form of their own. */
@Test func `the forms of the statements of a handler`() {
    let source = block(
        record(SourceTag.ifStatement, type: 1, at: (0, 13), statement(at: (0, 1)), statement(at: (4, 9))),
        record(SourceTag.ifStatement, at: (14, 27), statement(at: (14, 15)), statement(at: (18, 23))),
        record(SourceTag.tell, type: 1, at: (28, 38), record(SourceTag.get, at: (32, 33), statement(at: (32, 33)))),
        record(SourceTag.tell, at: (39, 49), statement(at: (43, 48))),
    )
    let found = source.handlerSource.forms
    #expect(found.map { "\($0.form) \($0.start)-\($0.end)" } == ["oneLineIf 0-13", "oneLineTell 28-38", "get 32-33"])
}

/**
 A form goes to the statement made between its two offsets, when that
 statement is of the kind that the form needs. The handler is the one
 of `placedHandler`.
 */
@Test func `forms are given to the statements of the code`() throws {
    var (handler, places, block) = placedHandler()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([], forms: [(.oneLineIf, 6, 23), (.get, 10, 17), (.get, 23, 27)], in: handler, &places)
    #expect(block.isOnOneLine)
    #expect((block.then[0] as? Expression)?.hasGet == true)
    #expect((handler.body[2] as? Expression)?.hasGet == true)
    // The block has two lines, an expression and the empty line that ends it: it is printed as a block.
    #expect(try printed(handler) == """
    set a to 1
    if a then
        get 1

    end if
    get 2

    """)
}

/**
 A stored source that does not go with the code: a form at offsets
 where the code has no statement, or one of another kind. Nothing
 changes.
 */
@Test func `forms that match no statement change nothing`() throws {
    var (handler, places, block) = placedHandler()
    let before = try printed(handler)
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    decompiler.placeComments([], forms: [
        (.oneLineTell, 6, 23), (.get, 6, 23), (.oneLineIf, 0, 5), (.get, 0, 5), (.oneLineIf, 60000, 60001), (.oneLineIf, 23, 22),
    ], in: handler, &places)
    #expect(!block.isOnOneLine)
    #expect(try printed(handler) == before)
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
    #expect(property.comments.before.map { $0.comment?.printed.text } == ["-- about p"])
    #expect(property.comments.closing?.printed.text == "# one")
    // The comment of a line that is no declaration goes with the declaration that follows.
    let handler = try #require(comments.take(SourceTag.handler, DeclarationName(name("f"))))
    // The empty line after `p` is kept: it sets the two declarations apart.
    #expect(handler.comments.before.map { $0.comment?.printed.text } == [nil, "(* on a line that is no declaration *)", "-- about f"])
    #expect(handler.comments.closing?.printed.text == "-- after f")
    #expect(handler.body == body)
    #expect(!handler.startsWithTo && comments.hasStatements)
    // A declaration gives its comments once, and only under its own kind.
    #expect(comments.take(SourceTag.handler, DeclarationName(name("f"))) == nil)
    #expect(comments.take(SourceTag.property, DeclarationName(word: "s")) == nil)
    #expect(comments.take(SourceTag.scriptObject, DeclarationName(word: "s"))?.comments.isEmpty == true)
    // The lines before a statement have the offset of that statement. The empty line after
    // the declaration before them is left out: the statements are a block of their own.
    #expect(described(comments.beforeStatements) == ["ownLine 0-0 -- before the statement", "empty 0-0"])
    // What no declaration took is not lost.
    #expect(comments.rest.map { $0.comment?.printed.text } == ["-- about a handler that the script does not have", "-- the end", nil])
}

/** A handler that the source starts with `to` has the type 256, and a script with no statement of its own says so. */
@Test func `the word that starts a handler`() {
    let source = block(
        record(SourceTag.handler, type: 256, record(73, .bytes(Array("polish".utf8))), .null),
        record(SourceTag.handler, record(73, .bytes(Array("rub".utf8))), .null),
    )
    let comments = DeclarationComments(source)
    #expect(comments.take(SourceTag.handler, DeclarationName(word: "polish"))?.startsWithTo == true)
    #expect(comments.take(SourceTag.handler, DeclarationName(word: "rub"))?.startsWithTo == false)
    #expect(!comments.hasStatements)
}

/**
 Each declaration has its place among the lines of the source, and the
 empty lines before the first statement are counted apart: they are
 not lines of the statements.
 */
@Test func `the places of the declarations of a script`() throws {
    func name(_ text: String) -> Value {
        .bytes(Array(text.utf8))
    }
    let first = line(type: 2, at: (0, 6), holds: statement(at: (0, 6)))
    let second = line(type: 2, at: (7, 9), holds: statement(at: (7, 9)))
    var runItems: Set<ObjectIdentifier> = []
    for item in [first, second] {
        if case let .statement(record) = item {
            runItems.insert(ObjectIdentifier(record))
        }
    }
    let source = block(
        line(type: 1, holds: record(SourceTag.use, .null, .null, .null), " on a use line"),
        record(SourceTag.use, name("tools"), .null, .null),
        line(type: 2),
        record(SourceTag.property, name("p"), .integer(1)),
        record(SourceTag.handler, record(73, name("f")), .null),
        line(type: 2),
        line(type: 2),
        line(type: 1, " before the statements"),
        first,
        line(type: 2),
        second,
    )
    let comments = DeclarationComments(source, runItems: runItems)
    #expect(comments.count(SourceTag.use, .use(hasName: false)) == 1 && comments.count(SourceTag.use, .use(hasName: true)) == 1)
    let use = try #require(comments.take(SourceTag.use, .use(hasName: false)))
    #expect(use.comments.order == 0 && use.comments.closing?.printed.text == "-- on a use line")
    #expect(comments.take(SourceTag.use, .use(hasName: true))?.comments.order == 1)
    let property = try #require(comments.take(SourceTag.property, DeclarationName(word: "p")))
    #expect(property.comments.order == 2 && property.comments.before.count == 1)
    #expect(comments.take(SourceTag.handler, DeclarationName(word: "f"))?.comments.order == 3)
    #expect(comments.firstStatementOrder == 4 && comments.emptyLinesBeforeStatements == 2)
    // The comment before the first statement, then the empty line between the two statements.
    #expect(described(comments.beforeStatements) == ["ownLine 0-0 -- before the statements", "empty 7-7"])
}

/**
 Among declarations a `using terms from` block has no code, and the
 tool does not print it. What it holds is read as if the block were not
 there: the handler in it is found, and no comment is lost.
 */
@Test func `declarations inside a using terms block`() throws {
    let handler = line(type: 1, holds: record(SourceTag.handler, record(73, .bytes(Array("f".utf8))), .null), " after f")
    let inside = line(type: 3, holds: block(line(type: 1, " before f"), handler, line(type: 1, " last in the block")), " on its first line")
    let source = block(line(type: 1, " before the block"), record(SourceTag.usingTerms, inside, .null), line(type: 1, " after the block"))
    let comments = DeclarationComments(source)
    let found = try #require(comments.take(SourceTag.handler, DeclarationName(word: "f")))
    #expect(found.comments.before.map { $0.comment?.printed.text } == ["-- before the block", "-- on its first line", "-- before f"])
    #expect(found.comments.closing?.printed.text == "-- after f")
    #expect(comments.rest.map { $0.comment?.printed.text } == ["-- last in the block", "-- after the block"])
    // A block that holds itself is read once.
    let again = Statement(tag: SourceTag.usingTerms, children: [.null, .null, .null, .null, .null])
    again.children[3] = .statement(again)
    #expect(DeclarationComments(.statement(again)).rest.isEmpty)
}

/** The declarations are printed with the layout of the source when each one has its place, in the order of the source. */
@Test func `when the layout of the source is kept`() {
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    func handler(_ order: Int?) -> Member {
        let handler = Handler(name: "f")
        handler.comments.order = order
        return .handler(handler)
    }
    func property(_ order: Int?) -> Member {
        var property = Property(name: "p")
        property.comments.order = order
        return .property(property)
    }
    #expect(decompiler.keepsLayout([property(0), handler(1), handler(4)]))
    // The tool prints a declaration before one that the source has first.
    #expect(!decompiler.keepsLayout([handler(2), handler(1)]))
    // The source does not have one of them, or there is no source.
    #expect(!decompiler.keepsLayout([property(0), handler(nil)]))
    #expect(!decompiler.keepsLayout([property(0), .globals(Declaration(names: ["g"], global: true)), handler(2)]))
    #expect(!decompiler.keepsLayout([]))
    // A run handler with no statement prints nothing: its place does not count.
    let run = Handler(name: "run", isRunHandler: true, isImplicit: true)
    #expect(decompiler.keepsLayout([handler(0), .handler(run)]))
    #expect(!decompiler.keepsLayout([.handler(run)]))
    run.body = [ExitRepeat()]
    #expect(!decompiler.keepsLayout([handler(0), .handler(run)]))
    run.comments.order = 3
    #expect(decompiler.keepsLayout([handler(0), .handler(run)]))
}

/** The `use` lines get their comments in order, when the source has as many of them as the script. */
@Test func `comments of the use lines`() {
    func source(_ count: Int) -> Value {
        var items: [Value] = []
        for number in 0 ..< count {
            items.append(line(type: 1, holds: record(SourceTag.use, .null, .null, .null), " line \(number)"))
        }
        // The pairs of `block` are made by hand: it takes its items one by one.
        var list = Value.pair(Pair(empty: true))
        for item in items.reversed() {
            list = .pair(Pair(head: item, tail: list))
        }
        return record(SourceTag.block, list)
    }
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions())
    var members: [Member] = [.use(Use(framework: true)), .property(Property(name: "p")), .use(Use(scriptingAdditions: true))]
    var comments = DeclarationComments(source(2))
    decompiler.giveUseComments(comments, to: &members)
    #expect(members[0].use?.comments.opening?.printed.text == "-- line 0" && members[0].use?.comments.order == 0)
    #expect(members[2].use?.comments.opening?.printed.text == "-- line 1" && members[2].use?.comments.order == 1)
    #expect(comments.rest.isEmpty && decompiler.commentCount == 2)
    // One line more in the source than in the script: no line takes a comment, and none is lost.
    members = [.use(Use(framework: true)), .use(Use(scriptingAdditions: true))]
    comments = DeclarationComments(source(3))
    decompiler.giveUseComments(comments, to: &members)
    #expect(members[0].use?.comments.isEmpty == true && members[1].use?.comments.isEmpty == true)
    #expect(comments.rest.map { $0.comment?.printed.text } == ["-- line 0", "-- line 1", "-- line 2"])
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
