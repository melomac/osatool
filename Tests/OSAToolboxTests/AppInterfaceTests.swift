import Foundation
import OSAToolbox
import Testing
import TestSupport

/**
 What Script Decompiler app reads of the library, as it reads it:
 this file imports only `OSAToolbox` (and the helper that finds the
 test files), so a name that is not `public` any more does not compile
 here.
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
    // A line that is no code, with the slots of the file that store it.
    if let declared = result.declarationPlaces.first, let slot = declared.slots.first {
        #expect(DeclarationPlace(source: declared.source, slots: declared.slots, block: declared.block) == declared)
        #expect(DeclarationPlace.Slot(block: slot.block, index: slot.index) == slot)
    }

    // The listing: the function of the place, and the kinds of its parts.
    let listing = try disassemble(bytes)
    #expect(listing.functions.contains { $0.codeOffset == place.function })
    var kinds: Set<SourceToken.Kind> = []
    listing.readTokens { token, _ in
        kinds.insert(token.kind)
    }
    #expect(kinds.count > 1)
    // Each token of the listing names its instruction, which leads to the bytes of the file.
    var offsets: Set<Int> = []
    listing.readParts { token, text, part in
        guard let part, part.kind == .offset, let index = part.instruction, let code = listing.functions[part.function].codeOffset else {
            return
        }
        let instruction = (part.isHidden ? listing.functions[part.function].hiddenInstructions : listing.functions[part.function].instructions)[index]
        #expect(token.kind == .comment && Int(text, radix: 16) == instruction.offset)
        offsets.insert(code + instruction.offset)
        #expect(code + instruction.offset + instruction.byteCount <= bytes.count)
    }
    #expect(offsets.contains(place.bytes.lowerBound))
    #expect(ListingPart(kind: .operand(0), function: 0, instruction: 0).isHidden == false)
    #expect(listing.functions.contains { $0.instructions.contains { $0.operands.first?.kind == .literalIndex } })

    // The tree: the lines around the bytes of the place, and the kinds of their texts.
    let tree = templateTree(bytes)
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

/** A script that carries another one: the tree of all of them, and each one read by its place in the tree. */
@Test func `the app reads the scripts that a script carries with what the library makes public`() throws {
    let bytes = try TestData.bytes("seccon.scpt")
    let tree = try carriedScripts(of: bytes, options: DecompileOptions())
    #expect(tree.size == bytes.count && tree.language == .appleScript)
    // The script is a loader: the library opens the one that it runs by itself.
    #expect(tree.opened == 0 && !tree.isDataAlone && !tree.isCut)
    let carried = try #require(tree.carried.first)
    #expect(carried == CarriedScript(size: carried.size, language: .appleScript))
    #expect(carried.carried.isEmpty && carried.opened == nil)
    #expect(maximumCarriedDepth > 0 && maximumCarriedScripts > 0)

    var options = DecompileOptions()
    options.carriedPath = []
    let loader = try decompile(bytes, options: options)
    #expect(loader.scriptRange == 0 ..< bytes.count)
    options.carriedPath = [0]
    let inner = try decompile(bytes, options: options)
    #expect(inner.scriptRange?.count == carried.size)
    #expect(try inner.source == decompile(bytes).source && inner.source != loader.source)
}

/** A file that holds a text and no compiled script: the kinds of its words, and the text that another file wraps. */
@Test func `the app reads a source text with what the library makes public`() {
    #expect(sourceTokens("tell me to return 1", language: .appleScript).first?.kind == .keyword)
    #expect(sourceTokens("return 1", language: .javaScript, terminology: nil).first?.kind == .keyword)
    #expect(wrappedText(atPath: TestData.url("demo.scpt").path) == nil)
    let wrapped = WrappedText(name: "hello.js", bytes: [1])
    #expect(wrapped.name == "hello.js" && wrapped.bytes == [1])
}

