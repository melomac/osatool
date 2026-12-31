import Foundation
import OSAToolbox
import Testing
import TestSupport

/** The tokens of a result, each one as `kind:text`. The plain ones are left out: spaces and ends of lines. */
func tokenTexts(_ result: DecompileResult) -> [String] {
    var out: [String] = []
    result.readTokens { token, text in
        if token.kind != .plain {
            out.append("\(token.kind):\(text)")
        }
    }
    return out
}

/** The tokens of a JavaScript source text. */
func javaScriptTokens(_ source: String) -> [String] {
    tokenTexts(DecompileResult(source: source, language: .javaScript))
}

/**
 What is true of the tokens of every source text: they follow each
 other, they are all of the text, and each one is text of its own.
 */
func checkTokens(_ result: DecompileResult, _ name: String) {
    let tokens = result.tokens()
    let data = result.sourceData
    var read: [SourceToken] = []
    var joined = ""
    result.readTokens { token, text in
        read.append(token)
        joined += text
        #expect(text.utf8.count == token.range.count, "\(name)")
        if token.kind == .hidden {
            #expect(text.unicodeScalars.count == 1, "\(name)")
        }
    }
    #expect(read == tokens, "\(name)")
    #expect(joined == result.source, "\(name)")
    var end = 0
    for token in tokens {
        #expect(token.range.lowerBound == end && !token.range.isEmpty, "\(name)")
        end = token.range.upperBound
    }
    #expect(end == data.count, "\(name)")
    // Two tokens of one kind do not follow each other.
    for (first, second) in zip(tokens, tokens.dropFirst()) {
        #expect(first.kind != second.kind || first.kind == .hidden, "\(name): \(first.kind) at \(first.range)")
    }
}

/**
 The printer knows what each word of an AppleScript is when it writes
 it. A hidden character of a text is a token of its own, and it is
 still in the source.
 */
@Test func `the tokens of an AppleScript`() throws {
    let result = try decompile(TestData.bytes("compiled/hidden_characters.scpt"))
    #expect(tokenTexts(result) == [
        "keyword:on", "function:hiddenProbe", "operator:()",
        "keyword:set", "variable:spaced", "keyword:to",
        "string:\"prix", "hidden:\u{a0}", "string:: 10", "hidden:\u{202f}", "string:€\"",
        "keyword:set", "variable:joined", "keyword:to", "string:\"👨\u{200d}👩 cu", "hidden:\u{200d}", "string:rl\"",
        "keyword:return", "operator:{", "variable:spaced", "operator:,", "variable:joined", "operator:}",
        "keyword:end", "function:hiddenProbe",
    ])
    let tokens = result.tokens()
    #expect(tokens.first == SourceToken(kind: .keyword, range: 0 ..< 2))
    #expect(tokens.filter { $0.kind == .hidden }.map { String(decoding: result.sourceData[$0.range], as: UTF8.self) } == ["\u{a0}", "\u{202f}", "\u{200d}"])

    let demo = try tokenTexts(decompile(TestData.bytes("demo.scpt")))
    for want in [
        "variable:current_prefix", "property:name", "command:run", "command:load script", "type:POSIX file", "keyword:me", "function:logMessage",
        "command:do shell script", "keyword:'s", "number:1", "string:\"LOG: \"", "type:string",
    ] {
        #expect(demo.contains(want), "\(want)")
    }
}

/**
 `missing value` is the class `msng` in a dictionary, so it is a type,
 as Apple's formatter shows it: see `SourceFormatter.kind`.
 */
@Test func `missing value is a type`() throws {
    let tokens = try tokenTexts(decompile(TestData.bytes("compiled/control_forms.scpt")))
    #expect(tokens.filter { $0.hasSuffix(":missing value") } == ["type:missing value", "type:missing value"])
    #expect(try tokenTexts(decompile(TestData.bytes("compiled/refid_zero.scpt"))) == ["keyword:return", "type:missing value"])
}

/**
 The words that the printer writes itself have the kinds that Apple's
 formatter gives them: the label of a parameter is a parameter, also
 for a statement of the language, and a word of a dictionary has its
 kind where it is part of the syntax.
 */
