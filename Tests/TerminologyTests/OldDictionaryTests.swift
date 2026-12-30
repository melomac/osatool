import Extensions
import Forks
import Foundation
import Terminology
import Testing
import TestSupport

/**
 Tests of the reader of old dictionaries: the `aete` resources of a
 file of the classic Mac OS, or of a Carbon application.

 `aete/Thing.rsrc` is a resource file that Rez made from `Thing.r`
 (see `Scripts/update-aete.sh`). Its resource 0 has one case for each
 rule of the reader. The compiler of Apple was asked what it makes of
 each case, with the file as the resources of an application: the
 words that the tests expect are the words that it printed.
 */

/** The data of one `aete` resource of `Thing.rsrc`. */
private func thing(_ id: Int = 0) throws -> ArraySlice<UInt8> {
    let bytes = try TestData.bytes("aete/Thing.rsrc")
    let file = try #require(ResourceFile(bytes[...]))
    let resource = try #require(file.resources.first { $0.typeText == "aete" && $0.id == id })
    return bytes[resource.data]
}

func bigEndian(_ value: Int, _ width: Int) -> [UInt8] {
    (0 ..< width).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

/**
 Makes an `aete` resource with one suite, which has one class.

 - `text`: the bytes of the name of the class.
 */
private func aete(language: Int = 0, script: Int = 0, _ text: [UInt8], _ code: String) -> [UInt8] {
    /** A text, then one byte more when it ends at an odd place: every text here starts at an even place. */
    func padded(_ text: [UInt8]) -> [UInt8] {
        [UInt8(text.count)] + text + (text.count % 2 == 0 ? [0] : [])
    }
    var bytes: [UInt8] = [1, 0] + bigEndian(language, 2) + bigEndian(script, 2) + bigEndian(1, 2)
    // The suite: its name and its description, its code, its level and its version, no event.
    bytes += [5] + Array("Suite".utf8) + [0, 0] + Array("suit".utf8) + bigEndian(1, 2) + bigEndian(1, 2) + bigEndian(0, 2)
    // One class: its name, its code, no description, no property, no element.
    bytes += bigEndian(1, 2) + padded(text) + Array(code.utf8) + [0, 0] + bigEndian(0, 2) + bigEndian(0, 2)
    // No comparison operator, no enumeration.
    return bytes + bigEndian(0, 2) + bigEndian(0, 2)
}

func aete(language: Int = 0, script: Int = 0, _ word: String, _ code: String) -> [UInt8] {
    aete(language: language, script: script, Array(word.utf8), code)
}

/**
 Makes a resource file: a header of 256 bytes, the data, then the map
 with its three lists.

 - `resources`: for each one, its type, its number, its attributes and
   its data. The resources of a type are together in the file.
 */
func resourceFile(_ resources: [(type: String, id: Int, attributes: UInt8, data: [UInt8])]) -> [UInt8] {
    var types: [String] = []
    for resource in resources where !types.contains(resource.type) {
        types.append(resource.type)
    }
    var data: [UInt8] = []
    var entries: [UInt8] = []
    var references: [UInt8] = []
    for type in types {
        let ofType = resources.filter { $0.type == type }
        // The type, how many resources it has, and the place of its references in the lists.
        entries += Array(type.utf8) + bigEndian(ofType.count - 1, 2) + bigEndian(2 + 8 * types.count + references.count, 2)
        for resource in ofType {
            references += bigEndian(resource.id, 2) + [0xff, 0xff, resource.attributes] + bigEndian(data.count, 3) + [0, 0, 0, 0]
            data += bigEndian(resource.data.count, 4) + resource.data
        }
    }
    let lists = bigEndian(types.count - 1, 2) + entries + references
    let header = bigEndian(256, 4) + bigEndian(256 + data.count, 4) + bigEndian(data.count, 4) + bigEndian(28 + lists.count, 4)
    let map = header + [UInt8](repeating: 0, count: 8) + bigEndian(28, 2) + bigEndian(28 + lists.count, 2) + lists
    return header + [UInt8](repeating: 0, count: 240) + data + map
}

/** Makes a resource file with resources of one type. */
private func resourceFile(type: String = "aete", _ resources: [(id: Int, attributes: UInt8, data: [UInt8])]) -> [UInt8] {
    resourceFile(resources.map { (type, $0.id, $0.attributes, $0.data) })
}

private func resourceFile(_ data: [UInt8]...) -> [UInt8] {
    resourceFile(data.enumerated().map { ($0.offset, 0, $0.element) })
}

/** Makes a MacBinary file of the first form, with a resource fork only. */
func macBinary(name: [UInt8], type: String, creator: String, resources: [UInt8]) -> [UInt8] {
    var header = [UInt8](repeating: 0, count: 128)
    header[1] = UInt8(name.count)
    header.replaceSubrange(2 ..< 2 + name.count, with: name)
    header.replaceSubrange(65 ..< 73, with: Array((type + creator).utf8))
    header.replaceSubrange(87 ..< 91, with: bigEndian(resources.count, 4))
    return header + resources + [UInt8](repeating: 0, count: (128 - resources.count % 128) % 128)
}

/** Makes an AppleDouble file: the Finder information, then the resource fork. */
private func appleDouble(type: String, creator: String, resources: [UInt8]) -> [UInt8] {
    let information = Array((type + creator).utf8) + [UInt8](repeating: 0, count: 24)
    let start = 26 + 2 * 12
    var bytes: [UInt8] = [0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00] + Array("Mac OS X        ".utf8) + bigEndian(2, 2)
    bytes += bigEndian(9, 4) + bigEndian(start, 4) + bigEndian(information.count, 4)
    bytes += bigEndian(2, 4) + bigEndian(start + information.count, 4) + bigEndian(resources.count, 4)
    return bytes + information + resources
}

/** Makes a folder for one test, with files in it. The folder is removed after `body`. */
func withFolder(_ files: [String: [UInt8]], _ body: (String) throws -> Void) throws {
    // The real path: the scan gives the paths of a folder without a link in them.
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("osatool-aete-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    for (path, bytes) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
    }
    try body(root.path)
}

@Test func `an aete resource gives the words that the compiler of Apple reads`() throws {
    let dictionary = try parseAETE(name: "Thing", data: thing())
    #expect(dictionary.name == "Thing")

    let polish = try #require(dictionary.commands["thngplsh"])
    #expect(polish.name == "polish" && polish.hasDirectParameter)
    #expect(polish.parameterOrder == ["quik", "with"])
    #expect(polish.parameters["quik"]?.name == "quickly" && polish.parameters["quik"]?.type == "boolean")
    // The keyword comes twice, as "with" and as "with wax": the first name stays.
    #expect(polish.parameters["with"]?.name == "with" && polish.parameters["with"]?.type == "")
    // The second suite defines the command again: the last definition stays, with its parameters only.
    let tally = try #require(dictionary.commands["thngcwdg"])
    #expect(tally.name == "tally" && !tally.hasDirectParameter)
    #expect(tally.parameterOrder == ["slow"] && tally.parameters["slow"]?.type == "boolean")
    #expect(dictionary.commands.count == 2)

    // The last name of a class and of a property stays: `widget` is `gadget`, and `weight` is `mass`.
    // A class and a property with one code have the name of the class: `label`, not `caption`.
    // A class with a plural name only is named by it: `bolts`.
    #expect(dictionary.terms == ["wdgt": "gadget", "wght": "mass", "fnsh": "finish", "labl": "label", "part": "part", "ptwt": "weight", "bolt": "bolts"])
    #expect(dictionary.classes == ["wdgt": "gadget", "labl": "label", "part": "part", "bolt": "bolts"])
    #expect(dictionary.properties == ["wght", "fnsh", "labl", "ptwt"])
    // The property 'c@#!' gives no word: with the flag plural it marks a plural name, and `<Inheritance>` is no word.
    #expect(dictionary.plurals == ["wdgt": "widgets", "bolt": "bolts"])
    #expect(dictionary.terms["c@#!"] == nil)

    // The last name of an enumerator in its enumeration stays: `red` is `crimson`.
    #expect(dictionary.constants == ["fnshmatt": "matte", "fnshglos": "glossy", "colrcmat": "matte", "colrred ": "crimson", "old matt": "dull"])
    // With no known enumeration, an enumerator has the name of the first enumeration that has it: `matte`, not `dull`.
    #expect(dictionary.enums == ["matt": "matte", "glos": "glossy", "cmat": "matte", "red ": "crimson"])

    // A word compiles to its first code: `weight` to 'wght', and `matte` to 'fnshmatt'.
    #expect(dictionary.secondCodes == ["ptwt"])
    #expect(dictionary.secondConstants == ["colrcmat"])
}

@Test func `the header of an aete resource tells its language`() throws {
    let english = try #require(try AETEHeader(thing(0)))
    #expect(english.isEnglish && english.isRoman && english.language == 0 && english.suites == 2)
    let french = try #require(try AETEHeader(thing(1)))
    #expect(!french.isEnglish && french.isRoman && french.language == 1 && french.suites == 1)
    // Japanese, in the Japanese script: the texts are not in MacRoman.
    let japanese = try #require(AETEHeader(aete(language: 11, script: 1, "x", "clas")))
    #expect(!japanese.isEnglish && !japanese.isRoman)
    #expect(AETEHeader([1, 0, 0, 0, 0, 0, 0]) == nil)
}

@Test func `an aete resource that is cut is refused`() throws {
    let data = try Array(thing())
    // The last byte is not left out here: a resource can end with a byte that only makes its size even.
    for length in 0 ..< data.count - 1 {
        #expect(throws: (any Error).self, "\(length) bytes") {
            try parseAETE(name: "Thing", data: data[..<length])
        }
    }
    do {
        _ = try parseAETE(name: "Thing", data: data[..<100])
        Issue.record("a resource of 100 bytes was read")
    } catch {
        #expect(error.message == "parse Thing aete: the resource ends at byte 100, inside a field")
    }
    // What comes after the last suite is not read.
    let longer = try parseAETE(name: "Thing", data: data + [1, 2, 3])
    #expect(longer.terms.count == 7 && longer.commands.count == 2)
    // The numbers of a resource can ask for more than its size holds: the read ends with the bytes.
    #expect(throws: (any Error).self) { try parseAETE(name: "Thing", data: [1, 0, 0, 0, 0, 0, 0xff, 0xff]) }
    let lists = aete("widget", "wdgt").dropLast(4) + [0xff, 0xff, 0xff, 0xff]
    #expect(throws: (any Error).self) { try parseAETE(name: "Thing", data: lists) }
}

