import Extensions
import Foundation

/** A named parameter of a command, for example `with prompt`. */
package struct CommandParameter: Sendable {
    package var code: Code4
    package var name: String
    /** The type written in the dictionary, for example `boolean`. */
    package var type: String

    package init(code: Code4, name: String, type: String = "") {
        self.code = code
        self.name = name
        self.type = type
    }
}

package struct Command: Sendable {
    package var code: EventCode
    package var name: String
    package var parameters: [Code4: CommandParameter]
    /** The parameter codes, in the order the dictionary lists them. */
    package var parameterOrder: [Code4]
    package var hasDirectParameter: Bool

    package init(
        code: EventCode = EventCode(), name: String = "", parameters: [Code4: CommandParameter] = [:],
        parameterOrder: [Code4] = [], hasDirectParameter: Bool = false,
    ) {
        self.code = code
        self.name = name
        self.parameters = parameters
        self.parameterOrder = parameterOrder
        self.hasDirectParameter = hasDirectParameter
    }
}

/**
 The codes that a script uses, of any application. With them, a script
 chooses between the dictionaries of one application: see
 `Registry.naming`.
 */
package struct ScriptCodes: Sendable {
    /** The codes of four bytes: of a class, a property, an enumerator. */
    package var codes: Set<Code4> = []
    /** The codes of eight bytes: of a command, and of an enumerator with its enumeration. */
    package var pairs: Set<EventCode> = []

    package init(codes: Set<Code4> = [], pairs: Set<EventCode> = []) {
        self.codes = codes
        self.pairs = pairs
    }
}

/**
 The terms of one application, or of the AppleScript language.

 A dictionary maps codes to the words a script author writes:

 ```
 commands    event code (8 bytes)   →  command and its parameters
 terms       code (4 bytes)         →  class, property or type name
 enums       code (4 bytes)         →  enumerator name
 constants   enumeration + member   →  enumerator name
 plurals     code (4 bytes)         →  plural name of a class
 classes     code (4 bytes)         →  class name
 properties  code (4 bytes)            the code names a property
 ```

 `terms` has one word for a code: the first one of the file. The two
 last tables say what the word names, as the compiler sorts the words
 of a definition (`TTerminology::ScanScriptingDefinition`):

 ```
 folder              a class:      in `classes`
 desktop             a property:   in `properties`
 container           both, with one name and one code
 icl4                a type of Finder, in `classes`, and
 large 4 bit icon    a property with the same code: the word of `terms`
 ```

 A code that is in neither table comes from a file that an older
 version of the tool saved: what its word names is not known.
 */
package struct ScriptingDictionary: Sendable {
    package var name: String
    /** The files the terms were read from. */
    package var sources: [String]
    package var commands: [EventCode: Command]
    package var terms: [Code4: String]
    package var enums: [Code4: String]
    package var constants: [EventCode: String]
    /** The plural name of a class: `items` for `item`. A range is written with it. */
    package var plurals: [Code4: String]
    /**
     The name of the class with each code: a class, a record type or a
     value type of a definition file. A code that names only a
     property is not here.
     */
    package var classes: [Code4: String] = [:]
    /** The codes that name a property. A code can also be in `classes`. */
    package var properties: Set<Code4> = []
    /**
     The codes that are not the first code of their word: the code of
     a `synonym`, and the code of a second class or property with a
     name that the dictionary already has. The compiler reads the
     word as its first code (see `parseSDEF`):

     ```
     desktop pictures folder     'dtp$', and 'dtpQ' by a synonym, in System Events
     ```

     A file that an older tool saved has no such list, and a
     dictionary from script suites has none: there a word with two
     codes has no first code (see `WordReading.several`).
     */
    package var secondCodes: Set<Code4> = []
    /**
     The enumerators that are not the first one with their name, each
     with the code of its enumeration: `light` is 'ftsslite', then
     'dystlite', in System Events.
     */
    package var secondConstants: Set<EventCode> = []
    /**
     The keywords of the language, in lower case: `of`, `text`,
     `property`, `a reference`. Only the language has such a list. The
     compiler looks among them before it looks in a dictionary
     (`TASLexer::CheckIdentifier`), so an application cannot give one
     of these words another meaning (see `Registry.canRead`).
     */
    package var keywords: Set<String> = []
    /**
     The words that need bars to be the name of a variable, in lower
     case. Only the language has such a list: it was asked to the compiler.
     */
    package var reservedWords: Set<String> = []
    /**
     The words that the compiler reads as the name of a variable, each
     with its code: `quote`, `name`, `path`. Only the language has such
     a list: it was asked to the compiler (see `Registry.variableWord`).
     */
    package var variableWords: [Code4: String] = [:]
    /**
     The bundle identifier of the application, when it has one:
     `com.apple.finder`. A script can name its target that way:
     `tell application id "com.apple.finder"`.
     */
    package var bundleID = ""
    /**
     The creator code of the application, when it has one: `MACS` for
     the Finder, zero for none. A compiled script keeps this code with
     the name of its application, so the code finds the dictionary when
     the name is the one of another version: see `Registry.naming`.
     */
    package var creator = Code4()
    /**
     The icon of the application as a PNG picture, for a dictionary
     that was read from the resources of a file: an application of the
     classic Mac OS is on no Mac of today, so the system has no icon
     for it.

     The bytes of a saved file are kept as they are, and nothing reads
     them when a script is decompiled. They are checked when the icon
     is asked for: see `icon`.
     */
    package var iconPNG: Data?

    /**
     The icon of `iconPNG`, or `nil` when the dictionary has none, or
     when the bytes are not a picture that the tool wrote (see
     `ClassicIcon.init(png:)`).
     */
    package var icon: ClassicIcon? {
        get { self.iconPNG.flatMap(ClassicIcon.init(png:)) }
        set { self.iconPNG = try? newValue?.png() }
    }

    /**
     True for a scripting addition: a dictionary read from an `.osax`
     bundle, like Standard Additions. A script can use its words
     everywhere, not only inside a `tell` block.

     The innermost bundle around the first file of the dictionary
     decides. An application inside an `.osax` folder is an
     application, and so is one whose definition includes a file of a
     scripting addition.
     */
    package var isScriptingAddition: Bool {
        self.name == standardAdditionsName || (self.sources.first?.owner as NSString?)?.pathExtension == "osax"
    }

    /**
     True for an application that describes itself with script suites
     only (`.scriptSuite` files) and no `.sdef` file. Cocoa then adds
     its own suites to the words of the application: see
     `cocoaSuiteNames`.
     */
    package var usesCocoaSuites: Bool {
        !self.sources.isEmpty && self.sources.allSatisfy { !$0.hasSuffix(".sdef") }
            && self.sources.contains { $0.hasSuffix(".scriptSuite") }
    }

    /** Every word of the dictionary, in lower case: classes, properties, enumerators, plurals and commands. */
    package var words: Set<String> {
        var words = Set(self.terms.values.map { $0.lowercased() })
        words.formUnion(self.classes.values.map { $0.lowercased() })
        words.formUnion(self.enums.values.map { $0.lowercased() })
        words.formUnion(self.constants.values.map { $0.lowercased() })
        words.formUnion(self.plurals.values.map { $0.lowercased() })
        words.formUnion(self.commands.values.map { $0.name.lowercased() })
        return words
    }

    /** Every name of the dictionary: classes, properties, plurals, enumerators and commands. */
    private var names: [String] {
        Array(self.terms.values) + self.classes.values + self.plurals.values + self.enums.values + self.constants.values
            + self.commands.values.map(\.name)
    }

    /** The start of every word of the dictionary that has more than one part: see `String.wordStarts`. */
    var longWordStarts: Set<String> {
        Set(self.names.flatMap(\.wordStarts))
    }

    /** Every word of the dictionary that has more than one part, in lower case: `desktop picture`. */
    var longWords: Set<String> {
        Set(self.names.filter { $0.contains(" ") }.map { $0.lowercased() })
    }

    /**
     The name of the class with a code. A file that an older tool
     saved has no list of classes: there, a code with a plural name is
     a class, and its name is the name of the class.
     */
    func className(_ code: Code4) -> String? {
        self.classes[code] ?? (self.plurals[code] != nil ? self.terms[code] : nil)
    }

    /** How many of the codes of a script the dictionary has a word for. */
    func wordCount(of script: ScriptCodes) -> Int {
        script.codes.count { self.terms[$0] != nil || self.enums[$0] != nil || self.classes[$0] != nil }
            + script.pairs.count { self.commands[$0] != nil || self.constants[$0] != nil }
    }

    /** The first code of each name of the dictionary: see `FirstCodes`. */
    var firstCodes: FirstCodes {
        var first = FirstCodes()
        for (code, name) in self.classes where !self.secondCodes.contains(code) {
            first.classes[name.lowercased()] = code
        }
        for code in self.properties where !self.secondCodes.contains(code) {
            if let name = self.terms[code] {
                first.properties[name.lowercased()] = code
            }
        }
        for (code, name) in self.constants where !self.secondConstants.contains(code) {
            first.constants[name.lowercased()] = code
        }
        return first
    }

    /**
     Every word of the dictionary that names a class or a property, in
     lower case, with what the compiler reads it as (see `WordReading`).
     A word that is more than one thing has the reading that the
     compiler keeps (`TTermEntry::ShouldReplaceTerm`): a command comes
     before a class, a class before a property, and a property before
     an enumerator.

     - `canRead`: false for a word that the compiler never reads as a
       word of this dictionary. Such a word is left out.
     */
    func readings(canRead: (String) -> Bool = { _ in true }) -> [String: WordReading] {
        var readings: [String: WordReading] = [:]
        /** Gives a word its reading. A second code of the same kind makes it a word of several codes. */
        func add(_ word: String, _ reading: WordReading) {
            guard canRead(word) else {
                return
            }
            let key = word.lowercased()
            if let known = readings[key], known != reading {
                readings[key] = .several
            } else {
                readings[key] = reading
            }
        }
        // A second code of a word is not what the compiler reads the word as.
        for (code, word) in self.classes where !self.secondCodes.contains(code) {
            add(word, .classTerm(code))
        }
        for code in self.plurals.keys where self.classes[code] == nil {
            if let word = self.terms[code] {
                add(word, .classTerm(code))
            }
        }
        // A class that is named like its plural is the class: the compiler stores the class first.
        for (code, word) in self.plurals where canRead(word) && readings[word.lowercased()] != .classTerm(code) {
            readings[word.lowercased()] = .other
        }
        var properties: [String: WordReading] = [:]
        for (code, word) in self.terms where self.className(code) != word && canRead(word) && !self.secondCodes.contains(code) {
            let key = word.lowercased()
            let reading: WordReading = self.properties.contains(code) ? .property(code) : .term(code)
            properties[key] = properties[key] == nil || properties[key] == reading ? reading : .several
        }
        for (key, reading) in properties where readings[key] == nil {
            readings[key] = reading
        }
        var enumerators: [String: WordReading] = [:]
        for (code, word) in self.constants where canRead(word) && !self.secondConstants.contains(code) {
            let key = word.lowercased()
            enumerators[key] = enumerators[key] == nil ? .enumerator(code) : .several
        }
        for (key, reading) in enumerators where readings[key] == nil {
            readings[key] = reading
        }
        for word in self.enums.values where canRead(word) && readings[word.lowercased()] == nil {
            readings[word.lowercased()] = .other
        }
        for word in self.commands.values.map(\.name) where canRead(word) {
            readings[word.lowercased()] = .other
        }
        // A word that is left with a second code only: its first code has another word
        // in this dictionary, so the word is known to be read as another code.
        let seconds = self.secondCodes.compactMap { self.terms[$0] } + self.secondConstants.compactMap { self.constants[$0] }
        for word in seconds where canRead(word) && readings[word.lowercased()] == nil {
            readings[word.lowercased()] = .other
        }
        return readings
    }

    package init(
        name: String, sources: [String] = [], commands: [EventCode: Command] = [:], terms: [Code4: String] = [:],
        enums: [Code4: String] = [:], constants: [EventCode: String] = [:], plurals: [Code4: String] = [:],
    ) {
        self.name = name
        self.sources = sources
        self.commands = commands
        self.terms = terms
        self.enums = enums
        self.constants = constants
        self.plurals = plurals
    }
}

