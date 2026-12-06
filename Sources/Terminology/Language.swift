import Extensions
import Foundation

let languageSchemaVersion = 1

/** The name of the dictionary that holds the words of the language itself. */
package let languageDictionaryName = "AppleScript Language"

/**
 The content of `language.json`, generated from AppleScript's system
 terminology (`OSAGetSysTerminology`).

 Terms, enumerations and command parameters stay in separate lists,
 because the same four-byte code can have a different name in each one.

 The file is only read: `parseLanguageDefinition` turns it into a
 dictionary. A key that is missing reads as empty.
 */
struct LanguageDefinition: Decodable {
    var schemaVersion: Int
    var source: String
    var commands: [LanguageCommand]
    var terms: [LanguageTerm]
    var enumerations: [LanguageTerm]
    /**
     The words that cannot be the name of a variable without bars, in
     lower case. `Scripts/reserved-words.py` asks the compiler for them.
     */
    var reservedWords: [String]
    /**
     The words that the compiler reads as the name of a variable, with
     their codes. `Scripts/variable-words.py` asks the compiler for them.
     */
    var variableWords: [LanguageTerm]
    /**
     The keywords of the language, as the compiler has them: the texts
     of the resource `TERM` of the dialect (`TASKeywordHash::Init`).
     `Scripts/dialect-keywords.py` reads them.
     */
    var keywords: [String]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case reservedWords = "reserved_words"
        case variableWords = "variable_words"
        case source, commands, terms, enumerations, keywords
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        self.source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        self.commands = try container.decodeIfPresent([LanguageCommand].self, forKey: .commands) ?? []
        self.terms = try container.decodeIfPresent([LanguageTerm].self, forKey: .terms) ?? []
        self.enumerations = try container.decodeIfPresent([LanguageTerm].self, forKey: .enumerations) ?? []
        self.reservedWords = try container.decodeIfPresent([String].self, forKey: .reservedWords) ?? []
        self.variableWords = try container.decodeIfPresent([LanguageTerm].self, forKey: .variableWords) ?? []
        self.keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
    }
}

struct LanguageCommand: Decodable {
    var code: String
    var name: String
    var hasDirectParameter: Bool
    var parameters: [LanguageParameter]

    enum CodingKeys: String, CodingKey {
        case code, name, parameters
        case hasDirectParameter = "has_direct_parameter"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.hasDirectParameter = try container.decodeIfPresent(Bool.self, forKey: .hasDirectParameter) ?? false
        self.parameters = try container.decodeIfPresent([LanguageParameter].self, forKey: .parameters) ?? []
    }
}

struct LanguageParameter: Decodable {
    var code: String
    var name: String
    var type: String

    enum CodingKeys: String, CodingKey {
        case code, name, type
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
    }
}

struct LanguageTerm: Decodable {
    /** For an enumerator: the code of the enumeration it belongs to. */
    var group: String
    var code: String
    var name: String

    enum CodingKeys: String, CodingKey {
        case group, code, name
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.group = try container.decodeIfPresent(String.self, forKey: .group) ?? ""
        self.code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
    }
}

/**
 Reads `language.json` and returns the language dictionary.

 An enumerator with a `group` is stored twice: under its own four-byte
 code (`enums`), and under group + code (`constants`).

 - Throws: when the JSON is invalid, has another schema version, or holds
   a code that is not four (or eight) bytes.
 */