@Test func `the words of the syntax have the kinds of Apple's formatter`() throws {
    func kinds(_ name: String, of words: Set<String>) throws -> Set<String> {
        try Set(tokenTexts(decompile(TestData.bytes("compiled/\(name).scpt"))).filter { words.contains(String($0.split(separator: ":", maxSplits: 1)[1])) })
    }
    // The labels of a handler: a preposition, a name of the author, a word of a dictionary.
    #expect(try kinds("labeled_handlers", of: ["above", "over", "under", "thru", "flag", "size", "given", "of"]) == [
        "parameter:above", "parameter:over", "parameter:under", "parameter:thru", "variable:flag", "property:size", "keyword:given", "keyword:of",
    ])
    // The labels of `error` and of `on error`.
    #expect(try kinds("control_forms", of: ["number", "error"]) == ["parameter:number", "keyword:error"])
    // `use` lines and `with timeout`.
    #expect(try kinds("seccon_features", of: ["use", "framework", "scripting additions", "timeout", "seconds"]) == [
        "keyword:use", "type:framework", "type:scripting additions", "keyword:timeout", "type:seconds",
    ])
    // The form of a key is an enumerator: `item named "a"`, `character id 65`. The property `id` is a property.
    #expect(try kinds("operand_parentheses", of: ["named", "id"]) == ["constant:named", "constant:id"])
    #expect(try kinds("keyword_properties", of: ["id"]) == ["property:id"])
    // `application "Finder" is running`.
    #expect(try kinds("printer_forms", of: ["is", "running"]) == ["keyword:is", "property:running"])
}

/**
 A name that the author made is a variable everywhere: at the
 declaration of a property of the script, as the label of a record, and
 where the script reads it. See `SourceFormatter.propertyName`.
 */
@Test func `a name of the author is a variable`() throws {
    let demo = try tokenTexts(decompile(TestData.bytes("demo.scpt")))
    #expect(demo.prefix(4) == ["keyword:property", "variable:current_prefix", "operator::", "string:\"LOG: \""])
    for name in ["current_prefix", "current_prefix2", "hostName", "userName", "homePath"] {
        let kinds = Set(demo.filter { $0.hasSuffix(":\(name)") })
        #expect(kinds == ["variable:\(name)"], "\(kinds)")
    }
    // The label of a record that a dictionary names is a property.
    #expect(demo.contains("property:name"))
}

/**
 The fixtures, read as tokens. Among them they have every kind that a
 source of an AppleScript can have. The notes of the tool are in the
 files that the fuzzer found, whose code is not what a compiler
 writes. So is the mark, which the tool writes only for a name or a
 comment with a character that hides text: `fuzz/long-name.scpt` has
 such a name.
 */
@Test func `the tokens of every fixture are all of its source`() throws {
    var found: Set<SourceToken.Kind> = []
    let comments = try TestData.names(in: "comments", suffix: ".scpt").map { "comments/\($0)" }
    let fuzz = try TestData.names(in: "fuzz", suffix: ".scpt").map { "fuzz/\($0)" }
    let names = TestData.compiledFixtures.map { "compiled/\($0)" } + comments + fuzz + ["demo", "seccon", "styled-text", "jxa/hello", "jxa/unicode"]
    for name in names {
        let result = try decompile(TestData.bytes("\(name).scpt"))
        checkTokens(result, name)
        if result.language == .appleScript {
            found.formUnion(result.tokens().map(\.kind))
        }
    }
    #expect(found == Set(SourceToken.Kind.allCases), "\(Set(SourceToken.Kind.allCases).subtracting(found))")
}

/**
 The tool writes the text of a date with a narrow no-break space, as
 Apple's tools write it. It is no hidden token. `HiddenCharacter`
 reads the text alone, and gives it.
 */
@Test func `the space of a date is not a hidden token`() throws {
    let result = try decompile(TestData.bytes("compiled/date_record_labels.scpt"))
    #expect(HiddenCharacter.count(in: result.source) > 0)
    #expect(!result.tokens().contains { $0.kind == .hidden })
    #expect(tokenTexts(result).contains { $0.hasPrefix("string:\"") && $0.contains("\u{202f}") })
}

