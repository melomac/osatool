import FAS
import Foundation
import OSAToolbox
import Testing
import TestSupport

/**
 The comments and the empty lines that a compiled script keeps, printed
 back.

 The scripts are in `testdata/comments`. Each one has its source, its
 compiled form and the source the tool prints for it:

 ```
 positions.applescript             the source, with its comments
 positions.scpt                    compiled as an editable script
 positions.expected.applescript    what the tool prints
 ```

 `forms` has each statement that can be written in two ways,
 `ordinals` each way to write an object given by its place, and
 `words` the other words that are the same code: `the`, `x's name`,
 `items`, `is not`. `layout` has its own spacing between its
 declarations, and comments on its `use` lines.

 An editable script keeps every comment. `run_only_script_object` is
 compiled run-only: such a script keeps the comments of a script
 object that is defined in a handler, and no other. In its source, a
 comment that is lost starts with `lost:`. `run_only_using_terms` is
 compiled run-only too: it has what the code alone says of the end of
 a `using terms from` block.

 `Scripts/update-comments.sh` writes the last two files again. None of
 these scripts tells an application.

 `testdata/the` has one more script, with the word `the` before its
 values. Its source has parentheses and a line that goes on, which the
 tool does not print. So its source is not what the tool prints.
 */
private let commentFixtures: [String] = ((try? TestData.names(in: "comments", suffix: ".scpt")) ?? [])

/** How many comments each script has in its source, and how many of them its compiled form keeps. */
private let commentCounts = [
    "declarations": 21, "empty_lines": 4, "forms": 2, "kinds": 12, "layout": 8, "ordinals": 2, "positions": 33, "run_only_script_object": 9,
    "run_only_using_terms": 0, "script_object_statements": 8, "using_terms": 4, "words": 2,
]

/** The source of a fixture as its compiled form keeps it: without the comments marked as lost. */
private func keptSource(_ name: String) throws -> String {
    try TestData.text("comments/\(name).applescript")
        .split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("-- lost:") }
        .map { $0.components(separatedBy: " -- lost:")[0] }
        .joined(separator: "\n")
}

/** Every run of the tests reads these scripts back: no tool of Apple is needed. */
@Test(arguments: commentFixtures)
func `a script with comments decompiles to its expected source`(name: String) throws {
    let result = try decompile(TestData.bytes("comments/\(name).scpt"), options: DecompileOptions(strict: true))
    #expect(try result.source == TestData.text("comments/\(name).expected.applescript"))
    #expect(result.commentCount == commentCounts[name])
}

/**
 The tool prints the code of a script, and takes only the comments and
 the empty lines from its stored source. These sources are written the
 way the tool prints, so what is printed must be the source itself,
 with four spaces for a tab: no comment and no empty line is lost, or
 moved.
 */
@Test(arguments: commentFixtures)
func `every comment and every empty line comes back`(name: String) throws {
    let printed = try TestData.text("comments/\(name).expected.applescript")
    #expect(try printed == keptSource(name).replacingOccurrences(of: "\t", with: "    "))
}

/** Without the comments, the script is printed as its run-only form is: from its code alone. */
@Test(arguments: commentFixtures)
func `a script is printed without its comments when asked`(name: String) throws {
    let result = try decompile(TestData.bytes("comments/\(name).scpt"), options: DecompileOptions(strict: true, comments: false))
    #expect(result.commentCount == 0)
    #expect(!result.source.contains("--") && !result.source.contains("(*") && !result.source.contains("#"))
    // Nor its empty lines: two of them never follow each other in what the tool prints by itself.
    #expect(!result.source.contains("\n\n\n"))
}

/**
 The code says where a `using terms from` block starts in a handler,
 and most often not where it ends. With the stored source, each block
 ends where the source ends it. Without it, a block ends at its last
 line when that line is empty, or a comment, and a statement follows:
 the code has that line. Any other block lasts to the end of the block
 around it.
 */
