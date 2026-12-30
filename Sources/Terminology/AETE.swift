import Extensions

/**
 The first eight bytes of an `aete` resource.

 ```
 1   version, major          1
 1   version, minor          0
 2   language                0: English, 1: French, 11: Japanese
 2   script                  0: Roman, 1: Japanese
 2   the number of suites
 ```

 An application can have one resource for each language: the old
 scripting additions of Apple have four. The number of the resource is
 then the language, plus 256 for each script after Roman.
 */
package struct AETEHeader: Equatable, Sendable {
    package var language: Int
    package var script: Int
    package var suites: Int

    /** True for the English words, in the Roman script: what a script is printed with. */
    package var isEnglish: Bool {
        self.language == 0 && self.script == 0
    }

    /** True when the texts are in MacRoman, the only encoding that is read. */
    package var isRoman: Bool {
        self.script == 0
    }

    /**
     Reads the header.

     - Returns: `nil` when there are fewer than eight bytes.
     */
    package init?(_ data: some Collection<UInt8>) {
        let bytes = Array(data.prefix(8))
        guard bytes.count == 8 else {
            return nil
        }
        self.language = Int(bytes[2]) << 8 | Int(bytes[3])
        self.script = Int(bytes[4]) << 8 | Int(bytes[5])
        self.suites = Int(bytes[6]) << 8 | Int(bytes[7])
    }
}

/**
 Reads an old dictionary: an `aete` resource ("Apple event terminology
 extension"). An application of the classic Mac OS has its words
 there, and so does a Carbon application of Mac OS X.

 After the header (see `AETEHeader`) come the suites. `s` is a text:
 one byte for its length, then its bytes in MacRoman.

 ```
 suite
   s s   name, description
   4     code
   2 2   level, version
   2     the number of events, then each event
   2     the number of classes, then each class
   2     the number of comparison operators, then each one
   2     the number of enumerations, then each one
 event                                              → commands
   s s   name, description
   4 4   class and ID: the code of the command
   4     type of the reply                          then  s  description,  2  flags
   4     type of the direct parameter               then  s  description,  2  flags
   2     the number of parameters
     s   name                                       → parameters
     4 4 keyword, type                              then  s  description,  2  flags
 class                                              → terms, classes
   s     name
   4     code
   s     description
   2     the number of properties
     s   name                                       → terms, properties
     4 4 code, type                                 then  s  description,  2  flags
   2     the number of elements
     4   class                                      then  2  the number of key forms,  4  for each
 comparison operator
   s     name                                       then  4  code,  s  description
 enumeration
   4     code
   2     the number of enumerators
     s   name                                       → enums, constants
     4   code                                       then  s  description
 ```

 Every number has its high byte first. A code and a number start at an
 even place, counted from the start of the resource: a text, or two
 texts in a row, are followed by one byte more when they end at an odd
 place. The layout is the one of `AEUserTermTypes.r`.

 A comparison operator gives no word: the language has them.

 - Throws: when the resource ends before the last suite does.
 */
package func parseAETE(name: String, data: some Collection<UInt8>) throws -> ScriptingDictionary {
    var definitions = AETEDefinitions()
    do {
        try definitions.read(Array(data))
    } catch {
        throw ScriptError("parse \(name) aete: \(error.message)")
    }
    return definitions.dictionary(name: name)
}

/**
 What an `aete` resource defines, in its order, and the dictionary
 that the compiler makes of it.

 A resource can define a code twice, and a word twice. The compiler of
 Apple was asked what it does then, with resources made for the
 question. From a code to its word:

 ```
 a command              the last definition, with its parameters only
 a keyword twice        the first name, inside one command:
                        "with", then "with wax" → with
 a class                the last name
 a property             the last name
 a class, a property    the name of the class, wherever the property is
 an enumerator          the last name in its enumeration; with no known
                        enumeration, the first enumeration that has it
 ```

 From a word to its code, the first definition stays, as in a
 definition file: the first class with the name, the first property,
 the first enumerator. The compiler prints the word for each of its
 codes. Here the other codes are noted (`secondCodes`,
 `secondConstants`), so that the printer keeps their raw form: the
 text then compiles to the same codes.

 **A direct parameter:** A command has one when the type of its direct
 parameter is not `null`.

 **A plural name:** A class is in the resource a second time, under its
 plural name. This second class has a property with the code `c@#!`
 and the flag `plural`:

 ```
 "window"    'cwin'    the properties of a window
 "windows"   'cwin'    one property: ""  'c@#!'  with the flag plural
 ```

 A class has no plural name when the resource does not give one. The
 compiler makes one for a definition file only (see `parseSDEF`). A
 class that has a plural name only is named by it: `every windows`.

 **The property `c@#!`** gives no word. Without the flag it tells what
 the class inherits from, and its name is no word of a script:
 `<Inheritance>`. The compiler prints this name all the same, or
 nothing when the last such property has no name.
 */
