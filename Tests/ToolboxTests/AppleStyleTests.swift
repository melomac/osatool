import AppKit
import Carbon
import Foundation
import OSAKit
import OSAToolbox
import Testing
import TestSupport

/**
 The kinds of the tokens, judged by Apple's formatter.

 Script Editor draws each word of a script in one of 18 styles. The
 tool gives a kind to each word of the source it prints. This test
 reads the two for every probe of `testdata/probes` and for the
 showcase (`testdata/showcase.applescript`), and says where a word has
 a kind that its style does not allow:

 ```
 probe ── OSAKit compiles it ──┬──▶ the formatted source ──▶ a style for each word
                               │                                      │
                               │                            the kind fits the style?
                               │                                      │
                               └──▶ the data ── osatool ──▶ a kind for each word
 ```

 The compiler and the formatter work inside the test. No probe is ever
 run. Like the other tests that use Apple's tools, this one runs only
 when the environment variable `OSATOOL_APPLE_TOOLS` is set: the
 compiler reads the dictionary of each application a probe tells, and
 can start it for that.

 ```sh
 OSATOOL_APPLE_TOOLS=1 swift test --filter "Apple"
 ```

 The formatter gives no name of a style with a word. It gives a font
 and a colour. `ASCopySourceAttributes` gives the font and the colour
 of each style, as they are set in Script Editor on this Mac. So a
 style is known by what it looks like, and two styles that look the
 same cannot be told apart: a word of one of them can have a kind of
 the other. The test never changes these settings.
 */
private struct AppleStyle {
    var name: String
    /** The kinds that a word of this style can have. */
    var kinds: Set<SourceToken.Kind>
}

/**
 Apple has one style for a string, one for a number and one for a
 sign. They looked the same on the Mac where the test was written, so
 it is not known which one of the three a number has. The test takes
 the three as one.
 */
private let values: Set<SourceToken.Kind> = [.string, .number, .operator]

/**
 The styles, in the order of the constants `kASSourceStyle…` of
 `AppleScript.h`. A style whose name starts with `Dynamic` is for a
 word of a scripting addition: the tool has one kind for the two.

 A name of the author is a `UserSymbol` for Apple. The tool tells the
 name of a handler from the other names.
 */
private let appleStyles: [AppleStyle] = [
    AppleStyle(name: "UncompiledText", kinds: []),
    AppleStyle(name: "NormalText", kinds: values),
    AppleStyle(name: "LanguageKeyword", kinds: [.keyword]),
    AppleStyle(name: "ApplicationKeyword", kinds: [.parameter]),
    AppleStyle(name: "Comment", kinds: [.comment]),
    AppleStyle(name: "Literal", kinds: values),
    AppleStyle(name: "UserSymbol", kinds: [.variable, .function]),
    AppleStyle(name: "String", kinds: values),
    AppleStyle(name: "EventName", kinds: [.command]),
    AppleStyle(name: "ParameterName", kinds: [.parameter]),
    AppleStyle(name: "Class", kinds: [.type]),
    AppleStyle(name: "Property", kinds: [.property]),
    AppleStyle(name: "EnumValue", kinds: [.constant]),
    AppleStyle(name: "DynamicEventName", kinds: [.command]),
    AppleStyle(name: "DynamicParameterName", kinds: [.parameter]),
    AppleStyle(name: "DynamicClass", kinds: [.type]),
    AppleStyle(name: "DynamicProperty", kinds: [.property]),
    AppleStyle(name: "DynamicEnumValue", kinds: [.constant]),
]