package func parseLanguageDefinition(_ data: Data) throws -> ScriptingDictionary {
    let definition: LanguageDefinition
    do {
        definition = try JSONDecoder().decode(LanguageDefinition.self, from: data)
    } catch {
        throw ScriptError("parse AppleScript language terminology: \(error.localizedDescription)")
    }
    if definition.schemaVersion != languageSchemaVersion {
        throw ScriptError("unsupported AppleScript language terminology version \(definition.schemaVersion)")
    }
    var dictionary = ScriptingDictionary(name: languageDictionaryName, plurals: languagePlurals)
    dictionary.reservedWords = Set(definition.reservedWords.map { $0.lowercased() })
    dictionary.keywords = Set(definition.keywords.map { $0.lowercased() })
    for item in definition.commands {
        let code: EventCode
        do {
            code = try EventCode(parsing: item.code)
        } catch {
            throw ScriptError("language command \(item.name.quoted): \(error.message)")
        }
        var command = Command(code: code, name: item.name, hasDirectParameter: item.hasDirectParameter)
        for parameter in item.parameters {
            let parameterCode: Code4
            do {
                parameterCode = try Code4(parsing: parameter.code)
            } catch {
                throw ScriptError("language command \(command.name.quoted) parameter \(parameter.name.quoted): \(error.message)")
            }
            command.parameters[parameterCode] = CommandParameter(code: parameterCode, name: parameter.name, type: parameter.type)
            command.parameterOrder.append(parameterCode)
        }
        dictionary.commands[code] = command
    }
    for item in definition.terms {
        do {
            try dictionary.terms[Code4(parsing: item.code)] = item.name
        } catch {
            throw ScriptError("language term \(item.name.quoted): \(error.message)")
        }
    }
    for item in definition.variableWords {
        do {
            try dictionary.variableWords[Code4(parsing: item.code)] = item.name
        } catch {
            throw ScriptError("language variable word \(item.name.quoted): \(error.message)")
        }
    }
    for item in definition.enumerations {
        let code: Code4
        do {
            code = try Code4(parsing: item.code)
        } catch {
            throw ScriptError("language enumeration \(item.name.quoted): \(error.message)")
        }
        if dictionary.enums[code] == nil {
            dictionary.enums[code] = item.name
        }
        if !item.group.isEmpty {
            do {
                try dictionary.constants[EventCode(enumeration: item.group, enumerator: item.code)] = item.name
            } catch {
                throw ScriptError("language enumeration \(item.name.quoted) group \(item.group.quoted): \(error.message)")
            }
        }
    }
    return dictionary
}

/**
 The classes of the language whose name is also their plural. After
 `of`, the compiler reads such a word as every one of them:

 ```
 text of x              every text of x
 styled text of x       every styled text of x
 Unicode text of x      not one: a property of x
 ```

 `Unicode text` is in `languagePlurals` because a range is written
 with it, but it is not its own plural.
 */
let languageOwnPlurals: Set<Code4> = ["ctxt", "STXT", "itxt"]

/**
 The forms of a reference: how an object is taken from its container.

 ```
 index       item 3 of x, item "a" of x
 key         item id 7 of x, item named y of x
 range       items 2 thru 4 of x
 every       every item of x
 relative    item before x, item after x
 middle      middle item of x
 some        some item of x
 ```
 */
package enum ReferenceForm: Sendable {
    case index, key, range, every, relative, middle, some
}

/**
 The words of the language that the compiler does not read as the name
 of a class in every form of a reference. The lexer gives each word
 one token (`TASLexer::CheckIdentifier`), and the grammar has the
 token of a class name in every form. These words have another token:

 ```
 styled text, international text      plural class name
 text                                 the keyword `text`
 reference                            the keyword `reference`
 ```

 A keyword of the dialect keeps its token in every `tell` block: the
 lexer looks among the keywords before it looks in a dictionary.

 The compiler was asked for each form, with each word. `yes` is for
 a line that compiles to the same file as the line with the code of
 the class, `«class ctxt» 2 of x`:

 ```
                          text, styled text    reference
 text 2 of x              yes                  no
 text "a" of x            yes                  no
 text 2 thru 4 of x       yes                  no: `references 2 thru 4 of x`
 every text of x          yes                  yes
 middle text of x         yes                  yes
 text id 5 of x           no                   no
 text named y of x        no                   no
 some text of x           no                   no
 text before x            no                   no
 ```

 A plural name of any class has the answers of the first column:
 `words 2 of x` compiles, `some words of x` does not. Where the
 answer is `no`, the class is written with its code. See
 `Registry.isNotClassWord(_:for:in:)`. A range is written with the
 plural name, so the range of `reference` is not in the table.
 */
let languageWordsNotInForm: [Code4: Set<ReferenceForm>] = [
    "ctxt": [.key, .relative, .some],
    "STXT": [.key, .relative, .some],
    "itxt": [.key, .relative, .some],
    "obj ": [.index, .key, .relative, .some],
]

