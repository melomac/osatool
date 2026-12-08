import Foundation
@testable import OSAToolbox
import Testing
import TestSupport

/** The tokens of a source text, each one as `kind:text`. The plain ones are left out: spaces and ends of lines. */
private func tokens(_ source: String) -> [String] {
    let bytes = Array(source.utf8)
    return sourceTokens(source, language: .appleScript).filter { $0.kind != .plain }.map { "\($0.kind):\(String(decoding: bytes[$0.range], as: UTF8.self))" }
}

/** The tokens follow each other, and they are all of the text. */
private func checkCover(_ source: String, _ name: String) {
    var end = 0
    for token in sourceTokens(source, language: .appleScript) {
        #expect(token.range.lowerBound == end, "\(name)")
        #expect(!token.range.isEmpty, "\(name)")
        end = token.range.upperBound
    }
    #expect(end == source.utf8.count, "\(name)")
}

/** Comments, strings, numbers, raw codes, names in bars and operators are known by their form. */
@Test func `the forms of the text are read without a dictionary`() {
    #expect(tokens("-- one\n# two\n(* three (* inside *) still *) x") == [
        "comment:-- one", "comment:# two", "comment:(* three (* inside *) still *)", "variable:x",
    ])
    #expect(tokens(#"set x to "a \"b\" c" & 1.5E+3"#) == [
        "keyword:set", "variable:x", "keyword:to", #"string:"a \"b\" c""#, "operator:&", "number:1.5E+3",
    ])
    #expect(tokens("«class furl» of |my name| ≠ {1, 2}") == [
        "raw:«class furl»", "keyword:of", "variable:|my name|", "operator:≠", "operator:{", "number:1", "operator:,", "number:2", "operator:}",
    ])
    #expect(tokens("x's y <= 3") == ["variable:x", "keyword:'s", "variable:y", "operator:<=", "number:3"])
    // What is not closed goes to the end of the text, or is an operator.
    #expect(tokens("\"open") == ["string:\"open"])
    #expect(tokens("(* open") == ["comment:(* open"])
    #expect(tokens("« x") == ["operator:«", "variable:x"])
}

/** A word is looked up in the dictionaries of the program, and the longest word is taken. */
@Test func `the words of the language and of Standard Additions have their kinds`() {
    #expect(tokens(#"display dialog "Hi" buttons {"OK"} default button 1 with icon note"#) == [
        "command:display dialog", #"string:"Hi""#, "parameter:buttons", "operator:{", #"string:"OK""#, "operator:}",
        "parameter:default button", "number:1", "parameter:with icon", "constant:note",
    ])
    #expect(tokens("set AppleScript's text item delimiters to missing value") == [
        "keyword:set", "property:AppleScript", "keyword:'s", "property:text item delimiters", "keyword:to", "type:missing value",
    ])
    #expect(tokens("if x starts with true then return every window") == [
        "keyword:if", "variable:x", "keyword:starts with", "constant:true", "keyword:then", "keyword:return", "keyword:every", "type:window",
    ])
    // The name of a handler, where it is made, where it is called, and on its `end` line.
    #expect(tokens("on greet(who)\n\tgreet(who)\nend greet") == [
        "keyword:on", "function:greet", "operator:(", "variable:who", "operator:)",
        "function:greet", "operator:(", "variable:who", "operator:)", "keyword:end", "function:greet",
    ])
    #expect(tokens("to greet\n\treturn 1\nend greet") == [
        "keyword:to", "function:greet", "keyword:return", "number:1", "keyword:end", "function:greet",
    ])
}

/**
 The name on the `end` line of a handler has the kind that it has on
 the first line, as in the source of a compiled script:

 ```
 on greet(who) … end greet    a name of the author: the name of a handler, twice
 on run … end run             a word of a dictionary: a command, twice
 end tell, end if             a word of the language: a keyword
 ```
 */
@Test func `the end line of a handler has the kind of its first line`() throws {
    #expect(tokens("on run\n\tbeep\nend run") == ["keyword:on", "command:run", "command:beep", "keyword:end", "command:run"])
    let blocks = tokens("tell me\n\tif x then\n\t\tbeep\n\tend if\nend tell")
    #expect(blocks.suffix(3) == ["keyword:end", "keyword:if", "keyword:end tell"], "\(blocks)")
    // Only the first name after `end` is the name of a handler.
    #expect(tokens("end greet other") == ["keyword:end", "function:greet", "variable:other"])

    // The source of a compiled script: the tool gives the two names of each handler one kind.
    let result = try decompile(TestData.bytes("showcase.scpt"))
    var kinds: [String: Set<String>] = [:]
    var line: [(kind: String, text: String)] = []
    result.readTokens { token, text in
        for part in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if part.offset > 0 {
                line = []
            }
            let word = part.element.trimmingCharacters(in: .whitespaces)
            if !word.isEmpty {
                line.append(("\(token.kind)", word))
            }
            if line.count == 2, ["on", "to", "end"].contains(line[0].text), line[1].kind == "function" {
                kinds[line[1].text, default: []].insert(line[0].text == "end" ? "end" : "first")
            }
        }
    }
    #expect(kinds.count > 10, "\(kinds.count) handlers have a name of the author")
    #expect(kinds.values.allSatisfy { $0 == ["first", "end"] }, "\(kinds.filter { $0.value != ["first", "end"] })")
}

