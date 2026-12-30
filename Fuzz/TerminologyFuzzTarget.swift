import Extensions
import Forks
import Foundation
import OSAToolbox
import Terminology

/**
 The entry point libFuzzer calls for the second target: the readers of
 terminology files.

 `osatool terminology learn` reads files that the user names, and they
 can come from anywhere: the definitions inside an application, or a
 terminology file that was saved before. Each input is given to every
 reader:

 ```
 input ─┬─ TerminologyStore        a saved file: JSON, compact JSON, or a zlib stream
        ├─ TerminologyDictionary   the same file, as a program that shows its words reads it
        ├─ parseLanguageDefinition  the language file
        ├─ parseSDEF                an XML scripting definition
        ├─ parseScriptSuite         the older pair of property lists
        ├─ parseAETE                an old dictionary: the data of an `aete` resource,
        │                           and each `aete` resource of a resource file
        └─ ClassicIcon              the icon of an old application: a PNG picture of a
                                    saved file, and the icon resources of a resource file
 ```

 A store that is read is written again in its three forms and read
 back, and its dictionaries are added to a registry, as `decompile`
 does with a saved file. The registry is then asked for the words
 inside a `tell` block for each application, and for those of a script
 with a `use application` line for each one, with and without the
 scripting additions.

 The files that a definition includes are not read, but the path of
 each one is worked out, as `learn` does before it reads one.

 The old dictionaries of an input are merged and added to a registry,
 as `learn` and `decompile` do with them. An icon that is read is
 written as a PNG picture and read back.

 An input a reader rejects with an error is fine. Only a crash, a run
 that takes too long, or too much memory is a finding.

 The readers use Foundation, whose objects are freed when an
 autorelease pool ends. libFuzzer calls this function millions of times
 from one loop with no pool, so each call has its own: without it the
 memory only grows, and libFuzzer reports it as a finding.
 */
@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzTerminologyInput(_ start: UnsafePointer<UInt8>?, _ count: Int) -> CInt {
    let input = if let start = unsafe start, count > 0 {
        unsafe Data(bytes: start, count: count)
    } else {
        Data()
    }
    autoreleasepool { readTerminology(input) }
    return 0
}

/** Gives one input to every reader. */
private func readTerminology(_ input: Data) {
    if let store = try? TerminologyStore(data: input) {
        let readable = store.data()
        let compact = store.data(compact: true)
        // What the tool wrote, the tool reads: a failure here is a finding.
        guard
            let again = try? TerminologyStore(data: compact),
            again.data() == readable,
            let stream = try? compact.zlibCompressed(),
            (try? TerminologyStore(data: stream))?.data() == readable
        else {
            fatalError("a store that was read is not read back the same")
        }
        var registry = Registry()
        var applications: [ApplicationName] = []
        for dictionary in store.dictionaries {
            registry.add(dictionary)
            applications.append(.name(dictionary.name))
            applications.append(.identifier(dictionary.bundleID))
        }
        // Added a second time: a dictionary whose name is there already only fills what has no word.
        for dictionary in store.dictionaries {
            registry.add(dictionary)
        }
        for application in applications {
            _ = registry.scoped(to: application)
        }
        _ = registry.using(applications)
        _ = registry.using(applications, scriptingAdditions: false)
        // A script that names each application by another name, with its creator code. Its codes choose between two dictionaries of one code.
        let named = registry.naming(store.dictionaries.map { ("another " + $0.name, $0.creator) }) {
            ScriptCodes(
                codes: Set(store.dictionaries.flatMap { $0.terms.keys.prefix(4) }),
                pairs: Set(store.dictionaries.flatMap { $0.commands.keys.prefix(4) }),
            )
        }
        for dictionary in store.dictionaries {
            _ = named.scoped(to: .name("another " + dictionary.name))
        }
    }
    // A program lists the words of each dictionary of a saved file, and it makes a terminology of them.
    if let dictionaries = try? TerminologyDictionary.saved(in: input) {
        for dictionary in dictionaries {
            _ = (dictionary.name, dictionary.bundleIdentifier, dictionary.sources, dictionary.isLanguage, dictionary.isScriptingAddition)
            _ = dictionary.entries
        }
        _ = ScriptingTerminology(dictionaries).dictionaryNames
        _ = try? TerminologyDictionary.data(saving: dictionaries)
    }
    _ = try? parseLanguageDefinition(input)
    if let definition = try? parseSDEFDocument(name: "fuzz", data: input) {
        for href in definition.includes {
            _ = href.includedDefinitionPath(from: "/tmp/fuzz.sdef")
        }
    }
    _ = try? parseScriptSuite(name: "fuzz", suite: input, terminology: input)
    // An old dictionary: the input itself, then each `aete` resource when the input is a resource file.
    let bytes = [UInt8](input)
    var resources = [bytes[...]]
    var icons = [ClassicIcon(png: input)]
    if let file = ResourceFile(bytes[...]) {
        resources += file.resources.filter { $0.typeText == "aete" }.map { bytes[$0.data] }
        // The icon of an application, and the icon of a file of the first type that the input names.
        icons.append(ClassicIcon(of: file, in: bytes, type: nil))
        icons.append(ClassicIcon(of: file, in: bytes, type: bytes.count >= 4 ? Code4(bytes: bytes[0 ..< 4]) : nil))
    }
    for icon in icons.compactMap(\.self) {
        // What the tool wrote, the tool reads: a failure here is a finding.
        guard let picture = try? icon.png(), picture.count <= ClassicIcon.maximumPNGSize, ClassicIcon(png: picture) == icon else {
            fatalError("an icon that was read is not read back the same")
        }
    }
    var old = ScriptingDictionary(name: "fuzz")
    for resource in resources {
        _ = AETEHeader(resource)
        if let dictionary = try? parseAETE(name: "fuzz", data: resource) {
            old.merge(dictionary)
        }
    }
    var registry = Registry()
    registry.add(old)
    _ = registry.scoped(to: .name("fuzz"))
}
