import Foundation
@testable import osatool
import Testing
import TestSupport

/**
 A script in a resource fork is read when the file is given, and a note
 says where the script comes from. `osadecompile` refuses such a file
 (`errOSADataFormatObsolete`).
 */
@Test func `the commands read a script from a resource fork`() throws {
    let work = try Workspace()
    let source = try runTool(["decompile", work.write(TestData.bytes("forks/hello.rsrc"), to: "hello.rsrc"), "--script", "scpt:128"])
    #expect(source.code == 0)
    #expect(source.error.isEmpty)
    #expect(source.output == "on greet(who)\n    return \"Hello, \" & who\nend greet\n\ngreet(\"world\")\n")

    try work.write([], to: "forked.scpt")
    try work.writeFork(TestData.bytes("forks/hello.rsrc"), of: "forked.scpt")
    let forked = runTool(["decompile", work.path("forked.scpt")])
    #expect(forked.code == 0)
    #expect(forked.output == source.output)
    #expect(forked.error == "note: the data of the file is not a compiled script: the only compiled script that the file holds is read: ..namedfork/rsrc/scpt:128\n")

    let listing = runTool(["disassemble", work.path("forked.scpt")])
    #expect(listing.code == 0)
    #expect(listing.output.hasPrefix("FAS 1.10\n"))
    #expect(listing.error == forked.error)

    for (file, what) in [("hello.rsrc", "a resource file"), ("hello.appledouble", "an AppleDouble file")] {
        let result = try runTool(["decompile", work.write(TestData.bytes("forks/\(file)"), to: file)])
        #expect(result.code == 0, "\(file)")
        #expect(result.output == source.output, "\(file)")
        #expect(result.error == "note: the file is \(what): the only compiled script that the file holds is read: scpt:128\n")
    }

    let javaScript = try runTool(["decompile", work.write(TestData.bytes("forks/hello-javascript.rsrc"), to: "js.rsrc")])
    #expect(try javaScript.output == TestData.text("jxa/hello.js"))
}

/**
 A file whose data is a script can have one more in its resource fork.
 The data is read, as the system does, and a note tells the other
 script: it is not passed over.
 */
@Test func `a script beside the one that is read is told`() throws {
    let work = try Workspace()
    try work.write(TestData.bytes("demo.scpt"), to: "both.scpt")
    try work.writeFork(TestData.bytes("forks/hello.rsrc"), of: "both.scpt")
    let plain = runTool(["decompile", TestData.url("demo.scpt").path])
    let both = runTool(["decompile", work.path("both.scpt")])
    #expect(both.code == 0)
    #expect(both.output == plain.output)
    #expect(both.error == "note: the file also holds 1 compiled script that is not read: ..namedfork/rsrc/scpt:128 (--script <name> reads it)\n" + plain.error)

    let other = runTool(["decompile", "--script", "..namedfork/rsrc/scpt:128", work.path("both.scpt")])
    #expect(other.code == 0)
    #expect(other.output.hasPrefix("on greet(who)\n"))
    #expect(other.error.isEmpty)
    // The main script has a name too.
    #expect(runTool(["decompile", "--script", ".", work.path("both.scpt")]).output == plain.output)

    let missing = runTool(["decompile", "--script", "scpt:128", work.path("both.scpt")])
    #expect(missing.code == 1)
    #expect(missing.output.isEmpty)
    #expect(missing.error == "\(work.path("both.scpt")) holds no compiled script named \"scpt:128\" ('osatool list' prints the names)\n")
}

/**
 A bundle can hold more scripts than its main one: libraries, and the
 scripts of an application made with Xcode, which has no main script.
 */