/**
 The classes of the language whose name, alone as a value, is read as
 every one of them:

 ```
 set x to styled text        every styled text
 set x to text               the class
 ```

 So the class itself is written with its code there: `«class STXT»`.
 After `as`, and as the class of items, the word is the class.
 */
let languageBarePlurals: Set<Code4> = ["STXT", "itxt"]

/**
 The words of the language table that are properties: `name`, `length`,
 `pi`. Every other word of the table is a class: `text`, `January`,
 `missing value`.

 The table does not say which word is which, so Apple's formatter was
 asked, with `Scripts/property-words.swift`. It writes `«class pnam»`
 back as `name` with the style of a property, and `«class ctxt»` as
 `text` with the style of a class. See `Registry.isClass`.
 */
let languageProperties: Set<Code4> = [
    "ID  ", "ascr", "colr", "day ", "days", "dstr", "font", "hclb", "hour", "imod", "isfl", "iszm", "kMod", "kMsg",
    "kknd", "leng", "lnfd", "min ", "ofst", "onst", "pare", "pbnd", "pcli", "pcnt", "pi  ", "pidx", "pimr", "pisf",
    "pjst", "plcd", "pmod", "pnam", "ppga", "ppgc", "ppgd", "ppgt", "ppor", "prdp", "prln", "prsz", "prun", "pscd",
    "psxp", "ptit", "ptsz", "pvis", "pzum", "quot", "rest", "ret ", "rslt", "rvse", "sele", "shdt", "spac", "strq",
    "tab ", "time", "tstr", "txdl", "txst", "ustl", "week", "year",
]

/**
 The codes that are globals of the language. The compiler reads a
 property with one of these codes and no container as the global
 (`PushGlobal`), and with any other code as a property of `it`:

 ```
 AppleScript, result, pi, tab, space, quote, linefeed, return,
 minutes, hours, days, weeks, and the code 'scnd'
 ```

 So such a name needs no `global` line, and it can have no `local`
 line: "Can’t declare pi as both a local and global variable." Any
 other code is read as a global only under a `global` line of its
 handler (see `Decompiler.declarations`).
 */
package let languageGlobals: Set<Code4> = [
    "ascr", "days", "hour", "lnfd", "min ", "pi  ", "quot", "ret ", "rslt", "scnd", "spac", "tab ", "week",
]

/**
 The properties of the language whose word, alone, is not the property
 of `it`. The compiler was asked for every word of the language table,
 in a `tell` block, with `its` and without:

 ```
 its pi, its tab, its minutes      a property of the target
 pi, tab, minutes                  a global of AppleScript
 return key                        one word, an enumerator: «constant eks$ks$\0»
 return key kind                   refused
 ```

 So such a property keeps `its`. `key` and `key kind` alone are the
 property of `it` in every other place (`set y to key`). They keep
 `its` too: the lexer takes the longest word, and `return its key` is
 the property. See `Registry.isNotPropertyAlone`.
 */
let languageWordsNotAlone: Set<Code4> = [
    "ascr", "days", "hour", "kMsg", "kknd", "lnfd", "min ", "pi  ", "quot", "rslt", "ret ", "spac", "tab ", "week",
]

/**
 The plural names of the classes of the language. The language file has
 only the singular names. A range is written with the plural:
 `items 2 thru 4 of x`.

 A class with no plural here is written with its name:
 `type class 2 thru 4 of x`. The word `classes` is the plural of
 `class` only, which has another code.
 */
let languagePlurals: [Code4: String] = [
    "cobj": "items", "cha ": "characters", "cwor": "words", "cpar": "paragraphs", "citm": "text items",
    "ctxt": "text", "TEXT": "strings", "utxt": "Unicode text", "list": "lists", "reco": "records",
    "long": "integers", "doub": "reals", "nmbr": "numbers", "bool": "booleans", "ldt ": "dates",
    "alis": "aliases", "file": "files", "furl": "file URLs", "pcls": "classes", "scpt": "scripts",
    "capp": "applications", "cRGB": "RGB colors", "obj ": "references",
]
