import ArgumentParser
import Foundation
@testable import osatool
import OSAToolbox
import Testing
import TestSupport

/**
 Runs the tool with streams kept in memory.

 It does what ArgumentParser does in the real tool: parse the command
 line, run the subcommand, and turn a thrown error into a message and an
 exit status.
 */
func runTool(
    _ args: [String], input: [UInt8] = [], learned: URL? = nil, place: (() -> TerminologyPlace?)? = nil, terminal: Bool = false,
    environment: [String: String] = [:],
) -> (code: Int32, output: String, error: String) {
    var written = ""
    var complaints = ""
    let streams = Streams(
        readInput: { input }, writeOutput: { written += $0 }, writeError: { complaints += $0 }, learnedTerminology: learned,
        terminologyPlace: place, outputIsTerminal: terminal, environment: environment,
    )
    do {
        var command = try OSATool.parseAsRoot(args)
        if let command = command as? any StreamCommand {
            return (command.run(streams), written, complaints)
        }
        try command.run()
        return (0, written, complaints)
    } catch {
        let status = OSATool.exitCode(for: error)
        let message = OSATool.fullMessage(for: error)
        if !message.isEmpty {
            (status == .success ? streams.writeOutput : streams.writeError)(message + "\n")
        }
        return (status.rawValue, written, complaints)
    }
}

@Test func `no arguments prints help`() {
    let result = runTool([])
    #expect(result.code == 0)
    #expect(result.output.contains("USAGE: osatool <subcommand>"))
    #expect(result.output.contains("decompile"))
    #expect(result.output.contains("disassemble"))
}

@Test func `disassemble JSON from stdin`() throws {
    let result = try runTool(["disassemble", "--json", "-"], input: TestData.bytes("demo.scpt"))
    #expect(result.code == 0, "\(result.error)")
    for want in ["\"schema_version\": 1", "\"mnemonic\": \"MessageSend\"", "\"raw_hex\""] {
        #expect(result.output.contains(want), "JSON missing \(want)")
    }
}

@Test func `decompile from stdin`() throws {
    let result = try runTool(["decompile", "-"], input: TestData.bytes("demo.scpt"))
    #expect(result.code == 0, "\(result.error)")
    #expect(result.output.contains("on run"), "source missing run handler")
}

// MARK: - Command line

@Test func `help goes to standard output`() {
    for args in [["--help"], ["help"], ["disassemble", "--help"], ["help", "decompile"]] {
        let result = runTool(args)
        #expect(result.code == 0, "\(args)")
        #expect(result.error.isEmpty, "\(args)")
        #expect(result.output.contains("USAGE: osatool"), "\(args)")
    }
    let help = runTool(["decompile", "--help"])
    for want in ["--strict", "--no-unwrap", "--unwrap ", "--pass <pass>", "<file>", ".scptd", "a resource fork", "--script <name>", "--all"] {
        #expect(help.output.contains(want), "help missing \(want)")
    }
}

@Test func `option spellings`() throws {
    let data = try TestData.bytes("compiled/ascii_recovery.scpt")
    let expected = try TestData.text("compiled/ascii_recovery.expected.applescript")
    for args in [["--pass", "strings"], ["--pass=strings"], ["--pass", "strings", "--strict"], ["--strict", "--pass=strings", "--no-unwrap"]] {
        let result = runTool(["decompile"] + args + ["-"], input: data)
        #expect(result.code == 0, "\(args): \(result.error)")
        #expect(result.output == expected, "\(args)")
    }
}

/** A wrong command line ends with status 64 and explains itself on standard error. */
@Test func `command line errors`() {
    let cases: [([String], String)] = [
        (["compile"], "Unexpected argument 'compile'"),
        (["decompile", "--nope", "x.scpt"], "Unknown option '--nope'"),
        (["decompile", "--pass"], "Missing value for '--pass <pass>'"),
        (["decompile", "--pass", "nope", "-"], "unknown pass \"nope\""),
        (["decompile"], "Missing expected argument '<file>'"),
        (["decompile", "a.scpt", "b.scpt"], "Unexpected argument 'b.scpt'"),
    ]
    for (args, want) in cases {
        let result = runTool(args)
        #expect(result.code == 64, "\(args)")
        #expect(result.output.isEmpty, "\(args)")
        #expect(result.error.contains(want), "\(args): \(result.error)")
    }
}

@Test func `missing file and bad input`() {
    let missing = runTool(["decompile", "/nonexistent/osatool-test.scpt"])
    #expect(missing.code == 1)
    #expect(missing.error == "open /nonexistent/osatool-test.scpt: no such file or directory\n")

    let notAScript = runTool(["disassemble", "-"], input: Array("hello world!".utf8))
    #expect(notAScript.code == 1)
    #expect(notAScript.error == "invalid FAS magic \"hell\"\n")
}