@Test func `the commands tell the other scripts of a folder, and ask for a choice`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    let plain = runTool(["decompile", TestData.url("demo.scpt").path])
    try work.write(demo, to: "Demo.scptd/Contents/Resources/Scripts/main.scpt")
    for name in ["a", "b", "c", "d", "e", "f"] {
        try work.write(TestData.bytes("jxa/hello.scpt"), to: "Demo.scptd/Contents/Resources/Script Libraries/\(name).scpt")
    }
    let bundle = runTool(["decompile", work.path("Demo.scptd")])
    #expect(bundle.code == 0)
    #expect(bundle.output == plain.output)
    let library = "Contents/Resources/Script Libraries"
    #expect(bundle.error == "note: the folder also holds 6 compiled scripts that are not read: "
        + "\(library)/a.scpt, \(library)/b.scpt, \(library)/c.scpt, \(library)/d.scpt, \(library)/e.scpt"
        + " and 1 more ('osatool list' prints every name) (--script <name> reads one of them)\n" + plain.error)
    #expect(try runTool(["decompile", work.path("Demo.scptd"), "--script", "\(library)/f.scpt"]).output == TestData.text("jxa/hello.js"))

    // No main script and one script: it is read. Xcode names the script of an application after its class.
    try work.write(demo, to: "One.app/Contents/Resources/Scripts/AppDelegate.scpt")
    let one = runTool(["decompile", work.path("One.app")])
    #expect(one.output == plain.output)
    #expect(one.error == "note: the folder has no main script (Contents/Resources/Scripts/main.scpt): "
        + "the only compiled script that the folder holds is read: Contents/Resources/Scripts/AppDelegate.scpt\n" + plain.error)

    // No main script and two scripts: nothing is read.
    try work.write(demo, to: "One.app/Contents/Resources/Scripts/Other.scpt")
    for command in ["decompile", "disassemble"] {
        let two = runTool([command, work.path("One.app")])
        #expect(two.code == 1)
        #expect(two.output.isEmpty)
        #expect(two.error == "\(work.path("One.app")): the folder has no main script (Contents/Resources/Scripts/main.scpt), and it holds 2 compiled scripts: "
            + "choose one with --script <name>: Contents/Resources/Scripts/AppDelegate.scpt, Contents/Resources/Scripts/Other.scpt\n")
    }

    // A main script that is not a script is still what is read: the error is about it, and the other script is told.
    try work.write(Array("text".utf8), to: "Text.scptd/Contents/Resources/Scripts/main.scpt")
    try work.write(demo, to: "Text.scptd/Contents/Resources/Scripts/other.scpt")
    let text = runTool(["decompile", work.path("Text.scptd")])
    #expect(text.code == 1)
    #expect(text.error == "note: the folder also holds 1 compiled script that is not read: Contents/Resources/Scripts/other.scpt (--script <name> reads one)\n"
        + "invalid FAS magic \"text\"\n")
}

/**
 A file that is not a script can hold one inside. Standard input is
 searched in the same way. A file with no script at all gets the error
 that it had before.
 */
@Test func `the commands read a script inside other data`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    let plain = runTool(["decompile", TestData.url("demo.scpt").path])
    let program = [UInt8](repeating: 0xcf, count: 64) + demo + [0, 0, 0, 0]
    let found = try runTool(["decompile", work.write(program, to: "program")])
    #expect(found.code == 0)
    #expect(found.output == plain.output)
    #expect(found.error == "note: the data of the file is not a compiled script: the only compiled script that the file holds is read: 0x40\n" + plain.error)

    let piped = runTool(["decompile", "-"], input: program)
    #expect(piped.output == plain.output)
    #expect(piped.error == "note: the input is not a compiled script: the only compiled script that the input holds is read: 0x40\n" + plain.error)

    let two = try runTool(["decompile", work.write(program + program, to: "two")])
    #expect(two.code == 1)
    #expect(two.error == "\(work.path("two")): the data of the file is not a compiled script, and it holds 2 compiled scripts: choose one with --script <name>: 0x40, 0x3236\n")
    #expect(runTool(["decompile", work.path("two"), "--script", "0x3236"]).output == plain.output)

    let text = try runTool(["decompile", work.write(Array("hello".utf8), to: "text.scpt")])
    #expect(text.code == 1)
    #expect(text.error == "invalid FAS magic \"hell\"\n")
    let none = try runTool(["decompile", work.write(resourceFile([("TEXT", 128, Array("no script".utf8))]), to: "none.rsrc")])
    #expect(none.code == 1)
    #expect(none.error == "\(work.path("none.rsrc")): the file is a resource file that holds no compiled script\n")
}

/**
 `list` prints one line for each script: its language, its size and its
 name. The star marks the script that is read when no name is given.
 */
