import FAS
import Foundation
import OSAToolbox
import Testing
import TestSupport

/**
 The showcase: one script that has most forms of the language, made
 to show what the tool prints.

 ```
 testdata/showcase.applescript                        the source, with its comments
 testdata/showcase.scpt                               compiled as an editable script
 testdata/snapshots/showcase.disasm.txt, .json        its listing
 testdata/snapshots/showcase.strings.applescript      its source with the `strings` pass
 testdata/snapshots/showcase.code-only.applescript    its source from the code alone
 ```

 The source is written the way the tool prints. So the tool must print
 the source itself: that file is also the snapshot of `decompile`.

 `Scripts/update-showcase.sh` compiles the script again, and
 `Scripts/update-snapshots.sh` writes the snapshots again. The listing
 is checked with the other snapshots (`SnapshotTests.swift`).
 */
private func showcase(_ options: DecompileOptions = DecompileOptions(strict: true)) throws -> DecompileResult {
    try decompile(TestData.bytes("showcase.scpt"), options: options)
}

/** Every line, every comment and every empty line comes back, and nothing is reported. */
@Test func `the showcase is printed as it was written`() throws {
    let result = try showcase()
    #expect(try result.source == TestData.text("showcase.applescript"))
    #expect(result.diagnostics.isEmpty)
    #expect(result.commentCount == 77)
}

/**
 The showcase has a word of every kind that a script can have when a
 compiler made it and when it hides nothing. `note` is a comment of the
 tool, and `mark` stands for a character that changes the text around
 it: a file has them only when it was changed by hand.
 */
@Test func `the showcase has a word of every kind`() throws {
    var kinds: Set<SourceToken.Kind> = []
    try showcase().readTokens { token, _ in
        kinds.insert(token.kind)
    }
    #expect(kinds == Set(SourceToken.Kind.allCases).subtracting([.note, .mark]))
}