/** In strict mode a diagnostic is an error: status 1 and no listing. */
@Test func `strict disassembly fails on diagnostics`() throws {
    let damaged = try TestData.bytes("fuzz/cyclic-literal.scpt")
    let relaxed = runTool(["disassemble", "-"], input: damaged)
    #expect(relaxed.code == 0)
    #expect(relaxed.error.contains("RefID mismatch"))
    let strict = runTool(["disassemble", "--strict", "-"], input: damaged)
    #expect(strict.code == 1)
    #expect(strict.output.isEmpty)
}

// MARK: - JavaScript for Automation

/**
 A JXA script holds its source text. `decompile` prints it as it is: the
 source of `unicode.scpt` has no newline at its end, and none is added.
 `disassemble` says why there is no listing.
 */
@Test func `decompile prints the source of a JXA script`() throws {
    for (script, source) in [("hello", "hello"), ("hello-run-only", "hello"), ("unicode", "unicode")] {
        let result = try runTool(["decompile", "-"], input: TestData.bytes("jxa/\(script).scpt"))
        #expect(result.code == 0, "\(script): \(result.error)")
        #expect(result.error.isEmpty, "\(script)")
        #expect(try result.output == TestData.text("jxa/\(source).js"), "\(script)")
    }
    // The options are for AppleScript: they change nothing.
    let strict = try runTool(["decompile", "--strict", "--pass", "strings", "--no-unwrap", "-"], input: TestData.bytes("jxa/hello.scpt"))
    #expect(try strict.output == TestData.text("jxa/hello.js"))

    for arguments in [["disassemble", "-"], ["disassemble", "--json", "-"]] {
        let listing = try runTool(arguments, input: TestData.bytes("jxa/hello.scpt"))
        #expect(listing.code == 1)
        #expect(listing.output.isEmpty)
        #expect(listing.error == "a JavaScript for Automation (JXA) script holds source text, not bytecode: use 'decompile' to print it\n")
    }
}

/** A JXA script that is cut short, damaged or without source text: one line on standard error, and status 1. */
@Test func `a damaged JXA script is an error`() throws {
    let script = try TestData.bytes("jxa/hello.scpt")
    var damaged = script
    // The last byte of the property list says where its table of offsets is.
    damaged[0x72] = 0xf0
    let cases: [([UInt8], String)] = try [
        (Array(script.prefix(20)), "read JXA trailer at 0x14: unexpected end of data"),
        (Array(script.prefix(100)), "invalid JXA trailer magic \"\\x00\\x00\\x03\\x00\" at 0x60"),
        (Array(script.prefix(0x52) + script.suffix(12)), "read JXA property list at 0x10: damaged property list"),
        (damaged, "read JXA property list at 0x10: damaged property list"),
        (TestData.javaScript(propertyList: TestData.propertyList(["source": "1"])), "JXA property list has no \"script\" key"),
        (TestData.javaScript(propertyList: TestData.propertyList(["script": 1])), "JXA \"script\" value is not text"),
    ]
    for (input, want) in cases {
        let result = runTool(["decompile", "-"], input: input)
        #expect(result.code == 1, "\(want)")
        #expect(result.output.isEmpty, "\(want)")
        #expect(result.error == want + "\n")
    }
}

// MARK: - Bundles

/**
 A script bundle and an applet are folders. The script is one file
 inside, and the tool reads it when it is given the folder:

 ```
 Demo.scptd/Contents/Resources/Scripts/main.scpt
 Demo.app/Contents/Resources/Scripts/main.scpt
 ```
 */
@Test func `a bundle is read through its main script`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-bundle-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    for (bundle, fixture) in [("Demo.scptd", "demo.scpt"), ("Demo.app", "demo.scpt"), ("JavaScript.scptd", "jxa/hello.scpt"), ("JavaScript.app", "jxa/hello.scpt")] {
        let scripts = root.appendingPathComponent(bundle).appendingPathComponent("Contents/Resources/Scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestData.url(fixture), to: scripts.appendingPathComponent("main.scpt"))
    }
    func path(_ bundle: String) -> String {
        root.appendingPathComponent(bundle).path
    }

    let source = runTool(["decompile", TestData.url("demo.scpt").path])
    let listing = runTool(["disassemble", TestData.url("demo.scpt").path])
    #expect(source.code == 0)
    #expect(listing.code == 0)
    // A folder is named with or without a last slash.
    for bundle in ["Demo.scptd", "Demo.app", "Demo.scptd/", "Demo.app/"] {
        let decompiled = runTool(["decompile", path(bundle)])
        #expect(decompiled.code == 0, "\(bundle): \(decompiled.error)")
        #expect(decompiled.output == source.output, "\(bundle)")
        let disassembled = runTool(["disassemble", path(bundle)])
        #expect(disassembled.code == 0, "\(bundle): \(disassembled.error)")
        #expect(disassembled.output == listing.output, "\(bundle)")
    }
    for bundle in ["JavaScript.scptd", "JavaScript.app"] {
        let decompiled = runTool(["decompile", path(bundle)])
        #expect(decompiled.code == 0, "\(bundle): \(decompiled.error)")
        #expect(try decompiled.output == TestData.text("jxa/hello.js"), "\(bundle)")
        #expect(runTool(["disassemble", path(bundle)]).error.contains("holds source text, not bytecode"), "\(bundle)")
    }
}