/**
 The code that the compiler keeps for each name of a dictionary, in
 lower case: the first class, the first property and the first
 enumerator with the name. A class and a property can share a name.
 */
struct FirstCodes {
    var classes: [String: Code4] = [:]
    var properties: [String: Code4] = [:]
    var constants: [String: EventCode] = [:]
}

/**
 What the compiler reads a word of an application as, inside a `tell`
 block for that application.

 ```
 folder                     classTerm('cfol')
 desktop                    property('desk')
 desktop pictures folder    property('dtp$'): 'dtpQ' is a second code, by a synonym
 list view                  enumerator('ecvwlsvw')
 folders, open              other
 ```
 */
enum WordReading: Equatable, Sendable {
    /** The name of the class with this code. */
    case classTerm(Code4)
    /** The name of the property with this code. */
    case property(Code4)
    /** The name of a class or of a property with this code: the dictionary does not tell which. */
    case term(Code4)
    /** The name of the enumerator with this code, which has the code of its enumeration. */
    case enumerator(EventCode)
    /**
     The name of two classes, of two properties or of two enumerators,
     with two codes, in a dictionary that does not tell which one the
     compiler meets first:

     ```
     script suites    Cocoa builds the terminology inside the
                      application, in an order that the files do
                      not give
     an older file    a tool before `ScriptingDictionary.secondCodes`
                      saved it, with no list of second codes
     ```

     The compiler keeps the first one, so the word compiles to one of
     the codes, and it is not known which. Each code is then written
     as a code: `«constant hicoblue»`.
     */
    case several
    /** Another kind of word: a command, the plural name of a class, an enumerator with no known enumeration. */
    case other
}

package extension Code4 {
    /**
     True for a creator code that names an application: not zero, and
     not `????`, which is the code of an application that has none.
     */
    var isCreator: Bool {
        self.rawValue != 0 && self != "????"
    }
}

extension String {
    /** The name of the application that this text names in a script: the last part of a path, without `.app`. */
    var applicationName: String {
        var name = self.split(separator: "/").last.map(String.init) ?? self
        if name.lowercased().hasSuffix(".app") {
            name.removeLast(4)
        }
        return name
    }
}

/** How a script names an application whose words it uses. */
package enum ApplicationName: Hashable, Sendable {
    /** `application "Finder"`, or a path that ends with the name. */
    case name(String)
    /** `application id "com.apple.finder"`. */
    case identifier(String)
}

/**
 The dictionaries a script is printed with.

 The compiler does not know every word everywhere, and the registry
 follows it:

 ```
 the language, scripting additions     everywhere in a script
 an application                        only inside a `tell` block for it
 ```

 So a search (`term`, `enumeration`, `command`…) finds the words of
 the language and of scripting additions. `scoped(to:)` gives the
 registry for the inside of a `tell` block, which also finds the words
 of that application. A code that no dictionary in reach has a word
 for is printed in its raw form, like `«class brow»`: that form
 compiles everywhere.

 When two dictionaries in reach define the same code, the one added
 first wins.

 The built-in terminology is added first, and what `learn` saved comes
 after it. A file that `learn` read can be made by anyone, so what comes
 later never takes the place of what is there (see `add`):

 ```
 a dictionary named like one that is there    adds only the codes that had no word
 a name in another letter case (`finder`)     is the same dictionary
 an identifier that a dictionary has already  stays with that dictionary
 ```
 */