/** The `strings` pass joins the text that the handler `pieces` makes from pieces. */
@Test func `the strings pass joins the pieces of the showcase`() throws {
    let joined = try showcase(DecompileOptions(strict: true, passes: [.strings])).source
    #expect(try joined == TestData.text("snapshots/showcase.strings.applescript"))
    #expect(joined.contains("""
        set a to "ec"
        set b to "echo -n " & quote & "osatool" & quote
        set c to "ok"
        set d to "hi"

    """))
}

/**
 From the code alone, the showcase has no comment, and what only an
 editable script keeps is printed in one way: `on` for `to`, a block
 for `tell x to y` and for `if x then y`, `x` for `get x`, and the
 words of an expression as the code gives them.
 */
@Test func `the showcase is printed from its code alone when asked`() throws {
    let alone = try showcase(DecompileOptions(strict: true, comments: false))
    #expect(try alone.source == TestData.text("snapshots/showcase.code-only.applescript"))
    #expect(alone.commentCount == 0)
    #expect(alone.source.contains("""
    on greet(someone)
        tell me
            log "Hello, " & someone
        end tell
        if someone = "" then
            return missing value
        end if
        set r to someone
        r
        if r = "you" then
            repeat 2 times
                log r
            end repeat
        end if
        return someone
    end greet

    """))
    #expect(alone.source.contains("""
    on wordsOfTheAuthor(x, a, b)
        set r to item 1 of x
        set r to item -1 of x
        set r to item 2 of x
        set r to every item of x
        set r to length of x
        set r to greeting of me
        set r to rest of x
        set r to a = b
        set r to a ≠ b
        set r to a < b
        set r to a > b
        set r to a ≥ b
        set r to a starts with b
        set r to x contains a
        set r to not (x contains a)
        return r
    end wordsOfTheAuthor

    """))
}

/** Writes a text in a new folder, for Apple's tools. */
private func temporarySource(_ text: String) throws -> (folder: URL, source: URL) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-showcase-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let source = folder.appendingPathComponent("showcase.applescript")
    try Data(text.utf8).write(to: source)
    return (folder, source)
}

/**
 Apple's compiler makes the compiled form again from the source: the
 two files of the showcase go together. As a run-only script, the same
 source gives the text that the tool prints from the code alone.
 */
@Test(.enabled(if: appleToolsEnabled))
func `Apple's compiler makes the showcase again from its source`() throws {
    let (folder, source) = try temporarySource(TestData.text("showcase.applescript"))
    defer { try? FileManager.default.removeItem(at: folder) }

    let editable = folder.appendingPathComponent("editable.scpt")
    let first = try osacompile(source, to: editable, runOnly: false)
    try #require(first.status == 0, "osacompile: \(first.error)")
    let want = try FAS.parse(TestData.bytes("showcase.scpt"), options: ParseOptions()).outline(comparable: true)
    let got = try FAS.parse([UInt8](Data(contentsOf: editable)), options: ParseOptions()).outline(comparable: true)
    #expect(want == got, "run Scripts/update-showcase.sh after a change to the source")

    let runOnly = folder.appendingPathComponent("run-only.scpt")
    let second = try osacompile(source, to: runOnly, runOnly: true)
    try #require(second.status == 0, "osacompile: \(second.error)")
    let printed = try decompile(Data(contentsOf: runOnly), options: DecompileOptions(strict: true))
    #expect(try printed.source == TestData.text("snapshots/showcase.code-only.applescript"))
}

/**
 Where Apple's printer writes another text than the tool. The showcase
 has one line for each of these cases, and Apple's printer writes every
 other line as the tool does:

 ```
 the tool                        osadecompile
 3.141592653589793               3.14159265359                   another number
 -0.0                            0.0                             another number
 "…,\tthen left.\n"              a tab and a line end            the same text, on two lines
 without echo above … under 9    above … under 9 without echo    another order of the labels in the file
 {|st|, |relative|, |volume|}    {|st|, relative, volume}        `relative to` and `set volume`: it does not compile
 |start| with icon               start with icon                 the operator `start with`: it does not compile
 set closest to |nearest|        set closest to nearest          the word `to nearest`: it does not compile
 return «property kMsg»          return key                      the word `return key`: another code
 v as «class pnam»               v as name                       it does not compile
 «class ctxt» id 5 of v          text id 5 of v                  it does not compile
 «constant ****yes »             yes                             the constant 'savoyes ': another code
 «class pALL» of v               properties of v                 every property of v: another code
 «property ret »                 return                          one instruction less: another code
 ```
 */
@Test(.enabled(if: appleToolsEnabled))
func `Apple prints the showcase as the tool does, except thirteen lines`() throws {
    let printed = try osadecompile(TestData.url("showcase.scpt"))
    try #require(printed.status == 0, "osadecompile: \(printed.error)")
    let apple = lines(String(decoding: printed.output, as: UTF8.self))
    let tool = try lines(TestData.text("showcase.applescript"))

    var onlyTool: [String] = []
    var onlyApple: [String] = []
    for change in apple.difference(from: tool) {
        switch change {
        case let .remove(_, line, _): onlyTool.append(line)
        case let .insert(_, line, _): onlyApple.append(line)
        }
    }
    let differences = [
        ("property exact : 3.141592653589793 --", "property exact : 3.14159265359 --"),
        ("property zero : -0.0 --", "property zero : 0.0 --"),
        (#"\tthen left.\n" --"#, "    then left."),
        ("without echo above (1 + 1) under 9 given size:3", "above (1 + 1) under 9 without echo given size:3"),
        ("set {|st|, |relative|, |volume|} to", "set {|st|, relative, volume} to"),
        ("display dialog |start| with icon note", "display dialog start with icon note"),
        ("set closest to |nearest| --", "set closest to nearest --"),
        ("then return «property kMsg» --", "then return key --"),
        ("set r to v as «class pnam» --", "set r to v as name --"),
        ("set r to «class ctxt» id 5 of v --", "set r to text id 5 of v --"),
        ("set r to «constant ****yes » --", "set r to yes --"),
        ("set r to «class pALL» of v --", "set r to properties of v --"),
        ("«constant abcdno  », «property ret »}", "«constant abcdno  », return}"),
    ]
    #expect(onlyTool.count == differences.count, "\(onlyTool)")
    for (ours, theirs) in differences {
        #expect(onlyTool.contains { $0.contains(ours) }, "\(ours)")
        #expect(onlyApple.contains { $0.contains(theirs) }, "\(theirs)")
    }
    // The line end of the text makes one more line in what Apple prints.
    #expect(onlyApple.count == differences.count + 1, "\(onlyApple)")
}