/** A folder that is not a bundle, or a bundle with no script: the error names the file that was looked for. */
@Test func `a bundle with no main script is an error`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-bundle-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let empty = root.appendingPathComponent("Empty.scptd")
    let other = root.appendingPathComponent("Other.app")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: other.appendingPathComponent("Contents/Resources/Scripts"), withIntermediateDirectories: true)
    try Data().write(to: other.appendingPathComponent("Contents/Resources/Scripts/other.scpt"))
    for bundle in [empty, other] {
        for command in ["decompile", "disassemble"] {
            let result = runTool([command, bundle.path])
            #expect(result.code == 1, "\(command) \(bundle.lastPathComponent)")
            #expect(result.output.isEmpty)
            #expect(result.error == "open \(bundle.path)/Contents/Resources/Scripts/main.scpt: no such file or directory\n")
        }
    }
}

// MARK: - Version, copyright and completion

/**
 The version is written in one place: the configuration of the command.
 The test compares what is printed with that value, so it does not
 change when the version does. The value itself must be three numbers.
 */
@Test func `the version is printed`() {
    let version = OSATool.configuration.version
    #expect(version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) != nil } == [true, true, true])
    let result = runTool(["--version"])
    #expect(result.code == 0)
    #expect(result.output == "\(version)\n")
    #expect(result.error.isEmpty)
}

/**
 The copyright line names one year in the year the tool was first
 published, then a range. A clock set before that year changes nothing.
 */
@Test func `the copyright names the years`() {
    #expect(OSATool.copyrightYears(in: 2026) == "2026")
    #expect(OSATool.copyrightYears(in: 2027) == "2026-2027")
    #expect(OSATool.copyrightYears(in: 2025) == "2026")
}

/** The help of the tool shows the copyright and the license. The help of a subcommand does not. */
@Test func `only the help of the tool shows the copyright`() {
    let year = Calendar(identifier: .gregorian).component(.year, from: .now)
    let help = runTool(["--help"]).output
    #expect(help.contains("Copyright (c) Melomac \(OSATool.copyrightYears(in: year))\n"))
    #expect(help.contains("License GPLv3: GNU General Public License version 3\n"))
    #expect(help.contains("<https://codeberg.org/melomac/osatool/src/LICENSE>\n"))
    // The help is cut into lines of 80 columns: only the start of this one is sure.
    #expect(help.contains("The binary includes third-party code, see NOTICE"))
    #expect(help.contains("<https://codeberg.org/melomac/osatool/src/NOTICE>\n"))

    let subcommands = [
        ["decompile"], ["disassemble"], ["tree"], ["list"], ["terminology"],
        ["terminology", "learn"], ["terminology", "list"], ["terminology", "delete"],
    ]
    for subcommand in subcommands {
        let help = runTool(subcommand + ["--help"]).output
        // The help is there: a text that is empty would have no copyright too.
        #expect(help.contains("USAGE: osatool \(subcommand.joined(separator: " "))"), "\(subcommand)")
        #expect(!help.contains("Copyright"), "\(subcommand)")
        #expect(!help.contains("GPLv3"), "\(subcommand)")
        #expect(!help.contains("NOTICE"), "\(subcommand)")
    }
    // The help of `terminology learn` and of `terminology delete` keeps its own text.
    #expect(runTool(["terminology", "learn", "--help"]).output.contains("Folders are searched to any depth"))
    #expect(runTool(["terminology", "delete", "--help"]).output.contains("A dictionary is named as 'terminology list' prints it"))
}

/**
 The completion scripts offer file names where a command takes a file.

 An argument that declares no completion gets none, and the scripts turn
 off the file names that the shell offers by itself. So `decompile` then
 completed nothing where the file goes. Each argument that is a file
 now says so.

 The script for bash is run in bash, the shell that every Mac has. It is
 asked what it offers for the last word of a command line, like the
 shell asks it when the Tab key is pressed:

 ```
 COMP_WORDS    osatool decompile de
 COMP_CWORD    2                        the word to complete
 COMPREPLY     demo.scpt                what the script offers
 ```
 */