/**
 The kinds are those of the text that the printer wrote. A result with
 another text has none: its tokens are plain text and hidden
 characters.
 */
@Test func `a source that the printer did not write has no kinds`() throws {
    var result = try decompile(TestData.bytes("demo.scpt"))
    #expect(result.tokens().count > 100)
    result.source = "set x to \"a\u{a0}b\"\n"
    #expect(result.tokens() == [
        SourceToken(kind: .plain, range: 0 ..< 11), SourceToken(kind: .hidden, range: 11 ..< 13), SourceToken(kind: .plain, range: 13 ..< 16),
    ])
    checkTokens(result, "changed")

    let made = DecompileResult(source: "return 1\n")
    #expect(made.tokens() == [SourceToken(kind: .plain, range: 0 ..< 9)])
    #expect(DecompileResult().tokens().isEmpty)
    #expect(DecompileResult(language: .javaScript).tokens().isEmpty)
}

/**
 The source of a JXA script is read as JavaScript, without its
 grammar. Signs that follow each other are one token.
 */
@Test func `the tokens of a JavaScript source`() {
    #expect(javaScriptTokens("const app = Application(\"Finder\"); // names\n") == [
        "keyword:const", "variable:app", "operator:=", "function:Application", "operator:(", "string:\"Finder\"", "operator:);", "comment:// names",
    ])
    #expect(javaScriptTokens("if (typeof s === 'it\\'s' && !done) { return null; }") == [
        "keyword:if", "operator:(", "keyword:typeof", "variable:s", "operator:===", "string:'it\\'s'", "operator:&&", "operator:!",
        "variable:done", "operator:)", "operator:{", "keyword:return", "constant:null", "operator:;", "operator:}",
    ])
    #expect(javaScriptTokens("n = 0x1f + 1.5e3 + .5 + 1_000n") == [
        "variable:n", "operator:=", "number:0x1f", "operator:+", "number:1.5e3", "operator:+", "number:.5", "operator:+", "number:1_000n",
    ])
    // A name of any script, and `$`.
    #expect(javaScriptTokens("var café = $名前_1") == ["keyword:var", "variable:café", "operator:=", "variable:$名前_1"])
    #expect(javaScriptTokens("").isEmpty)
}

/** What a name is, is told by what is around it: a `.` before, a `(` after. */
@Test func `a name of JavaScript is a property after a dot and a function before a parenthesis`() {
    #expect(javaScriptTokens("app.windows[0].name()") == [
        "variable:app", "operator:.", "property:windows", "operator:[", "number:0", "operator:].", "function:name", "operator:()",
    ])
    #expect(javaScriptTokens("function run (argv) {}") == ["keyword:function", "function:run", "operator:(", "variable:argv", "operator:)", "operator:{}"])
    // After a `.`, a word of the language is a name. Spaces and a comment can be between the two.
    #expect(javaScriptTokens("x.default . /* the */ return") == ["variable:x", "operator:.", "property:default", "operator:.", "comment:/* the */", "property:return"])
    #expect(javaScriptTokens("x?.y") == ["variable:x", "operator:?.", "property:y"])
    // `...` does not read a property.
    #expect(javaScriptTokens("f(...rest)") == ["function:f", "operator:(...", "variable:rest", "operator:)"])
}

/** A `/` starts a regular expression after an operator or a keyword, and is a division after a value. */
@Test func `a regular expression of JavaScript is told from a division`() {
    #expect(javaScriptTokens("x = /a+[/]\\/b/gi;") == ["variable:x", "operator:=", "string:/a+[/]\\/b/gi", "operator:;"])
    #expect(javaScriptTokens("return /re/.test(s)") == ["keyword:return", "string:/re/", "operator:.", "function:test", "operator:(", "variable:s", "operator:)"])
    #expect(javaScriptTokens("a / b / c") == ["variable:a", "operator:/", "variable:b", "operator:/", "variable:c"])
    #expect(javaScriptTokens("(a) / 2 / f(x) / y[0] / 3") == [
        "operator:(", "variable:a", "operator:)", "operator:/", "number:2", "operator:/", "function:f", "operator:(", "variable:x", "operator:)",
        "operator:/", "variable:y", "operator:[", "number:0", "operator:]", "operator:/", "number:3",
    ])
    // One that is not closed on its line is an operator.
    #expect(javaScriptTokens("x = / 2\ny") == ["variable:x", "operator:=", "operator:/", "number:2", "variable:y"])
}

