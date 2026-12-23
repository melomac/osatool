import Foundation
import OSAToolbox
import Testing
import TestSupport

// A property and a `use` line are no code: the file stores them as
// data, in slots of its blocks. The result of `decompile` tells these
// slots (`DecompileResult.declarationPlaces`), and the tree of the
// file has the object of each slot (`templateTree`). The tests read
// the two, as a program that shows the source beside the bytes does.
//
// A script object that no handler makes is data too: its two lines
// tell the block of the object.

/**
 What the tree of a file shows for a slot of a block: the line of the
 object, or the line of its reference when the object is stored in
 another place. `nil` when the tree has no such block, or no such slot.

 ```
 [1]: user identifier #-58: greeting
 [3]: #32 (already loaded: value block #32, class 177 (Unicode text))
 ```
 */
private func line(of slot: DeclarationPlace.Slot, in tree: TemplateTree) -> String? {
    var rest = tree.nodes
    while let node = rest.popLast() {
        guard node.isSection else {
            continue
        }
        // A block starts with the byte of its kind.
        guard node.range?.lowerBound == slot.block, node.children.first?.label == "Kind" else {
            rest += node.children
            continue
        }
        let prefix = "[\(slot.index)]"
        func isSlot(_ line: TemplateNode) -> Bool {
            line.label == prefix || line.label.hasPrefix(prefix + " ")
        }
        if let object = node.children.first(where: { $0.isSection && isSlot($0) }) {
            return "\(object.label): \(object.value ?? "")"
        }
        let references = node.children.first { $0.isSection && $0.label == "References" }
        return references?.children.first(where: isSlot).map { "\($0.label): \($0.value ?? "")" }
    }
    return nil
}

/** What the tree of a file shows for the block that starts at a place: `value block #5: class 15 (script)`. `nil` when the tree has no block there. */
private func line(ofBlockAt place: Int, in tree: TemplateTree) -> String? {
    var rest = tree.nodes
    while let node = rest.popLast() {
        guard node.isSection else {
            continue
        }
        if node.range?.lowerBound == place, node.children.first?.label == "Kind" {
            return node.value
        }
        rest += node.children
    }
    return nil
}

/**
 The declarations of a script of the test data, each one with its
 text and with the lines of the tree for its slots. The line of a
 script object has the line of its block first.
 */
private func declarations(of path: String) throws -> [(text: String, lines: [String?])] {
    let bytes = try TestData.bytes(path)
    let result = try decompile(bytes)
    let tree = templateTree(bytes)
    let source = result.sourceData
    return result.declarationPlaces.map { place in
        let block = place.block.map { [line(ofBlockAt: $0, in: tree)] } ?? []
        return (String(decoding: source[place.source], as: UTF8.self), block + place.slots.map { line(of: $0, in: tree) })
    }
}

/**
 `comments/layout.scpt` keeps its source text:

 ```
 use framework "Foundation" -- for its text
 use scripting additions # as usual
 use AppleScript version "2.4" (* or later *)
 property p : 1
 property q : 2
 script s
     property n : 0
 ```

 A `use` line is an item of the list of imports. A property is a name
 in the names of its table, and a value in the table: the entry 3 of a
 table has the name 1. The two lines of the script object are its
 block, and its name in the names of the script.
 */
@Test func `a property, a use line and a script object have what stores them`() throws {
    let found = try declarations(of: "comments/layout.scpt")
    // A comment of the source at the end of a line is not in the place of the line.
    #expect(found.map(\.text) == [
        "use framework \"Foundation\"", "use scripting additions", "use AppleScript version \"2.4\"",
        "property p : 1", "property q : 2", "script s", "property n : 0", "end script",
    ])
    let object = ["value block #119: class 15 (script)", "[5]: user identifier #-90: s"]
    #expect(found.map(\.lines) == [
        ["[1]: record #122: 1 binding"],
        ["[2]: record #123: 1 binding"],
        ["[3]: record #124: 1 binding"],
        ["[1]: user identifier #-86: p", "[3]: short integer #-83: 1"],
        ["[2]: user identifier #-87: q", "[4]: short integer #-84: 2"],
        object,
        // The property of the script object is in the table of that object.
        ["[0]: user identifier #-111: n", "[2]: short integer #-110: 0"],
        object,
    ])
}

/**
 `backrefs/script_object_parent.scpt`:

 ```
 script base
     property label : "base"
     …
 end script

 script derived
     property parent : base
     …
 end script
 ```

 Each object has a block of its own, also the one that another object
 names as its parent.
 */
@Test func `two script objects have two blocks`() throws {
    let found = try declarations(of: "backrefs/script_object_parent.scpt")
    #expect(found.map(\.text) == [
        "script base", "property label : \"base\"", "end script",
        "script derived", "property parent : base", "end script",
    ])
    let lines = found.map(\.lines)
    #expect(lines[0] == lines[2] && lines[3] == lines[5] && lines[0] != lines[3])
    #expect(lines[0].count == 2 && lines[0][0]?.hasSuffix("class 15 (script)") == true && lines[0][1]?.hasSuffix(": base") == true)
    #expect(lines[3].count == 2 && lines[3][0]?.hasSuffix("class 15 (script)") == true && lines[3][1]?.hasSuffix(": derived") == true)
}

