import Foundation
@testable import OSAToolbox
import Testing
import TestSupport

/**
 A folder for the files of one test. It is on the volume of temporary
 files of the Mac, which keeps resource forks.
 */
final class Workspace {
    let root: URL

    init() throws {
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-container-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: self.root)
    }

    func path(_ name: String) -> String {
        self.root.appendingPathComponent(name).path
    }

    /** Writes a file, with the folders above it. */
    @discardableResult
    func write(_ bytes: [UInt8], to name: String) throws -> String {
        let url = self.root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
        return url.path
    }

    /** Writes the resource fork of a file that is there. */
    func writeFork(_ bytes: [UInt8], of name: String) throws {
        try Data(bytes).write(to: URL(fileURLWithPath: self.path(name) + "/..namedfork/rsrc"))
    }
}

/** The name, the language, the size and the mark of each script, as one line. */
private func lines(_ container: ScriptContainer) -> [String] {
    container.scripts.map { "\($0.isMain ? "*" : " ") \($0.language.rawValue) \($0.size) \($0.name)" }
}

/** A compiled script is one script: the file itself, which is the main one. */
@Test func `a compiled script is a container of one script`() throws {
    let work = try Workspace()
    for (fixture, language) in [("demo.scpt", "AppleScript"), ("jxa/hello.scpt", "JavaScript")] {
        let bytes = try TestData.bytes(fixture)
        let container = try ScriptContainer(at: work.write(bytes, to: "one.scpt"))
        #expect(container.kind == .file)
        #expect(lines(container) == ["* \(language) \(bytes.count) ."])
        #expect(try container.defaultScript?.bytes() == bytes)
        #expect(container.data == bytes)
        #expect(!container.isCut)
    }
}

/**
 A file that holds no script has no script, and its data is kept: the
 command then says what is wrong with the bytes.
 */
@Test func `a file with no script keeps its data`() throws {
    let work = try Workspace()
    let text = Array("on run\nend run\n".utf8)
    let container = try ScriptContainer(at: work.write(text, to: "source.scpt"))
    #expect(container.scripts.isEmpty)
    #expect(container.defaultScript == nil)
    #expect(container.form == .other)
    #expect(container.data == text)

    #expect(throws: (any Error).self) { try ScriptContainer(at: work.path("missing.scpt")) }
    do {
        _ = try ScriptContainer(at: work.path("missing.scpt"))
    } catch {
        #expect("\(error)" == "open \(work.path("missing.scpt")): no such file or directory")
    }
}

/**
 `osacompile -r scpt:128` writes an empty file whose resource fork
 holds the script. The script has the name of its place: the path of
 the fork from the file, then the type and the number of the resource.
 */
@Test func `a script in the resource fork of a file is found`() throws {
    let work = try Workspace()
    let fork = try TestData.bytes("forks/hello.rsrc")
    try work.write([], to: "forked.scpt")
    try work.writeFork(fork, of: "forked.scpt")
    let container = try ScriptContainer(at: work.path("forked.scpt"))
    #expect(lines(container) == ["  AppleScript 798 ..namedfork/rsrc/scpt:128"])
    // It is not the main script, and it is the only one: it is read.
    #expect(container.defaultScript?.name == "..namedfork/rsrc/scpt:128")
    #expect(try container.defaultScript?.bytes() == Array(fork[260 ..< 260 + 798]))

    // The data of the file is a script too: it is the main one, and the fork has one more.
    let demo = try TestData.bytes("demo.scpt")
    try work.write(demo, to: "both.scpt")
    try work.writeFork(fork, of: "both.scpt")
    let both = try ScriptContainer(at: work.path("both.scpt"))
    #expect(lines(both) == ["* AppleScript \(demo.count) .", "  AppleScript 798 ..namedfork/rsrc/scpt:128"])
    #expect(both.defaultScript?.name == ".")
}

/**
 The bytes of a resource fork are also found as the data of a file: a
 resource file, or the AppleDouble file of an archive. The resources
 that are scripts are found by their bytes, whatever their type is.
 */