struct AETEDefinitions {
    /** The commands. A later one with the same code takes the place. */
    private var commands: [EventCode: Command] = [:]
    /** The names of the classes, with their codes. */
    private var classes: [(code: Code4, word: String)] = []
    /** The plural names of the classes. */
    private var plurals: [(code: Code4, word: String)] = []
    /** The names of the properties. */
    private var properties: [(code: Code4, word: String)] = []
    /** The names of the enumerators, each with the code of its enumeration. */
    private var enumerators: [(group: Code4, member: Code4, word: String)] = []

    /** The code of a property that says something of its class. */
    private static let specialClassProperties: Code4 = "c@#!"

    /** The flag of a term that is a plural: bit 0, `kAEUTPlural`. */
    private static let pluralFlag = 1

    /**
     Reads what a resource defines.

     - Throws: when the resource ends before its last suite does.
     */
    mutating func read(_ bytes: [UInt8]) throws {
        var reader = AETEReader(bytes: bytes)
        // The version, the language and the script: see `AETEHeader`.
        try reader.skip(6)
        for _ in try 0 ..< reader.number() {
            try reader.skipText()
            try reader.skipText()
            reader.align()
            // The code of the suite, its level and its version.
            try reader.skip(8)
            for _ in try 0 ..< reader.number() {
                try self.readEvent(&reader)
            }
            for _ in try 0 ..< reader.number() {
                try self.readClass(&reader)
            }
            for _ in try 0 ..< reader.number() {
                try reader.skipText()
                reader.align()
                _ = try reader.code()
                try reader.skipText()
                reader.align()
            }
            for _ in try 0 ..< reader.number() {
                try self.readEnumeration(&reader)
            }
        }
    }

    private mutating func readEvent(_ reader: inout AETEReader) throws {
        let word = try reader.text()
        try reader.skipText()
        reader.align()
        var command = try Command(code: EventCode(first: reader.code(), second: reader.code()), name: word)
        // The reply: its type, its description, its flags.
        _ = try reader.code()
        try reader.skipText()
        reader.align()
        _ = try reader.number()
        command.hasDirectParameter = try reader.code() != "null"
        try reader.skipText()
        reader.align()
        _ = try reader.number()
        for _ in try 0 ..< reader.number() {
            let parameterName = try reader.text()
            reader.align()
            let keyword = try reader.code()
            let type = try reader.code()
            try reader.skipText()
            reader.align()
            _ = try reader.number()
            if !parameterName.isEmpty, command.parameters[keyword] == nil {
                // The decompiler prints a boolean parameter as `with` / `without`.
                command.parameters[keyword] = CommandParameter(code: keyword, name: parameterName, type: type == "bool" ? "boolean" : "")
                command.parameterOrder.append(keyword)
            }
        }
        if !word.isEmpty {
            self.commands[command.code] = command
        }
    }

    private mutating func readClass(_ reader: inout AETEReader) throws {
        let word = try reader.text()
        reader.align()
        let code = try reader.code()
        try reader.skipText()
        reader.align()
        var isPlural = false
        for _ in try 0 ..< reader.number() {
            let propertyName = try reader.text()
            reader.align()
            let propertyCode = try reader.code()
            _ = try reader.code()
            try reader.skipText()
            reader.align()
            let flags = try reader.number()
            if propertyCode == Self.specialClassProperties {
                isPlural = isPlural || flags & Self.pluralFlag != 0
            } else if !propertyName.isEmpty {
                self.properties.append((propertyCode, propertyName))
            }
        }
        for _ in try 0 ..< reader.number() {
            _ = try reader.code()
            for _ in try 0 ..< reader.number() {
                _ = try reader.code()
            }
        }
        if word.isEmpty {
            return
        }
        if isPlural {
            self.plurals.append((code, word))
        } else {
            self.classes.append((code, word))
        }
    }