/**
 `uses/library-parent.scpt`:

 ```
 use tools : script "Lib2"
 property parent : tools

 script s
     property parent : tools
 ```

 A library with a name is stored two times: as an item of the list of
 imports, and as a property of that name. The value of `property
 parent` is not in the table: the block of the script has a slot for
 it. Here the two scripts have the same parent, which the file stores
 one time, and names again.
 */
@Test func `a library with a name and a parent have their slots`() throws {
    let found = try declarations(of: "uses/library-parent.scpt").filter { !$0.text.hasSuffix("script s") && $0.text != "end script" }
    #expect(found.map(\.text) == ["use tools : script \"Lib2\"", "property parent : tools", "property parent : tools"])
    #expect(found.map(\.lines) == [
        [
            "[1]: record #11: 1 binding",
            "[1]: user identifier #-7: tools",
            "[3]: #1 (already loaded: value block #1, class 20 (a reference to))",
        ],
        ["[2]: code identifier #-8: 'pare'", "[4]: nil #-5", "[3] parent: value block #1: class 20 (a reference to)"],
        ["[0]: code identifier #-18: 'pare'", "[2]: nil #-17", "[3] parent: #1 (already loaded: value block #1, class 20 (a reference to))"],
    ])
}

/** A script object that a handler makes is code, and so is its property: they are places of the code. */
@Test func `a script object that a handler makes is no declaration`() throws {
    let result = try decompile(TestData.bytes("comments/run_only_script_object.scpt"))
    #expect(result.source.contains("script counter") && result.source.contains("property n : start"))
    #expect(result.declarationPlaces.isEmpty)
    #expect(placedTexts(result).contains { $0.place.kind == .statement && $0.text == "property n : start" })
}

/**
 What a program that shows the source beside the bytes needs: each
 declaration is a line of its own, no place of the code is one, and
 the tree of the file has every slot.
 */
@Test func `every slot of a declaration is in the tree of the file`() throws {
    var checked = 0
    for path in compiledFixturePaths {
        let input = try TestData.bytes(path)
        guard let result = try? decompile(input), result.language == .appleScript, let range = result.scriptRange else {
            continue
        }
        let places = result.declarationPlaces
        guard !places.isEmpty else {
            continue
        }
        let tree = templateTree(Array(input[range]))
        let source = result.sourceData
        var end = 0
        // The lines of the script objects: `script x` opens one, and `end script` has the same block.
        var open: [Int] = []
        for place in places {
            let text = String(decoding: source[place.source], as: UTF8.self)
            // In the order of the text, one after the other.
            #expect(place.source.lowerBound >= end, "\(path): \(text)")
            end = place.source.upperBound
            if let block = place.block {
                #expect(text == "script" || text.hasPrefix("script ") || text == "end script", "\(path): \(text)")
                #expect(line(ofBlockAt: block, in: tree)?.hasSuffix("(script)") == true, "\(path): \(text), the block at \(block)")
                if text == "end script" {
                    #expect(open.popLast() == block, "\(path): \(text), the block at \(block)")
                } else {
                    open.append(block)
                }
            } else {
                #expect(text.hasPrefix("use ") || text.hasPrefix("property "), "\(path): \(text)")
                #expect(!place.slots.isEmpty, "\(path): \(text)")
            }
            for slot in place.slots {
                #expect(line(of: slot, in: tree) != nil, "\(path): \(text), slot \(slot.index) of the block at \(slot.block)")
            }
        }
        #expect(open.isEmpty, "\(path)")
        let declared = Set(places.map(\.source))
        #expect(!result.codePlaces.contains { declared.contains($0.source) }, "\(path)")
        checked += places.count
    }
    #expect(checked > 100)
}

/** The line `#!/usr/bin/osascript` in front of a script is part of the file: the place of a block counts it. */
@Test func `a slot counts the hashbang line`() throws {
    let data = try TestData.bytes("comments/layout.scpt")
    let line = Array("#!/usr/bin/osascript\n".utf8)
    let plain = try decompile(data)
    let result = try decompile(line + data)
    #expect(result.source == plain.source)
    #expect(plain.declarationPlaces.count == 8)
    #expect(result.declarationPlaces == plain.declarationPlaces.map { place in
        DeclarationPlace(
            source: place.source, slots: place.slots.map { DeclarationPlace.Slot(block: $0.block + line.count, index: $0.index) },
            block: place.block.map { $0 + line.count },
        )
    })
}

@Test func `a source that the printer did not write has no declarations`() throws {
    var result = try decompile(TestData.bytes("comments/layout.scpt"))
    #expect(!result.declarationPlaces.isEmpty)
    result.source += "\n"
    #expect(result.declarationPlaces.isEmpty)
    #expect(DecompileResult(source: "property p : 1").declarationPlaces.isEmpty)
    // A JavaScript for Automation script holds its source text, and no table of properties.
    #expect(try decompile(TestData.bytes("jxa/hello.scpt")).declarationPlaces.isEmpty)
}
