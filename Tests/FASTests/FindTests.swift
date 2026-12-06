import Extensions
@testable import FAS
import Testing
import TestSupport

/**
 A compiled script is known by its bytes: the magic at its start, or
 the trailer that names the JavaScript component. This is the rule of
 `decompile`, so what `scriptKind` calls a script is what the tool
 reads.
 */
@Test func `a script is known by its first and last bytes`() throws {
    let appleScript = try TestData.bytes("demo.scpt")
    let javaScript = try TestData.bytes("jxa/hello.scpt")
    #expect(scriptKind(appleScript[...]) == .appleScript)
    #expect(scriptKind(javaScript[...]) == .javaScript)
    // After a `#!` line.
    let line = Array("#!/usr/bin/osascript\n".utf8)
    #expect(scriptKind((line + appleScript)[...]) == .appleScript)
    #expect(scriptKind((line + javaScript)[...]) == .javaScript)
    // The trailer decides for JavaScript: the system gives such a file to that component.
    #expect(scriptKind((Array("var x = 1;\n".utf8) + javaScript.suffix(12))[...]) == .javaScript)
    #expect(scriptKind((appleScript.dropLast(12) + javaScript.suffix(12))[...]) == .javaScript)
    // A compiled AppleScript with no trailer is still read, and told: see `appleScriptTrailerProblem`.
    #expect(scriptKind(appleScript.dropLast(12)) == .appleScript)

    #expect(scriptKind([UInt8]()[...]) == nil)
    #expect(scriptKind(Array("on run\nend run\n".utf8)[...]) == nil)
    #expect(scriptKind(Array("#!/usr/bin/osascript".utf8)[...]) == nil)
    #expect(scriptKind(appleScript.dropFirst()) == nil)
    // The trailer of AppleScript alone does not make data that the tool reads.
    #expect(scriptKind((Array("text".utf8) + appleScript.suffix(12))[...]) == nil)
}

/**
 For a file of a folder, only the first and the last bytes are read.
 The answer is the same as for the whole data.
 */
@Test func `the first and the last bytes of a file are enough`() throws {
    for name in ["demo.scpt", "showcase.scpt", "seccon.scpt", "jxa/hello.scpt", "jxa/unicode.scpt", "showcase.applescript"] {
        let bytes = try TestData.bytes(name)
        let head = Array(bytes.prefix(scriptHeadSize))
        let tail = Array(bytes.suffix(scriptTailSize))
        #expect(scriptKind(head: head, tail: tail, size: bytes.count) == scriptKind(bytes[...]), "\(name)")
    }
    // A `#!` line that does not end in the first bytes: no script.
    let long = Array("#!".utf8) + [UInt8](repeating: 0x61, count: scriptHeadSize) + [0x0a]
    let script = try long + TestData.bytes("demo.scpt")
    #expect(scriptKind(head: Array(script.prefix(scriptHeadSize)), tail: Array(script.suffix(scriptTailSize)), size: script.count) == nil)
    // A trailer must come after the line: here the last 12 bytes are part of it.
    let trailer = try Array(TestData.bytes("jxa/hello.scpt").suffix(12))
    let inLine = Array("#!".utf8) + trailer
    #expect(scriptKind(head: inLine, tail: trailer, size: inLine.count) == nil)
}

/**
 Other data can hold a compiled script as it is: a program, a property
 list in the binary form, a memory image. The script is found from its
 magic to its trailer.
 */