@Test func `a text of an aete resource is read as MacRoman`() throws {
    // "café" and "cafés": the first has an even size, the second an odd one, so only one has a byte after it.
    let even = try parseAETE(name: "Thing", data: aete([0x63, 0x61, 0x66, 0x8e], "cafe"))
    #expect(even.terms == ["cafe": "café"])
    let odd = try parseAETE(name: "Thing", data: aete([0x63, 0x61, 0x66, 0x8e, 0x73], "cafe"))
    #expect(odd.terms == ["cafe": "cafés"])
}

@Test func `scan reads the aete resources of a resource file`() throws {
    try withFolder(["Thing.rsrc": TestData.bytes("aete/Thing.rsrc"), "Thing": TestData.bytes("aete/Thing.rsrc")]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty)
        // In a folder, a file with no resource fork is read for its resources by its name only.
        let dictionary = try #require(result.dictionaries.first)
        #expect(result.dictionaries.count == 1)
        #expect(dictionary.name == "Thing" && dictionary.sources == [folder + "/Thing.rsrc"])
        // The resource 128 is before the resource 0 in the file. The words of the resource 0 stay.
        #expect(dictionary.terms["wdgt"] == "gadget" && dictionary.terms["knob"] == "knob")
        // The resource 1 is in French: it is not read when the file has English ones.
        #expect(dictionary.terms["btn "] == nil)
        #expect(dictionary.commands.count == 2 && dictionary.terms.count == 8)

        // A file that is named is read for its resources, whatever its name.
        let named = scanTerminology(paths: [folder + "/Thing"])
        #expect(named.problems.isEmpty && named.dictionaries.map(\.name) == ["Thing"])
        #expect(named.dictionaries.first?.terms == dictionary.terms)
    }
}