@Test func `scripts are found in a resource file and in an AppleDouble file`() throws {
    let work = try Workspace()
    let resources = try ScriptContainer(at: work.write(TestData.bytes("forks/hello.rsrc"), to: "hello.rsrc"))
    #expect(resources.form == .resourceFile)
    #expect(lines(resources) == ["  AppleScript 798 scpt:128"])

    let javaScript = try ScriptContainer(at: work.write(TestData.bytes("forks/hello-javascript.rsrc"), to: "js.rsrc"))
    #expect(lines(javaScript) == ["  JavaScript 128 scpt:128"])

    let double = try ScriptContainer(at: work.write(TestData.bytes("forks/hello.appledouble"), to: "._hello.scpt"))
    #expect(double.form == .appleDouble)
    #expect(lines(double) == ["  AppleScript 798 scpt:128"])
    #expect(try double.defaultScript?.bytes() == resources.defaultScript?.bytes())

    // Several resources: the scripts among them, by name. A choice is needed.
    let demo = try TestData.bytes("demo.scpt")
    let hello = try TestData.bytes("jxa/hello.scpt")
    let several = try ScriptContainer(at: work.write(resourceFile([
        ("scpt", 129, demo), ("scpt", 128, hello), ("TEXT", 128, Array("not a script, and long enough to be one".utf8)), ("abcd", -1, demo),
    ]), to: "several.rsrc"))
    #expect(lines(several) == ["  AppleScript \(demo.count) abcd:-1", "  JavaScript \(hello.count) scpt:128", "  AppleScript \(demo.count) scpt:129"])
    #expect(several.defaultScript == nil)

    // A resource file with no script is still known as one.
    let none = try ScriptContainer(at: work.write(resourceFile([("TEXT", 128, Array("no script".utf8))]), to: "none.rsrc"))
    #expect(none.form == .resourceFile)
    #expect(none.scripts.isEmpty)
}

/**
 A caller that lists the files of a folder looks at each file alone,
 and reads little of it. It finds what `init(at:)` finds, under the
 same names, but a script inside other data.
 */
@Test func `one file is examined as init(at:) reads it, without its data`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    let fork = try TestData.bytes("forks/hello.rsrc")
    try work.write(demo, to: "one.scpt")
    try work.write([], to: "forked.scpt")
    try work.writeFork(fork, of: "forked.scpt")
    try work.write(demo, to: "both.scpt")
    try work.writeFork(fork, of: "both.scpt")
    try work.write(fork, to: "hello.rsrc")
    try work.write(TestData.bytes("forks/hello.appledouble"), to: "._hello.scpt")
    try work.write(TestData.bytes("forks/hello.scpt.bin"), to: "hello.scpt.bin")
    for name in ["one.scpt", "forked.scpt", "both.scpt", "hello.rsrc", "._hello.scpt", "hello.scpt.bin"] {
        let examined = ScriptContainer(examining: work.path(name))
        let read = try ScriptContainer(at: work.path(name))
        #expect(lines(examined) == lines(read), "\(name)")
        #expect(examined.defaultScript?.name == read.defaultScript?.name, "\(name)")
        #expect(try examined.defaultScript?.bytes() == read.defaultScript?.bytes(), "\(name)")
        #expect(examined.data == nil)
        #expect(examined.unreadFiles == 0)
    }

    // A text, a script inside other data, a folder, a link and a file that is not there hold no script.
    try work.write(Array("display dialog \"Hello\"\n".utf8), to: "text.applescript")
    try work.write(Array(repeating: 0x2a, count: 64) + demo + Array(repeating: 0x2a, count: 64), to: "inside.bin")
    try FileManager.default.createSymbolicLink(atPath: work.path("link.scpt"), withDestinationPath: work.path("one.scpt"))
    for name in ["text.applescript", "inside.bin", "", "link.scpt", "missing.scpt"] {
        #expect(ScriptContainer(examining: work.path(name)).scripts.isEmpty, "\(name)")
    }
    #expect(try !ScriptContainer(at: work.path("inside.bin")).scripts.isEmpty)
}

/**
 A MacBinary file holds the two forks of a file of the classic Mac OS.
 `hello.scpt.bin` holds a script of AppleScript 1.0 in a resource, and
 `hello-1.0.scpt` is that script alone.
 */