    private mutating func readEnumeration(_ reader: inout AETEReader) throws {
        let group = try reader.code()
        for _ in try 0 ..< reader.number() {
            let word = try reader.text()
            reader.align()
            let member = try reader.code()
            try reader.skipText()
            reader.align()
            if !word.isEmpty {
                self.enumerators.append((group, member, word))
            }
        }
    }

    /** The dictionary that the definitions make: see the rules above. */
    func dictionary(name: String) -> ScriptingDictionary {
        var dictionary = ScriptingDictionary(name: name)
        dictionary.commands = self.commands
        // A later name takes the place, and the name of a class comes over the name of a property.
        for (code, word) in self.properties {
            dictionary.terms[code] = word
            dictionary.properties.insert(code)
        }
        for (code, word) in self.plurals {
            dictionary.plurals[code] = word
        }
        for (code, word) in self.classes {
            dictionary.classes[code] = word
        }
        for (code, word) in dictionary.plurals where dictionary.classes[code] == nil {
            dictionary.classes[code] = word
        }
        for (code, word) in dictionary.classes {
            dictionary.terms[code] = word
        }
        // The code that each word compiles to: the first one.
        var first = FirstCodes()
        for (code, word) in self.classes where first.classes[word.lowercased()] == nil {
            first.classes[word.lowercased()] = code
        }
        for (code, word) in self.properties where first.properties[word.lowercased()] == nil {
            first.properties[word.lowercased()] = code
        }
        for (code, word) in dictionary.classes {
            if let known = first.classes[word.lowercased()], known != code {
                dictionary.secondCodes.insert(code)
            }
        }
        for code in dictionary.properties where dictionary.classes[code] == nil {
            if let word = dictionary.terms[code], let known = first.properties[word.lowercased()], known != code {
                dictionary.secondCodes.insert(code)
            }
        }
        // An enumerator with no known enumeration has the name that its first enumeration gives.
        var firstGroups: [Code4: Code4] = [:]
        for (group, member, word) in self.enumerators {
            let constant = EventCode(first: group, second: member)
            dictionary.constants[constant] = word
            if firstGroups[member] == nil {
                firstGroups[member] = group
            }
            if first.constants[word.lowercased()] == nil {
                first.constants[word.lowercased()] = constant
            }
        }
        for (member, group) in firstGroups {
            dictionary.enums[member] = dictionary.constants[EventCode(first: group, second: member)]
        }
        for (constant, word) in dictionary.constants {
            if let known = first.constants[word.lowercased()], known != constant {
                dictionary.secondConstants.insert(constant)
            }
        }
        return dictionary
    }
}

/**
 Reads the fields of an `aete` resource, one after the other.

 Each list of the resource says how many entries it has, in 16 bits,
 and the lists are nested. Every entry is at least one byte, and a read
 after the last byte is an error: so the work is never more than the
 size of the resource, whatever the numbers say.
 */
struct AETEReader {
    let bytes: [UInt8]
    var position = 0

    /** Moves over `count` bytes. */
    mutating func skip(_ count: Int) throws {
        guard self.position + count <= self.bytes.count else {
            throw ScriptError("the resource ends at byte \(self.bytes.count), inside a field")
        }
        self.position += count
    }

    /** Reads a number of 16 bits. */
    mutating func number() throws -> Int {
        try self.skip(2)
        return Int(self.bytes[self.position - 2]) << 8 | Int(self.bytes[self.position - 1])
    }

    mutating func code() throws -> Code4 {
        try self.skip(4)
        return Code4(bytes: self.bytes[self.position - 4 ..< self.position])
    }

    /** Reads a text: one byte for its length, then its bytes in MacRoman. */
    mutating func text() throws -> String {
        try self.skip(1)
        let length = Int(self.bytes[self.position - 1])
        try self.skip(length)
        return String(macRoman: self.bytes[self.position - length ..< self.position])
    }

    /** Moves over a text that is not kept: a description. */
    mutating func skipText() throws {
        try self.skip(1)
        try self.skip(Int(self.bytes[self.position - 1]))
    }

    /** Moves to the next even place. */
    mutating func align() {
        self.position += self.position & 1
    }
}
