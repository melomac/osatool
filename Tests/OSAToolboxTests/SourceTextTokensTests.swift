import Foundation
@testable import OSAToolbox
import Testing

/** The tokens of a JavaScript file follow each other, they are all of the text, and a comment and a string have their kinds. */
@Test func `a JavaScript text is cut into tokens that are all of it`() {
    let source = "// say hello\nconst name = \"world\";\napp.displayDialog(`hi ${name}`) /* é */\n"
    let bytes = Array(source.utf8)
    let tokens = sourceTokens(source, language: .javaScript)
    var end = 0
    for token in tokens {
        #expect(token.range.lowerBound == end)
        #expect(!token.range.isEmpty)
        end = token.range.upperBound
    }
    #expect(end == bytes.count)
    let texts = tokens.map { "\($0.kind):\(String(decoding: bytes[$0.range], as: UTF8.self))" }
    #expect(texts.contains("comment:// say hello"))
    #expect(texts.contains("string:\"world\""))
    #expect(texts.contains("comment:/* é */"))
    #expect(sourceTokens("", language: .javaScript).isEmpty)
}

/** The language tells which lexer reads the text: a word of AppleScript is no keyword of JavaScript. */
@Test func `a source text is read in its language`() {
    let source = "tell me to return 1"
    let bytes = Array(source.utf8)
    func kinds(_ language: ScriptLanguage) -> [String] {
        sourceTokens(source, language: language).filter { $0.kind != .plain }.map { "\($0.kind):\(String(decoding: bytes[$0.range], as: UTF8.self))" }
    }
    #expect(kinds(.appleScript).first == "keyword:tell")
    #expect(kinds(.javaScript).first == "variable:tell")
    #expect(kinds(.javaScript).contains("keyword:return"))
    #expect(sourceTokens("", language: .appleScript).isEmpty)
}