/**
 A `/` that nothing closes on its line is an operator. The next `/` of
 the line can still start a regular expression, and the line is read to
 its end once only: a line of many `/` takes time in proportion to its
 length.
 */
@Test(.timeLimit(.minutes(1))) func `a line of unclosed regular expressions is read once`() {
    #expect(javaScriptTokens("/[ x /a/ + (/b/)") == [
        "operator:/[", "variable:x", "operator:/", "variable:a", "operator:/", "operator:+", "operator:(", "string:/b/", "operator:)",
    ])
    #expect(javaScriptTokens("a = /[/ + /x/; b = /y/") == [
        "variable:a", "operator:=", "operator:/[", "string:/ + /x", "operator:/;", "variable:b", "operator:=", "string:/y/",
    ])
    #expect(javaScriptTokens("/[ \\/ (/c/) [ (/d/") == ["operator:/[", "string:/ (/c", "operator:/)", "operator:[", "operator:(", "string:/d/"])
    #expect(javaScriptTokens("(/]/ ; (/[ ; (/e/ ; (/]/") == ["operator:(", "string:/]/", "operator:;", "operator:(", "string:/[ ; (/e/ ; (/]/"])
    // The next line starts again.
    #expect(javaScriptTokens("x = /[\ny = /b/") == ["variable:x", "operator:=", "operator:/[", "variable:y", "operator:=", "string:/b/"])
    // 400,000 bytes: with one reading of the line for each `/`, this takes minutes.
    let many = String(repeating: "[/", count: 200_000)
    #expect(javaScriptTokens(many) == ["operator:" + many])
}

/** A text in quotes ends with its line when it is not closed. A template can have many lines. */
@Test func `a text of JavaScript ends with its line`() {
    #expect(javaScriptTokens("a = \"abc\nb = 1") == ["variable:a", "operator:=", "string:\"abc", "variable:b", "operator:=", "number:1"])
    #expect(javaScriptTokens("a = `one ${n}\ntwo` + 1") == ["variable:a", "operator:=", "string:`one ${n}\ntwo`", "operator:+", "number:1"])
    // A `\` at the end of a line goes on with the next line.
    #expect(javaScriptTokens("a = 'one\\\ntwo' + 'one\\\r\ntwo'") == ["variable:a", "operator:=", "string:'one\\\ntwo'", "operator:+", "string:'one\\\r\ntwo'"])
    #expect(javaScriptTokens("a = \"é\\") == ["variable:a", "operator:=", "string:\"é\\"])
    #expect(javaScriptTokens("/* never closed\nx = 1") == ["comment:/* never closed\nx = 1"])
}

/**
 JavaScript ends a line at U+2028 and at U+2029 too. A `//` comment
 ends there: the code that a file hides after such a separator does
 not have the kind of a comment.
 */
@Test func `a comment of JavaScript ends at a line separator`() {
    #expect(javaScriptTokens("// harmless\u{2028}run(\"x\")\n") == [
        "comment:// harmless", "hidden:\u{2028}", "function:run", "operator:(", "string:\"x\"", "operator:)",
    ])
    #expect(javaScriptTokens("// one\u{2029}a = \"b\u{2028}c") == [
        "comment:// one", "hidden:\u{2029}", "variable:a", "operator:=", "string:\"b", "hidden:\u{2028}", "variable:c",
    ])
    #expect(javaScriptTokens("// one\r// two") == ["comment:// one", "hidden:\r", "comment:// two"])
}

/**
 A hidden character is a token of its own, in a name, in a text and in
 a comment. They are the characters that `HiddenCharacter` gives.
 */
