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
 `hello.scpt.bin` is a run-only script that AppleScript 1.0 compiled on
 System 7.1, in a MacBinary file. `osadecompile` reads no MacBinary
 file. It refuses the script alone too (`errAECorruptData`): this
 version wrote the name of the run handler and the parent of the script
 in a form that the system no longer reads.
 */
@Test func `the commands read a script of AppleScript 1.0 from a MacBinary file`() throws {
    let work = try Workspace()
    let path = try work.write(TestData.bytes("forks/hello.scpt.bin"), to: "hello.scpt.bin")
    let note = "note: the file is a MacBinary file: the only compiled script that the file holds is read: scpt:128\n"
    let source = runTool(["decompile", "--strict", path])
    #expect(source.code == 0)
    #expect(source.output == "display dialog \"Hello, World!\"\n")
    #expect(source.error == note)

    let listing = runTool(["disassemble", path])
    #expect(listing.code == 0)
    #expect(listing.error == note)
    #expect(listing.output == """
    FAS 1.00

    function[2] special(0x3a) arguments=nil
      00000  e0           PushLiteral             literal-index=0     ; "Hello, World!"
      00001  6a           Push0                   
      00002  0c0001       MessageSend             literal-index=1     ; event("syso","dlog","askr",0x00000000,"****",0x00000000) display dialog
      00005  0f           Return                  

    """)

    let tree = runTool(["tree", path])
    #expect(tree.code == 0)
    #expect(tree.output.contains("\n00000024    9    [3] parent: nil #-3: special value 123 (no value)\n"))
    #expect(tree.output.contains("\n00000049    4          Special value: 58 (run handler)\n"))
    #expect(tree.output.contains("Note: the system refuses this file: it no longer reads a special value of AppleScript 1.0\n"))
    #expect(!tree.output.contains("Error"))

    let list = runTool(["list", path])
    #expect(list.output == "* AppleScript       212  scpt:128\n")
    // The script alone is the same script.
    let alone = try runTool(["decompile", work.write(TestData.bytes("forks/hello-1.0.scpt"), to: "hello.scpt")])
    #expect(alone.output == source.output)
    #expect(alone.error.isEmpty)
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
    let folder = runTool(["list", "--sort", work.path("Demo.app")])
    #expect(folder.code == 0)
    #expect(folder.error.isEmpty)
    #expect(folder.output == """
    * AppleScript     12722  Contents/Resources/Scripts/main.scpt
      JavaScript        128  Contents/Resources/Scripts/helper.scpt
      AppleScript       798  Contents/Resources/applet.rsrc/scpt:128

    """)
    // With no `--sort`, the lines come as the scripts are found: the main script first, then the others in any order.
    let found = runTool(["list", work.path("Demo.app")])
    #expect(found.code == 0)
    #expect(found.output.hasPrefix("* AppleScript     12722  Contents/Resources/Scripts/main.scpt\n"))
    #expect(found.output.split(separator: "\n").sorted() == folder.output.split(separator: "\n").sorted())

    // One script with no main one: it is the script that is read.
    #expect(runTool(["list", work.path("Demo.app/Contents/Resources/applet.rsrc")]).output == "* AppleScript       798  scpt:128\n")
    #expect(runTool(["list", TestData.url("demo.scpt").path]).output == "* AppleScript     12722  .\n")
    #expect(runTool(["list", "-"], input: demo).output == "* AppleScript     12722  .\n")
    // Several scripts with no main one: no star.
    try work.write([0xcf, 0xcf] + demo + [0, 0] + demo, to: "two")
    #expect(runTool(["list", work.path("two")]).output == "  AppleScript     12722  0x2\n  AppleScript     12722  0x31b6\n")
    // A file that starts as a script is that script: what follows its first trailer is not searched.
    try work.write(demo + [0, 0] + demo, to: "one")
    #expect(runTool(["list", work.path("one")]).output == "* AppleScript     25446  .\n")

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
    #expect(runTool(["list", "--help"]).output.contains("-S, --sort/--no-sort"))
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

// MARK: - Every script

/** The names of the scripts of `writeBundle`, in the order of `list`: the main script, then the others by name. */
private let bundleNames = [
    "Contents/Resources/Scripts/main.scpt",
    "Contents/Resources/Script Libraries/Hello.scpt",
    "Contents/Resources/Script Libraries/Tools.rsrc/scpt:128",
]

/** What `decompile` prints for the script of `forks/hello.rsrc`. */
private let greetSource = "on greet(who)\n    return \"Hello, \" & who\nend greet\n\ngreet(\"world\")\n"

/**
 Writes a script bundle with three scripts: a main script that has
 comments, a library in JavaScript, and a library that is a resource
 of a resource file. Returns the path of the bundle.
 */
private func writeBundle(in work: Workspace) throws -> String {
    try work.write(TestData.bytes("comments/forms.scpt"), to: "Demo.scptd/Contents/Resources/Scripts/main.scpt")
    try work.write(TestData.bytes("jxa/hello.scpt"), to: "Demo.scptd/Contents/Resources/Script Libraries/Hello.scpt")
    try work.write(TestData.bytes("forks/hello.rsrc"), to: "Demo.scptd/Contents/Resources/Script Libraries/Tools.rsrc")
    return work.path("Demo.scptd")
}

/** Reads a JSON document that is an object. */
private func object(_ text: String) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

/**
 `--all` reads every script that `list` prints, in the same order. A
 line with the name of a script comes before its source, and what is
 told of a script starts with its name.
 */
@Test func `decompile --all prints every script of a folder`() throws {
    let work = try Workspace()
    let bundle = try writeBundle(in: work)
    let main = runTool(["decompile", TestData.url("comments/forms.scpt").path])
    #expect(main.error.hasPrefix("note: 2 comments are printed as the file keeps them"))

    let all = runTool(["decompile", "--all", bundle])
    #expect(all.code == 0)
    #expect(try all.output == "==> \(bundleNames[0]) <==\n" + main.output
        + "\n==> \(bundleNames[1]) <==\n" + TestData.text("jxa/hello.js")
        + "\n==> \(bundleNames[2]) <==\n" + greetSource)
    #expect(all.error == "\(bundleNames[0]): \(main.error)")
    let listed = runTool(["list", "--sort", bundle]).output.split(separator: "\n")
    #expect(listed.count == bundleNames.count)
    #expect(zip(listed, bundleNames).allSatisfy { $0.hasSuffix("  " + $1) })

    // The other options are for each script.
    let bare = runTool(["decompile", "--all", "--code-only", bundle])
    #expect(bare.code == 0)
    #expect(bare.error.isEmpty)
    #expect(bare.output.hasPrefix("==> \(bundleNames[0]) <==\n" + runTool(["decompile", "--code-only", TestData.url("comments/forms.scpt").path]).output))

    // A name chooses one script, and `--all` chooses none.
    for command in ["decompile", "disassemble", "tree"] {
        let both = runTool([command, "--all", "--script", ".", bundle])
        #expect(both.code == 64, "\(command)")
        #expect(both.output.isEmpty, "\(command)")
        #expect(both.error.contains("--all and --script cannot be used together"), "\(command)")
        #expect(runTool([command, "--help"]).output.contains("--all"), "\(command)")
    }
}

/**
 A script that cannot be processed does not stop the next one: its
 error is written with its name, and the status is 1. A JavaScript
 script has no bytecode to list.
 */
@Test func `disassemble --all prints every listing`() throws {
    let work = try Workspace()
    let bundle = try writeBundle(in: work)
    let main = runTool(["disassemble", TestData.url("comments/forms.scpt").path])
    let tools = runTool(["disassemble", "--script", "scpt:128", TestData.url("forks/hello.rsrc").path])
    #expect(main.error.isEmpty)

    let all = runTool(["disassemble", "--all", bundle])
    #expect(all.code == 1)
    #expect(all.output == "==> \(bundleNames[0]) <==\n" + main.output + "\n==> \(bundleNames[1]) <==\n" + "\n==> \(bundleNames[2]) <==\n" + tools.output)
    #expect(all.error == "\(bundleNames[1]): a JavaScript for Automation (JXA) script holds source text, not bytecode: use 'decompile' to print it\n")

    // JSON is one document. A script has its name, then the fields of the document of one script.
    let json = runTool(["disassemble", "--all", "--json", "--color", "always", bundle])
    #expect(json.code == 1)
    #expect(json.error == all.error)
    #expect(json.output.hasPrefix("{\n  \"schema_version\": 1,\n  \"scripts\": [\n    {\n      \"name\": \"\(bundleNames[0])\",\n      \"fas_version\": \"1.10\",\n      \"functions\": [\n"))
    #expect(!json.output.contains("\u{1b}"))
    let document = try object(json.output)
    #expect(document["schema_version"] as? Int == 1)
    let scripts = try #require(document["scripts"] as? [[String: Any]])
    #expect(scripts.map { $0["name"] as? String } == [bundleNames[0], bundleNames[2]])
    var first = scripts[0]
    first["name"] = nil
    first["schema_version"] = 1
    let one = try object(runTool(["disassemble", "--json", TestData.url("comments/forms.scpt").path]).output)
    #expect(NSDictionary(dictionary: first).isEqual(to: one))
}

/** Each tree counts its bytes from the start of its own script. */
@Test func `tree --all prints every tree`() throws {
    let work = try Workspace()
    let bundle = try writeBundle(in: work)
    let trees = [
        ["tree", TestData.url("comments/forms.scpt").path],
        ["tree", TestData.url("jxa/hello.scpt").path],
        ["tree", "--script", "scpt:128", TestData.url("forks/hello.rsrc").path],
    ]
    let all = runTool(["tree", "--all", bundle])
    #expect(all.code == 0, "\(all.error)")
    #expect(all.error.isEmpty)
    #expect(all.output == zip(bundleNames, trees).map { "==> \($0) <==\n" + runTool($1).output }.joined(separator: "\n"))

    let json = runTool(["tree", "--all", "--json", bundle])
    #expect(json.code == 0, "\(json.error)")
    #expect(json.output.hasPrefix("{\n  \"schema_version\": 1,\n  \"scripts\": [\n    {\n      \"name\": \"\(bundleNames[0])\",\n      \"tree\": [\n"))
    let document = try object(json.output)
    #expect(document["schema_version"] as? Int == 1)
    let scripts = try #require(document["scripts"] as? [[String: Any]])
    #expect(scripts.map { $0["name"] as? String } == bundleNames)
    for (script, tree) in zip(scripts, trees) {
        let one = try object(runTool(tree.prefix(1) + ["--json"] + tree.dropFirst()).output)
        #expect(Set(script.keys) == ["name", "tree"])
        #expect(try NSArray(array: #require(script["tree"] as? [Any])).isEqual(to: #require(one["tree"] as? [Any])))
    }
}

/**
 A file can hold several scripts too: in its resource fork, or inside
 its data. A file whose data is one script has one name: `.`.
 */
@Test func `--all reads every script of a file`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    let plain = runTool(["decompile", TestData.url("demo.scpt").path])
    #expect(plain.error.isEmpty)

    let one = runTool(["decompile", "--all", TestData.url("demo.scpt").path])
    #expect(one.code == 0)
    #expect(one.error.isEmpty)
    #expect(one.output == "==> . <==\n" + plain.output)
    #expect(runTool(["decompile", "--all", "-"], input: demo).output == one.output)

    try work.write(demo, to: "both.scpt")
    try work.writeFork(TestData.bytes("forks/hello.rsrc"), of: "both.scpt")
    let both = runTool(["decompile", "--all", work.path("both.scpt")])
    #expect(both.code == 0)
    #expect(both.error.isEmpty)
    #expect(both.output == one.output + "\n==> ..namedfork/rsrc/scpt:128 <==\n" + greetSource)

    // Without the option, a choice between these two is asked for.
    let program = [UInt8](repeating: 0xcf, count: 64) + demo + [0, 0, 0, 0]
    for two in try [runTool(["decompile", "--all", work.write(program + program, to: "two")]), runTool(["decompile", "--all", "-"], input: program + program)] {
        #expect(two.code == 0)
        #expect(two.error.isEmpty)
        #expect(two.output == "==> 0x40 <==\n" + plain.output + "\n==> 0x3236 <==\n" + plain.output)
    }
}

/**
 `--all` leaves out nothing of what the command reads without it: a
 main script that is not a compiled script, and a file that holds no
 script. The command says what is wrong with them.
 */
@Test func `--all reads what is not a script as the command does without it`() throws {
    let work = try Workspace()
    let plain = runTool(["decompile", TestData.url("demo.scpt").path])
    let main = "Contents/Resources/Scripts/main.scpt"
    try work.write(Array("text".utf8), to: "Text.scptd/\(main)")
    try work.write(TestData.bytes("demo.scpt"), to: "Text.scptd/Contents/Resources/Scripts/other.scpt")
    let text = runTool(["decompile", "--all", work.path("Text.scptd")])
    #expect(text.code == 1)
    #expect(text.output == "==> \(main) <==\n\n==> Contents/Resources/Scripts/other.scpt <==\n" + plain.output)
    #expect(text.error == "\(main): invalid FAS magic \"text\"\n")

    // The tree of a script that the template cannot read is printed with what was read, and its error has the name.
    let tree = runTool(["tree", "--all", work.path("Text.scptd")])
    #expect(tree.code == 1)
    #expect(tree.output.hasPrefix("==> \(main) <==\n00000000  4  Magic: text\n"))
    #expect(tree.output.hasSuffix("\n\n==> Contents/Resources/Scripts/other.scpt <==\n" + runTool(["tree", TestData.url("demo.scpt").path]).output))
    #expect(tree.error == "\(main): the magic is not Fasd, near offset 4\n")
    let json = try object(runTool(["tree", "--all", "--json", work.path("Text.scptd")]).output)
    #expect((json["scripts"] as? [[String: Any]])?.map { $0["name"] as? String } == [main, "Contents/Resources/Scripts/other.scpt"])

    let none = try runTool(["decompile", "--all", work.write(Array("hello".utf8), to: "text.scpt")])
    #expect(none.code == 1)
    #expect(none.output == "==> . <==\n")
    #expect(none.error == ".: " + runTool(["decompile", work.path("text.scpt")]).error)

    // A folder has no data of its own.
    try work.write(Array("text".utf8), to: "Empty/readme.txt")
    for arguments in [["decompile", "--all"], ["disassemble", "--all", "--json"], ["tree", "--all"]] {
        let empty = runTool(arguments + [work.path("Empty")])
        #expect(empty.code == 1, "\(arguments)")
        #expect(empty.output.isEmpty, "\(arguments)")
        #expect(empty.error == "\(work.path("Empty")) holds no compiled script\n", "\(arguments)")
    }
    let missing = runTool(["decompile", "--all", work.path("missing.scpt")])
    #expect(missing.code == 1)
    #expect(missing.output.isEmpty)
    #expect(missing.error == "open \(work.path("missing.scpt")): no such file or directory\n")
}

/**
 A name is on a line of its own, also after a source that does not
 end its line. A name comes from the file system: in a terminal, a
 character of it that changes what the terminal shows is a mark.
 */
@Test func `--all writes each name on its own line`() throws {
    let work = try Workspace()
    let one = try TestData.javaScript(propertyList: TestData.propertyList(["script": "1"]))
    try work.write(one, to: "Lines/a.scpt")
    try work.write(one, to: "Lines/b.scpt")
    let all = runTool(["decompile", "--all", work.path("Lines")])
    #expect(all.code == 0)
    #expect(all.output == "==> a.scpt <==\n1\n\n==> b.scpt <==\n1")

    // The line of a name has the colour of a comment.
    let colored = runTool(["decompile", "--all", "--color", "always", work.path("Lines")]).output
    #expect(colored.hasPrefix("\u{1b}[2m==> a.scpt <==\u{1b}[0m\n"))
    #expect(colored.contains("\n\n\u{1b}[2m==> b.scpt <==\u{1b}[0m\n"))
    #expect(runTool(["decompile", "--all", work.path("Lines")], terminal: true).output.hasPrefix("\u{1b}[2m==> a.scpt <=="))

    let name = "a\u{1b}[2Jb.scpt"
    try work.write(one, to: "Marks/\(name)")
    #expect(runTool(["decompile", "--all", work.path("Marks")]).output == "==> \(name) <==\n1")
    #expect(runTool(["decompile", "--all", "--color", "never", work.path("Marks")], terminal: true).output == "==> a«U+001B»[2Jb.scpt <==\n1")
    // What is told is read in a terminal: the name is never as it is there.
    let told = runTool(["disassemble", "--all", work.path("Marks")])
    #expect(told.code == 1)
    #expect(told.error.hasPrefix("a«U+001B»[2Jb.scpt: a JavaScript for Automation (JXA) script holds source text"))
}
