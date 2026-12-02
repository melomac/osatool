import Extensions
@testable import FAS
import Foundation
import Testing
import TestSupport

/**
 The fixtures of `testdata/jxa` were made with `osacompile -l JavaScript`.
 The text of `unicode.js` is not ASCII, so the property list holds it as
 UTF-16, and it has no newline at its end: none is added.
 */
@Test(arguments: ["hello", "unicode"])
func `the source of a JXA script is the stored text`(name: String) throws {
    let script = try TestData.bytes("jxa/\(name).scpt")
    #expect(isJavaScript(script))
    #expect(try javaScriptSource(script) == TestData.text("jxa/\(name).js"))
}

/** `osacompile -x` writes the same bytes: a run-only JXA script keeps its source. */
@Test func `a run-only JXA script is the same file`() throws {
    #expect(try TestData.bytes("jxa/hello-run-only.scpt") == TestData.bytes("jxa/hello.scpt"))
}

@Test func `an AppleScript is not a JXA script`() throws {
    #expect(try !isJavaScript(TestData.bytes("demo.scpt")))
    #expect(!isJavaScript([]))
    #expect(!isJavaScript(Array("JsOsa".utf8)))
    // A `#!` line with no end: the parser of AppleScript says so.
    #expect(!isJavaScript(Array("#!/usr/bin/osascript JsOsaDAS".utf8)))
    expectError(containing: "invalid JXA magic \"FasdUAS \"") {
        try javaScriptSource(TestData.bytes("demo.scpt"))
    }
}

/**
 What `osadecompile` reads, the tool reads too: a property list in any
 of its three forms, with other keys, after a `#!` line, with more
 padding, and with another version.
 */