@Test func `the hidden characters of a JavaScript source are tokens`() {
    let source = "var cu\u{200d}rl = \"a\u{a0}b 👨\u{200d}👩\";\u{a0}// x\u{1b}[2K\n\u{feff}\u{3164} = 1\r\n"
    let result = DecompileResult(source: source, language: .javaScript)
    #expect(tokenTexts(result) == [
        "keyword:var", "variable:cu", "hidden:\u{200d}", "variable:rl", "operator:=", "string:\"a", "hidden:\u{a0}", "string:b 👨\u{200d}👩\"",
        "operator:;", "hidden:\u{a0}", "comment:// x", "hidden:\u{1b}", "comment:[2K", "hidden:\u{feff}", "hidden:\u{3164}", "operator:=", "number:1",
    ])
    checkTokens(result, "hidden")

    var hidden: [String] = []
    HiddenCharacter.read(source, shown: { _ in }, hidden: { hidden.append(String($0.scalar)) })
    var tokens: [String] = []
    result.readTokens { token, text in
        if token.kind == .hidden {
            tokens.append(String(text))
        }
    }
    #expect(tokens == hidden && hidden.count == 6)
}

/** The source of a JXA script can be any text: the lexer reads all of it, and never fails. */
@Test func `a text that is not JavaScript is read to its end`() {
    for source in [
        "\u{feff}#!/usr/bin/osascript -l JavaScript\n« é » @ \\ #\n", "\"", "'", "`", "/", "/*", "//", "\\", ".", "..", "1.", "a.", "$", "\u{2028}",
        "\u{1b}[2K\u{0}\u{7f}", "x = /[", "x = /\\", "`${`${`", String(repeating: "(", count: 10000), String(repeating: "\u{a0}", count: 1000),
    ] {
        let result = DecompileResult(source: source, language: .javaScript)
        checkTokens(result, source.debugDescription)
        var found: [Unicode.Scalar] = []
        HiddenCharacter.read(source, shown: { _ in }, hidden: { found.append($0.scalar) })
        #expect(result.tokens().count(where: { $0.kind == .hidden }) == found.count, "\(source.debugDescription)")
    }
}

/**
 A small random generator (SplitMix64) with a fixed seed: the texts of
 the test below are the same on every run, so a failure can be
 reproduced.
 */
private struct JavaScriptTextGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        self.state &+= 0x9e37_79b9_7f4a_7c15
        var mixed = self.state
        mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return mixed ^ (mixed >> 31)
    }

    /** Returns a number from 0 to `bound - 1`. `bound` must be positive. */
    mutating func below(_ bound: Int) -> Int {
        Int(self.next() % UInt64(bound))
    }

    /**
     What the lexer does not read one byte at a time: the start and the
     end of a comment, of a text and of a regular expression, the ends
     of a line, a `\`, and characters of two, three and four bytes.
     */
    static let parts = [
        "/", "/", "*", "\\", "\"", "'", "`", "\n", "\r", "\u{2028}", "\u{2029}", ".", "0", "9", "a", "Z", "_", "$", "(", ")", "[", "]", "{", "}",
        " ", "\t", "=", "é", "ش", "\u{200c}", "\u{a0}", "\u{feff}", "😀", "\u{e2}", "x", "return", "typeof", "${", "//", "/*", "*/", "\\\r\n",
    ]

    /** A text of `count` parts. */
    mutating func text(_ count: Int) -> String {
        var text = ""
        for _ in 0 ..< count {
            text += Self.parts[self.below(Self.parts.count)]
        }
        return text
    }
}

/**
 The lexer reads the text as an array of bytes, so a read outside of
 the text stops the program. In these texts, a comment, a text in
 quotes or a character of several bytes is often cut by the end of the
 text.
 */
@Test func `random texts of JavaScript are read to their end`() {
    var generator = JavaScriptTextGenerator(state: 0x05a7_0c0d)
    for round in 0 ..< 10000 {
        let source = generator.text(round % 500 == 0 ? 2000 : generator.below(40))
        checkTokens(DecompileResult(source: source, language: .javaScript), source.debugDescription)
    }
}
