import AST
import Decompilation
import FAS
import Foundation
import OSAToolbox
import Testing
import TestSupport

/**
 The forms that the stored source of an editable script gives to an
 expression (`ExpressionForm`) are data of the file. A file made by
 hand can give any form to any expression. So the printer must use a
 form only where the text still compiles to the same code.

 These tests ask Apple's compiler. For each compiled probe and each
 fixture, the tool prints the source many times, each time with one
 form given to every expression that can take it:

 ```
 script ── osatool ──────────────────▶ text      ── osacompile -x ──▶ a.scpt
 script ── osatool, one form forced ──▶ another text ── osacompile -x ──▶ b.scpt
                                                      the same data as a.scpt?
 ```

 A text that is the same as the first one is not compiled again. Like
 every test that uses Apple's tools, these run only when the environment
 variable `OSATOOL_APPLE_TOOLS` is set. Nothing is ever run.
 */
private let forcedForms: [(name: String, forms: [ExpressionForm])] = [
    ("the", [.article]),
    ("plural", [.every(isPlural: true)]),
    ("every", [.every(isPlural: false)]),
    ("x's y", [.container(.possessive)]),
    ("y in x", [.container(.inside)]),
    ("my, its", [.possessive]),
    ("is equal to", [.comparison(.words)]),
    ("is", [.comparison(.short)]),
    ("is not", [.comparison(.other)]),
    ("comes before", [.comparison(.order)]),
    ("does not contain", [.joinedNot]),
    ("first", [.index(.word)]),
    ("1st", [.index(.number)]),
    ("front", [.index(.front)]),
    ("back", [.index(.back)]),
    ("all, with words", [.article, .every(isPlural: true), .container(.possessive), .possessive, .comparison(.words), .joinedNot, .index(.word)]),
    ("all, with short words", [.article, .every(isPlural: true), .container(.inside), .possessive, .comparison(.short), .joinedNot, .index(.number)]),
    ("all, with other words", [.article, .every(isPlural: true), .container(.possessive), .possessive, .comparison(.other), .joinedNot, .index(.front)]),
    ("all, with words of order", [.article, .every(isPlural: true), .container(.inside), .possessive, .comparison(.order), .joinedNot, .index(.back)]),
]

/** What the forced forms show for one script: nothing, or each text that compiles to other code, or that does not compile. */
private func forcedDifferences(_ script: [UInt8]) throws -> [String] {
    let plain = try decompile(script).source
    var texts: [(name: String, text: String)] = []
    for (name, forms) in forcedForms {
        var options = DecompileOptions()
        options.forcedForms = forms
        let text = try decompile(script, options: options).source
        if text != plain, !texts.contains(where: { $0.text == text }) {
            texts.append((name, text))
        }
    }
    guard !texts.isEmpty else {
        return []
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-forms-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func outline(_ text: String) throws -> [Substring]? {
        let source = folder.appendingPathComponent("text.applescript")
        let output = folder.appendingPathComponent("text.scpt")
        try Data(text.utf8).write(to: source)
        guard try osacompile(source, to: output, runOnly: true).status == 0 else {
            return nil
        }
        return try FAS.parse([UInt8](Data(contentsOf: output)), options: ParseOptions()).outline(comparable: true).split(separator: "\n")
    }
    // A text that does not compile without the forms says nothing of them.
    guard let want = try outline(plain) else {
        return []
    }
    var found: [String] = []
    for (name, text) in texts {
        // The lines that the forms changed.
        let changed = zip(lines(plain), lines(text)).filter { $0 != $1 }.map { "\($0.trimmingCharacters(in: .whitespaces))  =>  \($1.trimmingCharacters(in: .whitespaces))" }
        guard let got = try outline(text) else {
            found.append("FORM \(name): the text does not compile: " + changed.joined(separator: " | "))
            continue
        }
        if got != want {
            found.append("FORM \(name): the text compiles to other code: " + changed.joined(separator: " | "))
        }
    }
    return found
}

/** The compiled scripts of `testdata` that have a source: the fixtures of each folder, and the showcase. */
private let formFixtures: [String] = ["compiled", "backrefs", "comments", "the"].flatMap { folder in
    ((try? TestData.names(in: folder, suffix: ".scpt")) ?? []).map { "\(folder)/\($0).scpt" }
} + ["showcase.scpt", "demo.scpt"]

@Test(.enabled(if: appleToolsEnabled), arguments: formFixtures)
func `a form of the stored source does not change the code of a fixture`(fixture: String) throws {
    for difference in try forcedDifferences(TestData.bytes(fixture)) {
        Issue.record("\(difference)")
    }
}

@Test(.enabled(if: appleToolsEnabled), arguments: compiledProbes)
func `a form of the stored source does not change the code of a probe`(probe: Probe) throws {
    let script = try #require(Data(base64Encoded: probe.source, options: .ignoreUnknownCharacters))
    for difference in try forcedDifferences([UInt8](script)) {
        Issue.record("\(difference)")
    }
}
