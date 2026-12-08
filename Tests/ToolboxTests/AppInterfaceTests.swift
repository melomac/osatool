import Foundation
import OSAToolbox
import Testing
import TestSupport

/**
 What the app reads of the library, as the app reads it: this file
 imports only `OSAToolbox` (and the helper that finds the test files),
 so a name that is not `public` any more does not compile here. The
 names are public on the branch `app` only.
 */
@Test func `the app reads a script with what the library makes public`() throws {
    let url = TestData.url("demo.scpt")
    let container = ScriptContainer(examining: url.path)
    let script = try #require(container.defaultScript ?? container.scripts.first)
    #expect(script.isMain)
    #expect(script.name == ".")
    #expect(script.language == .appleScript)
    let bytes = try script.bytes()
    #expect(bytes.count == script.size)

    // The source, with the place of the code of each statement.
    let result = try decompile(bytes)
    // The file was saved as run-only: it keeps no source text.
    #expect(result.isRunOnly)
    #expect(result.scriptRange == 0 ..< bytes.count)
    let place = try #require(result.codePlaces.first { $0.kind == .statement })
    #expect(place.bytes == place.function + place.code.lowerBound ..< place.function + place.code.upperBound)
    #expect(CodePlace(kind: place.kind, source: place.source, function: place.function, code: place.code) == place)

    // The listing: the function of the place, and the kinds of its parts.
    let listing = try disassemble(bytes)
    #expect(listing.functions.contains { $0.codeOffset == place.function })
    var kinds: Set<SourceToken.Kind> = []
    listing.readTokens { token, _ in
        kinds.insert(token.kind)
    }
    #expect(kinds.count > 1)

    // The tree: the lines around the bytes of the place, and the kinds of their texts.
    let tree = try templateTree(bytes)
    #expect(tree.error == nil)
    #expect(tree.count >= tree.nodes.count)
    let node = try #require(tree.path(to: place.bytes.lowerBound ..< place.bytes.lowerBound + 1).last)
    #expect(node.range?.contains(place.bytes.lowerBound) == true)
    #expect(node.children.isEmpty || node.isSection || !node.isCollapsed)
    #expect(TemplateSyntax.label(node.label).map(\.text).joined() == node.label)
    #expect(!TemplateSyntax.value(node.value ?? "x", label: node.label).isEmpty)
    #expect(!TemplateTree.preview(of: 0 ..< 4, in: bytes).isEmpty)
    let made = TemplateTree(nodes: [TemplateNode(label: "Note", value: nil, range: nil)], count: 1)
    #expect(made.nodes.first?.label == "Note")
    #expect(TemplateSyntax.Piece(text: "x", kind: .plain).kind == .plain)
}

/** A file that holds a text and no compiled script: the kinds of its words, and the text that another file wraps. */
@Test func `the app reads a source text with what the library makes public`() {
    #expect(sourceTokens("tell me to return 1", language: .appleScript).first?.kind == .keyword)
    #expect(sourceTokens("return 1", language: .javaScript, terminology: nil).first?.kind == .keyword)
    #expect(wrappedText(atPath: TestData.url("demo.scpt").path) == nil)
    let wrapped = WrappedText(name: "hello.js", bytes: [1])
    #expect(wrapped.name == "hello.js" && wrapped.bytes == [1])
}