@Test func `scan names an old dictionary after the file that the resources are of`() throws {
    let fork = resourceFile(aete("widget", "wdgt"))
    try withFolder([
        // The name of the file is in the header of a MacBinary file. It has no extension: "2.1" is part of it.
        "saved/copy.bin": macBinary(name: Array("Thing 2.1".utf8), type: "APPL", creator: "thng", resources: fork),
        // "Café", in MacRoman.
        "saved/other.BIN": macBinary(name: [0x43, 0x61, 0x66, 0x8e], type: "APPL", creator: "cafe", resources: fork),
        "double/._Gadget 1.0": appleDouble(type: "APPL", creator: "gdgt", resources: fork),
        "plain/Sprocket.rsrc": fork,
    ]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty)
        #expect(result.dictionaries.map(\.name) == ["Café", "Gadget 1.0", "Sprocket", "Thing 2.1"])
        #expect(result.dictionaries.allSatisfy { $0.terms == ["wdgt": "widget"] && $0.bundleID.isEmpty })
        #expect(result.dictionaries.map(\.sources) == [
            [folder + "/saved/other.BIN"], [folder + "/double/._Gadget 1.0"], [folder + "/plain/Sprocket.rsrc"], [folder + "/saved/copy.bin"],
        ])
    }
}