@Test func `scripts are found in a MacBinary file`() throws {
    let work = try Workspace()
    let bytes = try TestData.bytes("forks/hello.scpt.bin")
    let script = try TestData.bytes("forks/hello-1.0.scpt")
    let binary = try ScriptContainer(at: work.write(bytes, to: "hello.scpt.bin"))
    #expect(binary.form == .macBinary)
    #expect(lines(binary) == ["  AppleScript 212 scpt:128"])
    #expect(try binary.defaultScript?.bytes() == script)
    #expect(ScriptContainer(data: bytes).form == .macBinary)

    // In a folder, the script is read from its file when it is asked for.
    try work.write(bytes, to: "Old/hello.scpt.bin")
    let folder = try ScriptContainer(at: work.path("Old"))
    #expect(lines(folder) == ["  AppleScript 212 hello.scpt.bin/scpt:128"])
    #expect(try folder.defaultScript?.bytes() == script)

    // A script in the data fork is the one that the system reads from the file.
    let demo = try TestData.bytes("demo.scpt")
    var header = [UInt8](repeating: 0, count: 128)
    header[1] = 4
    header.replaceSubrange(2 ..< 6, with: Array("Demo".utf8))
    header.replaceSubrange(85 ..< 87, with: [UInt8(demo.count >> 8), UInt8(demo.count & 0xff)])
    let padded = header + demo + [UInt8](repeating: 0, count: (128 - demo.count % 128) % 128)
    let data = try ScriptContainer(at: work.write(padded, to: "Demo.bin"))
    #expect(data.form == .macBinary)
    #expect(lines(data) == ["* AppleScript \(demo.count) data"])
    #expect(try data.defaultScript?.bytes() == demo)
}

/**
 A map can give one type and one number to two resources, and it can
 name one resource twice. Each script has a name of its own, so that
 `--script` can read each of them, and a script is given once.
 */
@Test func `two resources with one type and one number have two names`() throws {
    let demo = try TestData.bytes("demo.scpt")
    let hello = try TestData.bytes("jxa/hello.scpt")
    var bytes = resourceFile([("scpt", 128, demo), ("scpt", 128, hello), ("scpt", 128, demo), ("TEXT", 7, [1, 2, 3])])
    let container = ScriptContainer(data: bytes)
    #expect(lines(container) == ["  AppleScript \(demo.count) scpt:128", "  JavaScript \(hello.count) scpt:128:2", "  AppleScript \(demo.count) scpt:128:3"])
    #expect(try container.scripts.map { try $0.bytes() } == [demo, hello, demo])

    // The last type now has the type and the reference of the first one: the map names this resource twice.
    // The map is 28 bytes, then 2 bytes and 8 bytes for each type, then 12 bytes for each reference.
    let lastType = bytes.count - 4 * 12 - 8
    bytes.replaceSubrange(lastType ..< lastType + 8, with: Array("scpt".utf8) + [0, 0, 0, 2 + 4 * 8])
    #expect(lines(ScriptContainer(data: bytes)) == lines(container))
}

/**
 A file that is not a script can hold one inside its data. The name of
 such a script is where it starts. This search is made only when
 nothing else gave a script.
 */
@Test func `a script inside the data of a file is found`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    let hello = try TestData.bytes("jxa/hello.scpt")
    let program = [UInt8](repeating: 0xcf, count: 0x1f40) + demo + [UInt8](repeating: 0, count: 6) + hello
    let container = try ScriptContainer(at: work.write(program, to: "program"))
    #expect(lines(container) == ["  AppleScript \(demo.count) 0x1f40", "  JavaScript \(hello.count) 0x\(String(0x1f40 + demo.count + 6, radix: 16))"])
    #expect(try container.scripts.first?.bytes() == demo)
    // The last bytes of this file are the trailer of a JavaScript script, which makes any text a
    // script for the system. The file is not text: it is searched.
    #expect(container.form == .other)

    // The same for bytes with no file, like standard input.
    let input = ScriptContainer(data: program)
    #expect(input.kind == .data)
    #expect(lines(input) == lines(container))
    #expect(ScriptContainer(data: demo).defaultScript?.name == ".")
    #expect(ScriptContainer(data: []).scripts.isEmpty)

    // A script that carries a script is one script: the search is not made inside it.
    let loader = try ScriptContainer(at: work.write(TestData.bytes("seccon.scpt"), to: "loader.scpt"))
    #expect(loader.scripts.map(\.name) == ["."])
}

