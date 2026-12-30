import Extensions
import Foundation

package let terminologyStoreSchemaVersion = 1

/**
 A file of dictionaries: what the tool knows, or has learned, about the
 words of applications.

 The dictionaries compiled into the tool and the ones a user adds with
 `osatool terminology learn` use this same JSON format:

 ```
 {
   "schema_version": 1,
   "system": "Version 27.3 (Build 26C5047e)",
   "dictionaries": [
     { "name": "Finder",
       "id": "com.apple.finder",
       "creator": "MACS",
       "icon": "iVBORw0KGgo…",
       "sources": ["/System/Library/CoreServices/Finder.app/…/Finder.sdef"],
       "commands":    [{ "code": "fndrgstl", "name": "sort", "direct": true,
                         "parameters": [{ "code": "by  ", "name": "by", "type": "property" }] }],
       "terms":       [{ "code": "cfol", "name": "folder" }],
       "enumerators": [{ "code": "snam", "name": "name" }],
       "constants":   [{ "code": "earrsnam", "name": "name" }],
       "plurals":     [{ "code": "cfol", "name": "folders" }],
       "classes":     [{ "code": "cfol", "name": "folder" }],
       "properties":  ["desk"] }
   ]
 }
 ```

 `terms` has one word for each code. `classes` and `properties` say
 what a word names: the name of the class with a code, and the codes
 that name a property (see `ScriptingDictionary`). A file that an
 older version of the tool wrote has `terms` only, and it is read as
 before.

 `id` and `creator` are the bundle identifier and the creator code of
 the application. `icon` is the icon of an application of the classic
 Mac OS: a PNG picture, in base64 (see `ClassicIcon`). A dictionary
 that has none has no such line. The picture is not read with the
 file, since `decompile` needs no icon: it is checked when a program
 asks for it, and when the file is written again. A text that is not
 such a picture is then left out.

 Lists are sorted by code, so two versions of a file can be compared.

 A file that only a program reads can be smaller: the same JSON on one
 line without spaces (`compact`), and that text as a zlib stream. The
 terminology inside the tool is stored that way. A store is read from
 any of these forms.
 */