@Test func `scan reads the resource fork of a file`() throws {
    try withFolder(["Thing 1.0": [], "Notes": Array("no fork".utf8)]) { folder in
        // The system gives the resource fork of a file as a file of its own.
        try Data(resourceFile(aete("widget", "wdgt"))).write(to: URL(fileURLWithPath: folder + "/Thing 1.0/..namedfork/rsrc"))
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty)
        #expect(result.dictionaries.map(\.name) == ["Thing 1.0"])
        #expect(result.dictionaries.first?.terms == ["wdgt": "widget"])
        #expect(result.dictionaries.first?.sources == [folder + "/Thing 1.0"])
    }
}

@Test func `scan chooses the aete resources of a file by their language`() throws {
    let english = aete("widget", "wdgt")
    let french = aete(language: 1, "bidule", "wdgt")
    let japanese = aete(language: 11, script: 1, [0x83, 0x45], "wdgt")
    try withFolder([
        "Both.rsrc": resourceFile(french, english),
        "French.rsrc": resourceFile(french),
        "Mixed.rsrc": resourceFile(japanese, french),
        "Japanese.rsrc": resourceFile(japanese),
    ]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.dictionaries.map(\.name) == ["Both", "French", "Mixed"])
        #expect(result.dictionaries.map { $0.terms["wdgt"] } == ["widget", "bidule", "bidule"])
        #expect(result.problems == ["\(folder)/Japanese.rsrc: no aete resource is in the Roman script, so none is read"])
    }
}

@Test func `scan reads each aete resource by its own rules and keeps the first word of a code`() throws {
    try withFolder([
        // The resource 0 is the one that the compiler of macOS reads: its words come first, wherever it is in the file.
        "Order.rsrc": resourceFile([(128, 0, aete("gizmo", "wdgt")), (0, 0, aete("widget", "wdgt")), (129, 0, aete("knob", "knob"))]),
        "Others.rsrc": resourceFile([(300, 0, aete("first", "wdgt")), (200, 0, aete("second", "wdgt"))]),
    ]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty)
        #expect(result.dictionaries.map(\.terms) == [["wdgt": "widget", "knob": "knob"], ["wdgt": "first"]])
    }
}