/**
 Every file under a folder is looked at. The main script of a bundle
 comes first. A script is known by its bytes: a text file named
 `.scpt` is not one, and a script with another name is one.
 */
@Test func `every script of a folder is found`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    let hello = try TestData.bytes("jxa/hello.scpt")
    let fork = try TestData.bytes("forks/hello.rsrc")
    try work.write(demo, to: "Demo.app/Contents/Resources/Scripts/main.scpt")
    try work.write(hello, to: "Demo.app/Contents/Resources/Scripts/helper.scpt")
    try work.write(demo, to: "Demo.app/Contents/Resources/Script Libraries/Lib.scptd/Contents/Resources/Scripts/main.scpt")
    try work.write(demo, to: "Demo.app/Contents/Resources/Script Libraries/Tools.scpt")
    try work.write(Array("on run\nend run\n -- text, long enough".utf8), to: "Demo.app/Contents/Resources/Scripts/text.scpt")
    try work.write(demo, to: "Demo.app/Contents/Resources/no extension")
    try work.write(fork, to: "Demo.app/Contents/Resources/applet.rsrc")
    try work.write(TestData.bytes("forks/hello.appledouble"), to: "Demo.app/__MACOSX/._old.scpt")
    try work.write(Array("#!/bin/sh\n".utf8), to: "Demo.app/Contents/MacOS/applet")
    try work.writeFork(fork, of: "Demo.app/Contents/MacOS/applet")
    // A link is not followed: the script that it names is found once, at its own place.
    try FileManager.default.createSymbolicLink(atPath: work.path("Demo.app/Contents/link.scpt"), withDestinationPath: "Resources/Scripts/main.scpt")
    try FileManager.default.createSymbolicLink(atPath: work.path("Demo.app/Contents/Loop"), withDestinationPath: ".")

    let expected = [
        "* AppleScript \(demo.count) Contents/Resources/Scripts/main.scpt",
        "  AppleScript 798 Contents/MacOS/applet/..namedfork/rsrc/scpt:128",
        "  AppleScript \(demo.count) Contents/Resources/Script Libraries/Lib.scptd/Contents/Resources/Scripts/main.scpt",
        "  AppleScript \(demo.count) Contents/Resources/Script Libraries/Tools.scpt",
        "  JavaScript \(hello.count) Contents/Resources/Scripts/helper.scpt",
        "  AppleScript 798 Contents/Resources/applet.rsrc/scpt:128",
        "  AppleScript \(demo.count) Contents/Resources/no extension",
        "  AppleScript 798 __MACOSX/._old.scpt/scpt:128",
    ]
    // The folder can be given as a link: only a link under it is not followed.
    try FileManager.default.createSymbolicLink(atPath: work.path("Link.app"), withDestinationPath: "Demo.app")
    for folder in ["Demo.app", "Demo.app/", "Demo.app//", "Link.app", "Link.app/"] {
        let container = try ScriptContainer(at: work.path(folder))
        #expect(container.kind == .folder)
        #expect(lines(container) == expected, "\(folder)")
        #expect(container.data == nil)
        #expect(container.mainFile == nil)
        #expect(!container.isCut)
        #expect(container.unreadFiles == 0)
        #expect(try container.defaultScript?.bytes() == demo)
        #expect(try container.scripts.first { $0.name.hasSuffix("helper.scpt") }?.bytes() == hello)
        // A resource is read from its file when it is asked for: a fork, a resource file, an AppleDouble file.
        for script in container.scripts where script.name.hasSuffix("scpt:128") {
            #expect(try script.bytes() == Array(fork[260 ..< 260 + 798]), "\(script.name)")
        }
    }
}

/**
 The name of a file is its path without the folder that was given,
 cut by bytes. A slash and a combining mark after it are one
 character: the name loses the slash, and keeps the mark.
 */
@Test func `a file whose name starts with a combining mark keeps its name`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    try work.write(demo, to: "Folder/\u{301}mark.scpt")
    try work.write(demo, to: "Folder/Inside/\u{301}mark.scpt")
    try work.write(demo, to: "Folder/plain.scpt")
    for folder in ["Folder", "Folder/"] {
        let container = try ScriptContainer(at: work.path(folder))
        #expect(container.scripts.map(\.name) == ["Inside/\u{301}mark.scpt", "plain.scpt", "\u{301}mark.scpt"], "\(folder)")
        #expect(container.unreadFiles == 0)
    }
}