package struct TerminologyStore: Sendable {
    /** The system the files were read on, as free text. */
    package var system: String
    package var dictionaries: [ScriptingDictionary]

    package init(system: String = "", dictionaries: [ScriptingDictionary] = []) {
        self.system = system
        self.dictionaries = dictionaries
    }

    /**
     Reads a store from JSON, or from JSON compressed as a zlib stream.

     - Throws: when the JSON is invalid, has another schema version, or
       holds a code that is not four (or eight) bytes.
     */
    package init(data: Data) throws {
        let file: StoreFile
        do {
            file = try JSONDecoder().decode(StoreFile.self, from: data.isZlibStream ? data.zlibDecompressed() : data)
        } catch let error as ScriptError {
            throw ScriptError("parse terminology store: \(error.message)")
        } catch {
            throw ScriptError("parse terminology store: \(error.localizedDescription)")
        }
        if file.schemaVersion != terminologyStoreSchemaVersion {
            throw ScriptError("unsupported terminology store version \(file.schemaVersion)")
        }
        self.system = file.system ?? ""
        self.dictionaries = try file.dictionaries.map { try $0.dictionary() }
    }

    /**
     Writes the store as JSON: one line for each command, term, enumerator
     and constant, in code order, so that two versions compare line by line.

     - `compact`: write all on one line and without a space.
     */
    package func data(compact: Bool = false) -> Data {
        /** The entries of one table, in code order. */
        func entries<Code: Comparable>(_ table: [(code: Code, text: String, name: String)]) -> [JSONValue] {
            table.sorted { $0.code < $1.code }.map { .line(.object([("code", .string($0.text)), ("name", .string($0.name))])) }
        }
        let dictionaries = self.dictionaries.map { dictionary -> JSONValue in
            let commands = dictionary.commands.values.sorted { $0.code.rawValue < $1.code.rawValue }.map { command -> JSONValue in
                var fields: [(String, JSONValue)] = [("code", .string(command.code.text)), ("name", .string(command.name))]
                if command.hasDirectParameter {
                    fields.append(("direct", .boolean(true)))
                }
                let parameters = command.parameterOrder.compactMap { code in
                    command.parameters[code].map { parameter -> JSONValue in
                        var fields: [(String, JSONValue)] = [("code", .string(code.text)), ("name", .string(parameter.name))]
                        if !parameter.type.isEmpty {
                            fields.append(("type", .string(parameter.type)))
                        }
                        return .object(fields)
                    }
                }
                if !parameters.isEmpty {
                    fields.append(("parameters", .array(parameters)))
                }
                return .line(.object(fields))
            }
            let lists: [(String, [JSONValue])] = [
                ("sources", dictionary.sources.map { .string($0) }),
                ("commands", commands),
                ("terms", entries(dictionary.terms.map { ($0.key.rawValue, $0.key.text, $0.value) })),
                ("enumerators", entries(dictionary.enums.map { ($0.key.rawValue, $0.key.text, $0.value) })),
                ("constants", entries(dictionary.constants.map { ($0.key.rawValue, $0.key.text, $0.value) })),
                ("plurals", entries(dictionary.plurals.map { ($0.key.rawValue, $0.key.text, $0.value) })),
                ("classes", entries(dictionary.classes.map { ($0.key.rawValue, $0.key.text, $0.value) })),
                ("properties", dictionary.properties.sorted { $0.rawValue < $1.rawValue }.map { .string($0.text) }),
                ("second_codes", dictionary.secondCodes.sorted { $0.rawValue < $1.rawValue }.map { .string($0.text) }),
                ("second_constants", dictionary.secondConstants.sorted { $0.rawValue < $1.rawValue }.map { .string($0.text) }),
                ("keywords", dictionary.keywords.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map { .string($0) }),
                ("reserved_words", dictionary.reservedWords.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map { .string($0) }),
                ("variable_words", entries(dictionary.variableWords.map { ($0.key.rawValue, $0.key.text, $0.value) })),
            ]
            // A list with nothing in it is left out.
            let identifier: [(String, JSONValue)] = dictionary.bundleID.isEmpty ? [] : [("id", .string(dictionary.bundleID))]
            let creator: [(String, JSONValue)] = dictionary.creator.isCreator ? [("creator", .string(dictionary.creator.text))] : []
            let picture = (try? dictionary.icon?.png()).map { [("icon", JSONValue.string($0.base64EncodedString()))] } ?? []
            let filled = lists.filter { !$0.1.isEmpty }.map { ($0.0, JSONValue.array($0.1)) }
            return .object([("name", .string(dictionary.name))] + identifier + creator + picture + filled)
        }
        var root: [(String, JSONValue)] = [("schema_version", .number(terminologyStoreSchemaVersion))]
        if !self.system.isEmpty {
            root.append(("system", .string(self.system)))
        }
        root.append(("dictionaries", .array(dictionaries)))
        return Data(JSONValue.object(root).text(compact: compact).utf8)
    }

    /**
     Adds dictionaries. One that has the name of a dictionary already in
     the store takes its place. The result is sorted by name.

     A store can have two dictionaries of one name: an application
     that shares the file keeps two applications of one name apart,
     and the first one gives its words first. Both stay, in their
     order, until a dictionary of that name is added: it then takes
     the place of both.
     */
    package mutating func replace(with dictionaries: [ScriptingDictionary]) {
        let added = Set(dictionaries.map(\.name))
        let all = self.dictionaries.filter { !added.contains($0.name) } + dictionaries
        // Two dictionaries of one name keep their order.
        self.dictionaries = all.enumerated().sorted { first, second in
            first.element.name == second.element.name
                ? first.offset < second.offset
                : first.element.name.utf8.lexicographicallyPrecedes(second.element.name.utf8)
        }.map(\.element)
    }
}

extension ScriptingDictionary {
    /**
     Takes out every code that the registry has a word for outside any
     `tell` block: the codes of the language and of the scripting
     additions. A code is one thing for a class, a property and an
     enumerator, so a word for one of them takes out the others too.
     A plural goes with its word.
     */
    mutating func removeWords(knownTo registry: Registry) {
        self.commands = self.commands.filter { registry.commands[$0.key] == nil }
        let isFree: (Code4) -> Bool = { registry.terms[$0] == nil && registry.enums[$0] == nil }
        self.terms = self.terms.filter { isFree($0.key) }
        self.enums = self.enums.filter { isFree($0.key) }
        self.constants = self.constants.filter { registry.constants[$0.key] == nil }
        self.plurals = self.plurals.filter { self.terms[$0.key] != nil }
        self.classes = self.classes.filter { self.terms[$0.key] != nil }
        self.properties = self.properties.filter { self.terms[$0] != nil }
        self.secondCodes = self.secondCodes.filter { self.terms[$0] != nil }
        self.secondConstants = self.secondConstants.filter { self.constants[$0] != nil }
    }
}