@Test func `the completion script offers file names`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-complete-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Apps"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data().write(to: root.appendingPathComponent("demo.scpt"))
    try Data().write(to: root.appendingPathComponent("my script.scpt"))
    let script = root.appendingPathComponent("osatool.bash")
    try Data(OSATool.completionScript(for: .bash).utf8).write(to: script)
    let probe = """
    source "$1"; shift
    COMP_WORDS=("$@"); COMP_CWORD=$(( $# - 1 ))
    _osatool osatool "${COMP_WORDS[COMP_CWORD]}" "${COMP_WORDS[COMP_CWORD - 1]}"
    printf '%s\\n' "${COMPREPLY[@]}"
    """

    /// What bash offers for the last word of a command line, in the folder `root`.
    func offers(_ words: String...) throws -> [String] {
        let result = try run("/bin/bash", ["--noprofile", "--norc", "-c", probe, "bash", script.path, "osatool"] + words, in: root)
        #expect(result.status == 0, "\(words): \(result.error)")
        return String(decoding: result.output, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
    }

    let files = ["Apps", "demo.scpt", "my script.scpt", "osatool.bash"]
    #expect(try offers("decompile", "") == files)
    #expect(try offers("decompile", "de") == ["demo.scpt"])
    #expect(try offers("decompile", "--strict", "my") == ["my script.scpt"])
    #expect(try offers("disassemble", "--json", "") == files)
    #expect(try offers("terminology", "learn", "Ap") == ["Apps"])
    #expect(try offers("terminology", "learn", "Apps", "de") == ["demo.scpt"])
    #expect(try offers("terminology", "learn", "--output", "de") == ["demo.scpt"])
    #expect(try offers("terminology", "learn", "-o", "") == files)
    // The names of the passes, and no file name in their place.
    #expect(try offers("decompile", "--pass", "") == DecompilePass.allCases.map(\.rawValue).sorted())
    // The file of `decompile` is given: no second one is offered.
    #expect(try offers("decompile", "demo.scpt", "de").isEmpty)
}

// MARK: - Learning terminology

/**
 `raw_unknown_terms.scpt` uses a class and an event the tool does not
 know. After `learn` reads a definition that names them, `decompile`
 prints the names.

 The script has no `tell` block, so the definition is one of a
 scripting addition: its words are known everywhere. The words of an
 application are known only inside a `tell` block for it.
 */