/** What a run of text looks like: its colour and the name of its font. */
private func look(_ attributes: [NSAttributedString.Key: Any]) -> String {
    let colour = (attributes[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB)
    let parts = colour.map { [$0.redComponent, $0.greenComponent, $0.blueComponent].map { Int(($0 * 255).rounded()) } } ?? []
    return "\(parts) \((attributes[.font] as? NSFont)?.fontName ?? "")"
}

/**
 The styles of Script Editor on this Mac, by what each one looks like.
 Two styles that look the same are under one key.
 */
@MainActor
private func stylesByLook(_ language: OSALanguage) throws -> [String: [AppleStyle]] {
    var copied: Unmanaged<CFArray>?
    try #require(unsafe ASCopySourceAttributes(language.componentInstance, &copied) == noErr)
    let found = try #require(unsafe copied?.takeRetainedValue() as? [[String: Any]])
    try #require(found.count == appleStyles.count, "the formatter has \(found.count) styles")
    var styles: [String: [AppleStyle]] = [:]
    for (style, attributes) in zip(appleStyles, found) {
        let key = look(Dictionary(uniqueKeysWithValues: attributes.map { (NSAttributedString.Key($0), $1) }))
        styles[key, default: []].append(style)
    }
    return styles
}

/**
 The words of a text, each with the label of its part of the text.

 A word is a name, a number, a sign, a string, a comment or a raw
 code. `'s` is one word.
 */
private func words<Label>(_ parts: [(label: Label, text: String)]) -> [(text: String, label: Label)] {
    parts.flatMap { part in
        part.text.replacingOccurrences(of: "\r", with: "\n")
            .matches(of: #/(?s)'s\b|«[^»]*»|"(?:[^"\\]|\\.)*"|--[^\n]*|\(\*.*?\*\)|[^\W_]\w*|[^\w\s]/#)
            .map { (String($0.output), part.label) }
    }
}

/**
 The two forms of one script: the styles that Apple's formatter gives,
 and the kinds that the tool gives. `nil` when the compiler refuses the
 source.
 */
@MainActor
private func forms(
    _ source: String, language: OSALanguage, styles: [String: [AppleStyle]],
) throws -> (apple: [(label: [AppleStyle], text: String)], tool: [(label: SourceToken.Kind, text: String)])? {
    let script = OSAScript(source: source, language: language)
    var refused: NSDictionary?
    guard unsafe script.compileAndReturnError(&refused), let formatted = script.richTextSource else {
        return nil
    }
    var apple: [(label: [AppleStyle], text: String)] = []
    unsafe formatted.enumerateAttributes(in: NSRange(location: 0, length: formatted.length)) { attributes, range, _ in
        apple.append((styles[look(attributes)] ?? [], (formatted.string as NSString).substring(with: range)))
    }
    var failed: NSDictionary?
    let data = try #require(unsafe script.compiledData(forType: "scpt", using: [], error: &failed), "\(String(describing: failed))")
    var tool: [(label: SourceToken.Kind, text: String)] = []
    try decompile(data).readTokens { token, text in
        tool.append((token.kind, String(text)))
    }
    return (apple, tool)
}

/**
 The words that do not have the kind of their style, each with the
 reason. A word listed here must still differ: when it does not, the
 test says so. There is none now. A key has this form:

 ```
 "Class for Apple, property for the tool: color"
 ```
 */
private let knownStyleDifferences: [String: String] = [:]

/**
 Each word of the source has the kind of its style in Apple's
 formatter.

 The words of the two texts are put in pairs: the tool does not always
 write a statement as Apple does, and a word that only one text has is
 left out. `'s` is not judged: Apple draws it in the style of the word
 in front of it, and for the tool it is a keyword.

 The pairs are not sure when Apple's text has one word twice in a row
 and the tool's text has it once: `return return` for
 `return «property ret »`. A probe must have another word between the
 two: `return item «property ret » of x`. The end of a line is not a
 word: after a line that ends with `«property ret »`, the next line
 does not start with `return`.

 A word that differs for a reason that is known is in
 `knownStyleDifferences`.

 The test fails too when it could not judge: when the compiler refuses
 too many probes or the showcase, when too few words are in pairs, or
 when too many styles look the same on this Mac.
 */
@MainActor
@Test(.enabled(if: appleToolsEnabled))
func `a word has the kind of its style in Apple's formatter`() throws {
    let language = try #require(OSALanguage(forName: "AppleScript"))
    let styles = try stylesByLook(language)
    #expect(styles.count >= 12, "too many styles look the same on this Mac: \(styles.values.map { $0.map(\.name) })")

    var refused: [String] = []
    var counts = (apple: 0, pairs: 0)
    var wrong: [String: Set<String>] = [:]
    let showcase = try Probe(name: "the showcase", source: TestData.text("showcase.applescript"))
    for probe in probes + [showcase] {
        guard let (apple, tool) = try forms(probe.source, language: language, styles: styles).map({ (words($0.apple), words($0.tool)) }) else {
            refused.append(probe.name)
            continue
        }
        counts.apple += apple.count
        // The words that the two texts have, in the same order.
        var onlyApple: Set<Int> = []
        var onlyTool: Set<Int> = []
        for change in tool.map(\.text).difference(from: apple.map(\.text)) {
            switch change {
            case let .remove(offset, _, _): onlyApple.insert(offset)
            case let .insert(offset, _, _): onlyTool.insert(offset)
            }
        }
        let pairs = zip(apple.indices.filter { !onlyApple.contains($0) }, tool.indices.filter { !onlyTool.contains($0) })
        for (left, right) in pairs {
            counts.pairs += 1
            let (word, found, kind) = (apple[left].text, apple[left].label, tool[right].label)
            if word == "'s" || found.contains(where: { $0.kinds.contains(kind) }) {
                continue
            }
            let style = found.isEmpty ? "no style" : found.map(\.name).joined(separator: " or ")
            wrong["\(style) for Apple, \(kind.rawValue) for the tool: \(word)", default: []].insert(probe.name)
        }
    }
    for (what, places) in wrong.sorted(by: { $0.key < $1.key }) {
        let names = "in \(places.sorted().prefix(6).joined(separator: ", "))"
        if let reason = knownStyleDifferences[what] {
            withKnownIssue("\(reason)") {
                Issue.record("\(what) \(names)")
            }
        } else {
            Issue.record("\(what) \(names)")
        }
    }

    // With `OSATOOL_PROBE`, only some probes are read: the numbers say nothing.
    guard ProcessInfo.processInfo.environment["OSATOOL_PROBE"] == nil else {
        return
    }
    for what in knownStyleDifferences.keys.sorted() where wrong[what] == nil {
        Issue.record("\(what): this difference is not there any more")
    }
    #expect(refused.count * 20 <= probes.count, "the compiler refuses \(refused.count) probes of \(probes.count): \(refused.prefix(12))")
    #expect(!refused.contains(showcase.name), "the compiler refuses the showcase")
    #expect(counts.pairs * 10 >= counts.apple * 9, "\(counts.pairs) words in pairs, of \(counts.apple)")
    #expect(counts.pairs > 10000, "\(counts.pairs) words in pairs")
}