package struct Registry: Sendable {
    /** All the dictionaries, by name: also those of applications. */
    package private(set) var dictionaries: [String: ScriptingDictionary] = [:]
    /** The name of each dictionary, by that name in lower case. */
    private var names: [String: String] = [:]
    /** The name of the first dictionary added with each bundle identifier, in lower case. */
    private var identifierOwners: [String: String] = [:]
    /** The names of the applications added with each creator code, in the order they were added. */
    private var creatorOwners: [Code4: [String]] = [:]
    /** The names that a script has for an application whose dictionary has another name, in lower case: see `naming`. */
    private var scriptNames: [String: String] = [:]
    /** False in a script that does not load the scripting additions: see `using`. */
    package private(set) var knowsScriptingAdditions = true
    var commands: [EventCode: Command] = [:]
    var terms: [Code4: String] = [:]
    var enums: [Code4: String] = [:]
    var constants: [EventCode: String] = [:]
    var plurals: [Code4: String] = [:]
    var language: ScriptingDictionary?
    var parameters: [Code4: String] = [:]
    /** The single words of the language and of Standard Additions, in lower case. */
    var scriptWords: Set<String> = []
    /** The words that name a variable, by their code: see `variableWord`. */
    var variableWords: [Code4: String] = [:]
    /** The same words, in lower case. */
    var variableWordKeys: Set<String> = []
    /**
     The words of the applications whose words come first here, in
     lower case, with what the compiler reads each one as there. A
     word that two of these applications read in two ways is `other`.
     */
    var applicationWords: [String: WordReading] = [:]
    /** The name of the class with each code, from the dictionary that gives the code its word here. */
    var classNames: [Code4: String] = [:]
    /** The codes whose word here names a property and no class. */
    var propertyOnly: Set<Code4> = []
    /** The keywords of the language, in lower case: see `canRead`. */
    var keywords: Set<String> = []
    /**
     The start of every word here that has more than one part, in
     lower case: `user id` for `user ID`, `text item` and
     `text item delimiters`. See `isContinued`.
     */
    var longWordStarts: Set<String> = []
    /**
     Every word here that has more than one part, in lower case:
     `return key`, `text item delimiters`. See `readsLonger`.
     */
    var longWords: Set<String> = []
    /**
     The enumerators here that are not the first one with their name:
     see `ScriptingDictionary.secondConstants`. The word compiles to
     the first one, in a `tell` block and outside:
     `frontmost application` is 'appfegfp' in Standard Additions, and
     then 'afdmegfp'.
     */
    var secondConstants: Set<EventCode> = []

    /** Creates an empty registry. */
    package init() {}

    package func dictionary(_ name: String) -> ScriptingDictionary? {
        self.dictionaries[name]
    }

    /**
     Finds a command by its event code. A few old spellings of an event
     code are also accepted (see `compatibilityEventAliases`).
     */
    package func command(_ code: EventCode) -> Command? {
        if let value = commands[code] {
            return value
        }
        if let canonical = compatibilityEventAliases[code] {
            return self.commands[canonical]
        }
        return nil
    }

    /**
     Finds a command that a script can use outside a `tell` block: a
     command of the AppleScript language, or of Standard Additions.

     `command(_:)` also knows the commands of applications. Their words
     compile only inside `tell` or `using terms from`.
     */
    package func scriptCommand(_ code: EventCode) -> Command? {
        let code = compatibilityEventAliases[code] ?? code
        if let command = self.language?.commands[code] {
            return command
        }
        return self.knowsScriptingAdditions ? self.dictionaries[standardAdditionsName]?.commands[code] : nil
    }

    /**
     Finds the words of a command that make the compiler put a `tell`
     block by itself around it, for what a `use` line names: an
     application, or a script library.

     The compiler was asked, with `use application "Finder"`:

     ```
     reveal x                           a block: only the Finder has the word of the command
     open x                             no block: `open` is a command of the language
     open folder                        a block: the direct parameter is a class of the Finder alone
     make new folder at x               a block: the `new` parameter is such a class
     make new item at folder 1 of x     no block: the class is inside another value
     move x to folder                   no block: another parameter
     «event fndrmvis» x                 no block: the raw form names no dictionary
     make new «class cfol»              no block
     ```

     So a command that is printed with these words gets the same block
     when the source is compiled again. A block of the compiler is
     then not printed, and a command that has no such block keeps the
     codes of these words.

     - `name`: the application, or the script library by its name.
     - `values`: the codes of the direct parameter and of the `new`
       parameter, for each one that is a class alone.
     - `others`: what the other `use` lines name. A word that two of
       them have is read from one of them, and nothing here says which.
     - Returns: the word of the command, and the classes among
       `values`. Nothing when the dictionary of `name` is not known.
     */
    package func wordsThatTell(
        _ name: ApplicationName, around command: EventCode, values: [Code4], others: [ApplicationName],
    ) -> (command: Bool, values: [Code4]) {
        guard let words = self.words(of: name) else {
            return (false, [])
        }
        let rivals = others.compactMap { self.words(of: $0) }.filter { $0.name != words.name }
        var isCommand = false
        if self.scriptCommand(command) == nil, let own = words.commands[command] {
            isCommand = !rivals.contains { rival in rival.commands[command] != nil || rival.commands.values.contains { $0.name == own.name } }
        }
        let classes = values.filter { code in
            guard self.terms[code] == nil, let word = words.classes[code] else {
                return false
            }
            return !rivals.contains { $0.terms[code] != nil || $0.terms.values.contains(word) }
        }
        return (isCommand, classes)
    }

    /** True when two names are for one dictionary: `Finder` and `com.apple.finder`. */
    package func isSame(_ first: ApplicationName, _ second: ApplicationName) -> Bool {
        if first == second {
            return true
        }
        guard let words = self.words(of: first) else {
            return false
        }
        return words.name == self.words(of: second)?.name
    }

    /**
     Finds a command in any dictionary, also in one of an application,
     wherever the script is. Its words may not compile there: this is
     for a text that is not source, like the name of a handler in a
     listing. With several dictionaries, the first name wins.
     */
    package func commandAnywhere(_ code: EventCode) -> Command? {
        if let command = self.command(code) {
            return command
        }
        let code = compatibilityEventAliases[code] ?? code
        for name in self.dictionaries.keys.sorted() {
            if let command = self.dictionaries[name]?.commands[code] {
                return command
            }
        }
        return nil
    }

    package func term(_ code: Code4) -> String? {
        self.terms[code]
    }

    package func enumeration(_ code: Code4) -> String? {
        self.enums[code]
    }

    package func constant(_ code: EventCode) -> String? {
        self.constants[code]
    }

    /**
     Returns the plural name of a class, when it is known and when the
     class is known by the name it is the plural of.
     */
    package func plural(_ code: Code4) -> String? {
        self.plurals[code]
    }

    /**
     True when `word`, the plural name of the class with `code`, is no
     other word here: not the name of another class or of a property,
     not the plural name of another class, not an enumerator and not a
     command. The compiler keeps one reading for a word, and it is not
     always the plural:

     ```
     properties of x      inside a `tell` block, the property of every application
     folders of x         every folder of x
     ```
     */
    package func isOnlyPlural(_ word: String, of code: Code4) -> Bool {
        let key = word.lowercased()
        if self.keywords.contains(key) {
            return false
        }
        if self.terms.contains(where: { $0.key != code && $0.value.lowercased() == key }) {
            return false
        }
        if self.plurals.contains(where: { $0.key != code && $0.value.lowercased() == key }) {
            return false
        }
        if self.classNames.contains(where: { $0.key != code && $0.value.lowercased() == key }) {
            return false
        }
        if self.constants.values.contains(where: { $0.lowercased() == key }) || self.enums.values.contains(where: { $0.lowercased() == key }) {
            return false
        }
        return !self.commands.values.contains { $0.name.lowercased() == key }
    }

    /**
     What the dictionaries here declare a code as: a class (`true`) or
     a property (`false`). `nil` when they do not tell.

     ```
     window      true     a class of the application
     text        true     a word of the language that is no property
     name        false    a property of the language (`languageProperties`)
     desktop     false    a property of the application, and no class of it
     properties  true     the class `prop`: see below
     ```

     A dictionary that an older version of the tool saved does not
     tell what its words name. There, a word with a plural name is a
     class, and any other word gets `nil`.

     A code that is both is a class: `version`, `month`, `container`.
     Apple's formatter reads a code the same way, wherever its word
     stands in the source. So `version` is a class also inside a
     `tell` block for Finder, where the word is the name of a property
     and the language has the class.

     The class `prop` is the class of a property. The language has no
     word for it alone: `property` starts a declaration. But the
     compiler stores `properties of x` as every `prop` of x, so the
     word `properties` is the plural name of a class.
     */
    package func isClass(_ code: Code4) -> Bool? {
        if self.plurals[code] != nil || code == "prop" || self.isClassWord(code) {
            return true
        }
        let isInLanguage = self.language?.terms[code] != nil
        if isInLanguage, !languageProperties.contains(code) {
            return true
        }
        if self.propertyOnly.contains(code) {
            return false
        }
        return isInLanguage ? false : nil
    }

    /** True when the word of `code` here is the name of a class in its dictionary: `RGB color` in Finder. */
    func isClassWord(_ code: Code4) -> Bool {
        self.classNames[code].map { $0 == self.terms[code] } ?? false
    }

    /**
     True when the word of `code`, alone, is not read as the property
     of `it` with that code. The property is then written with `its`:

     ```
     its window, its month     the word alone is the class
     its pi, its minutes       the word alone is a global of AppleScript
     name, length, version     the word alone is the property
     ```

     A word that names a class is read as the class: a class or a type
     of an application (`window`, `RGB color`), and every word of the
     language that is no property. `version` is the exception: it
     names a variable, so it is the property in every place (see
     `variableWord`). A word of a dictionary that does not tell what
     its words name is a class only when it has a plural name.

     - `fixed`: the word that is printed for the code, when it does not
       come from the dictionaries here: `linefeed`, `result`.
     */
    package func isNotPropertyAlone(_ code: Code4, printedAs fixed: String? = nil) -> Bool {
        // A code with a plural name and no known name of a class comes from a
        // dictionary that does not tell what its words name: there the word is a class.
        if fixed == nil, self.isClassWord(code) || (self.plurals[code] != nil && self.classNames[code] == nil) {
            return true
        }
        guard let word = self.language?.terms[code], (fixed ?? self.terms[code]) == word else {
            return false
        }
        if languageProperties.contains(code) {
            return languageWordsNotAlone.contains(code)
        }
        return self.variableWords[code] == nil
    }

    /**
     True for a class whose word, after `of`, is read as every object
     of the class. The printer can then leave `every` out:

     ```
     text of x          every text of x
     rich text of x     every rich text of x, in Mail
     ```

     The compiler comes to this reading in two ways:

     * **The word is the plural:** The compiler reads `styled text`
       and `international text` as every object in every place, also
       alone (see `languageBarePlurals`).
     * **The word is the class, and its code is `ctxt`:** A class
       before `of` is the property with the code of the class. The
       compiler makes one exception, for the class with this code
       (`UASLiteral_CompileLocal`).

     A class of an application that is named like its plural is the
     class: the compiler stores the class of an `.sdef` file before
     its plural (`TTermEntry::ScanNode`), and it keeps the first of
     two terms with the same name, the same kind and the same code
     (`TTermEntry::ShouldReplaceTerm`). So only its code decides:

     ```
     rich text of x       code 'ctxt': every rich text of x
     sheep of x           another code: the property of x with that code
     every sheep of x     every sheep, written with `every`
     ```
     */
    package func isOwnPlural(_ code: Code4) -> Bool {
        guard let name = self.terms[code] else {
            return false
        }
        if self.language?.terms[code] == name {
            return languageOwnPlurals.contains(code)
        }
        return code == "ctxt" && self.plurals[code] == name
    }

    /**
     True for a class that is its own plural and that the compiler
     still reads as the class before `of` and a constant: the class
     with the code `ctxt`, which is `text` in the language and
     `rich text` in Mail.

     ```
     text of x                every text of x
     text of "abc"            the class `text` of a constant
     styled text of "abc"     every styled text of "abc"
     ```

     The compiler makes no code for `text of "abc"`: it stores a
     reference, as it does for `class of "abc"`
     (`UASComponent_ConstantFold`). The words that are the plural in
     every place are not such classes (see `languageBarePlurals`).
     */
    package func isClassOfConstant(_ code: Code4) -> Bool {
        code == "ctxt" && self.isOwnPlural(code)
    }

    /**
     True for a class whose word, after `of`, may not name the
     property with the code of the class. The printer then writes this
     property in its raw form: `«property ctxt» of x`.

     ```
     text of x          every text: see `isOwnPlural`
     ink of x           every ink, for a class `ink` with the code 'ctxt'
                        and the plural `inks`
     sheep of x         the property, when the dictionary is an `.sdef` file
     ```

     For a class with the code `ctxt`, the plural name does not matter.
     A class that is named like its plural, with another code, is in
     the list for an old dictionary (`aete`): there the file gives the
     order of the class and of its plural, and the tool does not keep
     it. The raw form is right for both orders.
     */
    package func isNotPropertyAfterOf(_ code: Code4) -> Bool {
        if self.isOwnPlural(code) {
            return true
        }
        guard let name = self.terms[code], self.language?.terms[code] != name, let plural = self.plurals[code] else {
            return false
        }
        return code == "ctxt" || plural == name
    }

    /** Finds a term in the AppleScript language only, not in applications. */
    package func languageTerm(_ code: Code4) -> String? {
        self.language?.terms[code]
    }

    /** Finds an enumerator in the AppleScript language only. */
    package func languageEnumeration(_ code: Code4) -> String? {
        self.language?.enums[code]
    }

    /**
     Returns the registry to use inside `tell application "name"`: the
     words of that application are known there, and they come before
     the others.

     ```
     tell application "Finder"            tell application "System Events"
         home                                 home directory of current user
         Finder window 1                      «class brow» 1
     ```

     `home` and `home directory` have the same code. Only Finder has a
     word for `«class brow»`.

     Call it on the registry of the whole script, not on one that is
     scoped already: a `tell` inside another `tell` knows the words of
     its own application only, as the compiler does.

     - `application`: a name (`Finder`), or a path that ends with one
       (`/System/Library/CoreServices/Finder.app`).
     - Returns: this registry when no dictionary has that name.
     */
    package func scoped(to application: String) -> Registry {
        self.scoped(to: .name(application))
    }

    /**
     Returns the registry to use inside `tell application id "…"`. The
     case of the letters does not matter.

     - Returns: this registry when no dictionary has that identifier.
     */
    package func scoped(toID identifier: String) -> Registry {
        self.scoped(to: .identifier(identifier))
    }

    /**
     Returns the registry to use inside a `tell` block for this
     application: see `scoped(to:)`.

     An application that no dictionary describes gives no word to a
     code. The compiler reads its words on a Mac that has the
     application, and only the words of the language on a Mac without
     it. A word of the language and a code are read the same on both:

     ```
     tell application "Microsoft Outlook"
         {type class:x}          the code 'type'
         «class pALL» of y       the code 'pALL'
     ```

     The words that the system adds to an application (see
     `intrinsicsDictionaryName`) are not read the same: `type` is a
     name of the user without the application, and `properties` is
     every `property`. So they are only words to keep away from
     there: a name of the user gets bars, `|type|`, and every
     `property` is written with the code of its class.
     */
    package func scoped(to application: ApplicationName) -> Registry {
        if let dictionary = self.words(of: application) {
            return self.scoped(with: dictionary)
        }
        var scoped = self
        if let added = self.dictionaries[intrinsicsDictionaryName] {
            scoped.addReadings(of: added)
        }
        return scoped
    }

    /**
     Returns the registry for a whole script with `use application`
     lines. The words of these applications are known everywhere in the
     script, and the application of the first line comes first:

     ```
     use application "Finder"
     set x to name of Finder window 1
     ```

     A word that two of these applications have is not known, unless
     the language has it too: the compiler refuses it as ambiguous. It
     is known again inside a `tell` block for an application that has
     it.

     ```
     use application "Finder"
     use application "System Events"
     set x to «class cfol» 1            `folder` is a word of both
     tell application "Finder" to set y to folder 1
     ```

     A script with a `use` line loads the scripting additions only when
     it says so. Without `use scripting additions` their words do not
     compile, anywhere in the script, and the code is what is left to
     write:

     ```
     use framework "Foundation"
     set x to «event sysoexec» "ls"     `do shell script` is not known
     ```

     - `scriptingAdditions`: false for such a script.
     */
    package func using(_ applications: [ApplicationName], scriptingAdditions: Bool = true) -> Registry {
        (scriptingAdditions ? self : self.withoutScriptingAdditions()).usingApplications(applications)
    }

    /** Returns this registry with the words of the language only, outside a `tell` block. */
    func withoutScriptingAdditions() -> Registry {
        guard
            self.knowsScriptingAdditions,
            let language = self.language
        else {
            return self
        }
        var result = self
        (result.commands, result.terms, result.enums, result.constants) = ([:], [:], [:], [:])
        (result.plurals, result.parameters) = ([:], [:])
        (result.classNames, result.propertyOnly, result.longWordStarts, result.longWords) = ([:], [], [], [])
        result.addLanguage(language)
        // A word that needs bars with the additions is still written with them: bars compile everywhere.
        result.scriptWords = self.scriptWords
        result.knowsScriptingAdditions = false
        return result
    }

    private func usingApplications(_ applications: [ApplicationName]) -> Registry {
        var used: [ScriptingDictionary] = []
        for application in applications {
            if let dictionary = self.words(of: application), !used.contains(where: { $0.name == dictionary.name }) {
                used.append(dictionary)
            }
        }
        var result = self
        for dictionary in used.reversed() {
            result = result.scoped(with: dictionary)
        }
        guard used.count > 1 else {
            return result
        }
        var owners: [String: Int] = [:]
        for word in used.flatMap(\.words) {
            owners[word, default: 0] += 1
        }
        let ambiguous = Set(owners.filter { $0.value > 1 }.keys).subtracting(self.language?.words ?? [])
        // An ambiguous word gives its place back to the word known without the applications, if any.
        for (code, word) in result.terms where ambiguous.contains(word.lowercased()) {
            result.terms[code] = self.terms[code]
            result.classNames[code] = self.classNames[code]
            if self.propertyOnly.contains(code) {
                result.propertyOnly.insert(code)
            } else {
                result.propertyOnly.remove(code)
            }
        }
        for (code, word) in result.enums where ambiguous.contains(word.lowercased()) {
            result.enums[code] = self.enums[code]
        }
        for (code, word) in result.constants where ambiguous.contains(word.lowercased()) {
            result.constants[code] = self.constants[code]
        }
        for (code, word) in result.plurals where ambiguous.contains(word.lowercased()) || result.terms[code] == nil {
            result.plurals[code] = self.plurals[code]
        }
        for (code, command) in result.commands where ambiguous.contains(command.name.lowercased()) {
            result.commands[code] = self.commands[code]
        }
        return result
    }

    /**
     Finds the dictionary of an application, with what the system adds
     to it: the suites of Cocoa for an application with script suites
     (see `cocoaSuiteNames`), and for the others the words of
     `Intrinsics.sdef` (see `intrinsicsDictionaryName`).

     - Returns: `nil` when no dictionary has that name or identifier,
       and for a scripting addition or the language: they are not
       applications.
     */
    func words(of application: ApplicationName) -> ScriptingDictionary? {
        var found: ScriptingDictionary?
        switch application {
        case let .name(text):
            let name = text.applicationName
            // The name of a dictionary comes first. A name that only the script has comes last.
            let owner = self.names[name.lowercased()] ?? self.scriptNames[name.lowercased()]
            found = self.dictionaries[name] ?? owner.flatMap { self.dictionaries[$0] }
        case let .identifier(text):
            // The first dictionary added with the identifier: a built-in
            // one comes before anything that was learned.
            found = self.identifierOwners[text.lowercased()].flatMap { self.dictionaries[$0] }
        }
        guard
            var dictionary = found,
            !dictionary.isScriptingAddition,
            dictionary.name != languageDictionaryName
        else {
            return nil
        }
        for name in dictionary.usesCocoaSuites ? cocoaSuiteNames : [intrinsicsDictionaryName] {
            if let added = self.dictionaries[name], added.name != dictionary.name {
                dictionary.merge(added)
            }
        }
        return dictionary
    }

    /**
     Returns the registry to use inside `using terms from script
     "name"`: the words of the script library come first there.

     - Returns: this registry when no dictionary has that name. A
       script library has none of the words that the system adds to
       an application.
     */
    package func scoped(toLibrary name: String) -> Registry {
        self.words(of: .name(name)).map(self.scoped(with:)) ?? self
    }

    /** Returns this registry with the words of a dictionary put first. */
    func scoped(with dictionary: ScriptingDictionary) -> Registry {
        var scoped = self
        for (code, command) in dictionary.commands {
            var first = command
            // The parameters another dictionary has for the same command stay known.
            if let known = self.commands[code] {
                for parameter in known.parameterOrder where first.parameters[parameter] == nil {
                    first.parameters[parameter] = known.parameters[parameter]
                    first.parameterOrder.append(parameter)
                }
            }
            scoped.commands[code] = first
        }
        for (code, name) in dictionary.terms {
            let className = dictionary.className(code).flatMap { self.canRead($0) ? $0 : nil }
            // The word of a code is its first name, or the name of its
            // class when the compiler cannot read the first name.
            guard let word = self.canRead(name) ? name : className else {
                continue
            }
            if scoped.terms[code] != word {
                // The plural belongs to the word it was the plural of.
                scoped.plurals[code] = nil
            }
            scoped.terms[code] = word
            scoped.classNames[code] = className
            if dictionary.properties.contains(code), className == nil {
                scoped.propertyOnly.insert(code)
            } else {
                scoped.propertyOnly.remove(code)
            }
        }
        for (code, word) in dictionary.enums where self.canRead(word) {
            scoped.enums[code] = word
        }
        for (code, word) in dictionary.constants where self.canRead(word) {
            scoped.constants[code] = word
        }
        // A plural comes with the name of its class.
        for (code, word) in dictionary.plurals where self.canRead(word) && dictionary.terms[code].map(self.canRead) != false {
            scoped.plurals[code] = word
        }
        scoped.addReadings(of: dictionary)
        return scoped
    }

    /**
     Notes how the compiler reads the words of a dictionary, and gives
     no word to a code: a word of the dictionary is not a name of the
     user here, and it is not the word of another code.
     */
    private mutating func addReadings(of dictionary: ScriptingDictionary) {
        // A name of the user that is a word of the application needs
        // bars there: `|tabs|` inside `tell application "Safari"`.
        let words = Array(dictionary.terms.values) + dictionary.classes.values + dictionary.enums.values + dictionary.plurals.values
            + dictionary.commands.values.map(\.name)
        self.scriptWords.formUnion(words.filter { !$0.contains(" ") }.map { $0.lowercased() })
        self.longWordStarts.formUnion(dictionary.longWordStarts)
        self.longWords.formUnion(dictionary.longWords)
        self.secondConstants.formUnion(dictionary.secondConstants)
        // A word that two applications read in two ways is not a class or a property of both.
        let readings = dictionary.readings(canRead: self.canRead)
        self.applicationWords.merge(readings) { known, added in known == added ? known : .other }
    }

    /**
     Returns the name of the application that has a command, when the
     language and Standard Additions do not have it: `Mail` for
     `perform mail action with messages`. A script can name such a
     command only inside `tell` or `using terms from` for that
     application.

     Only a dictionary read from an application counts: the innermost
     bundle around its file is an application. A framework is not one,
     and neither is an Automator action or a script library inside an
     application. With several, the first name is returned.

     ```
     /System/Applications/Mail.app/Contents/Resources/Mail.sdef                             Mail
     /Applications/Remote Desktop.app/…/Eject All Disks.action/…/AppleScriptKit.sdef        none
     ```
     */
    package func application(of code: EventCode) -> String? {
        guard self.scriptCommand(code) == nil else {
            return nil
        }
        return self.dictionaries.keys.sorted().first { name in
            guard
                let dictionary = self.dictionaries[name],
                dictionary.commands[code] != nil
            else {
                return false
            }
            return dictionary.sources.contains { $0.applicationBundle != nil }
        }
    }

    /**
     True for a word that a script cannot use as a name without bars,
     because the language or Standard Additions gives it a meaning:
     `count`, `name`, `null`. The case of the letters does not matter.

     The list comes from the compiler (see `reserved_words` in
     `language.json`). The words of an application are not in it: they
     have a meaning only inside a `tell` block for that application.
     */
    package func isScriptWord(_ word: String) -> Bool {
        self.scriptWords.contains(word.lowercased())
    }

    /**
     True for a word that names a variable for some code, whatever the
     case of its letters: `quote`, `Name`. A constant with such a word,
     in the place of a name, is printed with its code:
     `on f(«class quot»)` is not `on f(quote)`.
     */
    package func isVariableWord(_ word: String) -> Bool {
        self.variableWordKeys.contains(word.lowercased())
    }

    /**
     True when `word`, printed for `code`, is known not to be read as
     the class with that code. The class is then written with its code:

     ```
     set x to «class quot»       `quote` is the global, or a variable
     x as «class pnam»           `x as name` is refused: `name` is a property
     every «class pnam» of x
     ```

     A word that names a variable names a property in every place, so
     it never names the class (see `variableWord`). Inside a `tell`
     block for an application that has the class, the word is the
     class again: `color` in TextEdit. The compiler refuses
     `set color to 3` there.

     - `alone`: the word stands by itself as a value, not after `as`
       and not as the class of items. There the name of a few classes
       of the language is read as every one of them: `styled text`.
     */
    package func isNotClassWord(_ word: String, for code: Code4, alone: Bool) -> Bool {
        // What the application reads the word as comes first: its words come before all the others.
        if let reading = self.applicationWords[word.lowercased()] {
            switch reading {
            case let .classTerm(owner), let .term(owner):
                if owner != code {
                    return true
                }
            // With several codes and no order, the word is not known to be this class.
            case .property, .enumerator, .other, .several:
                return true
            }
        }
        if self.propertyOnly.contains(code), self.terms[code] == word {
            return true
        }
        let isClassHere = self.plurals[code] != nil || self.isClassWord(code)
        if self.variableWords[code] == word {
            return !isClassHere
        }
        return alone && languageBarePlurals.contains(code) && self.language?.terms[code] == word
    }

    /**
     True when `word`, printed for the property with `code`, is read
     here as something else. The property is then written with its
     code. Only an application changes what a word names, inside its
     `tell` block:

     ```
     tell application "System Events"
         «class psxp» of x       `POSIX path` is its own property 'posx'
         «class cmnu» of x       `menu` is its own class 'menE'
         «class kprs» of x       `keystroke` is a command
         name of x               the same property as outside
         folder of x             a class before `of` is the property
                                 with the code of the class
     ```

     A word can have two codes in the application. The compiler
     reads the word as the first one, so the second one is written
     with its code: `desktop pictures folder` is 'dtp$' in System
     Events, and `«class dtpQ» of x` is its synonym. A dictionary
     from script suites, or one that an older tool saved, does not
     tell which code is the first one: there each code is written as
     a code (see `WordReading.several`).
     */
    package func isNotPropertyWord(_ word: String, for code: Code4) -> Bool {
        switch self.applicationWords[word.lowercased()] {
        case let .classTerm(owner)?, let .property(owner)?, let .term(owner)?:
            owner != code
        case .enumerator?, .other?, .several?:
            true
        case nil:
            false
        }
    }

    /**
     True when `word`, printed for the enumerator with `code`, is read
     here as something else. The enumerator is then written with its
     code. Only an application changes what a word names, inside its
     `tell` block:

     ```
     tell application "Finder"
         «constant sortascd»     `creation date` is a property there, and
                                 a property comes before an enumerator
     tell application "System Events"
         «constant dystlite»     `light` is 'ftsslite', the first of two
                                 enumerators with this name
     ```

     - `code`: the code of the enumeration, then the code of the enumerator.
     */
    package func isNotEnumeratorWord(_ word: String, for code: EventCode) -> Bool {
        if self.secondConstants.contains(code) {
            return true
        }
        return switch self.applicationWords[word.lowercased()] {
        case let .enumerator(owner)?:
            owner != code
        case .classTerm?, .property?, .term?, .other?, .several?:
            true
        case nil:
            false
        }
    }

    /**
     The word of the class with `code` here. It is the word of the
     code, but for a code that has a class and a property with two
     names:

     ```
     icl4                 the type, in Finder
     large 4 bit icon     the property with the same code
     ```

     - Returns: `nil` when no dictionary here has a word for the code.
     */
    package func classTerm(_ code: Code4) -> String? {
        self.classNames[code] ?? self.terms[code]
    }

    /**
     True for a word that an application gives a meaning here, inside
     its `tell` block. So `properties` there is the property of the
     application, and not every `property` (see
     `intrinsicsDictionaryName`).
     */
    package func isApplicationWord(_ word: String) -> Bool {
        self.applicationWords[word.lowercased()] != nil
    }

    /**
     True for a word of a dictionary that the compiler can read as that
     word. A word that it cannot read is not known here, and its code
     keeps the raw form, or the word that another dictionary has for
     it. Two rules of the lexer make such a word:

     * **A keyword:** The lexer looks among the keywords of the
       language before it looks in a dictionary
       (`TASLexer::CheckIdentifier`). Finder has a type named
       `property`, and System Events has an enumerator named `text`:
       the compiler reads the keyword.
     * **A name that is not plain parts:** see `isReadableTerm`.

     The words of the language itself are not asked: `text` and
     `script` are keywords, and they are its words.
     */
    func canRead(_ word: String) -> Bool {
        word.isReadableTerm && !self.keywords.contains(word.lowercased())
    }

    /**
     True when `word` and the word after it make the start of a longer
     word here. The lexer takes the longest word that it knows
     (`TASLexer::NextToken`), so the first word alone is not read:

     ```
     user id 5 of x        `user ID` is a property of Standard Additions
     message id 5 of x     `message id` is a property of Mail
     ```
     */
    package func isContinued(_ word: String, by next: String) -> Bool {
        self.longWordStarts.contains(word.lowercased() + " " + next.lowercased())
    }

    /**
     True when the compiler reads more than the first `count` of these
     words as one word. `words` are the words of a line that follow
     each other with one space, in lower case.

     The lexer keeps the longest word that it knows
     (`TASLexer::NextToken`), and it does so after a keyword too. So
     a word that is printed after another word can be read with it:

     ```
     return key of x                 `return key` is an enumerator
     set y to nearest                `to nearest` is an enumerator of Standard Additions
     set y to recipient 1 of x       `to recipient` is a class of Mail
     make new window                 `new window target` is a property of Finder,
                                     but `new window` is no word: nothing is read longer
     ```

     - `count`: how many of the words are the word that was printed first.
     */
    package func readsLonger(_ words: [String], than count: Int) -> Bool {
        guard words.count > count, self.longWordStarts.contains(words.prefix(count + 1).joined(separator: " ")) else {
            return false
        }
        return (count + 1 ... words.count).contains { self.longWords.contains(words.prefix($0).joined(separator: " ")) }
    }

    /**
     True when `word`, printed for `code`, is not read as the name of
     the class in a reference of this form. The class is then written
     with its code:

     ```
     «class ctxt» id 5 of x      `text id 5 of x` is refused
     some «class STXT» of x      `some styled text of x` is refused
     «class obj » 2 of x         `reference 2 of x` is refused
     ```

     Only a word of the language is such a word (see
     `languageWordsNotInForm`). The word of an application for the
     same code is the name of a class in every form: `rich text id 5
     of x`, in Mail.
     */
    package func isNotClassWord(_ word: String, for code: Code4, in form: ReferenceForm) -> Bool {
        self.language?.terms[code] == word && languageWordsNotInForm[code]?.contains(form) == true
    }

    /**
     Returns the word that names, here, the variable whose name is
     stored as `code`, or `nil` when no word is known to do it.

     The compiler stores the name of a variable as a code when the name
     is a word that names a property:

     ```
     on join(quote, path)            the names are the codes 'quot' and 'FTPc'
     repeat with name in x           the name is the code 'pnam'
     ```

     A word that names a class makes no variable: `on f(text)`. The
     dictionaries do not say which word is which, so the words come from
     the compiler (see `variable_words` in `language.json`): those of
     the language and of Standard Additions. A word of the list is
     given only when it is the word of the code here.

     Inside a `tell` block, the application can give the word another
     meaning. The word is then given only when the application has it
     for the same code and for no class:

     ```
     tell application "Finder"            tell application "System Events"
         name      the variable 'pnam'        path      its own property 'ppth'
         folder    its class 'cfol'
     ```

     Without a word, the name is written as `«property quot»`, which
     compiles everywhere.
     */
    package func variableWord(_ code: Code4) -> String? {
        guard
            let word = self.variableWords[code],
            self.terms[code] == word,
            self.plurals[code] == nil
        else {
            return nil
        }
        if let reading = self.applicationWords[word.lowercased()], reading != .property(code), reading != .term(code) {
            return nil
        }
        return word
    }

    /**
     Returns the name of a language parameter without knowing its command.

     This works only when every AppleScript command that uses `code` gives
     it the same name. When the names differ, the result is `nil` and the
     caller must look in the specific `Command`.
     */
    package func parameter(_ code: Code4) -> String? {
        self.parameters[code]
    }

    mutating func addLanguage(_ dictionary: ScriptingDictionary) {
        self.language = dictionary
        var ambiguous: Set<Code4> = []
        for command in dictionary.commands.values {
            for (code, parameter) in command.parameters {
                if let name = parameters[code], name != parameter.name {
                    self.parameters[code] = nil
                    ambiguous.insert(code)
                } else if !ambiguous.contains(code) {
                    self.parameters[code] = parameter.name
                }
            }
        }
        self.dictionaries[dictionary.name] = dictionary
        self.names[dictionary.name.lowercased()] = dictionary.name
        self.variableWords = dictionary.variableWords
        self.variableWordKeys = Set(dictionary.variableWords.values.map { $0.lowercased() })
        // The words of the language are added before its keywords are
        // known here: `text` and `script` are words of the language.
        self.keywords = []
        self.addWords(dictionary)
        self.keywords = dictionary.keywords
        self.longWordStarts.formUnion(dictionary.keywords.flatMap(\.wordStarts))
        self.longWords.formUnion(dictionary.keywords.filter { $0.contains(" ") })
        // For a class of the language, the plural of the language is the
        // right one: `text 1 thru 2`, not `texts 1 thru 2`.
        for (code, plural) in dictionary.plurals where self.terms[code] == dictionary.terms[code] {
            self.plurals[code] = plural
        }
    }

    /**
     Adds a dictionary.

     The words of a scripting addition are known everywhere from then
     on. The words of an application are only kept for `scoped(to:)`.

     A dictionary with the name of one that is there already is added
     to it, whatever the case of the letters. It then gives a word only
     to the codes that had none: not to a code the first dictionary
     defines, and not to a code of the language or of a scripting
     addition. Without this, a file named like a well-known application
     could rename a command of the language inside the `tell` blocks of
     that application:

     ```
     built-in       tell application "Finder" to do shell script "…"
     learned        Finder.app, where `sysoexec` is named `reveal`
     printed        tell application "Finder" to reveal "…"        (before)
     ```

     The same holds for the dictionaries that the system adds to every
     application (see `intrinsicsDictionaryName`, `cocoaSuiteNames`).
     */
    package mutating func add(_ dictionary: ScriptingDictionary) {
        let name = self.names[dictionary.name.lowercased()] ?? dictionary.name
        var added = dictionary
        if self.dictionaries[name] != nil {
            added.removeWords(knownTo: self)
        }
        self.dictionaries[name, default: ScriptingDictionary(name: name)].merge(added)
        self.register(name)
        if dictionary.isScriptingAddition {
            self.addWords(dictionary)
        }
    }

    /**
     Records the name of a dictionary that was just set, its bundle
     identifier when no dictionary has it yet, and its creator code.

     A creator code is recorded for an application only. Every
     scripting addition of the classic Mac OS has the creator `ascr`.
     */
    private mutating func register(_ name: String) {
        self.names[name.lowercased()] = name
        guard let dictionary = self.dictionaries[name] else {
            return
        }
        let identifier = dictionary.bundleID.lowercased()
        if !identifier.isEmpty, self.identifierOwners[identifier] == nil {
            self.identifierOwners[identifier] = name
        }
        if dictionary.creator.isCreator, !dictionary.isScriptingAddition, self.creatorOwners[dictionary.creator]?.contains(name) != true {
            self.creatorOwners[dictionary.creator, default: []].append(name)
        }
    }

    /**
     Returns this registry for a script that keeps these applications:
     a name that no dictionary has is then one more name of the
     dictionary whose application has the creator code.

     A compiled script keeps the name that the file of the application
     had on the Mac of its author, and the creator code of the
     application. The name changes with each version, and the code does
     not:

     ```
     the script                                  the dictionary
     "CodeWarrior IDE 1.7.4"      CWIE           "CodeWarrior IDE 2.1"    CWIE
     "CodeWarrior IDE 2.1b1c4"    CWIE
     "BBEdit 3.5"                 R*ch           "BBEdit 4.5"             R*ch
     ```

     The system does the same: it looks for an application with the
     code, and the name is only what it prints when it finds none
     (`UASPushApplicationFromNameAndSignature`). Here the name comes
     first, because the dictionary with the name of the script is the
     one of its version.

     Several dictionaries can have one code: the versions of an
     application, or an application and its helper. Two versions do
     not agree on every code, so the script chooses: the dictionary
     that has a word for the most codes of the script.

     ```
     the script uses             BBEdit       BBEdit 4.5
     'aind'                      -            auto indent
     'R*ch' 'Nsrt'               -            insert text
     'comp'                      compact      Compile Errors
     ```

     When two dictionaries name as many codes, the first one added is
     chosen: a built-in dictionary comes before one that was learned.

     - `applications`: the name and the creator code of each
       application of the script. A code that is zero or `????` says
       nothing.
     - `codes`: gives the codes of the script. It is called only when
       a choice is to make.
     */
    package func naming(_ applications: [(name: String, creator: Code4)], codes: () -> ScriptCodes = { ScriptCodes() }) -> Registry {
        var result = self
        var used: ScriptCodes?
        for (text, creator) in applications where creator.isCreator {
            let name = text.applicationName
            guard
                self.dictionaries[name] == nil, self.names[name.lowercased()] == nil,
                result.scriptNames[name.lowercased()] == nil, let owners = self.creatorOwners[creator], var owner = owners.first
            else {
                continue
            }
            if owners.count > 1 {
                let script = used ?? codes()
                used = script
                var most = -1
                for candidate in owners {
                    // The words as a `tell` block has them: with those that the system adds to the application.
                    let count = self.words(of: .name(candidate))?.wordCount(of: script) ?? 0
                    if count > most {
                        most = count
                        owner = candidate
                    }
                }
            }
            result.scriptNames[name.lowercased()] = owner
        }
        return result
    }

    /** Makes the words of a dictionary known everywhere. Codes that are already known keep their meaning. */
    mutating func addWords(_ dictionary: ScriptingDictionary) {
        if !dictionary.reservedWords.isEmpty {
            self.scriptWords.formUnion(dictionary.reservedWords)
        }
        for (code, command) in dictionary.commands {
            guard var known = self.commands[code] else {
                self.commands[code] = command
                continue
            }
            // The same command with more parameters: `duplicate … with replacing`.
            for parameter in command.parameterOrder where known.parameters[parameter] == nil {
                known.parameters[parameter] = command.parameters[parameter]
                known.parameterOrder.append(parameter)
            }
            self.commands[code] = known
        }
        for (code, name) in dictionary.terms where self.terms[code] == nil {
            let className = dictionary.className(code).flatMap { self.canRead($0) ? $0 : nil }
            guard let word = self.canRead(name) ? name : className else {
                continue
            }
            terms[code] = word
            classNames[code] = className
            if dictionary.properties.contains(code), className == nil {
                propertyOnly.insert(code)
            }
        }
        for (code, name) in dictionary.enums where self.enums[code] == nil && self.canRead(name) {
            enums[code] = name
        }
        for (code, name) in dictionary.constants where self.constants[code] == nil && self.canRead(name) {
            constants[code] = name
        }
        // A plural is kept only with the name it belongs to: the
        // dictionary that gives the name of a code also gives its plural.
        for (code, name) in dictionary.plurals
            where self.plurals[code] == nil && self.terms[code] == dictionary.terms[code] && self.canRead(name)
        {
            plurals[code] = name
        }
        self.longWordStarts.formUnion(dictionary.longWordStarts)
        self.longWords.formUnion(dictionary.longWords)
        self.secondConstants.formUnion(dictionary.secondConstants)
    }

    /**
     Returns the registry built from the terminology inside the tool
     (see `BundledTerminology`):

     1. the words of the AppleScript language;
     2. Standard Additions, whose words a script can use everywhere;
     3. the other dictionaries, each for the `tell` blocks of its
        application.

     A code keeps the first name it gets. So outside a `tell` block a
     word of the language is never replaced by the word that Standard
     Additions has for the same code.

     The registry is built once, on first use, and then shared.

     - Throws: when the program has no terminology inside it, or when
       it cannot be read.
     */
    package static func `default`() throws -> Registry {
        try self.cachedDefault.get()
    }

    private static let cachedDefault: Result<Registry, any Error> = Result {
        guard let bundled = BundledTerminology.store else {
            throw ScriptError(
                "this program has no terminology inside it: the section "
                    + "\(BundledTerminology.segment),\(BundledTerminology.section) is missing",
            )
        }
        return try Registry(dictionaries: TerminologyStore(data: bundled).dictionaries)
    }

    /**
     Creates the registry of chosen dictionaries. They give their words
     in the order that `default()` tells, whatever their order in the
     list:

     1. the first dictionary of the language;
     2. each dictionary of Standard Additions;
     3. the others, in the order of the list.

     A code keeps the first name it gets, and a dictionary with the
     name of one that is there already is added to it (see `add`). So
     a dictionary that is left out gives its place to the next one
     with its name:

     ```
     Pages of the tool, Pages that was learned     the first one names a code, the second one the codes that are left
     Pages that was learned, alone                 it names all its codes
     ```

     A list with no dictionary of the language makes a registry that
     knows no word of the language. This is public through
     `ScriptingTerminology.init(_:)`: Script Decompiler app lets its
     user choose the dictionaries.
     */
    package init(dictionaries: [ScriptingDictionary]) {
        let language = dictionaries.firstIndex { $0.name == languageDictionaryName }
        if let language {
            self.addLanguage(dictionaries[language])
        }
        var others: [ScriptingDictionary] = []
        for (index, dictionary) in dictionaries.enumerated() where index != language {
            guard dictionary.name == standardAdditionsName else {
                others.append(dictionary)
                continue
            }
            let isFirst = self.dictionaries[standardAdditionsName] == nil
            self.add(dictionary)
            if isFirst {
                // The name a script can use: `tell application "Standard Additions"` is not one, but a search by name is.
                self.dictionaries["Standard Additions"] = dictionary
                self.register("Standard Additions")
            }
        }
        for dictionary in others {
            self.add(dictionary)
        }
    }
}