@Test func `scan does not read a compressed aete resource`() throws {
    // System 7 can keep the data of a resource compressed: the attribute 1 is set, and the data starts with A8 9F 65 72.
    let compressed: [UInt8] = [0xa8, 0x9f, 0x65, 0x72, 0x00, 0x12, 0x08, 0x01, 0x00, 0x00, 0x00, 0x40, 0x10, 0x00, 0x00, 0x00, 0x00, 0x00]
    try withFolder([
        "One.rsrc": resourceFile([(0, 1, compressed)]),
        "Two.rsrc": resourceFile([(0, 1, compressed), (1, 1, compressed)]),
        // The words that are not compressed are read.
        "Part.rsrc": resourceFile([(0, 1, compressed), (128, 0, aete("widget", "wdgt"))]),
        // The attribute alone does not tell: the data here is plain.
        "Plain.rsrc": resourceFile([(0, 1, aete("gadget", "wdgt"))]),
    ]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.dictionaries.map(\.name) == ["Part", "Plain"])
        #expect(result.dictionaries.map { $0.terms["wdgt"] } == ["widget", "gadget"])
        #expect(result.problems == [
            "\(folder)/One.rsrc: 1 aete resource is compressed, and it is not read",
            "\(folder)/Part.rsrc: 1 aete resource is compressed, and it is not read",
            "\(folder)/Two.rsrc: 2 aete resources are compressed, and they are not read",
        ])
    }
}

@Test func `scan tells what is wrong with a file that has resources`() throws {
    let cut = Array(aete("widget", "wdgt").dropLast(6))
    try withFolder([
        "Cut.rsrc": resourceFile(cut),
        // A resource file with no `aete` resource, and a file that is no resource file.
        "Empty.rsrc": resourceFile(type: "STR ", [(0, 0, [2, 0x68, 0x69])]),
        "Text.rsrc": Array("not a resource file".utf8),
        "._Text": Array("not an AppleDouble file".utf8),
        "notes.txt": Array("not a resource file".utf8),
    ]) { folder in
        // In a folder, only a resource that cannot be read is a problem.
        let result = scanTerminology(paths: [folder])
        #expect(result.dictionaries.isEmpty)
        #expect(result.problems == ["\(folder)/Cut.rsrc: parse Cut aete: the resource ends at byte \(cut.count), inside a field"])

        // A file that is named and gives nothing is a problem.
        let empty = scanTerminology(paths: [folder + "/Empty.rsrc"])
        #expect(empty.dictionaries.isEmpty && empty.problems == ["\(folder)/Empty.rsrc: the file has no aete resource"])
        // A named file with no resources is still told to be no saved file.
        let text = scanTerminology(paths: [folder + "/notes.txt"])
        #expect(text.dictionaries.isEmpty && text.problems.count == 1)
        #expect(text.problems.first?.hasPrefix("\(folder)/notes.txt: parse terminology store: ") == true)
    }
}

/**
 An application of the classic Mac OS takes words from its plug-ins,
 and the files show it by their creator:

 ```
 Applications/
   Thing Folder/
     Thing 2.1                 APPL thng    the application
     Plugins/
       Polisher                PanL thng    → "Thing 2.1"
       Stranger                PanL strg    no application has this creator
   Loose Panel                 PanL thng    no application around it
 System Folder/
   Finder                      FNDR MACS
   Extensions/
     Finder Scripting Extension    fext fsfx    → "Finder"
 ```
 */