@Test func `a using terms block ends where the source ends it`() throws {
    let script = try TestData.bytes("comments/using_terms.scpt")
    let kept = try decompile(script, options: DecompileOptions(strict: true)).source
    #expect(kept.contains("""
            log 1
        end using terms from -- on the last line
        log 2

    """))
    #expect(kept.contains("""
        using terms from scripting additions
        end using terms from
        log 6

    """))
    let alone = try decompile(script, options: DecompileOptions(strict: true, comments: false)).source
    #expect(alone.hasPrefix("""
    on blocks(a)
        using terms from scripting additions
            log 1
            log 2
            using terms from scripting additions

    """))
    // The block that a comment ends, and the one that an empty line ends: the code has an empty line there.
    #expect(alone.contains("""
                log 3

            end using terms from
            log 4
            using terms from scripting additions
                log 5

            end using terms from
            using terms from scripting additions

    """))
    // Every block is still closed, at the end of the handler.
    #expect(alone.components(separatedBy: "end using terms from").count == kept.components(separatedBy: "end using terms from").count)
}

/**
 A statement can be written in two ways that compile to the same code:
 `if x then y` on one line or as a block, `tell x to y`, `get x` or
 `x`, `to f()` or `on f()`, a run handler with its `on run` line or as
 the statements of the script. With the stored source the tool prints
 what the author wrote. Without it, it prints one form for each.
 */
@Test func `a statement is printed in the form of the source`() throws {
    let script = try TestData.bytes("comments/forms.scpt")
    let kept = try decompile(script, options: DecompileOptions(strict: true)).source
    #expect(try kept == TestData.text("comments/forms.applescript").replacingOccurrences(of: "\t", with: "    "))
    let alone = try decompile(script, options: DecompileOptions(strict: true, comments: false)).source
    #expect(alone.hasPrefix("""
    on forms(a, x)
        if a then
            log 1
        end if
        if a then
            log 2
        end if
        tell x
            log 3
        end tell

    """))
    #expect(alone.contains("\n    x\n    item 1 of x\n    x\n"))
    #expect(!alone.contains("get ") && !alone.contains("to forms") && !alone.contains(" to log") && !alone.contains("then log"))
    // The run handler is the last declaration: from the code alone, it is the statements of the script.
    #expect(alone.hasSuffix("\nend helper\n\nforms(true, me)\n"))
    #expect(kept.hasSuffix("\nend helper\n\nto run\n    forms(true, me)\nend run\n"))
}

/**
 The statements of a script object are printed in `on run` … `end run`
 from the code alone, and as the statements that the source has when
 the stored source is there.
 */
@Test func `the statements of a script object are printed as the source has them`() throws {
    let script = try TestData.bytes("comments/script_object_statements.scpt")
    let kept = try decompile(script, options: DecompileOptions(strict: true)).source
    #expect(kept.contains("\n    property total : 0\n\n    -- before a statement of the object\n    set total to total + 1\n"))
    #expect(!kept.contains("on run"))
    let alone = try decompile(script, options: DecompileOptions(strict: true, comments: false)).source
    #expect(alone.contains("\n    property total : 0\n\n    on run\n        set total to total + 1\n"))
}

/**
 The declarations of a script are printed with the empty lines of the
 source, and no other, when the stored source is there. Without it,
 the tool puts one empty line between two blocks of declarations.
 */
@Test func `declarations are printed with the spacing of the source`() throws {
    let script = try TestData.bytes("comments/layout.scpt")
    let kept = try decompile(script, options: DecompileOptions(strict: true)).source
    #expect(kept.contains("use AppleScript version \"2.4\" (* or later *)\nproperty p : 1\n\n\nproperty q : 2\non f()\n"))
    #expect(kept.contains("end g\n\n\n\nscript s\n\n    property n : 0\n    on h()\n"))
    #expect(kept.contains("    end h\n\nend script\n-- right after the object\nset v to f()\n\nlog v\n-- the end\n"))
    let alone = try decompile(script, options: DecompileOptions(strict: true, comments: false)).source
    #expect(alone.hasPrefix("use framework \"Foundation\"\nuse scripting additions\nuse AppleScript version \"2.4\"\nproperty p : 1\nproperty q : 2\n\non f()\n"))
    #expect(alone.hasSuffix("script s\n    property n : 0\n\n    on h()\n        return n\n    end h\nend script\n\nset v to f()\nlog v\n"))
}

/** The files of `testdata/comments` go by three: `Scripts/update-comments.sh` was run. */
/**
 `first item of x`, `1st item of x`, `front item of x` and `item 1 of x`
 are the same code. The stored source says which one the author wrote,
 and the tool prints it. Without the stored source, it prints the
 number after the class.
 */
@Test func `an object given by its place is printed in the form of the source`() throws {
    let script = try TestData.bytes("comments/ordinals.scpt")
    let kept = try decompile(script, options: DecompileOptions(strict: true)).source
    #expect(try kept == TestData.text("comments/ordinals.applescript").replacingOccurrences(of: "\t", with: "    "))
    #expect(kept.contains("    set last word of last paragraph of x to first character of y\n"))
    #expect(kept.contains("        set h to {front window, name of last window, 2nd window}\n"))
    let alone = try decompile(script, options: DecompileOptions(strict: true, comments: false)).source
    #expect(alone.contains("    set c to {item -1 of x, item 1 of x, item -1 of x}\n"))
    #expect(alone.contains("    set e to {item 21 of x, item 22 of x, item 103 of x, item 0 of x, item -1 of x}\n"))
    #expect(alone.contains("    set word -1 of paragraph -1 of x to character 1 of y\n"))
    #expect(alone.contains("        set h to {window 1, name of window -1, window 2}\n"))
    for word in ["first", "last", "front", "back", "1st", "th "] {
        #expect(!alone.contains(word), "\(word)")
    }
}

/**
 The words of an expression that are the same code as other words:
 `the x`, `x's name`, `name in x`, `my q`, `its name`, `items of x`,
 `x is y`, `x is not y`, `x comes before y`, `x is in y`,
 `x does not contain y`. The stored source says what the author wrote,
 and the tool prints it. Without the stored source, it prints one form
 for each.
 */
@Test func `the words of an expression are printed in the form of the source`() throws {
    let script = try TestData.bytes("comments/words.scpt")
    let kept = try decompile(script, options: DecompileOptions(strict: true)).source
    #expect(try kept == TestData.text("comments/words.applescript").replacingOccurrences(of: "\t", with: "    "))
    #expect(kept.contains("    set the a to the name of the x\n"))
    #expect(kept.contains("    set b to {x's name, x's item 1's name, name in x, my q, its name}\n"))
    #expect(kept.contains("    set j to {x does not contain y, x is not in y, x does not start with y, x does not end with y}\n"))
    #expect(kept.contains("        set l to {its name, my name, name, x's name, its first item, my q's name}\n"))
    let alone = try decompile(script, options: DecompileOptions(strict: true, comments: false)).source
    #expect(alone.contains("    set a to name of x\n"))
    #expect(alone.contains("    set b to {name of x, name of item 1 of x, name of x, q of me, name}\n"))
    #expect(alone.contains("    set c to {every item of x, every item of x, every word of x, word -1 of paragraph -1 of x}\n"))
    #expect(alone.contains("    if x ≠ y and x = y or x ≠ y then\n"))
    #expect(alone.contains("    set d to {x < y, x < y, x < y}\n"))
    #expect(alone.contains("    set i to {x starts with y, x starts with y, x ends with y, x contains y, y contains x}\n"))
    #expect(alone.contains("    set j to {not (x contains y), not (y contains x), not (x starts with y), not (x ends with y)}\n"))
    #expect(alone.contains("        set l to {name, name of me, name, name of x, item 1, name of q of me}\n"))
    #expect(alone.contains("    copy x to end of b\n    set name of x to name of y\n    return result\n"))
    for word in ["the ", "'s", " in ", "my ", "its ", " is ", "comes", "does", "begins", "items", "words"] {
        #expect(!alone.contains(word), "\(word)")
    }
}

/**
 The word `the` before a value is in the stored source too: a line
 record of type 256, with no text. It is no comment. The tool prints
 the word where the source has it, and none from the code alone:

 ```
 set the y to the x          set y to x              with --code-only
 if the y is 1 then …        if y = 1 then …
 (**)                        a comment with no text: type 0
 ```

 Read by the low byte of its type, each `the` was a `(**)` that the
 source does not have.
 */
@Test func `the word the of the source is no comment`() throws {
    let script = try TestData.bytes("the/the.scpt")
    let result = try decompile(script, options: DecompileOptions(strict: true))
    #expect(try result.source == TestData.text("the/the.expected.applescript"))
    // The four comments of the source, and one of them is `(**)`.
    #expect(result.commentCount == 4)
    #expect(result.source.components(separatedBy: "(**)").count == 2)
    #expect(try TestData.text("the/the.applescript").components(separatedBy: "(**)").count == 2)
    // Each word of the source is printed: the tool leaves out only its parentheses, and its line that goes on.
    let source = try TestData.text("the/the.applescript")
    #expect(result.source.components(separatedBy: "the ").count == source.components(separatedBy: "the ").count)
    #expect(result.source.contains("    set the y to the x\n"))
    #expect(result.source.contains("    set y to the x & the \"a\" & the {1, 2}\n"))
    #expect(result.source.contains("    if the y is 1 then return the x\n"))
    #expect(result.source.contains("    set y to the x & the y\n    return the result\n"))
    let alone = try decompile(script, options: DecompileOptions(strict: true, comments: false))
    #expect(alone.commentCount == 0)
    #expect(!alone.source.contains("(*"))
    #expect(!alone.source.contains("the "))
    #expect(alone.source.contains("    set y to x\n") && alone.source.contains("    return result\n"))
}

@Test func `every script with comments has its three files`() throws {
    let sources = try TestData.names(in: "comments", suffix: ".applescript").filter { !$0.hasSuffix(".expected") }
    #expect(!commentFixtures.isEmpty)
    #expect(sources == commentFixtures)
    #expect(try TestData.names(in: "comments", suffix: ".expected.applescript") == commentFixtures)
    #expect(Set(commentCounts.keys) == Set(commentFixtures))
}

/**
 Puts another text in place of a text of a compiled script, where the
 file stores it in UTF-16: the form of a comment that the tool reads.
 The two texts have the same number of characters, so nothing else in
 the file moves. It is what a file changed by hand looks like.
 */
private func changing(_ script: [UInt8], _ old: String, to new: String) throws -> [UInt8] {
    func wide(_ text: String) -> [UInt8] {
        text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
    }
    let (before, after) = (wide(old), wide(new))
    try #require(before.count == after.count, "the two texts have another length")
    var script = script
    let start = try #require(script.indices.first { script[$0...].starts(with: before) }, "\(old) is not in the file")
    script.replaceSubrange(start ..< start + before.count, with: after)
    return script
}

/**
 A line comment made by hand with a line end in it. Printed as it is,
 what follows the line end would be a line of code that the script
 does not have. It stays one line, and it is reported.
 */
@Test func `a line comment made by hand stays one line`() throws {
    let script = try changing(TestData.bytes("comments/kinds.scpt"), " two dashes", to: "\nlog \"evil\"")
    let result = try decompile(script)
    #expect(result.source.contains("    --«U+000A»log \"evil\"\n"))
    #expect(!lines(result.source).contains("log \"evil\""))
    #expect(result.diagnostics.contains { $0.message.contains("is not one that a compiler stores") })
    #expect(throws: StrictDecompilationError.self) {
        try decompile(script, options: DecompileOptions(strict: true))
    }
}

/**
 A block comment made by hand that ends before its last mark: the
 compiler would read the rest of its text as code. It is printed as a
 line comment, and it is reported.
 */
@Test func `a block comment made by hand stays a comment`() throws {
    let script = try changing(TestData.bytes("comments/kinds.scpt"), " a block ", to: "*) x() (*")
    let result = try decompile(script)
    #expect(result.source.contains("    --*) x() (*\n"))
    #expect(!result.source.contains("(**) x() (**)"))
    #expect(result.diagnostics.contains { $0.message.contains("is not one that a compiler stores") })
}

/** A comment made by hand with an escape sequence: a terminal must not read it. */
@Test func `a comment made by hand cannot change what a terminal shows`() throws {
    let script = try changing(TestData.bytes("comments/kinds.scpt"), " a hash", to: " \u{1b}[2K\u{202e}a")
    let result = try decompile(script, options: DecompileOptions(strict: true))
    #expect(result.source.contains("    # «U+001B»[2K«U+202E»a\n"))
}

/**
 A handler whose code was changed by hand gets no comment of the file:
 its stored source is the source of another code, and the lines that
 the tool adds there must not be taken for those of the file. It is
 reported.

 ```
 00000  6b 6a 0c0000   Push1, Push0, MessageSend log      log 1
 00006  6c …                                              log 2
 0000c  6d …                                              log 3
 ```

 The first three bytes become a jump to `log 3`.
 */
@Test func `code changed by hand gets no comment of the file`() throws {
    var script = try TestData.bytes("comments/kinds.scpt")
    let start: [UInt8] = [0x6b, 0x6a, 0x0c, 0x00, 0x00, 0x4f, 0x6c, 0x6a]
    let places = script.indices.filter { script[$0...].starts(with: start) }
    let code = try #require(places.count == 1 ? places.first : nil, "the code of the handler")
    script.replaceSubrange(code ..< code + 3, with: [0x59, 0x00, 0x0b])
    let result = try decompile(script)
    #expect(result.source.contains("    -- the jumps of this code are not those a compiler writes"))
    #expect(!result.source.contains("two dashes") && !result.source.contains("(*"))
    #expect(result.commentCount == 0)
    #expect(result.diagnostics.contains { $0.message == "the file keeps comments for this handler (12): they are not printed, because its code is not what a compiler writes" })
}

/** The command prints the comments, tells how many on standard error, and leaves them out when asked. */
@Test func `the command tells how many comments it prints`() throws {
    let path = TestData.url("comments/kinds.scpt").path
    let printed = runTool(["decompile", "--strict", path])
    #expect(printed.code == 0)
    #expect(try printed.output == TestData.text("comments/kinds.expected.applescript"))
    #expect(printed.error == "note: 12 comments are printed as the file keeps them: they are text of its author, not checked against the code (--code-only leaves them out)\n")
    let without = runTool(["decompile", "--code-only", path])
    #expect(without.code == 0)
    #expect(without.error.isEmpty)
    #expect(without.output == "on kinds()\n    log 1\n    log 2\n    log 3\nend kinds\n")
}

// MARK: - With Apple's tools

/**
 The comments change nothing of the code: the source that the tool
 prints compiles to the same data as the source of the script.
 */
@Test(.enabled(if: appleToolsEnabled), arguments: commentFixtures)
func `the source with comments compiles to the same code`(name: String) throws {
    let want = try runOnlyOutline(TestData.text("comments/\(name).applescript"))
    let got = try runOnlyOutline(TestData.text("comments/\(name).expected.applescript"))
    #expect(want == got)
}

/** Compiles a text as a run-only script, and gives what the file holds in a form that can be compared. */
private func runOnlyOutline(_ text: String) throws -> String {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-comments-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("source.applescript")
    let output = folder.appendingPathComponent("source.scpt")
    try Data(text.utf8).write(to: source)
    let done = try osacompile(source, to: output, runOnly: true)
    try #require(done.status == 0, "osacompile: \(done.error)")
    return try FAS.parse([UInt8](Data(contentsOf: output)), options: ParseOptions()).outline(comparable: true)
}

/**
 The word `the` changes nothing of the code: the source of the script,
 the text that the tool prints with the word and the one that it
 prints without the word compile to the same data. Apple's tools
 print the word, from the stored source.
 */
@Test(.enabled(if: appleToolsEnabled))
func `the word the changes nothing of the code`() throws {
    let source = try TestData.text("the/the.applescript")
    #expect(try runOnlyOutline(source) == runOnlyOutline(TestData.text("the/the.expected.applescript")))
    let alone = try decompile(TestData.bytes("the/the.scpt"), options: DecompileOptions(strict: true, comments: false)).source
    #expect(try runOnlyOutline(source) == runOnlyOutline(alone))
    let printed = try osadecompile(TestData.url("the/the.scpt"))
    try #require(printed.status == 0, "osadecompile: \(printed.error)")
    #expect(lines(String(decoding: printed.output, as: UTF8.self)) == lines(source))
}

/**
 The comments are where the compiler keeps them: compiled as an
 editable script, the source that the tool prints comes back from
 `osadecompile` with every comment on its line.
 */
@Test(.enabled(if: appleToolsEnabled), arguments: commentFixtures)
func `Apple prints the source with comments unchanged`(name: String) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-comments-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let text = try TestData.text("comments/\(name).expected.applescript")
    let source = folder.appendingPathComponent("printed.applescript")
    let editable = folder.appendingPathComponent("printed.scpt")
    try Data(text.utf8).write(to: source)
    let done = try osacompile(source, to: editable, runOnly: false)
    try #require(done.status == 0, "osacompile: \(done.error)")
    let printed = try osadecompile(editable)
    #expect(lines(String(decoding: printed.output, as: UTF8.self)) == lines(text))
    // And the tool reads its own text back the same.
    let again = try decompile([UInt8](Data(contentsOf: editable)), options: DecompileOptions(strict: true))
    #expect(again.source == text)
}