@Test func `learn then decompile uses the learned terms`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-learn-\(UUID().uuidString)")
    let resources = root.appendingPathComponent("Apps/Probe.osax/Contents/Resources")
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <dictionary>
        <suite name="Probe" code="ABCD">
            <command name="frobnicate" code="ABCDwxyz"/>
            <class name="widget" code="zzzz"/>
        </suite>
    </dictionary>
    """.utf8).write(to: resources.appendingPathComponent("Probe.sdef"))
    let saved = root.appendingPathComponent("Library/terminology.json")
    let script = try TestData.bytes("compiled/raw_unknown_terms.scpt")

    let before = runTool(["decompile", "-"], input: script, learned: saved)
    #expect(before.output.contains("«class zzzz»"))
    #expect(before.output.contains("«event ABCDwxyz»"))

    let learn = runTool(["terminology", "learn", root.appendingPathComponent("Apps").path], learned: saved)
    #expect(learn.code == 0, "\(learn.error)")
    #expect(learn.output.contains("Probe: 1 commands, 1 terms, 0 enumerators\n"))
    #expect(learn.output.contains("1 dictionaries saved in \(saved.path)\n"))

    let after = runTool(["decompile", "-"], input: script, learned: saved)
    #expect(after.code == 0)
    #expect(after.output.contains("return widget\n"))
    #expect(after.output.contains("frobnicate"))
    #expect(!after.output.contains("«"))

    // The built-in terminology alone gives the first output again.
    let builtin = runTool(["decompile", "--builtin-terminology", "-"], input: script, learned: saved)
    #expect(builtin.output == before.output)
}

@Test func `learn with output leaves the saved terminology alone`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-learn-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let definition = root.appendingPathComponent("One.sdef")
    try Data(#"<dictionary><suite name="One" code="oneS"><class name="one" code="one1"/></suite></dictionary>"#.utf8).write(to: definition)
    let saved = root.appendingPathComponent("saved.json")
    let output = root.appendingPathComponent("out.json")

    let result = runTool(["terminology", "learn", "--output", output.path, definition.path], learned: saved)
    #expect(result.code == 0, "\(result.error)")
    #expect(FileManager.default.fileExists(atPath: output.path))
    #expect(!FileManager.default.fileExists(atPath: saved.path))
    #expect(try String(contentsOf: output, encoding: .utf8).contains(#"{ "code": "one1", "name": "one" }"#))
}

/**
 `--compact` writes the JSON on one line, `--compress` makes a zlib
 stream of the file. A file written by `learn` can be given to `learn`
 again, and `decompile` reads every form.
 */
@Test func `learn writes compact and compressed files`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-learn-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let definition = root.appendingPathComponent("One.sdef")
    try Data(#"<dictionary><suite name="One" code="oneS"><class name="one" code="one1"/></suite></dictionary>"#.utf8).write(to: definition)
    let readable = root.appendingPathComponent("readable.json")
    let compact = root.appendingPathComponent("compact.json")
    let small = root.appendingPathComponent("small.sref")

    #expect(runTool(["terminology", "learn", "--output", readable.path, definition.path]).code == 0)
    let first = runTool(["terminology", "learn", "--compact", "--output", compact.path, readable.path])
    #expect(first.code == 0, "\(first.error)")
    let text = try String(contentsOf: compact, encoding: .utf8)
    #expect(text.contains(#"{"code":"one1","name":"one"}"#))
    #expect(text.split(separator: "\n").count == 1)

    let second = runTool(["terminology", "learn", "--compact", "--compress", "--output", small.path, compact.path])
    #expect(second.code == 0, "\(second.error)")
    #expect(second.output.contains("One: 0 commands, 1 terms, 0 enumerators\n"))
    let stream = try Data(contentsOf: small)
    #expect(stream.prefix(2) == Data([0x78, 0x9c]))

    // The compressed file as the saved terminology of the user: `learn` adds to it.
    let other = root.appendingPathComponent("Two.sdef")
    try Data(#"<dictionary><suite name="Two" code="twoS"><class name="two" code="two2"/></suite></dictionary>"#.utf8).write(to: other)
    let third = runTool(["terminology", "learn", other.path], learned: small)
    #expect(third.code == 0, "\(third.error)")
    #expect(third.output.contains("2 dictionaries saved in \(small.path)\n"))
}

@Test func `learn fails when nothing is found`() {
    let result = runTool(["terminology", "learn", "/nonexistent/osatool-test"], learned: nil)
    #expect(result.code == 1)
    #expect(result.error.contains("/nonexistent/osatool-test: no such file or directory\n"))
    #expect(result.error.contains("no scripting definition found\n"))
}

/** A damaged saved file is reported; the built-in terminology is still used. */
@Test func `a damaged saved file does not stop decompile`() throws {
    let saved = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-bad-\(UUID().uuidString).json")
    try Data("not json".utf8).write(to: saved)
    defer { try? FileManager.default.removeItem(at: saved) }
    let result = try runTool(["decompile", "-"], input: TestData.bytes("compiled/sdef_terms.scpt"), learned: saved)
    #expect(result.code == 0)
    #expect(result.error.contains("learned terminology is not used"))
    #expect(result.output.contains("quoted form of inputText"))
}

/**
 The source of a JXA script is the text that the file holds. An escape
 sequence in it can erase a line of what a terminal shows: in a
 terminal such a character is printed as a mark. Written to a file,
 the text is as it is stored. Both are told.

 These runs are without colours: see `the source of a JXA script in
 colours` for the other ones.
 */
@Test func `the source of a JXA script is marked in a terminal`() throws {
    var script = try TestData.bytes("jxa/hello.scpt")
    let text = Array("\"hello\"".utf8)
    let place = try #require(script.indices.first { script[$0...].starts(with: text) })
    // `"hello"` becomes `"`, ESC, `ello"`.
    script[place + 1] = 0x1b

    let shown = runTool(["decompile", "--color", "never", "-"], input: script, terminal: true)
    #expect(shown.code == 0)
    #expect(shown.output.contains("return \"\u{ab}U+001B\u{bb}ello\";") && !shown.output.contains("\u{1b}"))
    #expect(shown.error == "note: the source text has characters that a terminal does not show as they are (U+001B): each one is printed as a mark, like «U+001B» (written to a file, the text is as it is stored)\n")

    let kept = runTool(["decompile", "-"], input: script)
    #expect(kept.output.contains("return \"\u{1b}ello\";"))
    #expect(kept.error == "note: the source text has characters that a terminal does not show as they are (U+001B): the text is written as it is stored\n")

    // A source without such a character is the same in both, and nothing is told.
    let plain = try runTool(["decompile", "--color", "never", "-"], input: TestData.bytes("jxa/hello.scpt"), terminal: true)
    #expect(try plain.output == TestData.text("jxa/hello.js") && plain.error.isEmpty)
}

/**
 A character that draws nothing is a mark in a terminal too: a space
 that is not U+0020, a joiner between two ASCII letters, a name made
 of letters that draw nothing. A joiner inside an emoji is part of the
 emoji. The note names the characters, the lowest numbers first.
 */
@Test func `a character that draws nothing in a JXA script is marked in a terminal`() {
    let source = "var \u{3164} = \"cu\u{200d}rl\";\u{a0}// 👨\u{200d}👩\n"
    let script = TestData.withTrailer(Array(source.utf8))

    let shown = runTool(["decompile", "--color", "never", "-"], input: script, terminal: true)
    #expect(shown.code == 0)
    #expect(shown.output == "var «U+3164» = \"cu«U+200D»rl\";«U+00A0»// 👨\u{200d}👩\n")
    #expect(shown.error == "note: the source text has characters that a terminal does not show as they are (U+00A0, U+200D, U+3164): each one is printed as a mark, like «U+00A0» (written to a file, the text is as it is stored)\n")

    let kept = runTool(["decompile", "-"], input: script)
    #expect(kept.output == source)
    #expect(kept.error == "note: the source text has characters that a terminal does not show as they are (U+00A0, U+200D, U+3164): the text is written as it is stored\n")

    // The note names five characters, and counts the others.
    let many = TestData.withTrailer(Array("\u{1b}\u{7}\u{a0}\u{ad}\u{3000}\u{3164}\u{e0041}\u{7}\n".utf8))
    #expect(runTool(["decompile", "-"], input: many).error == "note: the source text has characters that a terminal does not show as they are (U+0007, U+001B, U+00A0, U+00AD, U+3000 and 2 more): the text is written as it is stored\n")
}

/**
 Without colours, the source of an AppleScript is the same in a
 terminal and in a file. The tool writes a narrow no-break space
 (U+202F) itself in a date, as Apple's tools do, and a text of the
 file can have a no-break space: the source must compile to the same
 text. Nothing is a mark, and nothing is told.
 */
@Test func `the source of an AppleScript is not marked in a terminal`() throws {
    for name in TestData.compiledFixtures {
        let script = try TestData.bytes("compiled/\(name).scpt")
        let shown = runTool(["decompile", "--color", "never", "-"], input: script, terminal: true)
        let kept = runTool(["decompile", "-"], input: script)
        #expect(shown.output == kept.output && shown.error == kept.error, "\(name)")
        #expect(!shown.error.contains("does not show as they are"), "\(name)")
    }
}

/** A text without the control sequences that give it colours. */
func withoutColors(_ text: String) -> String {
    text.replacing(#/\u{1b}\[[0-9;]*m/#, with: "")
}

/**
 The source is in colours in a terminal, and where the user asks for
 them. In a file and for another program it is the text alone: what
 reads it is not a terminal.
 */
@Test func `the source is in colours in a terminal`() throws {
    let script = try TestData.bytes("demo.scpt")
    let plain = runTool(["decompile", "-"], input: script)
    #expect(!plain.output.contains("\u{1b}"))

    func isColored(_ args: [String], terminal: Bool, _ environment: [String: String] = [:]) -> Bool {
        let result = runTool(["decompile"] + args + ["-"], input: script, terminal: terminal, environment: environment)
        #expect(result.code == 0 && result.error == plain.error, "\(args)")
        // The colours change nothing else of the text.
        #expect(withoutColors(result.output) == plain.output, "\(args)")
        return result.output != plain.output
    }
    #expect(isColored([], terminal: true))
    #expect(!isColored([], terminal: false))
    #expect(isColored(["--color", "auto"], terminal: true))
    #expect(!isColored(["--color", "auto"], terminal: false))
    #expect(isColored(["--color", "always"], terminal: false))
    #expect(isColored(["--color=always"], terminal: true))
    #expect(!isColored(["--color", "never"], terminal: true))

    // Two variables of the environment stop the colours that nobody asked for.
    #expect(!isColored([], terminal: true, ["NO_COLOR": "1"]))
    #expect(isColored([], terminal: true, ["NO_COLOR": ""]))
    #expect(!isColored([], terminal: true, ["TERM": "dumb"]))
    #expect(isColored([], terminal: true, ["TERM": "xterm-256color"]))
    #expect(isColored(["--color", "always"], terminal: true, ["NO_COLOR": "1", "TERM": "dumb"]))

    let wrong = runTool(["decompile", "--color", "sometimes", "-"], input: script)
    #expect(wrong.code == 64 && wrong.output.isEmpty)
}

/**
 Each token is between a sequence that sets its colour and one that
 sets the terminal back. A word that is no token of a kind with a
 colour is written alone.
 */
@Test func `each kind of token has its colour`() throws {
    let colored = try runTool(["decompile", "--color", "always", "-"], input: TestData.bytes("demo.scpt")).output
    let (esc, reset) = ("\u{1b}[", "\u{1b}[0m")
    for want in [
        "\(esc)1mproperty\(reset) current_prefix : \(esc)32m\"LOG: \"\(reset)\n",
        "\(esc)1mto\(reset) \(esc)35mname\(reset) \(esc)1mof\(reset) \(esc)1mevery\(reset) \(esc)95mprocess\(reset)\n",
        "\(esc)1mon\(reset) \(esc)34mrun\(reset)\n",
        "    \(esc)1mset\(reset) cmdResult \(esc)1mto\(reset) \(esc)34mdo shell script\(reset) cmd\n",
        "\(esc)95mPOSIX file\(reset) \(esc)32m\"/path/to/Logger.scpt\"\(reset) \(esc)1mof\(reset) \(esc)1mme\(reset)\n",
        "other_script\(esc)1m's\(reset) \(esc)1;34mlogMessage\(reset)(\(esc)32m\"Hello\"\(reset))\n",
        "    \(esc)1mmy\(reset) \(esc)1;34mlogMessage\(reset)(current_prefix)\n",
        "        \(esc)36m1\(reset) + \(esc)36m2\(reset)\n",
    ] {
        #expect(colored.contains(want), "\(want.debugDescription)")
    }
}

/**
 A pager that shows colours (`less -R`) starts each line without one:
 a token of several lines is closed at the end of each line, and
 opened again on the next one. So every line can be read alone.
 */
@Test func `no colour goes on after the end of a line`() throws {
    let source = "/* one\n\n   two */\nvar a = `x\r\ny`;\n"
    let colored = runTool(["decompile", "--color", "always", "-"], input: TestData.withTrailer(Array(source.utf8)))
    let (esc, reset) = ("\u{1b}[", "\u{1b}[0m")
    #expect(colored.output == "\(esc)2m/* one\(reset)\n\n\(esc)2m   two */\(reset)\n\(esc)1mvar\(reset) a = \(esc)32m`x\r\(reset)\n\(esc)32my`\(reset);\n")
    #expect(colored.error.isEmpty)

    for name in TestData.compiledFixtures {
        let output = try runTool(["decompile", "--color", "always", "-"], input: TestData.bytes("compiled/\(name).scpt")).output
        for line in output.split(separator: "\n") {
            let sequences = line.matches(of: #/\u{1b}\[[0-9;]*m/#).map { String($0.output) }
            #expect(sequences.count.isMultiple(of: 2), "\(name): \(line.debugDescription)")
            for (index, sequence) in sequences.enumerated() {
                #expect((sequence == reset) == !index.isMultiple(of: 2), "\(name): \(line.debugDescription)")
            }
        }
    }
}

/**
 In colours, a hidden character is drawn as its mark, in reverse
 video, in the source of an AppleScript too. The text that is printed
 is then not the source, and this is told with the option that prints
 the source itself.
 */
@Test func `a hidden character of an AppleScript is a mark in colours`() throws {
    let script = try TestData.bytes("compiled/hidden_characters.scpt")
    let source = try TestData.text("compiled/hidden_characters.expected.applescript")
    #expect(source.contains("\"prix\u{a0}: 10\u{202f}€\"") && source.contains("\"👨\u{200d}👩 cu\u{200d}rl\""))

    let plain = runTool(["decompile", "-"], input: script, terminal: true, environment: ["NO_COLOR": "1"])
    #expect(plain.output == source && plain.error.isEmpty)

    let (esc, reset) = ("\u{1b}[", "\u{1b}[0m")
    let note = "note: the source text has characters that a terminal does not show as they are (U+00A0, U+200D, U+202F): each one is printed as a mark, like «U+00A0» (--color never prints the characters themselves)\n"
    for terminal in [true, false] {
        let colored = runTool(["decompile", "--color", terminal ? "auto" : "always", "-"], input: script, terminal: terminal)
        #expect(colored.error == note)
        #expect(colored.output.contains("\(esc)32m\"prix\(reset)\(esc)7m«U+00A0»\(reset)\(esc)32m: 10\(reset)\(esc)7m«U+202F»\(reset)\(esc)32m€\"\(reset)\n"))
        // A joiner inside an emoji is part of the emoji.
        #expect(colored.output.contains("\(esc)32m\"👨\u{200d}👩 cu\(reset)\(esc)7m«U+200D»\(reset)\(esc)32mrl\"\(reset)\n"))
        #expect(withoutColors(colored.output) == HiddenCharacter.marked(source))
    }

    // The space that the tool writes in a date is not one: nothing is told.
    let date = try runTool(["decompile", "--color", "always", "-"], input: TestData.bytes("compiled/date_record_labels.scpt"))
    #expect(date.output.contains("\u{202f}") && !date.output.contains("«U+202F»") && date.error.isEmpty)
}

/**
 In colours, the source of a JXA script has a mark for each hidden
 character, in a terminal and in a file: no character of the file is
 written between two control sequences, so the only escapes of the
 output are those of the tool.
 */
@Test func `the source of a JXA script in colours`() {
    let source = "var cu\u{200d}rl = \"a\u{a0}b\"; // x\u{1b}[2K\u{2028}run(1)\n"
    let script = TestData.withTrailer(Array(source.utf8))
    let (esc, reset) = ("\u{1b}[", "\u{1b}[0m")
    let want = "\(esc)1mvar\(reset) cu\(esc)7m«U+200D»\(reset)rl = \(esc)32m\"a\(reset)\(esc)7m«U+00A0»\(reset)\(esc)32mb\"\(reset); "
        + "\(esc)2m// x\(reset)\(esc)7m«U+001B»\(reset)\(esc)2m[2K\(reset)\(esc)7m«U+2028»\(reset)\(esc)1;34mrun\(reset)(\(esc)36m1\(reset))\n"
    let told = "note: the source text has characters that a terminal does not show as they are (U+001B, U+00A0, U+200D, U+2028): each one is printed as a mark, like «U+001B»"

    let shown = runTool(["decompile", "-"], input: script, terminal: true)
    #expect(shown.output == want)
    #expect(shown.error == "\(told) (written to a file, the text is as it is stored)\n")

    let asked = runTool(["decompile", "--color", "always", "-"], input: script)
    #expect(asked.output == want)
    #expect(asked.error == "\(told) (--color never writes the text as it is stored)\n")

    #expect(withoutColors(want) == HiddenCharacter.marked(source))
    #expect(runTool(["decompile", "-"], input: script).output == source)
}

/**
 The listing is in colours where the source is: in a terminal, and
 where the user asks for them. The colours change nothing else of the
 text, and JSON, which is for a program, never has them.
 */
@Test func `the listing is in colours in a terminal`() throws {
    let script = try TestData.bytes("demo.scpt")
    let plain = runTool(["disassemble", "-"], input: script)
    #expect(plain.code == 0 && !plain.output.contains("\u{1b}"))

    func isColored(_ args: [String], terminal: Bool, _ environment: [String: String] = [:]) -> Bool {
        let result = runTool(["disassemble"] + args + ["-"], input: script, terminal: terminal, environment: environment)
        #expect(result.code == 0 && result.error == plain.error, "\(args)")
        #expect(withoutColors(result.output) == plain.output, "\(args)")
        return result.output != plain.output
    }
    #expect(isColored([], terminal: true))
    #expect(!isColored([], terminal: false))
    #expect(isColored(["--color", "always"], terminal: false))
    #expect(!isColored(["--color", "never"], terminal: true))
    #expect(!isColored([], terminal: true, ["NO_COLOR": "1"]))
    #expect(!isColored([], terminal: true, ["TERM": "dumb"]))

    let json = runTool(["disassemble", "--json", "-"], input: script)
    for terminal in [true, false] {
        let asked = runTool(["disassemble", "--json", "--color", "always", "-"], input: script, terminal: terminal)
        #expect(asked.output == json.output && !asked.output.contains("\u{1b}"))
    }

    let wrong = runTool(["disassemble", "--color", "sometimes", "-"], input: script)
    #expect(wrong.code == 64 && wrong.output.isEmpty)
}

/**
 Each part of a line of the listing is between a sequence that sets its
 colour and one that sets the terminal back, and no colour goes on
 after the end of a line.
 */
@Test func `each part of the listing has its colour`() throws {
    let colored = try runTool(["disassemble", "--color", "always", "-"], input: TestData.bytes("compiled/global_references.scpt")).output
    let (esc, reset) = ("\u{1b}[", "\u{1b}[0m")
    for want in [
        "function[3] \(esc)1;34m\"globalProbe\"\(reset) arguments=[]\n",
        "  \(esc)2m00000\(reset)  \(esc)2me0\(reset)           \(esc)1mPushLiteral\(reset)             literal-index=\(esc)36m0\(reset)     ; \(esc)32m\"changed\"\(reset)\n",
        "  \(esc)2m00006\(reset)  \(esc)2m0c0002\(reset)       \(esc)1mMessageSend\(reset)             literal-index=\(esc)36m2\(reset)     ; event(\"syso\",\"dlog\",\"askr\",0x00000000,\"TEXT\",0x00000000) \(esc)34mdisplay dialog\(reset)\n",
        "  \(esc)2m0000c\(reset)  \(esc)2m0f\(reset)           \(esc)1mReturn\(reset)                  \n",
    ] {
        #expect(colored.contains(want), "\(want.debugDescription)")
    }

    // What the tool tells of code that no compiler wrote has the colour of a note.
    let changed = try runTool(["disassemble", "--color", "always", "-"], input: changedScript(at: 6, jumpIntoTestIf))
    #expect(changed.output.contains("  \(esc)33m; not the code of a compiler: a run may not follow the order of the listing\(reset)\n"))
    #expect(changed.output.contains("  \(esc)33m; reached inside the instructions above:\(reset)\n"))
    #expect(changed.output.contains("\(esc)33mnever reached\(reset)\n"))

    for name in TestData.compiledFixtures {
        let output = try runTool(["disassemble", "--color", "always", "-"], input: TestData.bytes("compiled/\(name).scpt")).output
        for line in output.split(separator: "\n") {
            let sequences = line.matches(of: #/\u{1b}\[[0-9;]*m/#).map { String($0.output) }
            #expect(sequences.count.isMultiple(of: 2), "\(name): \(line.debugDescription)")
            for (index, sequence) in sequences.enumerated() {
                #expect((sequence == reset) == !index.isMultiple(of: 2), "\(name): \(line.debugDescription)")
            }
        }
    }
}

/**
 An annotation in quotes can hold a character that draws nothing: the
 listing writes it as it is. In colours it is drawn as its mark, in
 reverse video, as in the source. This listing is made by hand, so the
 text around the mark has no kind and no colour.
 */
@Test func `a hidden character of the listing is a mark in colours`() {
    let listing = Disassembly(version: "1.10", functions: [
        DisassemblyFunction(offset: 2, name: "\"run\"", arguments: "nil", instructions: [
            DisassemblyInstruction(offset: 0, opcode: 0xe0, mnemonic: "PushLiteral", rawHex: "e0", annotations: ["\"a\u{2800}b\""]),
        ]),
    ])
    #expect(listing.text().contains("  ; \"a\u{2800}b\"\n"))
    let colored = TerminalColors.text(of: listing.readTokens)
    let (esc, reset) = ("\u{1b}[", "\u{1b}[0m")
    #expect(colored.contains("  ; \"a\(esc)7m«U+2800»\(reset)b\"\n"))
    #expect(!colored.contains("\u{2800}"))
}
