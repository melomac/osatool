import Extensions
import Foundation
import Terminology

/**
 One dictionary of a terminology: the words of the language, of a
 scripting addition or of an application. A program shows the words of
 a dictionary, and it chooses the dictionaries that `decompile` and
 `disassemble` use:

 ```swift
 let builtIn = try TerminologyDictionary.builtIn()
 let learned = TerminologyDictionary.learned(from: ["/Applications/Pages.app"])

 // The terminology of the tool without its dictionary of Finder, and with what was learned.
 let chosen = builtIn.filter { $0.name != "Finder" } + learned.dictionaries
 var options = DecompileOptions()
 options.terminology = ScriptingTerminology(chosen)

 // What was learned is kept in a file, as `osatool terminology learn` keeps it.
 try TerminologyDictionary.data(saving: learned.dictionaries).write(to: file)
 let kept = try TerminologyDictionary.saved(in: Data(contentsOf: file))
 ```

 `ScriptingTerminology.learn(from:)` and `add(_:)` add dictionaries to
 a terminology, and they take none out. With a list of dictionaries, a
 program leaves one out: the next dictionary with its name then gives
 its words (see `ScriptingTerminology.init(_:)`).

 It is public for Script Decompiler app.
 */
public struct TerminologyDictionary: Sendable {
    package var dictionary: ScriptingDictionary

    package init(_ dictionary: ScriptingDictionary) {
        self.dictionary = dictionary
    }

    /**
     The name of the dictionary. For an application, it is the name
     that a script writes: `Finder` in `tell application "Finder"`.
     */
    public var name: String {
        self.dictionary.name
    }

    /** The bundle identifier of the application, like `com.apple.finder`. Empty when the dictionary has none. */
    public var bundleIdentifier: String {
        self.dictionary.bundleID
    }

    /** The files that the words were read from: the file of the application first, then the files that it includes. */
    public var sources: [String] {
        self.dictionary.sources
    }

    /**
     The icon of the application as a PNG picture of 32 by 32 points,
     for a dictionary that was read from the resources of an
     application of the classic Mac OS. `nil` for every other
     dictionary: a program asks the system for the icon of an
     application that is on the Mac.

     The picture is always one that this library wrote, also for a
     dictionary of a saved file: see `ClassicIcon.init(png:)`.
     */
    public var iconPNG: Data? {
        try? self.dictionary.icon?.png()
    }

    /** True for the dictionary of the AppleScript language. */
    public var isLanguage: Bool {
        self.dictionary.name == languageDictionaryName
    }

    /** True for a scripting addition, like Standard Additions: a script can use its words everywhere, not only in a `tell` block. */
    public var isScriptingAddition: Bool {
        self.dictionary.isScriptingAddition
    }

    /**
     Every word of the dictionary, with its code (see
     `TerminologyEntry`). The entries are sorted by name, without the
     case of the letters, and they are made again at each call.
     */
    public var entries: [TerminologyEntry] {
        let words = self.dictionary
        var entries = words.keywords.map { TerminologyEntry(kind: .keyword, name: $0) }
        for command in words.commands.values {
            let labels = command.parameterOrder.compactMap { command.parameters[$0]?.name }
            let parts = (command.hasDirectParameter ? ["direct parameter"] : []) + labels
            entries.append(TerminologyEntry(kind: .command, name: command.name, code: command.code.text, detail: parts.joined(separator: ", ")))
            for code in command.parameterOrder {
                guard let parameter = command.parameters[code] else {
                    continue
                }
                let detail = "of \(command.name)" + (parameter.type.isEmpty ? "" : ": \(parameter.type)")
                entries.append(TerminologyEntry(kind: .parameter, name: parameter.name, code: code.text, detail: detail))
            }
        }
        /** What is told of a code beside its word. */
        func notes(_ code: Code4, _ first: [String] = []) -> String {
            (first + (words.secondCodes.contains(code) ? [TerminologyEntry.secondCodeNote] : [])).joined(separator: ", ")
        }
        for (code, name) in words.classes {
            var first = words.plurals[code].map { ["plural: \($0)"] } ?? []
            if words.properties.contains(code), words.terms[code] == name {
                first.append("also a property")
            }
            entries.append(TerminologyEntry(kind: .type, name: name, code: code.text, detail: notes(code, first)))
        }
        // A word that is not the name of the class with its code: a property, or a word of a file that does not sort its words.
        for (code, name) in words.terms where words.classes[code] != name {
            if words.properties.contains(code) {
                entries.append(TerminologyEntry(kind: .property, name: name, code: code.text, detail: notes(code)))
            } else if words.classes[code] == nil, let plural = words.plurals[code] {
                entries.append(TerminologyEntry(kind: .type, name: name, code: code.text, detail: notes(code, ["plural: \(plural)"])))
            } else {
                entries.append(TerminologyEntry(kind: .term, name: name, code: code.text, detail: notes(code)))
            }
        }
        for (code, name) in words.constants {
            let detail = words.secondConstants.contains(code) ? TerminologyEntry.secondCodeNote : ""
            entries.append(TerminologyEntry(kind: .constant, name: name, code: code.text, detail: detail))
        }
        // An enumerator whose enumeration is not known has the code of the enumerator alone.
        let members = Set(words.constants.keys.map(\.second))
        for (code, name) in words.enums where !members.contains(code) {
            entries.append(TerminologyEntry(kind: .constant, name: name, code: code.text))
        }
        return entries.sorted {
            ($0.name.lowercased(), $0.kind.order, $0.name, $0.code, $0.detail) < ($1.name.lowercased(), $1.kind.order, $1.name, $1.code, $1.detail)
        }
    }
}

