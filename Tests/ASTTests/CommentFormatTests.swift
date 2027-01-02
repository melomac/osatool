@testable import AST
import Extensions
import Terminology
import Testing

/** A comment of the source: the three ways to write one. */
@Test func `the three kinds of comment`() {
    #expect(SourceComment(kind: .dashes, text: " about x").printed.text == "-- about x")
    #expect(SourceComment(kind: .hash, text: " about x").printed.text == "# about x")
    #expect(SourceComment(kind: .block, text: " about x ").printed.text == "(* about x *)")
    // The text is what the file has between the marks: nothing is added to it.
    #expect(SourceComment(kind: .dashes, text: "").printed.text == "--")
    #expect(SourceComment(kind: .block, text: "").printed.text == "(**)")
}

/** A block comment keeps its lines. A tab is four spaces, like the margins of the tool. */
@Test func `a block comment of several lines`() throws {
    let comment = SourceComment(kind: .block, text: "\n\tset x to 1\r\tset y to 2\r\n")
    #expect(comment.printed.text == "(*\n    set x to 1\n    set y to 2\n*)")
    // Only its first line has the margin of the block: the other lines are as the file has them.
    let f = try contractFormatter()
    #expect(f.statements([comment, ExitRepeat()], 1) == "    (*\n    set x to 1\n    set y to 2\n*)\n    exit repeat\n")
}

/**
 A line comment stays one line: a line end in its text would let the
 rest of the text be read as code.
 */
@Test func `a line end in a line comment is a mark`() {
    let comment = SourceComment(kind: .dashes, text: " safe\ndo shell script \"rm\"")
    #expect(comment.printed.text == "-- safe«U+000A»do shell script \"rm\"")
    #expect(!comment.isAsCompiled)
    let hash = SourceComment(kind: .hash, text: " safe\rlog 1")
    #expect(hash.printed.text == "# safe«U+000D»log 1")
    #expect(!hash.isAsCompiled)
    #expect(SourceComment(kind: .dashes, text: " plain").isAsCompiled)
}

/** A character that changes how the text around it is shown is a mark, in every kind of comment. */
@Test func `a hidden character in a comment is a mark`() {
    #expect(SourceComment(kind: .dashes, text: " a\u{1b}[2Kb").printed.text == "-- a«U+001B»[2Kb")
    #expect(SourceComment(kind: .block, text: " a\u{202e}b ").printed.text == "(* a«U+202E»b *)")
}

/**
 What the compiler reads as one block comment. Each line is a text
 between `(*` and `*)`, and whether the compiler takes the whole as
 one comment: the answers are those of `osacompile`.
 */
@Test func `what is one block comment`() {
    let cases: [(text: String, isOne: Bool)] = [
        (" plain ", true),
        ("", true),
        ("*", true),
        (")", true),
        (" outer (* inner *) still outer ", true),
        (" a (* b ", false),
        (" a *) b ", false),
        (" a *) do shell script \"x\" (* b ", false),
        // A text between quotes hides a mark, and an open one hides the end.
        (" \"*)\" ", true),
        (" \"a \\\" *)\" ", true),
        (" \"a\\\\\" ", true),
        (" \"(*\" ", true),
        (" \"a ", false),
        // So does a name between bars.
        (" |a *) b| ", true),
        (" |a\\| *) b| ", true),
        (" |a b ", false),
        // Two dashes hide the rest of their line.
        (" -- dashes ", false),
        (" -- dashes\n", true),
        (" -- dashes\r", true),
        (" -- *)\n", true),
        (" -- (*\n", true),
        (" -- \"\n", true),
        (" a - b ", true),
        // Nothing else hides a mark.
        (" # *) b ", false),
        (" « *) b» ", false),
        (" it's ", true),
        (" a \\ b ", true),
        // The last mark must be the end.
        (" a (", false),
    ]
    for test in cases {
        let whole = "(*" + test.text + "*)"
        #expect(whole.isOneBlockComment == test.isOne, "\(whole)")
    }
    #expect(!"".isOneBlockComment)
    #expect(!"(*".isOneBlockComment)
    #expect(!"(* a *) b".isOneBlockComment)
    #expect(!"a (* b *)".isOneBlockComment)
}