/** A word of an application is known where the text talks to that application. */
@Test func `the words of an application are known in its tell block`() {
    let source = """
    set a to Finder window
    tell application "Finder"
        if true then
            set b to Finder window
        end if
        repeat 2 times
        end repeat
        set c to Finder window
    end tell
    set d to Finder window
    tell application "Finder" to set e to Finder window
    set f to Finder window
    using terms from application "Finder"
        set g to Finder window
    end using terms from
    set h to Finder window
    """
    let found = tokens(source)
    func kind(after name: String) -> String {
        let index = found.firstIndex(of: "variable:\(name)")!
        return found[index + 2]
    }
    #expect(kind(after: "a") == "variable:Finder")
    #expect(kind(after: "b") == "type:Finder window")
    #expect(kind(after: "c") == "type:Finder window")
    #expect(kind(after: "d") == "variable:Finder")
    #expect(kind(after: "e") == "type:Finder window")
    #expect(kind(after: "f") == "variable:Finder")
    #expect(kind(after: "g") == "type:Finder window")
    #expect(kind(after: "h") == "variable:Finder")

    // `use application` gives the words to all of the text after it.
    let used = tokens("set a to Finder window\nuse application \"Finder\"\nset b to Finder window")
    #expect(used.contains("variable:Finder"))
    #expect(used.last == "type:Finder window")
}

/** The lexer never fails, and its tokens are all of the text, whatever the text is. */
@Test func `every text is cut into tokens that are all of it`() throws {
    let showcase = try String(decoding: TestData.bytes("showcase.applescript"), as: UTF8.self)
    checkCover(showcase, "showcase")
    #expect(tokens(showcase).contains { $0.hasPrefix("command:") })
    #expect(tokens(showcase).contains { $0.hasPrefix("comment:") })
    for (name, text) in [
        ("empty", ""), ("spaces", " \t\r\n\r"), ("javascript", "function f() { return `a${1}` /x/ }"),
        ("ends", "tell\nend\nend\nend\nend tell\n"), ("bars", "| |x| \\"), ("continued", "tell application ¬\n\"Finder\"\nend"),
        ("signs", "«»¬≠≤≥÷\u{a0}é漢字 'x' \\ \u{7f}"),
    ] {
        checkCover(text, name)
    }
    // Bytes that are no text: the string has the replacement character in their place.
    checkCover(String(decoding: [0xff, 0xc2, 0x22, 0xe2, 0x89] as [UInt8], as: UTF8.self), "bytes")
    try checkCover(String(decoding: TestData.bytes("demo.scpt"), as: UTF8.self), "a compiled script")
}

/** A line of several `tell` opens a block when its last `tell` has no `to`: the `end` of that block gives the words back. */
@Test func `a tell after a tell on one line opens a block`() {
    let source = """
    tell application "Finder"
        tell application "System Events" to tell process "Finder"
            set a to Finder window
        end tell
        set b to Finder window
        tell application "System Events" to tell process "Finder" to set c to Finder window
        set d to Finder window
    end tell
    set e to Finder window
    """
    let found = tokens(source)
    func kind(after name: String) -> String {
        let index = found.firstIndex(of: "variable:\(name)")!
        return found[index + 2]
    }
    #expect(kind(after: "a") == "variable:Finder")
    #expect(kind(after: "b") == "type:Finder window")
    #expect(kind(after: "c") == "variable:Finder")
    #expect(kind(after: "d") == "type:Finder window")
    #expect(kind(after: "e") == "variable:Finder")
}

/** The name of an application is read as the compiler reads it: without its case, once for a `use` line that is written again. */
@Test func `an application is named in any case, and more than once`() {
    let used = tokens("use application \"finder\"\nuse application \"Finder\"\nuse application \"FINDER\"\nset b to Finder window")
    #expect(used.last == "type:Finder window")
    #expect(tokens("tell application \"FINDER\" to set b to Finder window").last == "type:Finder window")
    #expect(tokens("tell application id \"COM.apple.Finder\" to set b to Finder window").last == "type:Finder window")
    // A name that the text does not close is all of the name.
    #expect(tokens("tell application \"Finder").last == "string:\"Finder")
    checkCover("tell application \"", "an open name")
    checkCover("tell application \"\\", "an open name that ends with an escape")
}

/** A name in bars is on one line: a `\\` takes the character after it, but not the end of the line. */
@Test func `a name in bars does not go on with the next line`() {
    #expect(tokens("|a\\\n|b| c") == ["operator:|", "variable:a", "operator:\\", "variable:|b|", "variable:c"])
    #expect(tokens("|a\\|b| c") == ["variable:|a\\|b|", "variable:c"])
}

/**
 A text that is made to be slow is read in a time that grows as its
 size: signs that nothing closes, and the names of thousands of
 applications. Each of these took minutes, or all of the memory.
 */
@Test(.timeLimit(.minutes(1))) func `a text of open signs and of many applications is read once`() {
    for (name, unit) in [("chevrons", "«"), ("escaped bars", "\\|"), ("bars and escapes", "|\\"), ("bars", "|")] {
        checkCover(String(repeating: unit, count: 50000), name)
    }
    var tells = ""
    var blocks = ""
    for index in 0 ..< 5000 {
        tells += "tell application \"a\(index)\" to x\n"
        blocks += "tell application id \"b.\(index)\"\n"
    }
    checkCover(tells, "tells")
    checkCover(blocks, "blocks")
    checkCover(String(repeating: "use application \"Finder\"\n", count: 5000), "the same use line")
    var uses = ""
    for index in 0 ..< 5000 {
        uses += "use application \"u\(index)\"\n"
    }
    checkCover(uses, "use lines")
}
