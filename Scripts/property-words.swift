//
// Finds the words of the language table that are properties.
//
//     swiftc Scripts/property-words.swift -o <work folder>/property-words
//     OSATOOL_APPLE_TOOLS=1 <work folder>/property-words Terminology/language.json
//
// It is compiled first: the `swift` command alone does not load the
// frameworks of Apple that it needs.
//
// The language table has the classes and the properties in one list,
// `terms`, and it does not say which word is which. Apple's formatter
// knows: it gives the word of a class one style, and the word of a
// property another one. So each code of the table is compiled alone,
// never run:
//
//     get «class pnam»
//
// The formatter writes it back as `get name`, and the style of `name`
// tells what the code is.
//
// The script prints the list `languageProperties` of
// Sources/Terminology/Language.swift, to copy there. The tool gives a
// word of the language the kind `property` or `type` from that list.
//
// It calls the AppleScript compiler, so it works only with
// OSATOOL_APPLE_TOOLS set, like the tests that call Apple's tools.

import AppKit
import Carbon
import Foundation
import OSAKit

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data("property-words.swift: \(message)\n".utf8))
    exit(1)
}

guard ProcessInfo.processInfo.environment["OSATOOL_APPLE_TOOLS"]?.isEmpty == false else {
    stop("set OSATOOL_APPLE_TOOLS=1 to let the AppleScript compiler run")
}

guard CommandLine.arguments.count == 2 else {
    stop("usage: property-words Terminology/language.json")
}

/** What tells one style from another: the colour and the font. */
func look(_ attributes: [NSAttributedString.Key: Any]) -> String {
    let color = (attributes[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB)
    let font = attributes[.font] as? NSFont
    let components = color.map { [$0.redComponent, $0.greenComponent, $0.blueComponent].map { String(Int(($0 * 255).rounded())) } } ?? []
    return components.joined(separator: ",") + " " + (font?.fontName ?? "")
}

guard let language = OSALanguage(forName: "AppleScript") else {
    stop("no AppleScript component")
}

// The styles of the formatter, in the order of the constants `kASSourceStyle…` of AppleScript.h.
var copied: Unmanaged<CFArray>?
guard ASCopySourceAttributes(language.componentInstance, &copied) == noErr, let styles = copied?.takeRetainedValue() as? [[String: Any]] else {
    stop("the styles of the formatter cannot be read")
}

func looks(_ indexes: [Int]) -> Set<String> {
    Set(indexes.filter { $0 < styles.count }.map { index in
        look(Dictionary(uniqueKeysWithValues: styles[index].map { (NSAttributedString.Key($0.key), $0.value) }))
    })
}

let classLooks = looks([Int(kASSourceStyleClass), Int(kASSourceStyleDynamicClass)])
let propertyLooks = looks([Int(kASSourceStyleProperty), Int(kASSourceStyleDynamicProperty)])
guard classLooks.isDisjoint(with: propertyLooks) else {
    stop("on this Mac a class and a property have the same style: change one of them in the settings of Script Editor")
}

guard
    let data = FileManager.default.contents(atPath: CommandLine.arguments[1]),
    let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
    let terms = file["terms"] as? [[String: String]]
else {
    stop("\(CommandLine.arguments[1]) is not a language table")
}

var properties: [String] = []
for term in terms {
    guard let code = term["code"], let name = term["name"] else {
        continue
    }
    let script = OSAScript(source: "get «class \(code)»", language: language)
    var error: NSDictionary?
    guard script.compileAndReturnError(&error), let source = script.richTextSource else {
        stop("«class \(code)» (\(name)) does not compile")
    }
    // The word is all that follows `get `.
    var found: Set<String> = []
    source.enumerateAttributes(in: NSRange(location: 4, length: source.length - 4)) { attributes, range, _ in
        if !(source.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            found.insert(look(attributes))
        }
    }
    if found.isSubset(of: propertyLooks), !found.isEmpty {
        properties.append(code)
    } else if !found.isSubset(of: classLooks) || found.isEmpty {
        stop("«class \(code)» (\(name)) is written with a style that is not the one of a class or of a property")
    }
}

// The list, as it is written in Language.swift.
var lines: [String] = []
var line = "   "
for code in properties.sorted() {
    let item = " \"\(code)\","
    if line.count + item.count > 116 {
        lines.append(line)
        line = "   "
    }
    line += item
}

lines.append(line)
print("let languageProperties: Set<Code4> = [\n" + lines.joined(separator: "\n") + "\n]")