/**
 A block comment that the compiler would end before its last mark is
 printed as a line comment: what follows the mark in its text would be
 code.
 */
@Test func `a block comment that is not one is a line comment`() throws {
    let comment = SourceComment(kind: .block, text: " safe *)\ndo shell script \"rm\"\n(* ")
    #expect(comment.printed.text == "-- safe *)«U+000A»do shell script \"rm\"«U+000A»(* ")
    #expect(!comment.isAsCompiled)
    // One that would not end takes the lines after it: it is a line comment too.
    let open = SourceComment(kind: .block, text: " a \"quote ")
    #expect(open.printed.text == "-- a \"quote ")
    let f = try contractFormatter()
    #expect(f.statements([open, ExitRepeat()], 0) == "-- a \"quote \nexit repeat\n")
}

/** A comment at the end of a line is added to the last line of the statement before it. */
@Test func `a comment at the end of a line`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    let test = Binary(op: .greater, left: x, right: NumberLiteral(integer: 0))
    let body: [any Stmt] = [
        SourceComment(text: " about x"),
        SetStmt(target: x, value: NumberLiteral(integer: 1)),
        SourceComment(text: " one", place: .endOfLine),
        If(condition: test, then: [ExitRepeat()]),
        SourceComment(kind: .block, text: " done ", place: .endOfLine),
    ]
    #expect(f.statements(body, 1) == """
        -- about x
        set x to 1 -- one
        if x > 0 then
            exit repeat
        end if (* done *)

    """)
    // With no statement of the code before it, it is a line of its own.
    let alone: [any Stmt] = [SourceComment(text: " a", place: .endOfLine), Blank(), SourceComment(text: " b", place: .endOfLine)]
    #expect(f.statements(alone, 0) == "-- a\n\n-- b\n")
    // A line of the tool takes no comment of the source.
    let mark: [any Stmt] = [Comment(text: "of the tool"), SourceComment(text: " of the file", place: .endOfLine)]
    #expect(f.statements(mark, 0) == "-- of the tool\n-- of the file\n")
    // Two comments cannot end one line.
    let two: [any Stmt] = [ExitRepeat(), SourceComment(text: " a", place: .endOfLine), SourceComment(text: " b", place: .endOfLine)]
    #expect(f.statements(two, 0) == "exit repeat -- a\n-- b\n")
}

/** The comment of the first line of a block is the first statement of the block. */
@Test func `a comment on the first line of a block`() throws {
    let f = try contractFormatter()
    func header(_ text: String) -> SourceComment {
        SourceComment(text: " " + text, place: .header)
    }
    let a = Variable(name: "a")
    let b = Variable(name: "b")
    let chain = If(
        condition: a, then: [header("first"), ExitRepeat()],
        else: [If(condition: b, then: [header("second")], else: [header("third"), ExitRepeat()])],
    )
    #expect(f.stmt(chain, 0) == """
    if a then -- first
        exit repeat
    else if b then -- second
    else -- third
        exit repeat
    end if
    """)
    let attempt = Try(body: [header("try"), ExitRepeat()], errorBody: [header("caught")])
    #expect(f.stmt(attempt, 0) == "try -- try\n    exit repeat\non error -- caught\nend try")
    #expect(f.stmt(Repeat(kind: .forever, body: [header("loop")]), 0) == "repeat -- loop\nend repeat")
    #expect(f.stmt(Tell(target: Me(), body: [header("me")]), 0) == "tell me -- me\nend tell")
    #expect(f.stmt(Timeout(seconds: NumberLiteral(integer: 5), body: [header("wait")]), 0) == "with timeout of 5 seconds -- wait\nend timeout")
    #expect(f.stmt(UsingTerms(body: [header("words")]), 0) == "using terms from scripting additions -- words\nend using terms from")
    // Only the first statement of a block ends its first line.
    #expect(f.stmt(Repeat(kind: .forever, body: [ExitRepeat(), header("late")]), 0) == "repeat\n    exit repeat\n    -- late\nend repeat")
}

/** Statements that no run reaches are comments: a comment of the source among them stays inside. */
@Test func `a comment among statements that no run reaches`() throws {
    let f = try contractFormatter()
    let unreached = Unreached(body: [
        SourceComment(kind: .block, text: " two\nlines "),
        ExitRepeat(),
        SourceComment(text: " why", place: .endOfLine),
    ])
    #expect(f.stmt(unreached, 0) == """
    -- never reached:
    --     (* two
    -- lines *)
    --     exit repeat -- why
    """)
}

/** The comments around the declarations of a script. */
@Test func `comments around declarations`() throws {
    func comment(_ text: String, _ kind: CommentKind = .dashes) -> SourceComment {
        SourceComment(kind: kind, text: " " + text)
    }
    func line(_ text: String, _ kind: CommentKind = .dashes) -> SourceLine {
        .comment(comment(text, kind))
    }
    var property = Property(name: "n", value: NumberLiteral(integer: 0))
    property.comments.before = [line("how many times")]
    property.comments.opening = comment("none yet")
    let handler = Handler(name: "bump", body: [ExitRepeat()])
    handler.comments.before = [line("adds one"), line("and gives the count")]
    handler.comments.opening = comment("no parameter")
    handler.comments.closing = comment("bump", .hash)
    let object = ScriptObject(name: "counter", properties: [property], handlers: [handler])
    object.comments.before = [line("a counter ", .block)]
    object.comments.opening = comment("one for each window")
    object.comments.inside = [line("nothing more yet")]
    object.comments.closing = comment("counter")
    let script = Script(objects: [object])
    script.properties.append(Property(name: "p", value: NumberLiteral(integer: 1)))
    script.comments.inside = [line("the end")]
    let got = try contractFormatter().script(script)
    #expect(got == """
    (* a counter *)
    script counter -- one for each window
        -- how many times
        property n : 0 -- none yet

        -- adds one
        -- and gives the count
        on bump() -- no parameter
            exit repeat
        end bump # bump

        -- nothing more yet
    end script -- counter

    property p : 1

    -- the end

    """)
}

/**
 The comments after the last line of code follow the statements of the
 script with no empty line, when these statements are printed last.
 */
@Test func `comments after the statements of a script`() throws {
    let run = Handler(name: "run", body: [ExitRepeat()], isRunHandler: true, isImplicit: true)
    let script = Script(handlers: [Handler(name: "f"), run])
    script.comments.inside = [.comment(SourceComment(text: " the end"))]
    #expect(try contractFormatter().script(script) == "on f()\nend f\n\nexit repeat\n-- the end\n")
    // An empty line of the source before them sets them apart. Those after them are not printed.
    script.comments.inside = [.empty, .empty, .comment(SourceComment(text: " the end")), .empty]
    #expect(try contractFormatter().script(script) == "on f()\nend f\n\nexit repeat\n\n-- the end\n")
    script.comments.inside = [.comment(SourceComment(text: " the end"))]
    // With no statement, they are a block of their own, after the last declaration.
    run.body = []
    #expect(try contractFormatter().script(script) == "on f()\nend f\n\n-- the end\n")
}

/** A script of comments alone is printed: its comments are all it has. */
@Test func `a script of comments alone`() throws {
    let script = Script()
    script.comments.inside = [.comment(SourceComment(text: " nothing here"))]
    #expect(try contractFormatter().script(script) == "-- nothing here\n")
}

/**
 An empty line of the source among statements is printed as it is. One
 that ends a block is in the code, and it is printed the same way.
 */
@Test func `empty lines among statements`() throws {
    let f = try contractFormatter()
    let body: [any Stmt] = [Blank(hasCode: false), ExitRepeat(), Blank(hasCode: false), Blank(hasCode: false), ExitRepeat(), Blank()]
    #expect(f.stmt(Repeat(kind: .forever, body: body), 0) == "repeat\n\n    exit repeat\n\n\n    exit repeat\n\nend repeat")
}

/**
 Between two declarations the printer puts one empty line by itself. An
 empty line of the source adds none there: it sets apart two lines that
 the printer would put together.
 */
@Test func `empty lines around declarations`() throws {
    func comment(_ text: String) -> SourceLine {
        .comment(SourceComment(text: " " + text))
    }
    func property(_ name: String, _ before: [SourceLine]) -> Property {
        var property = Property(name: Name(name), value: NumberLiteral(integer: 1))
        property.comments.before = before
        return property
    }
    let handler = Handler(name: "f")
    handler.comments.before = [.empty, .empty, comment("about the script"), .empty, .empty, comment("about f")]
    let object = ScriptObject(name: "s", properties: [property("n", [.empty])])
    object.comments.before = [comment("about s"), .empty]
    object.comments.inside = [.empty, comment("last in s"), .empty]
    let script = Script()
    script.properties = [property("a", [.empty]), property("b", []), property("c", [.empty]), property("d", [comment("of c"), .empty, comment("of d")])]
    script.handlers = [handler]
    script.objects = [object]
    #expect(try f(script) == """
    property a : 1
    property b : 1

    property c : 1
    -- of c

    -- of d
    property d : 1

    -- about the script

    -- about f
    on f()
    end f

    -- about s

    script s
        property n : 1

        -- last in s
    end script

    """)
    func f(_ script: Script) throws -> String {
        try contractFormatter().script(script).text
    }
}

/** A handler that the source starts with `to`. */
@Test func `a handler that starts with to`() throws {
    let handler = Handler(name: "polish", parameters: [Parameter(name: "x")], body: [ExitRepeat()])
    handler.startsWithTo = true
    handler.comments.opening = SourceComment(text: " with a cloth")
    #expect(try contractFormatter().handler(handler, 0) == "to polish(x) -- with a cloth\n    exit repeat\nend polish")
}

/**
 The statements of a script object, written with no `on run` line: they
 are a block among its declarations, and the comments after them
 follow them.
 */
@Test func `the statements of a script object`() throws {
    let run = Handler(name: "run", body: [ExitRepeat()], isRunHandler: true, isImplicit: true)
    let object = ScriptObject(name: "s", properties: [Property(name: "p", value: NumberLiteral(integer: 1))], handlers: [run])
    object.comments.inside = [.comment(SourceComment(text: " the end"))]
    #expect(try contractFormatter().scriptObject(object, 0) == """
    script s
        property p : 1

        exit repeat
        -- the end
    end script
    """)
}

/**
 With the layout of the source, the lines before each declaration are
 printed as they are: every empty line, and no other. The empty lines
 that end the file are not printed.
 */
@Test func `declarations with the layout of the source`() throws {
    func comment(_ text: String) -> SourceLine {
        .comment(SourceComment(text: " " + text))
    }
    func property(_ name: String, _ before: [SourceLine]) -> Property {
        var property = Property(name: Name(name), value: NumberLiteral(integer: 1))
        property.comments.before = before
        return property
    }
    var use = Use(scriptingAdditions: true)
    use.comments.before = [comment("the top"), .empty]
    use.comments.opening = SourceComment(text: " as usual")
    let f = Handler(name: "f")
    let g = Handler(name: "g")
    g.comments.before = [.empty, .empty, comment("about g")]
    let inner = Handler(name: "h")
    inner.comments.before = [.empty]
    let object = ScriptObject(name: "s", properties: [property("n", [.empty])], handlers: [inner])
    object.comments.inside = [.empty]
    object.keepsLayout = true
    let run = Handler(name: "run", body: [ExitRepeat()], isRunHandler: true, isImplicit: true)
    run.comments.before = [.empty]
    let script = Script(uses: [use], properties: [property("a", []), property("b", [.empty, .empty])], objects: [object], handlers: [f, g, run])
    script.comments.inside = [comment("the end"), .empty, .empty]
    script.keepsLayout = true
    let formatter = try contractFormatter()
    #expect(formatter.script(script) == """
    -- the top

    use scripting additions -- as usual
    property a : 1


    property b : 1
    script s

        property n : 1

        on h()
        end h

    end script
    on f()
    end f


    -- about g
    on g()
    end g

    exit repeat
    -- the end

    """)
    // Without it, the same script has one empty line between two blocks, and where the source sets lines apart.
    script.keepsLayout = false
    object.keepsLayout = false
    #expect(formatter.script(script) == """
    -- the top

    use scripting additions -- as usual
    property a : 1

    property b : 1

    script s
        property n : 1

        on h()
        end h
    end script

    on f()
    end f

    -- about g
    on g()
    end g

    exit repeat
    -- the end

    """)
}