/**
 A folder with no main script: one script is read with no choice,
 several need one. A main script that is not a script is still what a
 reader of the bundle is given, so that it is not passed over.
 */
@Test func `a folder with no main script needs a choice when it has several scripts`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    try work.write(demo, to: "One.app/Contents/Resources/Scripts/AppDelegate.scpt")
    let one = try ScriptContainer(at: work.path("One.app"))
    #expect(lines(one) == ["  AppleScript \(demo.count) Contents/Resources/Scripts/AppDelegate.scpt"])
    #expect(one.defaultScript?.name == "Contents/Resources/Scripts/AppDelegate.scpt")

    try work.write(demo, to: "Two/b.scpt")
    try work.write(demo, to: "Two/a.scpt")
    let two = try ScriptContainer(at: work.path("Two"))
    #expect(two.scripts.map(\.name) == ["a.scpt", "b.scpt"])
    #expect(two.defaultScript == nil)

    try work.write(Array("not a compiled script, but the main file of the bundle".utf8), to: "Text.scptd/Contents/Resources/Scripts/main.scpt")
    try work.write(demo, to: "Text.scptd/Contents/Resources/Scripts/other.scpt")
    let text = try ScriptContainer(at: work.path("Text.scptd"))
    #expect(text.mainFile == work.path("Text.scptd/Contents/Resources/Scripts/main.scpt"))
    #expect(text.scripts.map(\.name) == ["Contents/Resources/Scripts/other.scpt"])
    #expect(text.defaultScript == nil)

    try FileManager.default.createDirectory(atPath: work.path("Empty.scptd"), withIntermediateDirectories: true)
    #expect(try ScriptContainer(at: work.path("Empty.scptd")).scripts.isEmpty)
}

/**
 The search of a folder looks at every file. A caller that must answer
 in a short time can give a bound on the files, and the search says
 when it stopped there.
 */
@Test func `the search of a folder stops only at the bound that the caller gives`() throws {
    let work = try Workspace()
    let demo = try TestData.bytes("demo.scpt")
    for index in 0 ..< 6 {
        try work.write(demo, to: "Many/\(index).scpt")
    }
    let whole = try ScriptContainer(at: work.path("Many"))
    #expect(whole.scripts.count == 6)
    #expect(!whole.isCut)
    // The folder itself is the first entry.
    let all = try ScriptContainer(at: work.path("Many"), maximumFiles: 7)
    #expect(all.scripts.count == 6)
    #expect(!all.isCut)
    let some = try ScriptContainer(at: work.path("Many"), maximumFiles: 4)
    #expect(some.scripts.count == 3)
    #expect(some.isCut)
}

/**
 Makes a resource file with one resource of each type, number and
 data: see `ResourceFile` for the layout.
 */
func resourceFile(_ resources: [(type: String, id: Int, data: [UInt8])]) -> [UInt8] {
    func bigEndian(_ value: Int, _ width: Int) -> [UInt8] {
        (0 ..< width).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
    var data: [UInt8] = []
    var typeList = bigEndian(resources.count - 1, 2)
    var references: [UInt8] = []
    for (index, resource) in resources.enumerated() {
        // Each type has its own entry and one reference, also when two resources share a type.
        typeList += Array(resource.type.utf8) + bigEndian(0, 2) + bigEndian(2 + resources.count * 8 + index * 12, 2)
        references += bigEndian(resource.id, 2) + [0xff, 0xff, 0] + bigEndian(data.count, 3) + [0, 0, 0, 0]
        data += bigEndian(resource.data.count, 4) + resource.data
    }
    let lists = typeList + references
    let header = bigEndian(256, 4) + bigEndian(256 + data.count, 4) + bigEndian(data.count, 4) + bigEndian(28 + lists.count, 4)
    return header + [UInt8](repeating: 0, count: 240) + data + header + [UInt8](repeating: 0, count: 8) + bigEndian(28, 2) + bigEndian(28 + lists.count, 2) + lists
}