/** The name of the dictionary of Standard Additions. */
package let standardAdditionsName = "StandardAdditions"

/**
 The commands of Standard Additions that are tight-binding functions,
 and that have a direct parameter. After the word of such a command,
 the compiler reads one term, and not a whole expression:

 ```
 ASCII character a + 1       (ASCII character a) + 1
 do shell script a & b       do shell script (a & b)
 ```

 The mark is in the old dictionary of Standard Additions, the `aete`
 resource of `StandardAdditions.rsrc`: bit 12 of the flags of the reply
 (`kAEUTTightBindingFunction`). An `.sdef` file cannot give it, so the
 terminology files of the tool do not have it. A compiled script has it
 in the event of a command that the source named by its word (see
 `EventIdentifier.bindsTightly`). This list is for an event that does
 not have it: the source named the command by its code, or the file was
 changed by hand.

 Six other commands have the mark and no parameter, so nothing is read
 after their word: `current date`, `list disks`, `scripting components`,
 `get volume settings`, `system info` and `time to GMT`.
 */
package let tightBindingCommands: Set<EventCode> = ["sysontoc", "sysocton", "rdwrgeof"]

/**
 The commands of Standard Additions that the compiler sends to
 `current application` in a script with the line
 `use scripting additions`. It puts a `tell` block that the source does
 not have around each of them, and around no other command:

 ```
 use scripting additions

 ASCII number c             PushLiteral «current application», Tell,
                            PushVariable c, Push0, MessageSend «ASCII number», EndTell
 do shell script c          PushVariable c, Push0, MessageSend «do shell script»
 ```

 The compiler of macOS 27.2 was asked with one handler for each of the
 48 commands of Standard Additions. Five got the block: `ASCII
 character`, `ASCII number`, `offset`, `random number` and `round`.
 They are the five commands that the `Info.plist` of
 `StandardAdditions.osax` declares with the context `Any`, under
 `OSAXHandlers` and `Events`: a command that every process can answer.
 The other commands have the context `Process`, `User` or `Machine`.
 The code of the compiler names none of the five.
 */