package extension ScriptingDictionary {
    /**
     Adds the content of another dictionary. A code that is already
     defined keeps its meaning.
     */
    mutating func merge(_ other: ScriptingDictionary) {
        // A name that is here with another code keeps the code that is here:
        // the code of the other dictionary is a second code of the word.
        // The files of a script suite do not give the order of its words (see
        // `WordReading.several`), so none of its codes is noted: the word is then
        // the word of several codes.
        let first = other.usesCocoaSuites ? FirstCodes() : self.firstCodes
        for (code, name) in other.classes where self.terms[code] == nil && !other.secondCodes.contains(code) {
            if let known = first.classes[name.lowercased()], known != code {
                self.secondCodes.insert(code)
            }
        }
        for code in other.properties where self.terms[code] == nil && !other.secondCodes.contains(code) && other.classes[code] == nil {
            if let name = other.terms[code], let known = first.properties[name.lowercased()], known != code {
                self.secondCodes.insert(code)
            }
        }
        for (code, name) in other.constants where self.constants[code] == nil && !other.secondConstants.contains(code) {
            if let known = first.constants[name.lowercased()], known != code {
                self.secondConstants.insert(code)
            }
        }
        self.secondCodes.formUnion(other.secondCodes.filter { self.terms[$0] == nil })
        self.secondConstants.formUnion(other.secondConstants.filter { self.constants[$0] == nil })
        self.sources.append(contentsOf: other.sources.filter { !self.sources.contains($0) })
        self.commands.merge(other.commands) { current, _ in current }
        self.terms.merge(other.terms) { current, _ in current }
        self.enums.merge(other.enums) { current, _ in current }
        self.constants.merge(other.constants) { current, _ in current }
        self.plurals.merge(other.plurals) { current, _ in current }
        self.classes.merge(other.classes) { current, _ in current }
        self.properties.formUnion(other.properties)
        self.keywords.formUnion(other.keywords)
        self.reservedWords.formUnion(other.reservedWords)
        self.variableWords.merge(other.variableWords) { current, _ in current }
        if self.bundleID.isEmpty {
            self.bundleID = other.bundleID
        }
        if !self.creator.isCreator {
            self.creator = other.creator
        }
        if self.iconPNG == nil {
            self.iconPNG = other.iconPNG
        }
    }
}

// MARK: - The JSON layout

private struct StoreFile: Decodable {
    var schemaVersion: Int
    var system: String?
    var dictionaries: [StoreDictionary]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case system, dictionaries
    }
}

private struct StoreEntry: Decodable {
    var code: String
    var name: String
}

private struct StoreParameter: Decodable {
    var code: String
    var name: String
    var type: String?
}

private struct StoreCommand: Decodable {
    var code: String
    var name: String
    var direct: Bool?
    var parameters: [StoreParameter]?
}

private struct StoreDictionary: Decodable {
    var name: String
    var id: String?
    var creator: String?
    var icon: String?
    var sources: [String]?
    var commands: [StoreCommand]?
    var terms: [StoreEntry]?
    var enumerators: [StoreEntry]?
    var constants: [StoreEntry]?
    var plurals: [StoreEntry]?
    var classes: [StoreEntry]?
    var properties: [String]?
    var secondCodes: [String]?
    var secondConstants: [String]?
    var keywords: [String]?
    var reservedWords: [String]?
    var variableWords: [StoreEntry]?

    enum CodingKeys: String, CodingKey {
        case name, id, creator, icon, sources, commands, terms, enumerators, constants, plurals, classes, properties, keywords
        case secondCodes = "second_codes"
        case secondConstants = "second_constants"
        case reservedWords = "reserved_words"
        case variableWords = "variable_words"
    }

    func dictionary() throws -> ScriptingDictionary {
        var dictionary = ScriptingDictionary(name: self.name, sources: self.sources ?? [])
        dictionary.reservedWords = Set(self.reservedWords ?? [])
        dictionary.keywords = Set(self.keywords ?? [])
        dictionary.bundleID = self.id ?? ""
        // The picture is kept unread. A text that is too long for an icon is left out now.
        dictionary.iconPNG = self.icon.flatMap { $0.utf8.count <= 2 * ClassicIcon.maximumPNGSize ? Data(base64Encoded: $0) : nil }
        do {
            if let creator = self.creator {
                dictionary.creator = try Code4(parsing: creator)
            }
            for item in self.commands ?? [] {
                var command = try Command(code: EventCode(parsing: item.code), name: item.name, hasDirectParameter: item.direct ?? false)
                for parameter in item.parameters ?? [] {
                    let code = try Code4(parsing: parameter.code)
                    command.parameters[code] = CommandParameter(code: code, name: parameter.name, type: parameter.type ?? "")
                    command.parameterOrder.append(code)
                }
                dictionary.commands[command.code] = command
            }
            for item in self.terms ?? [] {
                try dictionary.terms[Code4(parsing: item.code)] = item.name
            }
            for item in self.enumerators ?? [] {
                try dictionary.enums[Code4(parsing: item.code)] = item.name
            }
            for item in self.constants ?? [] {
                try dictionary.constants[EventCode(parsing: item.code)] = item.name
            }
            for item in self.plurals ?? [] {
                try dictionary.plurals[Code4(parsing: item.code)] = item.name
            }
            for item in self.classes ?? [] {
                try dictionary.classes[Code4(parsing: item.code)] = item.name
            }
            for item in self.properties ?? [] {
                try dictionary.properties.insert(Code4(parsing: item))
            }
            for item in self.secondCodes ?? [] {
                try dictionary.secondCodes.insert(Code4(parsing: item))
            }
            for item in self.secondConstants ?? [] {
                try dictionary.secondConstants.insert(EventCode(parsing: item))
            }
            for item in self.variableWords ?? [] {
                try dictionary.variableWords[Code4(parsing: item.code)] = item.name
            }
        } catch {
            throw ScriptError("terminology store, dictionary \(self.name.quoted): \(error.message)")
        }
        return dictionary
    }
}