/** The dictionaries: their words to show, the ones that a script is read with, and a file to keep them in. */
@Test func `the app shows and chooses the dictionaries with what the library makes public`() throws {
    let builtIn = try TerminologyDictionary.builtIn()
    #expect(builtIn.first?.isLanguage == true)
    #expect(builtIn.dropFirst().first?.isScriptingAddition == true)
    #expect(builtIn.count(where: \.isLanguage) == 1)
    #expect(try Set(builtIn.map(\.name)).isSuperset(of: ScriptingTerminology.builtIn().dictionaryNames.filter { $0 != "Standard Additions" }))

    // The words of a dictionary, each with its code.
    let finder = try #require(builtIn.first { $0.name == "Finder" })
    #expect(finder.bundleIdentifier == "com.apple.finder")
    #expect(finder.sources.first?.hasSuffix("Finder.sdef") == true)
    let entries = finder.entries
    #expect(entries == entries.sorted { $0.name.lowercased() < $1.name.lowercased() })
    #expect(entries.contains(TerminologyEntry(kind: .type, name: "folder", code: "cfol", detail: "plural: folders")))
    #expect(entries.contains(TerminologyEntry(kind: .property, name: "desktop", code: "desk")))
    #expect(entries.contains(TerminologyEntry(kind: .command, name: "sort", code: "DATASORT", detail: "direct parameter, by")))
    #expect(entries.contains { $0.kind == .parameter && $0.name == "by" && $0.detail.hasPrefix("of sort") })
    #expect(entries.contains { $0.kind == .constant && $0.code.count == 8 })
    let language = try #require(builtIn.first)
    #expect(language.entries.contains(TerminologyEntry(kind: .keyword, name: "tell")))
    #expect(Set(TerminologyEntry.Kind.allCases.map(\.rawValue)).subtracting(SourceToken.Kind.allCases.map(\.rawValue)) == ["term"])

    // A script is read with the dictionaries that are chosen.
    let script = try TestData.bytes("compiled/application_target.scpt")
    let all = try decompile(script, options: DecompileOptions(terminology: ScriptingTerminology(builtIn))).source
    #expect(try all == decompile(script).source)
    #expect(all.contains("name of desktop"))
    let withoutFinder = builtIn.filter { $0.name != "Finder" }
    let raw = try decompile(script, options: DecompileOptions(terminology: ScriptingTerminology(withoutFinder))).source
    #expect(!raw.contains("desktop") && raw.contains("desk»"))
    // The listing names a command with the dictionaries that are chosen too.
    let additions = try TestData.bytes("compiled/code_point_additions.scpt")
    let withoutAdditions = ScriptingTerminology(builtIn.filter { !$0.isScriptingAddition })
    var comments = ""
    try disassemble(additions, options: DisassembleOptions(terminology: withoutAdditions)).readTokens { comments += $1 }
    var named = ""
    try disassemble(additions, options: DisassembleOptions(terminology: ScriptingTerminology(builtIn))).readTokens { named += $1 }
    #expect(named.contains("do shell script") && !comments.contains("do shell script"))

    // What is learned from the files of an application, kept in a file, and read again.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-app-interface-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    var learned: [TerminologyDictionary] = []
    for (folder, word) in [("One", "counter top"), ("Two", "work surface")] {
        let resources = root.appendingPathComponent("\(folder)/Finder.app/Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let definition = #"<dictionary><suite name="S" code="SSSS"><class name="thing" code="thng"><property name="\#(word)" code="desk"/></class></suite></dictionary>"#
        try Data(definition.utf8).write(to: resources.appendingPathComponent("Finder.sdef"))
        // Each application is read in a call of its own: two of one name stay two.
        let scan = TerminologyDictionary.learned(from: [root.appendingPathComponent("\(folder)/Finder.app").path])
        #expect(scan.problems.isEmpty)
        learned += scan.dictionaries
    }
    #expect(learned.map(\.name) == ["Finder", "Finder"])
    #expect(TerminologyDictionary.learned(from: [root.appendingPathComponent("Missing.app").path]).problems.count == 1)
    for (compact, compressed) in [(false, false), (true, true)] {
        let kept = try TerminologyDictionary.saved(in: TerminologyDictionary.data(saving: learned, compact: compact, compressed: compressed))
        #expect(kept.map(\.name) == ["Finder", "Finder"])
        #expect(kept.map(\.sources) == learned.map(\.sources))
        #expect(kept.map(\.entries) == learned.map(\.entries))
    }
    #expect(throws: (any Error).self) { try TerminologyDictionary.saved(in: Data("{".utf8)) }

    // The first of two dictionaries of one name gives its words: the other one gives them when the first is left out.
    for (chosen, word) in [(learned, "counter top"), (Array(learned.dropFirst()), "work surface")] {
        let source = try decompile(script, options: DecompileOptions(terminology: ScriptingTerminology(withoutFinder + chosen))).source
        #expect(source.contains("name of \(word)"), "\(source)")
    }
}

@Test func `the app gets the icon of an application of the classic Mac OS as a PNG picture`() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-app-icon-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // The resources of an application that does not exist, with words and an icon.
    try Data(contentsOf: TestData.url("aete/Thing.rsrc")).write(to: root.appendingPathComponent("Thing.rsrc"))
    let scan = TerminologyDictionary.learned(from: [root.path])
    #expect(scan.problems.isEmpty && scan.dictionaries.map(\.name) == ["Thing"])
    let picture = try #require(scan.dictionaries.first?.iconPNG)
    #expect(picture.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))

    // The saved file keeps the picture, in each of its forms.
    for (compact, compressed) in [(false, false), (true, true)] {
        let kept = try TerminologyDictionary.saved(in: TerminologyDictionary.data(saving: scan.dictionaries, compact: compact, compressed: compressed))
        #expect(kept.map(\.iconPNG) == [picture])
    }
    // An application of today has its icon in its bundle: its dictionary keeps none.
    #expect(try TerminologyDictionary.builtIn().allSatisfy { $0.iconPNG == nil })
}