package let commandsToldToCurrentApplication: Set<EventCode> = ["sysontoc", "sysocton", "sysooffs", "sysorand", "sysorond"]

/**
 The dictionaries that Cocoa adds to an application that has script
 suites and no `.sdef` file, like TextEdit:

 ```
 Foundation       the standard suite: `make`, `count`, `document`, `window`, `properties`
 AppKit           the text suite: `paragraph`, `word`, `attribute run`
 CocoaStandard    the types for printing: `print settings`, `copies`
 ```

 Cocoa makes the types for printing itself, from no file. The
 standard suite for `.sdef` files has the same ones, and its other
 words are those of the first two.
 */
let cocoaSuiteNames = ["Foundation", "AppKit", "CocoaStandard"]

/**
 The name of the dictionary with the words that the system adds to
 every application that has an `.sdef` file: the file `Intrinsics.sdef`
 of Foundation. It has the properties `class` and `properties`, the
 class `item`, and some types (`specifier`, `any`…). An application
 with script suites gets `properties` from the standard suite of Cocoa.

 So inside a `tell` block for an application, `properties` is a
 property, and outside it is the plural of the class `property`:

 ```
 tell application "Safari" to properties of window 1     «class pALL» of window 1
 properties of x                                         every «class prop» of x
 ```
 */