@Test func `a JXA script in every form the system loads`() throws {
    let source = "1 // one\n"
    let binary = try TestData.propertyList(["script": source])
    let forms: [(String, [UInt8])] = try [
        ("binary", TestData.javaScript(propertyList: binary)),
        ("XML", TestData.javaScript(propertyList: TestData.propertyList(["script": source], format: .xml))),
        ("old text", TestData.javaScript(propertyList: Array(#"{ script = "1 // one\n"; }"#.utf8))),
        ("other keys", TestData.javaScript(propertyList: TestData.propertyList(["a": 1, "script": source, "z": [1, 2]]))),
        ("hashbang", Array("#!/usr/bin/osascript\n".utf8) + TestData.javaScript(propertyList: binary)),
        ("no padding", TestData.javaScript(propertyList: binary, padding: 0)),
        ("more padding", TestData.javaScript(propertyList: binary, padding: 5)),
        ("another version", Array("JsOsaDAS2.001.00".utf8) + TestData.javaScript(propertyList: binary).dropFirst(16)),
    ]
    for (name, script) in forms {
        #expect(isJavaScript(script), "\(name)")
        #expect(try javaScriptSource(script) == source, "\(name)")
    }
    #expect(try javaScriptSource(TestData.javaScript(propertyList: TestData.propertyList(["script": ""]))).isEmpty)
}

/**
 The system does not need the magic `JsOsaDAS`: it removes the trailer,
 and it reads what is left as a property list in the binary form, or as
 the source text itself in UTF-8
 (`-[JSStorage loadScriptData:modeFlags:resultingScriptID:]`).
 `osadecompile` prints each of these files in the same way.
 */
@Test func `a JXA script with no magic is read as the system reads it`() throws {
    let source = "1 // one\n"
    let binary = try TestData.propertyList(["script": source])
    let xml = try TestData.propertyList(["script": source], format: .xml)
    let forms: [(String, [UInt8], String)] = [
        ("a property list", TestData.withTrailer(binary), source),
        ("a text", TestData.withTrailer(Array(source.utf8)), source),
        ("a short text", TestData.withTrailer(Array("1 + 1".utf8)), "1 + 1"),
        ("a text that is not ASCII", TestData.withTrailer(Array("\"café\" // ☕\n".utf8)), "\"café\" // ☕\n"),
        ("a text with a zero byte", TestData.withTrailer([0x31, 0x00, 0x32]), "1\u{0}2"),
        ("nothing", TestData.withTrailer([]), ""),
        ("more padding", TestData.withTrailer(Array(source.utf8), padding: 4), source),
        ("a property list after a #! line", Array("#!/usr/bin/osascript\n".utf8) + TestData.withTrailer(binary), source),
        ("a text after a #! line", Array("#!/usr/bin/osascript -l JavaScript\n".utf8) + TestData.withTrailer(Array(source.utf8)), source),
        // Only the binary form is known without the magic: another form is the text itself.
        ("the XML form", TestData.withTrailer(xml), String(decoding: xml, as: UTF8.self)),
        // The magic is looked for only in more than 16 bytes.
        ("the magic and the versions alone", TestData.javaScript(propertyList: []), "JsOsaDAS1.001.00"),
        ("the magic alone", TestData.withTrailer(Array("JsOsaDAS".utf8)), "JsOsaDAS"),
    ]
    for (name, script, want) in forms {
        #expect(isJavaScript(script), "\(name)")
        #expect(try javaScriptSource(script) == want, "\(name)")
    }
}

@Test func `a JXA script with no magic and no source text is refused`() throws {
    let cases: [([UInt8], String)] = try [
        ([0x31, 0x20, 0xff, 0xfe], "the trailer names the JavaScript component, but the data is not a property list, and it is not text in UTF-8"),
        (Array("caf".utf8) + [0xe9], "it is not text in UTF-8"),
        (Array("bplist00".utf8) + [0xff, 0x00, 0xff, 0x00], "read JXA property list at 0x0: damaged property list"),
        // The start of the binary form alone is a word of the old text form.
        (Array("bplist00".utf8), "JXA property list is not a dictionary"),
        (TestData.propertyList(["script", "x"]), "JXA property list is not a dictionary"),
        (TestData.propertyList(["source": "1"]), "JXA property list has no \"script\" key"),
        (TestData.propertyList(["script": 1]), "JXA \"script\" value is not text"),
    ]
    for (data, want) in cases {
        expectError(containing: want) {
            try javaScriptSource(TestData.withTrailer(data))
        }
    }
}

/**
 The trailer says which component of the system reads the file, whatever
 the first bytes are. So a file can start as a compiled AppleScript and
 be JavaScript text. `osadecompile` prints the second file below as
 JavaScript, and refuses the first one as text that is not UTF-8.
 */
@Test func `the trailer decides which language a file is`() throws {
    let appleScript = try TestData.bytes("demo.scpt")
    #expect(!isJavaScript(appleScript))
    #expect(!javaScriptStartsAsAppleScript(appleScript))

    // The same compiled AppleScript, with the trailer of a JXA script.
    let renamed = Array(appleScript.dropLast(12)) + Array("jscr".utf8) + appleScript.suffix(8)
    #expect(isJavaScript(renamed))
    #expect(javaScriptStartsAsAppleScript(renamed))
    expectError(containing: "it is not text in UTF-8") {
        try javaScriptSource(renamed)
    }

    // The two versions of a compiled AppleScript are here the start of a JavaScript text.
    let both = Array("FasdUAS =1; /*  ".utf8) + [4, 0, 0, 0, 0] + Array(" */ 1 + 1\n".utf8)
    let script = TestData.withTrailer(both)
    #expect(isJavaScript(script))
    #expect(javaScriptStartsAsAppleScript(script))
    #expect(try javaScriptSource(script) == String(decoding: both, as: UTF8.self))
    #expect(javaScriptStartsAsAppleScript(Array("#!/usr/bin/osascript\n".utf8) + script))

    // A JXA script is not such a file, and a text with the trailer of AppleScript is no JXA script.
    #expect(try !javaScriptStartsAsAppleScript(TestData.bytes("jxa/hello.scpt")))
    #expect(!isJavaScript(TestData.withTrailer(Array("1 + 1\n".utf8), component: "ascr")))
    // The tool still reads a file with the magic when the trailer names another component.
    let other = try TestData.withTrailer(Array("JsOsaDAS1.001.00".utf8) + TestData.propertyList(["script": "1"]), component: "ascr")
    #expect(isJavaScript(other))
    #expect(try javaScriptSource(other) == "1")
}

/** A file cut at any place is refused with an error, and the reader never goes past the end. */
@Test func `a JXA script cut short is refused`() throws {
    let script = try TestData.bytes("jxa/hello.scpt")
    for count in 8 ..< script.count {
        #expect(throws: ScriptError.self, "\(count) bytes") {
            try javaScriptSource(Array(script.prefix(count)))
        }
    }
    expectError(containing: "read JXA trailer at 0x14: unexpected end of data") {
        try javaScriptSource(Array(script.prefix(20)))
    }
    expectError(containing: "invalid JXA trailer magic \"}\\n\\b\\v\" at 0x4e") {
        try javaScriptSource(Array(script.prefix(0x52)))
    }
    // The end of the property list is lost, and the trailer is there.
    expectError(containing: "read JXA property list at 0x10: damaged property list") {
        try javaScriptSource(Array(script.prefix(0x52) + script.suffix(12)))
    }
}

@Test func `a JXA script with a damaged property list is refused`() throws {
    var script = try TestData.bytes("jxa/hello.scpt")
    // The last byte of the property list says where its table of offsets is.
    #expect(script[0x72] == 0x40)
    script[0x72] = 0xf0
    let damaged = [
        script,
        TestData.javaScript(propertyList: Array("<plist><dict><key>script</key><string>1</str".utf8)),
        TestData.javaScript(propertyList: Array(#"{ "script" : "1" }"#.utf8)),
    ]
    for script in damaged {
        expectError(containing: "read JXA property list at 0x10: damaged property list") {
            try javaScriptSource(script)
        }
    }
    // The start of the binary form alone is a word of the old text form.
    expectError(containing: "JXA property list is not a dictionary") {
        try javaScriptSource(TestData.javaScript(propertyList: Array("bplist00".utf8)))
    }
}

@Test func `a JXA script with no source text is refused`() {
    let cases: [(Any, String)] = [
        (["source": "1"], "JXA property list has no \"script\" key"),
        ([String: Any](), "JXA property list has no \"script\" key"),
        (["script": Data("1".utf8)], "JXA \"script\" value is not text"),
        (["script": 1], "JXA \"script\" value is not text"),
        (["script": ["1"]], "JXA \"script\" value is not text"),
        (["script", "1"], "JXA property list is not a dictionary"),
        ("1", "JXA property list is not a dictionary"),
    ]
    for (value, want) in cases {
        for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            expectError(containing: want) {
                try javaScriptSource(TestData.javaScript(propertyList: TestData.propertyList(value, format: format)))
            }
        }
    }
}

/** The size in the trailer says where the property list ends: it must fit in the file. */
@Test func `the trailer of a JXA script is checked`() throws {
    let script = try TestData.bytes("jxa/hello.scpt")
    let sizeOffset = script.count - 6
    for (size, want) in [(0, "invalid JXA trailer size 0 at 0x7a"), (11, "size 11"), (129, "size 129"), (0xffff, "size 65535")] {
        var changed = script
        changed.replaceSubrange(sizeOffset ..< sizeOffset + 2, with: bigEndian16(size))
        expectError(containing: want) {
            try javaScriptSource(changed)
        }
    }
    // A size that leaves 16 bytes or less leaves no property list: the system then reads these
    // bytes as the text itself. The largest size leaves nothing.
    for (size, want) in [(112, "JsOsaDAS1.001.00"), (113, "JsOsaDAS1.001.0"), (128, "")] {
        var changed = script
        changed.replaceSubrange(sizeOffset ..< sizeOffset + 2, with: bigEndian16(size))
        #expect(try javaScriptSource(changed) == want, "size \(size)")
    }
    var changed = script
    changed[script.count - 1] = 0
    expectError(containing: "invalid JXA trailer magic \"\\xfa\\xde\\xde\\x00\" at 0x7c") {
        try javaScriptSource(changed)
    }
}

@Test func `a JXA script over the size limit is refused`() throws {
    let script = try TestData.bytes("jxa/hello.scpt")
    #expect(try javaScriptSource(script, limits: Limits(maxInputBytes: script.count)) == TestData.text("jxa/hello.js"))
    expectError(containing: "JXA stream exceeds 127-byte limit") {
        try javaScriptSource(script, limits: Limits(maxInputBytes: script.count - 1))
    }
}