/**
 One word of a dictionary, with the code that a compiled script stores
 for it.

 ```
 kind        name               code        detail
 keyword     tell
 command     sort               DATASORT    direct parameter, by
 parameter   by                 by          of sort: property
 type        folder             cfol        plural: folders
 property    desktop            desk
 constant    name               earrsnam
 ```

 The detail is a text for a reader. It tells what the dictionary says
 of the word beside its code:

 ```
 a command      its parameters, in the order of the dictionary
 a parameter    its command, and the type of its value
 a class        its plural name, and that the word also names a property
 any word       that its code is a second code of the word: the compiler
                reads the word as another code (a synonym)
 ```

 It is public for Script Decompiler app.
 */
public struct TerminologyEntry: Sendable, Hashable {
    /**
     What a word is. The names are those of the kinds of a token
     (`SourceToken.Kind`), for the kinds that both have: a program
     draws a word of a dictionary as it draws it in a source.
     */
    public enum Kind: String, Sendable, CaseIterable {
        /** A keyword of the language: it has no code. */
        case keyword
        case command
        /** The label of a parameter of a command. */
        case parameter
        /** A class, a record type or a value type. */
        case type
        case property
        /** A class or a property: the word comes from a file of an older tool, which does not tell which. */
        case term
        /** An enumerator. */
        case constant

        /** The place of the kind among the entries that have one name. */
        var order: Int {
            Self.allCases.firstIndex(of: self) ?? 0
        }
    }

    public var kind: Kind
    public var name: String
    /**
     The code, as a raw form of a source has it: four characters, or
     eight for a command (`«event DATASORT»`) and for an enumerator of
     a known enumeration (`«constant earrsnam»`). A code that holds a
     control byte is `0x` and hexadecimal digits. Empty for a keyword.
     */
    public var code: String
    public var detail: String

    public init(kind: Kind, name: String, code: String = "", detail: String = "") {
        self.kind = kind
        self.name = name
        self.code = code
        self.detail = detail
    }

    /** What the detail says of a code that is not the first code of its word. */
    static let secondCodeNote = "second code of this word"
}

public extension TerminologyDictionary {
    /**
     The dictionaries inside the program, in the order in which they
     give their words: the language, Standard Additions, then the
     others by name.

     - Throws: when the program was linked without its terminology.
     */
    static func builtIn() throws -> [TerminologyDictionary] {
        // The registry tells why a program has no terminology inside it.
        _ = try Registry.default()
        guard let bundled = BundledTerminology.store else {
            return []
        }
        let all = try TerminologyStore(data: bundled).dictionaries.map(TerminologyDictionary.init)
        let additions = all.filter { $0.name == standardAdditionsName }
        return all.filter(\.isLanguage) + additions + all.filter { !$0.isLanguage && $0.name != standardAdditionsName }
    }

    /**
     Reads the scripting definitions of applications, as `osatool
     terminology learn` does. A path is an application, a folder
     (searched to any depth), one definition file (`.sdef`, or the
     older pair `.scriptSuite` and `.scriptTerminology`), or a file
     that `osatool terminology learn` wrote.

     All the files of one call that belong to one name go into one
     dictionary. A program that keeps two applications of one name
     apart reads each of them in a call of its own.

     - Returns: one dictionary for each application, sorted by name,
       and one line for each file that could not be read.
     */
    static func learned(from paths: [String]) -> (dictionaries: [TerminologyDictionary], problems: [String]) {
        let scan = scanTerminology(paths: paths)
        return (scan.dictionaries.map(TerminologyDictionary.init), scan.problems)
    }

    /**
     The dictionaries of a terminology file, in the order of the file:
     what `data(saving:)` and `osatool terminology learn` write, in any
     form (readable, compact, compressed). Two dictionaries of one name
     stay two.

     - Throws: when the data is not such a file.
     */
    static func saved(in data: Data) throws -> [TerminologyDictionary] {
        try TerminologyStore(data: data).dictionaries.map(TerminologyDictionary.init)
    }

    /**
     A terminology file of these dictionaries, in their order. The
     tool reads it like the one that `osatool terminology learn`
     writes: `ScriptingTerminology.add(_:)`,
     `osatool terminology learn file`.

     - `compact`: the JSON is on one line, without a space.
     - `compressed`: the file is a zlib stream of that text.
     - Throws: when the text cannot be compressed.
     */
    static func data(saving dictionaries: [TerminologyDictionary], compact: Bool = false, compressed: Bool = false) throws -> Data {
        let text = TerminologyStore(dictionaries: dictionaries.map(\.dictionary)).data(compact: compact)
        return try compressed ? text.zlibCompressed() : text
    }
}

public extension ScriptingTerminology {
    /**
     The terminology of chosen dictionaries, and of no other one. The
     language gives its words first, then each dictionary of Standard
     Additions, then the others in the order of the list.

     A code keeps the first word it gets. A dictionary with the name
     of one before it in the list is added to that one: it names only
     the codes that the first one leaves without a word. So a program
     that leaves a dictionary out gives its place to the next one of
     that name:

     ```
     Pages of the program, Pages that was learned    the words of the first, and of the second for the other codes
     Pages that was learned, alone                   the words of the one that was learned
     no Pages                                        the codes stay raw in a `tell` block for Pages
     ```

     A list without the dictionary of the language
     (`TerminologyDictionary.isLanguage`) makes a terminology that
     knows no word of the language.

     It is public for Script Decompiler app.
     */
    init(_ dictionaries: [TerminologyDictionary]) {
        self.init(Registry(dictionaries: dictionaries.map(\.dictionary)))
    }
}