@Test func `scripts are found inside other data`() throws {
    let appleScript = try TestData.bytes("demo.scpt")
    let javaScript = try TestData.bytes("jxa/hello.scpt")
    let before = [UInt8](repeating: 0x90, count: 37)
    let between = Array("FasdUAS and JsOsaDAS are only words here, and so is \u{fa}\u{de}".utf8) + [0xfa, 0xde, 0xde, 0xad, 0x00]
    let data = before + appleScript + between + javaScript + [0x00, 0x01]
    let found = findScripts(in: data)
    #expect(!found.isCut)
    let second = before.count + appleScript.count + between.count
    #expect(found.scripts == [
        FoundScript(range: before.count ..< before.count + appleScript.count, kind: .appleScript),
        FoundScript(range: second ..< second + javaScript.count, kind: .javaScript),
    ])

    // The whole data is a script: it is found as one.
    #expect(findScripts(in: appleScript).scripts == [FoundScript(range: 0 ..< appleScript.count, kind: .appleScript)])
    // No magic, a magic with no trailer, a trailer before the magic.
    #expect(findScripts(in: []).scripts.isEmpty)
    #expect(findScripts(in: before).scripts.isEmpty)
    #expect(findScripts(in: Array(appleScript.dropLast(4))).scripts.isEmpty)
    #expect(findScripts(in: appleScript.suffix(12) + appleScript.prefix(40)).scripts.isEmpty)
    // The words of a text about the format are not a script.
    #expect(try findScripts(in: TestData.bytes("showcase.applescript")).scripts.isEmpty)
}

/**
 A script that carries another script as data has two magics and two
 trailers. The first trailer after the first magic ends the inner
 script: the data up to it is the outer script, cut. Only the second
 trailer gives a script. The inner script is not given again:
 `decompile` opens it from the outer one.
 */
@Test func `a script that carries a script is found as one script`() throws {
    let loader = try TestData.bytes("seccon.scpt")
    // The loader holds a second magic and a second trailer.
    #expect(loader.dropFirst(8).firstRange(of: Array("FasdUAS ".utf8)) != nil)
    let data = [0x00, 0x00, 0x00] + loader + [0xff]
    #expect(findScripts(in: data).scripts == [FoundScript(range: 3 ..< 3 + loader.count, kind: .appleScript)])

    // A script that is cut inside: the inner script is whole, and it is what is found.
    let inner = try #require(loader.dropFirst(8).firstRange(of: Array("FasdUAS ".utf8)))
    let cut = Array(loader[(inner.lowerBound - 4)...])
    let found = findScripts(in: cut)
    #expect(found.scripts.count == 1)
    #expect(found.scripts.first?.range.lowerBound == 4)
}

/** The search has bounds: a file made of thousands of small scripts does not take thousands of readings. */
@Test func `the search stops after a number of scripts`() throws {
    let script = try TestData.bytes("jxa/hello.scpt")
    var data: [UInt8] = []
    for _ in 0 ..< maximumFoundScripts {
        data += script
    }
    let all = findScripts(in: data)
    #expect(all.scripts.count == maximumFoundScripts)
    #expect(!all.isCut)
    let more = findScripts(in: data + script)
    #expect(more.scripts.count == maximumFoundScripts)
    #expect(more.isCut)
}

/**
 A file can be made of magics and trailers alone. Each trailer after
 each magic would be one more reading of the data as a script, so the
 work would grow with the square of the size. The search stops at its
 bounds, and says so.
 */
@Test func `data made of magics and trailers does not take a reading for each pair`() throws {
    // A magic, two versions, a text that is not a property list, and a trailer of the right form.
    let trailer = try Array(TestData.bytes("jxa/hello.scpt").suffix(12))
    let piece = Array("JsOsaDAS1.001.00not a property list!".utf8) + trailer
    #expect(piece.count % 2 == 0)
    var readings: [UInt8] = []
    for _ in 0 ..< 1100 {
        readings += piece
    }
    let read = findScripts(in: readings)
    #expect(read.scripts.isEmpty)
    #expect(read.isCut)

    // Trailers that name no component of a script: none is read, and each one is still looked at.
    var checks: [UInt8] = []
    for _ in 0 ..< 2200 {
        checks += Array("FasdUAS 1.101.10".utf8)
    }
    for _ in 0 ..< 2200 {
        checks += Array("none".utf8) + trailer.dropFirst(4)
    }
    let checked = findScripts(in: checks)
    #expect(checked.scripts.isEmpty)
    #expect(checked.isCut)
}