package let intrinsicsDictionaryName = "Intrinsics"

/**
 Event codes that old scripts spell with different letter case. Each one
 maps to the spelling used by the dictionaries.
 */
let compatibilityEventAliases: [EventCode: EventCode] = ["CoRedelo": "coredelo", "CoRedoex": "coredoex"]

package extension String {
    /**
     True for a name that the compiler can read as one word of a
     dictionary. The lexer cuts the source into parts, and it looks
     for the parts with one space between them (`TASLexer::NextToken`).
     So a name is read only when it is such parts, with one space
     between them:

     ```
     large 4 bit icon          yes: names and a number
     Name & Extension panel    yes: `&` is a part by itself
     desktop-object            no: the lexer makes `desktop`, `-`, `object`
     read/write, ICN#          no
     café                      no: a letter that is not ASCII ends a name
     ```

     The compiler was asked, with a dictionary made for the test. A
     part is a name (`bit4`, `x_y`), a number (`12`, `1.5`), or one of
     the signs `&`, `+`, `-`, `*`, `/` and `=`.
     */
    var isReadableTerm: Bool {
        let parts = self.split(separator: " ", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { part in
            guard let first = part.unicodeScalars.first else {
                return false
            }
            let scalars = part.unicodeScalars
            let isDigit: (Unicode.Scalar) -> Bool = { ("0" ... "9").contains($0) }
            let isLetter: (Unicode.Scalar) -> Bool = { ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) || $0 == "_" }
            if isLetter(first) {
                return scalars.allSatisfy { isLetter($0) || isDigit($0) }
            }
            if isDigit(first) {
                let halves = part.split(separator: ".", omittingEmptySubsequences: false)
                return halves.count <= 2 && halves.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(isDigit) }
            }
            return scalars.count == 1 && "&+-*/=".unicodeScalars.contains(first)
        }
    }

    /**
     The starts of this name that have two parts or more, in lower
     case, and the name itself:

     ```
     text item delimiters    →  "text item", "text item delimiters"
     name                    →  nothing
     ```
     */
    var wordStarts: [String] {
        let parts = self.lowercased().split(separator: " ")
        return parts.count < 2 ? [] : (2 ... parts.count).map { parts.prefix($0).joined(separator: " ") }
    }
}