@Test func `list names the scripts of a file or a folder`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    try work.write(demo, to: "Demo.app/Contents/Resources/Scripts/main.scpt")
    try work.write(TestData.bytes("jxa/hello.scpt"), to: "Demo.app/Contents/Resources/Scripts/helper.scpt")
    try work.write(TestData.bytes("forks/hello.rsrc"), to: "Demo.app/Contents/Resources/applet.rsrc")
    let folder = runTool(["list", work.path("Demo.app")])
    #expect(folder.code == 0)
    #expect(folder.error.isEmpty)
    #expect(folder.output == """
    * AppleScript  12722  Contents/Resources/Scripts/main.scpt
      JavaScript     128  Contents/Resources/Scripts/helper.scpt
      AppleScript    798  Contents/Resources/applet.rsrc/scpt:128

    """)

    // One script with no main one: it is the script that is read.
    #expect(runTool(["list", work.path("Demo.app/Contents/Resources/applet.rsrc")]).output == "* AppleScript  798  scpt:128\n")
    #expect(runTool(["list", TestData.url("demo.scpt").path]).output == "* AppleScript  12722  .\n")
    #expect(runTool(["list", "-"], input: demo).output == "* AppleScript  12722  .\n")
    // Several scripts with no main one: no star.
    try work.write([0xcf, 0xcf] + demo + [0, 0] + demo, to: "two")
    #expect(runTool(["list", work.path("two")]).output == "  AppleScript  12722  0x2\n  AppleScript  12722  0x31b6\n")
    // A file that starts as a script is that script: what follows its first trailer is not searched.
    try work.write(demo + [0, 0] + demo, to: "one")
    #expect(runTool(["list", work.path("one")]).output == "* AppleScript  25446  .\n")

    for (arguments, input, name) in [(["list", work.path("missing")], [UInt8](), ""), (["list", "-"], Array("text".utf8), "standard input")] {
        let none = runTool(arguments, input: input)
        #expect(none.code == 1)
        #expect(none.output.isEmpty)
        #expect(none.error == (name.isEmpty ? "open \(work.path("missing")): no such file or directory\n" : "\(name) holds no compiled script\n"))
    }
    try FileManager.default.createDirectory(atPath: work.path("Empty"), withIntermediateDirectories: true)
    #expect(runTool(["list", work.path("Empty")]).error == "\(work.path("Empty")) holds no compiled script\n")
}

/**
 The name of a file is text that anyone can write. In a terminal, a
 character that would change what is shown is printed as a mark. Written
 to a program, the name is kept: it is what `--script` takes.
 */
@Test func `a name with a character that hides text is marked in a terminal`() throws {
    let work = try Workspace()
    let name = "evil\u{1b}[2K.scpt"
    try work.write(TestData.bytes("demo.scpt"), to: "Folder/\(name)")
    try work.write(TestData.bytes("demo.scpt"), to: "Folder/plain.scpt")
    #expect(runTool(["list", work.path("Folder")]).output.contains("  \(name)\n"))
    let shown = runTool(["list", work.path("Folder")], terminal: true)
    #expect(!shown.output.contains("\u{1b}"))
    #expect(shown.output.contains("evil"))
    // A note goes to a terminal or to a log: the mark is always there.
    let note = runTool(["decompile", work.path("Folder")])
    #expect(note.code == 1)
    #expect(!note.error.contains("\u{1b}"))
    #expect(runTool(["decompile", work.path("Folder"), "--script", name]).code == 0)
}

/** The help of the tool tells the new command and the new option. */
@Test func `the help tells list and the option that chooses a script`() {
    #expect(runTool([]).output.contains("list"))
    for command in ["decompile", "disassemble"] {
        let help = runTool([command, "--help"])
        #expect(help.output.contains("--script <name>"), "\(command)")
    }
    #expect(runTool(["list", "--help"]).output.contains("Print the name of each compiled script that a file or a folder holds."))
}

/**
 Asks Apple's compiler for a script in a resource fork, and reads it
 back. `osacompile -r scpt:128` writes a file with no data, and
 `osadecompile` answers `errOSADataFormatObsolete` for it: the tool
 prints what Apple's own tool no longer shows.

 A file whose data is a script gets the same answer when its fork has
 the resource `scpt` 128. A resource with another number is not seen by
 `osadecompile`, which prints the data.
 */
@Test(.enabled(if: appleToolsEnabled))
func `the tool reads the resource fork that osacompile writes`() throws {
    let work = try Workspace()
    let source = TestData.url("forks/hello.applescript").path
    let expected = runTool(["decompile", "--code-only", "--script", "scpt:128", TestData.url("forks/hello.rsrc").path])
    #expect(expected.code == 0)
    for (name, options) in [("fork.scpt", ["-r", "scpt:128"]), ("run-only.scpt", ["-x", "-r", "scpt:128"]), ("other.scpt", ["-r", "abcd:300"])] {
        #expect(try run("/usr/bin/osacompile", options + ["-o", work.path(name), source]).status == 0, "\(name)")
        #expect(try Data(contentsOf: URL(fileURLWithPath: work.path(name))).isEmpty, "\(name)")
        let result = runTool(["decompile", "--code-only", work.path(name)])
        #expect(result.code == 0, "\(name): \(result.error)")
        #expect(result.output == expected.output, "\(name)")
        #expect(result.error.hasPrefix("note: the data of the file is not a compiled script: the only compiled script that the file holds is read: ..namedfork/rsrc/"), "\(name)")
    }
    #expect(try osadecompile(URL(fileURLWithPath: work.path("fork.scpt"))).error.contains("errOSADataFormatObsolete (-1758)"))
    // The data is empty: it is the text of an empty script, which is printed as one empty line.
    #expect(try osadecompile(URL(fileURLWithPath: work.path("other.scpt"))).output.allSatisfy { $0 == 0x0a })

    // The data is a script, and the fork has one more: Apple's tool refuses the file, and the tool prints both.
    try work.write(TestData.bytes("demo.scpt"), to: "both.scpt")
    try work.writeFork(TestData.bytes("forks/hello.rsrc"), of: "both.scpt")
    #expect(try osadecompile(URL(fileURLWithPath: work.path("both.scpt"))).error.contains("errOSADataFormatObsolete (-1758)"))
    #expect(runTool(["decompile", work.path("both.scpt")]).code == 0)
}