@Test func `scan gives the words of a plug-in to its application`() throws {
    func file(_ name: String, _ type: String, _ creator: String, _ word: String, _ code: String) -> [UInt8] {
        macBinary(name: Array(name.utf8), type: type, creator: creator, resources: resourceFile(aete(word, code)))
    }
    try withFolder([
        "Applications/Thing Folder/Thing 2.1.bin": file("Thing 2.1", "APPL", "thng", "widget", "wdgt"),
        "Applications/Thing Folder/Plugins/Polisher.bin": file("Polisher", "PanL", "thng", "polisher", "plsh"),
        // A plug-in does not give another word to a code of the application.
        "Applications/Thing Folder/Plugins/Renamer.bin": file("Renamer", "PanL", "thng", "gizmo", "wdgt"),
        "Applications/Thing Folder/Plugins/Stranger.bin": file("Stranger", "PanL", "strg", "stranger", "strg"),
        "Applications/Loose Panel.bin": file("Loose Panel", "PanL", "thng", "loose", "loos"),
        "System Folder/Finder.bin": file("Finder", "FNDR", "MACS", "trash", "ctrs"),
        "System Folder/Extensions/Finder Scripting Extension.bin": file("Finder Scripting Extension", "fext", "fsfx", "folder", "cfol"),
    ]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty)
        #expect(result.dictionaries.map(\.name) == ["Finder", "Loose Panel", "Stranger", "Thing 2.1"])
        // Only an application has a creator code that a script can name it by.
        #expect(result.dictionaries.map(\.creator) == ["MACS", Code4(), Code4(), "thng"])
        let finder = try #require(result.dictionaries.first)
        #expect(finder.terms == ["ctrs": "trash", "cfol": "folder"])
        #expect(finder.sources == [folder + "/System Folder/Finder.bin", folder + "/System Folder/Extensions/Finder Scripting Extension.bin"])
        let thing = try #require(result.dictionaries.last)
        #expect(thing.terms == ["wdgt": "widget", "plsh": "polisher"])
        #expect(thing.sources == [
            folder + "/Applications/Thing Folder/Thing 2.1.bin",
            folder + "/Applications/Thing Folder/Plugins/Polisher.bin",
            folder + "/Applications/Thing Folder/Plugins/Renamer.bin",
        ])
    }
}

@Test func `scan reads the aete resources of an application bundle`() throws {
    func information(_ name: String, definition: String = "", creator: String = "") -> [UInt8] {
        let key = definition.isEmpty ? "" : "<key>OSAScriptingDefinition</key><string>\(definition)</string>"
        let signature = creator.isEmpty ? "" : "<key>CFBundleSignature</key><string>\(creator)</string>"
        return Array("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>com.example.\(name.lowercased())</string>
        \(key)
        \(signature)
        </dict></plist>
        """.utf8)
    }
    let definition = "<dictionary><suite name=\"s\" code=\"suit\"><class name=\"sprocket\" code=\"sprk\"/></suite></dictionary>"
    try withFolder([
        // A Carbon application has its resources in a file of its bundle.
        "Thing.app/Contents/Info.plist": information("Thing", creator: "thng"),
        "Thing.app/Contents/Resources/Thing.rsrc": resourceFile(aete("widget", "wdgt")),
        // With a scripting definition, the compiler reads that file and nothing else.
        "Modern.app/Contents/Info.plist": information("Modern", definition: "Modern.sdef"),
        "Modern.app/Contents/Resources/Modern.sdef": Array(definition.utf8),
        "Modern.app/Contents/Resources/Modern.rsrc": resourceFile(aete("widget", "wdgt")),
    ]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty)
        #expect(result.dictionaries.map(\.name) == ["Modern", "Thing"])
        #expect(result.dictionaries.map(\.terms) == [["sprk": "sprocket"], ["wdgt": "widget"]])
        #expect(result.dictionaries.map(\.bundleID) == ["com.example.modern", "com.example.thing"])
        // The creator of a bundle is in its `Info.plist`.
        #expect(result.dictionaries.map(\.creator) == [Code4(), "thng"])
    }
}
