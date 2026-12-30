import Foundation
@testable import OSAToolbox
import Testing
import TestSupport

/**
 `Tests/testdata/severed` holds files that hold more than one script,
 kept to try a reader of scripts on them. Each one is made from the
 other fixtures:

 ```
 two-forks.scpt.bin          a MacBinary file: demo.scpt as its data fork, forks/hello.rsrc as its resource fork
 two-resources.rsrc          a resource file: the script of forks/hello.rsrc, and the one of forks/hello-javascript.rsrc
 does-more.scpt              seccon.scpt, changed to do more than run the script that it carries
 loader-of-does-more.scpt    seccon.scpt, a loader, with does-more.scpt as its data
 does-more-twice.scpt        does-more.scpt, with does-more.scpt as its data
 too-deep.scpt               ten loaders, one inside the other: more than the tool opens
 ```

 The first two hold their scripts side by side: each script has a name.
 */
@Test func `the samples of scripts side by side hold the scripts of the other fixtures`() throws {
    func container(_ fixture: String) throws -> ScriptContainer {
        try ScriptContainer(at: TestData.url(fixture).path)
    }
    func lines(_ container: ScriptContainer) -> [String] {
        container.scripts.map { "\($0.isMain ? "*" : " ") \($0.language.rawValue) \($0.size) \($0.name)" }
    }
    let hello = try #require(container("forks/hello.rsrc").defaultScript).bytes()
    let javaScript = try #require(container("forks/hello-javascript.rsrc").defaultScript).bytes()

    let forks = try container("severed/two-forks.scpt.bin")
    #expect(forks.form == .macBinary)
    #expect(lines(forks) == ["* AppleScript 12722 data", "  AppleScript 798 scpt:128"])
    #expect(try forks.scripts.map { try $0.bytes() } == [TestData.bytes("demo.scpt"), hello])

    // No script of a resource file is the main one: the file has no data of its own.
    let resources = try container("severed/two-resources.rsrc")
    #expect(resources.form == .resourceFile)
    #expect(lines(resources) == ["  AppleScript 798 scpt:128", "  JavaScript 128 scpt:129"])
    #expect(try resources.scripts.map { try $0.bytes() } == [hello, javaScript])
    #expect(resources.defaultScript == nil)
}

/**
 The four others hold their scripts one inside the other. They are the
 bytes that the tests of the loader make: see `scriptThatDoesMore` and
 `carrying`.
 */
@Test func `the samples of scripts one inside the other are made from the loader`() throws {
    let loader = try TestData.bytes("seccon.scpt")
    let more = try scriptThatDoesMore()
    #expect(try TestData.bytes("severed/does-more.scpt") == more)
    #expect(try TestData.bytes("severed/loader-of-does-more.scpt") == carrying(more, in: loader))
    #expect(try TestData.bytes("severed/does-more-twice.scpt") == carrying(more, in: more))
    var deep = loader
    for _ in 1 ... 9 {
        deep = try carrying(deep, in: loader)
    }
    #expect(try TestData.bytes("severed/too-deep.scpt") == deep)

    // Ten loaders are more than the tool opens. The first one is read when it is the one that is asked for.
    #expect(throws: (any Error).self) {
        try decompile(deep)
    }
    #expect(try decompile(deep, options: DecompileOptions(disableEmbeddedUnwrap: true)).source.hasPrefix("set res to run script «data scpt"))
}
