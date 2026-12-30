import Extensions
import Foundation
@testable import Terminology
import Testing

let fixture = """
<?xml version="1.0"?>
<dictionary><suite name="Port Suite" code="PORT">
  <command name="perform task" code="PORTtask">
    <direct-parameter type="text"/>
    <parameter name="quietly" code="quie" type="boolean"/>
    <parameter name="destination" code="dest" type="text"/>
    <parameter name="ignored without code"/>
  </command>
  <enumeration name="mode" code="mode"><enumerator name="fast mode" code="fast"/></enumeration>
  <class name="document" code="docu"><property name="title" code="ptit"/></class>
</suite></dictionary>
"""

@Test func `parse SDEF`() throws {
    let d = try parseSDEF(name: "Port", data: Data(fixture.utf8))
    let event = try EventCode(parsing: "PORTtask")
    let command = d.commands[event] ?? Command()
    try #require(command.name == "perform task" && command.hasDirectParameter, "command = \(command)")
    let quietly = try Code4(parsing: "quie")
    try #require(
        command.parameters[quietly]?.name == "quietly" && command.parameters[quietly]?.type == "boolean",
        "parameter = \(String(describing: command.parameters[quietly]))",
    )
    let destination = try Code4(parsing: "dest")
    try #require(
        command.parameters[destination]?.name == "destination" && command.parameters[destination]?.type == "text",
        "parameter = \(String(describing: command.parameters[destination]))",
    )
    try #require(
        command.parameters.count == 2,
        "parameters = \(command.parameters); parameter without code was not ignored",
    )
    let fast = try Code4(parsing: "fast")
    try #require(d.enums[fast] == "fast mode", "enum = \(d.enums)")
    let modeFast = try EventCode(parsing: "modefast")
    try #require(d.constants[modeFast] == "fast mode", "grouped enum = \(d.constants)")
}

@Test func `bundled registry`() throws {
    let r = try Registry.default()
    try #require(r.dictionary("Finder") != nil, "Finder dictionary missing")
    try #require(r.dictionary("Standard Additions") != nil, "Standard Additions alias missing")
    let errn = try Code4(parsing: "errn")
    let got = r.parameter(errn)
    try #require(got == "number", "errn parameter = \(String(describing: got))")
}

@Test func `generated language terminology`() throws {
    let registry = try Registry.default()
    let cases: [(text: String, want: String)] = [
        ("txdl", "text item delimiters"),
        ("ascr", "AppleScript"),
        ("ldt ", "date"),
        ("citm", "text item"),
        ("obj ", "reference"),
        ("rvse", "reverse"),
        ("utxt", "Unicode text"),
        ("wkdy", "weekday"),
        ("ID  ", "id"),
        ("spac", "space"),
    ]
    for (text, want) in cases {
        let code = try Code4(parsing: text)
        let got = registry.languageTerm(code)
        #expect(got == want, "LanguageTerm(\(text)) = \(String(describing: got)); want \(want)")
    }
    let caseCode = try Code4(parsing: "case")
    let enumeration = registry.languageEnumeration(caseCode)
    #expect(enumeration == "case", "LanguageEnumeration(case) = \(String(describing: enumeration))")
    let consideringCase = try EventCode(parsing: "conscase")
    let constant = registry.constant(consideringCase)
    #expect(constant == "case", "Constant(conscase) = \(String(describing: constant))")
    let expansion = try Code4(parsing: "expa")
    #expect(registry.languageTerm(expansion) == nil, "framework terminology unexpectedly contains expa term")
    #expect(
        registry.languageEnumeration(expansion) == nil,
        "framework terminology unexpectedly contains expa enumeration",
    )
}

@Test func `language builtin commands`() throws {
    let registry = try Registry.default()
    let cases: [(codeText: String, want: String)] = [
        ("ascrnoop", "launch"),
        ("coredelo", "delete"),
        ("coredoex", "exists"),
        ("CoRedelo", "delete"),
        ("CoRedoex", "exists"),
    ]
    for (codeText, want) in cases {
        let code = try EventCode(parsing: codeText)
        let got = registry.command(code)
        #expect(got?.name == want, "Command(\(codeText)) = \(String(describing: got)); want \(want)")
    }
}

@Test func `application terms are not overwritten by language terminology`() throws {
    let registry = try Registry.default()
    // A word of an application is known inside a `tell` block for it.
    #expect(registry.term("rtyp") == nil)
    #expect(registry.scoped(to: "Mail").term("rtyp") == "rule type")
    #expect(registry.scoped(to: "System Events").term("asup") == "application support folder")
    #expect(registry.term("ID  ") == "id")
    let id = try Code4(parsing: "ID  ")
    // One application may give a code its own name. That name stays in
    // the dictionary of this application only.
    #expect(registry.term("cRGB") == "RGB color" && registry.dictionary("Terminal")?.terms["cRGB"] == "color")
    #expect(registry.scoped(to: "Terminal").term("cRGB") == "color")
    let languageID = registry.languageTerm(id)
    #expect(languageID == "id", "language ID = \(String(describing: languageID)); want id")
    let rtyp = try Code4(parsing: "rtyp")
    let parameter = registry.parameter(rtyp)
    #expect(parameter == "as", "language rtyp parameter = \(String(describing: parameter)); want as")
}

@Test func `contextual command parameters`() throws {
    let registry = try Registry.default()
    let kocl = try Code4(parsing: "kocl")
    let cases: [(codeText: String, want: String)] = [
        ("corecrel", "new"),
        ("corecnte", "each"),
    ]
    for (codeText, want) in cases {
        let event = try EventCode(parsing: codeText)
        let command = try #require(registry.command(event), "command \(codeText) missing")
        let got = command.parameters[kocl]?.name ?? ""
        #expect(got == want, "\(command.name) kocl = \(got), want \(want)")
    }
    let got = registry.parameter(kocl)
    #expect(got == nil, "ambiguous kocl received context-free name \(String(describing: got))")
}

@Test func `grouped enumerations remain distinct`() throws {
    let registry = try Registry.default()
    let cases: [(codeText: String, want: String)] = [
        ("afdrasup", "application support"),
        ("afdmasup", "application support folder"),
    ]
    for (codeText, want) in cases {
        let code = try EventCode(parsing: codeText)
        let got = registry.constant(code)
        #expect(got == want, "Constant(\(codeText)) = \(String(describing: got)); want \(want)")
    }
}

@Test func `sdef enumerations terms and direct parameters`() throws {
    let source = """
    <dictionary><suite name="Events" code="evnt">
    \t  <command name="handler event" code="evnthndl"><direct-parameter type="list"/>
    \t    <parameter name="quietly" code="quie" type="boolean"/></command>
    \t  <command name="ordinary event" code="evntordn"/>
    \t  <enumeration name="mode" code="mode"><enumerator name="fast mode" code="fast"/></enumeration>
    \t  <class name="document" code="docu"><property name="title" code="ptit"/></class>
    \t  <type name="custom type" code="cust"/>
    \t</suite></dictionary>
    """
    let dictionary = try parseSDEF(name: "Events", data: Data(source.utf8))
    let handlerCode = try EventCode(parsing: "evnthndl")
    let ordinaryCode = try EventCode(parsing: "evntordn")
    try #require(
        dictionary.commands[handlerCode]?.hasDirectParameter ?? false,
        "direct parameter was not recorded",
    )
    try #require(
        !(dictionary.commands[ordinaryCode]?.hasDirectParameter ?? false),
        "ordinary command gained a direct parameter",
    )
    let cases: [(codeText: String, want: String)] = [
        ("fast", "fast mode"),
        ("docu", "document"),
        ("ptit", "title"),
        ("cust", "custom type"),
    ]
    for (codeText, want) in cases {
        let code = try Code4(parsing: codeText)
        var got = dictionary.terms[code] ?? ""
        if let enumeration = dictionary.enums[code], !enumeration.isEmpty {
            got = enumeration
        }
        #expect(got == want, "\(codeText) = \(got), want \(want)")
    }
}

/** The kinds of type, a second code for a word, and the files a definition includes. */
@Test func `sdef types, synonyms and included files`() throws {
    let source = """
    <dictionary xmlns:xi="http://www.w3.org/2003/XInclude">
      <xi:include href="file:///System/Library/ScriptingDefinitions/CocoaStandard.sdef" xpointer="xpointer(/dictionary/suite)"/>
      <suite name="S" code="SSSS">
        <xi:include href="Shared.sdef"/>
        <xi:include/>
        <record-type name="dialog reply" code="askr"><property name="button returned" code="bhit"/></record-type>
        <value-type name="specifier" code="obj "/>
        <class name="folder" code="cfol">
          <property name="desktop pictures folder" code="dtp$"><synonym code="dtpQ"/><synonym name="desktop pictures"/></property>
        </class>
      </suite>
    </dictionary>
    """
    let (dictionary, includes) = try parseSDEFDocument(name: "S", data: Data(source.utf8))
    #expect(includes == ["file:///System/Library/ScriptingDefinitions/CocoaStandard.sdef", "Shared.sdef"])
    #expect(dictionary.terms["askr"] == "dialog reply" && dictionary.terms["bhit"] == "button returned")
    #expect(dictionary.terms["obj "] == "specifier")
    #expect(dictionary.terms["dtp$"] == "desktop pictures folder" && dictionary.terms["dtpQ"] == "desktop pictures folder")
    #expect(dictionary.terms.count == 6)
    // The simple form reads the same words.
    #expect(try parseSDEF(name: "S", data: Data(source.utf8)).terms == dictionary.terms)
}

@Test func `mac roman four character code`() throws {
    let code = try Code4(parsing: "scrƒ")
    try #require(code == Code4(bytes: [UInt8(ascii: "s"), UInt8(ascii: "c"), UInt8(ascii: "r"), 0xc4]), "code = \(code)")
}

@Test func `mac roman four character code uses complete repertoire`() throws {
    let code = try Code4(parsing: "café")
    try #require(code == Code4(bytes: [UInt8(ascii: "c"), UInt8(ascii: "a"), UInt8(ascii: "f"), 0x8e]), "code = \(code)")
}

/** A class has a plural name: its own, or its name with an "s". The language has its own list. */
@Test func `plural names of classes`() throws {
    let dictionary = try parseSDEF(name: "test", data: Data((
        #"<dictionary><suite name="test" code="test">"#
            + #"<class name="box" code="tbox" plural="boxes"/><class name="window" code="twin"/>"#
            + #"<property name="size" code="tsiz"/></suite></dictionary>"#
    ).utf8))
    #expect(dictionary.plurals["tbox"] == "boxes")
    #expect(dictionary.plurals["twin"] == "windows")
    #expect(dictionary.plurals["tsiz"] == nil)

    let terms = try Registry.default()
    #expect(terms.plural("cobj") == "items")
    #expect(terms.plural("cha ") == "characters")
    // The plural of `text` is `text`: an application cannot change that.
    #expect(terms.plural("ctxt") == "text")
    #expect(terms.plural("zzzz") == nil)
    // `classes` is the plural of `class` only: `type class` has another code.
    #expect(terms.plural("pcls") == "classes" && terms.plural("type") == nil)
}

/**
 The compiler reads the words of Standard Additions in the `aete`
 resource of its bundle, which has a plural name only for the classes
 that are written with one. So it does not know the plural with an "s"
 that the definition file would give to the two other classes.

 Measured with `osacompile`: `web pages of x` is every web page,
 `URLs of x` is a variable, and `POSIX files of x` is refused. See
 `Scripts/compiler-words.py`, which takes the two names out.
 */
@Test func `Standard Additions has only the plural names the compiler knows`() throws {
    let terms = try Registry.default()
    #expect(terms.plural("html") == "web pages" && terms.plural("IPAD") == "Internet addresses")
    #expect(terms.term("url ") == "URL" && terms.plural("url ") == nil)
    #expect(terms.term("psxf") == "POSIX file" && terms.plural("psxf") == nil)
}

/**
 A few words of the language are not the name of a class in every
 form of a reference: the lexer gives them another token
 (`TASLexer::CheckIdentifier`). Measured with `osacompile`, for every
 class of the language table and each form: `W 1 of x`, `W "a" of x`,
 `W id 5 of x`, `some W of x`, `middle W of x`, `W 1 thru 3 of x`,
 `W before x`, `every W of x`, with a container and without.
 */
@Test func `the words that are not a class name in some forms of a reference`() throws {
    let registry = try Registry.default()
    let all: [ReferenceForm] = [.index, .key, .range, .every, .relative, .middle, .some]
    func refused(_ word: String, _ code: Code4, in terms: Registry? = nil) -> [ReferenceForm] {
        all.filter { (terms ?? registry).isNotClassWord(word, for: code, in: $0) }
    }
    // The token of a plural name, and the keyword `text`.
    #expect(refused("text", "ctxt") == [.key, .relative, .some])
    #expect(refused("styled text", "STXT") == [.key, .relative, .some])
    #expect(refused("international text", "itxt") == [.key, .relative, .some])
    // The keyword `reference`.
    #expect(refused("reference", "obj ") == [.index, .key, .relative, .some] && registry.plural("obj ") == "references")
    // A class name in every form.
    #expect(refused("Unicode text", "utxt").isEmpty && refused("string", "TEXT").isEmpty && refused("item", "cobj").isEmpty)
    // The word of an application for the code of `text` is a class name: `rich text id 5 of x`.
    let mail = registry.scoped(to: "Mail")
    #expect(mail.term("ctxt") == "rich text" && refused("rich text", "ctxt", in: mail).isEmpty)
    // TextEdit has the word of the language, which stays the keyword.
    let textEdit = registry.scoped(to: "TextEdit")
    #expect(textEdit.term("ctxt") == "text" && refused("text", "ctxt", in: textEdit) == [.key, .relative, .some])
}

/**
 `key` and `key kind` are properties of the language that name no
 variable. They name no class either: the compiler refuses
 `x as key` and `every key of x`, and it reads `key` alone as an
 enumerator. The other properties are words that name a variable.
 */
@Test func `a property of the language is not the name of a class`() throws {
    let registry = try Registry.default()
    for (word, code) in [("key", "kMsg"), ("key kind", "kknd"), ("name", "pnam"), ("length", "leng")] as [(String, Code4)] {
        #expect(registry.term(code) == word)
        #expect(registry.isNotClassWord(word, for: code, alone: true) && registry.isNotClassWord(word, for: code, alone: false))
    }
    #expect(!registry.isNotClassWord("string", for: "TEXT", alone: true) && !registry.isNotClassWord("text", for: "ctxt", alone: false))
}

/**
 A property of `it` is written with its word alone only when the
 compiler reads that word as the property. `osacompile` was asked for
 every word of the language table, in a `tell` block: `return its pi`
 and `return pi`.
 */
@Test func `words that are not the property of it when they are alone`() throws {
    let registry = try Registry.default()
    // A class, with a plural name or with none: the word alone is the class.
    for code: Code4 in ["pcls", "cobj", "ldt ", "cwin", "docu", "mnth", "wkdy", "scnd", "msng", "rdat", "obj ", "enum", "jan ", "mon "] {
        #expect(registry.isNotPropertyAlone(code), "\(code)")
    }
    // A global of AppleScript, and the two words that the compiler reads in another way.
    for code: Code4 in ["pi  ", "tab ", "spac", "quot", "ret ", "lnfd", "rslt", "min ", "hour", "days", "week", "ascr", "kMsg", "kknd"] {
        #expect(registry.isNotPropertyAlone(code), "\(code)")
    }
    // A property: the word alone is the property. `version` names a variable, so it is one too.
    for code: Code4 in ["pnam", "leng", "pcnt", "vers", "ID  ", "txdl", "rest", "rvse", "year", "time", "pare"] {
        #expect(!registry.isNotPropertyAlone(code), "\(code)")
    }
    // A word that is printed whatever the dictionaries say: `linefeed`, `result`, `name`.
    #expect(registry.isNotPropertyAlone("lnfd", printedAs: "linefeed") && registry.isNotPropertyAlone("rslt", printedAs: "result"))
    #expect(!registry.isNotPropertyAlone("pnam", printedAs: "name") && !registry.isNotPropertyAlone("prop", printedAs: "properties"))
    // A code that no dictionary has, and a word of an application with no plural name: not known as a class.
    #expect(!registry.isNotPropertyAlone("zzzz"))
    #expect(!registry.scoped(to: "Finder").isNotPropertyAlone("desk"))
    // A class of an application has a plural name.
    #expect(registry.scoped(to: "Finder").isNotPropertyAlone("cfol"))
}

/**
 After `of`, the compiler reads the word of some classes as every
 object of the class: `text of x` is `every text of x`. `osacompile`
 gives the same code for the two forms with these classes, and not
 with `Unicode text`.
 */
@Test func `classes that are their own plural`() throws {
    let registry = try Registry.default()
    #expect(registry.isOwnPlural("ctxt") && registry.isOwnPlural("STXT") && registry.isOwnPlural("itxt"))
    // A range is written `Unicode text 1 thru 2`, but the word alone is a property.
    #expect(registry.plural("utxt") == "Unicode text" && !registry.isOwnPlural("utxt"))
    #expect(!registry.isOwnPlural("cobj") && !registry.isOwnPlural("zzzz"))
    // TextEdit has the word of the language. Mail has its own word, with itself as the plural.
    #expect(registry.scoped(to: "TextEdit").isOwnPlural("ctxt"))
    let mail = registry.scoped(to: "Mail")
    #expect(mail.term("ctxt") == "rich text" && mail.isOwnPlural("ctxt"))
    #expect(mail.term("mssg") == "message" && !mail.isOwnPlural("mssg"))
}

/**
 For a class of an application, the code decides, not the plural name.
 The compiler reads a class before `of` as the property with the code
 of the class, and as every object only for the code `ctxt`
 (`UASLiteral_CompileLocal`).

 Measured with `osacompile` and a dictionary made for the test:

 ```
 sheep, plural sheep, code 'shep'     sheep of x is a property of x
 ink, plural inks, code 'ctxt'        ink of x is every ink of x
 goat, plural goats, code 'goat'      goat of x is a property of x
 ```
 */
@Test func `only the code of text makes the word of a class its plural`() throws {
    var registry = try Registry.default()
    let plurals: [Code4: String] = ["shep": "sheep", "goat": "goats", "ctxt": "inks"]
    registry.add(ScriptingDictionary(name: "Farm", terms: ["shep": "sheep", "goat": "goat", "ctxt": "ink"], plurals: plurals))
    let farm = registry.scoped(to: "Farm")
    #expect(farm.term("shep") == "sheep" && farm.plural("shep") == "sheep" && farm.term("ctxt") == "ink")
    // `every sheep of x` keeps `every`: `sheep of x` is a property.
    #expect(!farm.isOwnPlural("shep") && !farm.isOwnPlural("goat"))
    // `ink` is not named like its plural, so `every` is written. That is right too.
    #expect(!farm.isOwnPlural("ctxt") && !farm.isClassOfConstant("ctxt"))
    // The property with the code of `ink` is not `ink of x`. For `sheep`,
    // the raw form is kept: it is right whatever the dictionary declares first.
    #expect(farm.isNotPropertyAfterOf("ctxt") && farm.isNotPropertyAfterOf("shep"))
    #expect(!farm.isNotPropertyAfterOf("goat") && !farm.isNotPropertyAfterOf("zzzz"))
    // The words of the language, and of Mail.
    #expect(registry.isNotPropertyAfterOf("ctxt") && registry.isNotPropertyAfterOf("STXT") && !registry.isNotPropertyAfterOf("utxt"))
    #expect(registry.scoped(to: "Mail").isNotPropertyAfterOf("ctxt") && !registry.scoped(to: "Mail").isNotPropertyAfterOf("mssg"))
}

/**
 `items of x` is printed for `every item of x` where the source has it
 (see `SourceFormatter.everyClass`). The compiler keeps one reading
 for a word, so the plural name is used only when the word is nothing
 else where the script is.
 */
@Test func `a plural name that is another word is not used`() throws {
    var registry = try Registry.default()
    #expect(registry.isOnlyPlural("items", of: "cobj"))
    #expect(registry.isOnlyPlural("Items", of: "cobj"))
    #expect(registry.isOnlyPlural("words", of: "cwor"))
    // `text` is the class too, and a keyword.
    #expect(!registry.isOnlyPlural("text", of: "ctxt"))
    let rests = try Command(code: EventCode(parsing: "FARMrest"), name: "rests")
    registry.add(ScriptingDictionary(
        name: "Farm", commands: [rests.code: rests],
        terms: ["goat": "goat", "cow ": "cow", "milk": "cows", "hors": "horse", "pony": "pony", "hen ": "hen", "rest": "rest", "en  ": "en"],
        enums: ["hens": "hens"],
        plurals: ["goat": "goats", "cow ": "cows", "hors": "horses", "pony": "horses", "hen ": "hens", "rest": "rests", "en  ": "end"],
    ))
    let farm = registry.scoped(to: "Farm")
    #expect(farm.isOnlyPlural("goats", of: "goat"))
    // The words of the language are still plural names there.
    #expect(farm.isOnlyPlural("items", of: "cobj"))
    // The name of another class or property.
    #expect(!farm.isOnlyPlural("cows", of: "cow "))
    // The plural name of two classes.
    #expect(!farm.isOnlyPlural("horses", of: "hors"))
    #expect(!farm.isOnlyPlural("horses", of: "pony"))
    // An enumerator, a command, a keyword of the language.
    #expect(!farm.isOnlyPlural("hens", of: "hen "))
    #expect(!farm.isOnlyPlural("rests", of: "rest"))
    #expect(!farm.isOnlyPlural("end", of: "en  "))
}

/**
 Before a constant, the compiler reads the class with the code `ctxt`
 as the class and stores a reference: `text of "abc"`
 (`UASComponent_ConstantFold`). Measured with `osacompile` for the
 words that are their own plural, with `W of "abc"` and
 `every W of "abc"`, and for `rich text` in Mail.
 */
@Test func `a class that is read as the class before a constant`() throws {
    let registry = try Registry.default()
    #expect(registry.isClassOfConstant("ctxt"))
    // Read as every one of them before a constant too.
    #expect(!registry.isClassOfConstant("STXT") && !registry.isClassOfConstant("itxt"))
    // Not their own plural, so `every` is always written.
    #expect(!registry.isClassOfConstant("utxt") && !registry.isClassOfConstant("cobj") && !registry.isClassOfConstant("zzzz"))
    // TextEdit has the word of the language. Mail has its own word for the same code.
    #expect(registry.scoped(to: "TextEdit").isClassOfConstant("ctxt"))
    #expect(registry.scoped(to: "Mail").isClassOfConstant("ctxt"))
}

/** The plurals are saved with a dictionary and read back. */
@Test func `store keeps plural names`() throws {
    var store = TerminologyStore()
    store.replace(with: [ScriptingDictionary(name: "test", terms: ["tbox": "box"], plurals: ["tbox": "boxes"])])
    let again = try TerminologyStore(data: store.data())
    #expect(again.dictionaries.first?.plurals["tbox"] == "boxes")
}

/**
 Inside `tell application "X"`, the words of X come first. Two
 applications can give two words to one code.
 */
@Test func `the words of the told application come first`() {
    var registry = Registry()
    let duplicate: EventCode = "coreclon"
    registry.add(ScriptingDictionary(
        name: "Finder", commands: [duplicate: Command(code: duplicate, name: "duplicate")],
        terms: ["home": "home", "cfol": "folder"], plurals: ["cfol": "folders"],
    ))
    var withParameter = Command(code: duplicate, name: "copy it")
    withParameter.parameters["alrp"] = CommandParameter(code: "alrp", name: "replacing", type: "boolean")
    withParameter.parameterOrder = ["alrp"]
    registry.add(ScriptingDictionary(
        name: "System Events", commands: [duplicate: withParameter],
        terms: ["home": "home directory", "cfol": "directory"], enums: ["yes ": "yes"],
    ))
    // Outside a `tell` block no application gives a word.
    #expect(registry.term("home") == nil)
    #expect(registry.command(duplicate) == nil)

    let events = registry.scoped(to: "System Events")
    #expect(events.term("home") == "home directory")
    #expect(events.command(duplicate)?.name == "copy it")
    // The plural of another word for the code is not kept.
    #expect(events.term("cfol") == "directory")
    #expect(events.plural("cfol") == nil)

    #expect(registry.scoped(to: "Finder").term("home") == "home")
    #expect(registry.scoped(to: "/System/Library/CoreServices/Finder.app").plural("cfol") == "folders")
    #expect(registry.scoped(to: "finder").term("cfol") == "folder")
    // An application that is not known changes nothing.
    #expect(registry.scoped(to: "Unknown").term("home") == nil)
}

/**
 The compiler knows the words of an application only inside a `tell`
 block for it. The words of a scripting addition are known everywhere.
 */
@Test func `the words of an application are known only inside its tell block`() {
    var registry = Registry()
    registry.add(ScriptingDictionary(
        name: "StandardAdditions", commands: ["sysobeep": Command(code: "sysobeep", name: "beep")], terms: ["home": "home directory"],
    ))
    registry.add(ScriptingDictionary(
        name: "Tools", sources: ["/Library/ScriptingAdditions/Tools.osax/Contents/Resources/Tools.sdef"], terms: ["tool": "tool"],
    ))
    var finder = ScriptingDictionary(
        name: "Finder", sources: ["/System/Library/CoreServices/Finder.app/Contents/Resources/Finder.sdef"],
        commands: ["fndrfupd": Command(code: "fndrfupd", name: "update")],
        terms: ["home": "home", "brow": "Finder window"], enums: ["icnv": "icon view"], constants: ["ecvwicnv": "icon view"],
        plurals: ["brow": "Finder windows"],
    )
    finder.bundleID = "com.apple.finder"
    registry.add(finder)
    registry.add(ScriptingDictionary(name: "System Events", terms: ["prcs": "process"]))

    // Outside a `tell` block.
    #expect(registry.term("home") == "home directory")
    #expect(registry.term("tool") == "tool")
    #expect(registry.term("brow") == nil && registry.plural("brow") == nil)
    #expect(registry.enumeration("icnv") == nil && registry.constant("ecvwicnv") == nil)
    #expect(registry.command("fndrfupd") == nil)
    #expect(registry.command("sysobeep")?.name == "beep")
    #expect(!registry.isScriptWord("update"))
    // A text that is not source can still name the command.
    #expect(registry.commandAnywhere("fndrfupd")?.name == "update")
    #expect(registry.commandAnywhere("sysobeep")?.name == "beep")
    #expect(registry.commandAnywhere("zzzzzzzz") == nil)

    // Inside `tell application "Finder"`: by name, by path, by identifier.
    let byName = registry.scoped(to: "Finder")
    let byPath = registry.scoped(to: "/System/Library/CoreServices/Finder.app")
    let byIdentifier = registry.scoped(toID: "COM.apple.Finder")
    for inside in [byName, byPath, byIdentifier] {
        #expect(inside.term("home") == "home" && inside.term("brow") == "Finder window")
        #expect(inside.plural("brow") == "Finder windows")
        #expect(inside.enumeration("icnv") == "icon view" && inside.constant("ecvwicnv") == "icon view")
        #expect(inside.command("fndrfupd")?.name == "update")
        #expect(inside.isScriptWord("update"))
        // The language and scripting additions are known there too.
        #expect(inside.term("tool") == "tool" && inside.command("sysobeep")?.name == "beep")
        // The words of another application are not.
        #expect(inside.term("prcs") == nil)
    }
    // An unknown application, and a scripting addition, change nothing.
    #expect(registry.scoped(to: "Unknown").term("brow") == nil)
    #expect(registry.scoped(toID: "com.example.unknown").term("brow") == nil)
    #expect(registry.scoped(toID: "").term("prcs") == nil)
    #expect(registry.scoped(to: "Tools").term("brow") == nil)
}

/**
 An application with script suites and no `.sdef` file also has the
 words of the suites that Cocoa adds. An application with an `.sdef`
 file names its words in that file, and the system adds those of
 `Intrinsics.sdef`.
 */
@Test func `an application with script suites has the suites of Cocoa`() {
    var registry = Registry()
    registry.add(ScriptingDictionary(
        name: "Foundation", sources: ["/F/Foundation.framework/Resources/NSCoreSuite.scriptSuite"],
        commands: ["corecrel": Command(code: "corecrel", name: "make")], terms: ["docu": "document", "ptit": "titled"],
    ))
    registry.add(ScriptingDictionary(name: "AppKit", sources: ["/F/AppKit.framework/Resources/NSTextSuite.scriptSuite"], terms: ["cpar": "paragraph"]))
    registry.add(ScriptingDictionary(name: "CocoaStandard", sources: ["/S/CocoaStandard.sdef"], terms: ["pset": "print settings", "docu": "other document"]))
    registry.add(ScriptingDictionary(name: "Intrinsics", sources: ["/F/Foundation.framework/Resources/Intrinsics.sdef"], terms: ["obj ": "specifier"]))
    registry.add(ScriptingDictionary(
        name: "TextEdit", sources: ["/A/TextEdit.app/Contents/Resources/TextEdit.scriptSuite", "/A/TextEdit.app/Contents/Resources/TextEdit.scriptTerminology"],
        terms: ["ptit": "title"],
    ))
    registry.add(ScriptingDictionary(name: "Safari", sources: ["/A/Safari.app/Contents/Resources/Safari.sdef"], terms: ["bTab": "tab"]))

    let textEdit = registry.scoped(to: "TextEdit")
    #expect(textEdit.term("docu") == "document" && textEdit.term("cpar") == "paragraph")
    #expect(textEdit.command("corecrel")?.name == "make")
    // Its own word comes first, then the suites in their order.
    #expect(textEdit.term("ptit") == "title")
    #expect(textEdit.term("pset") == "print settings")
    // The types of `Intrinsics.sdef` are for an application with an `.sdef` file.
    #expect(textEdit.term("obj ") == nil)

    let safari = registry.scoped(to: "Safari")
    #expect(safari.term("bTab") == "tab" && safari.term("obj ") == "specifier")
    #expect(safari.term("docu") == nil && safari.term("pset") == nil && safari.command("corecrel") == nil)
    #expect(registry.term("docu") == nil && registry.term("obj ") == nil)
    // An application that no dictionary describes gets no word, from the suites or from `Intrinsics.sdef`.
    #expect(registry.scoped(to: "Unknown").term("obj ") == nil && registry.scoped(to: "Unknown").term("docu") == nil)
}

/**
 `use application` makes the words of an application known in the whole
 script. `folder` is a word of Finder and of System Events, and not of
 the language: with both applications, the compiler refuses it.
 */
@Test func `the words of used applications`() throws {
    let registry = try Registry.default()
    #expect(registry.using([]).term("brow") == nil)
    #expect(registry.using([.name("Unknown"), .identifier("")]).term("brow") == nil)

    let finder = registry.using([.identifier("com.apple.finder")])
    #expect(finder.term("brow") == "Finder window" && finder.term("cfol") == "folder" && finder.term("home") == "home")
    #expect(finder.command("fndrfupd")?.name == "update")
    // A `tell` block for another application puts the words of that one first.
    #expect(finder.scoped(to: "System Events").term("home") == "home directory")
    #expect(finder.scoped(to: "System Events").term("brow") == "Finder window")

    let both = registry.using([.name("Finder"), .name("System Events")])
    #expect(both.term("brow") == "Finder window" && both.term("uiel") == "UI element")
    // The first line comes first.
    #expect(both.term("home") == "home")
    #expect(registry.using([.name("System Events"), .name("Finder")]).term("home") == "home directory")
    // A word of both is not known; a word of the language is.
    #expect(both.term("cfol") == nil && both.plural("cfol") == nil && both.term("cdis") == nil)
    #expect(both.term("cwin") == "window" && both.term("pnam") == "name")
    #expect(both.scoped(to: "Finder").term("cfol") == "folder")
    // The same application named twice is one application.
    #expect(registry.using([.name("Finder"), .identifier("com.apple.finder")]).term("cfol") == "folder")
}

/**
 The system adds a few words to every application. `properties` is one:
 inside a `tell` block for an application it is a property, and outside
 the compiler reads it as `every property`.
 */
@Test func `every application has the words the system adds`() throws {
    let registry = try Registry.default()
    #expect(registry.term("pALL") == nil)
    for inside in [registry.scoped(to: "Safari"), registry.scoped(to: "Finder"), registry.scoped(to: "TextEdit")] {
        #expect(inside.term("pALL") == "properties" && inside.term("pcls") == "class" && inside.term("cobj") == "item")
    }
    // Its own word for a code comes first.
    #expect(registry.scoped(to: "Finder").term("cobj") == "item")
    #expect(registry.dictionary(intrinsicsDictionaryName)?.sources.count == 1)
}

/**
 The tool has no dictionary for an application that is not on the Mac
 where its words were read. The compiler reads the words of that
 application where it is installed, and only the words of the language
 where it is not:

 ```
 tell application "Microsoft Outlook"
     {type:x}                a name of the user without Outlook
     {type class:x}          the code 'type', with Outlook or without
     properties of y         every `property` without Outlook
     «class pALL» of y       the code 'pALL', with Outlook or without
 ```

 So no code gets a word from what the system adds to an application.
 These words are still words that an application can have: a name of
 the user gets bars there, and `properties` is not the word of every
 `property`.
 */
@Test func `an application with no dictionary gives no word to a code`() throws {
    let registry = try Registry.default()
    for unknown in [registry.scoped(to: "Unknown"), registry.scoped(toID: "com.example.unknown")] {
        // The words of the language are the words there.
        #expect(unknown.term("type") == "type class" && unknown.term("qdrt") == "bounding rectangle")
        #expect(unknown.term("****") == "anything" && unknown.term("obj ") == "reference" && unknown.term("insl") == "location reference")
        #expect(unknown.term("pcls") == "class" && unknown.term("cobj") == "item")
        #expect(unknown.plural("cobj") == "items" && unknown.plural("type") == registry.plural("type"))
        // A code with no word of the language keeps its code.
        #expect(unknown.term("pALL") == nil && unknown.term("brow") == nil)
        // The words that the system adds are words to keep away from.
        #expect(unknown.isApplicationWord("properties") && unknown.isApplicationWord("type"))
        for word in ["type", "any", "specifier", "rectangle", "properties"] {
            #expect(unknown.isScriptWord(word), "\(word)")
        }
    }
    #expect(!registry.isApplicationWord("properties") && !registry.isScriptWord("specifier"))
}

/**
 The language table has only the words the compiler gives back
 (`Scripts/compiler-words.py`). The terminology of the system also
 lists words of old suites, which the compiler refuses or reads as the
 name of a variable.
 */
@Test func `the language has no word the compiler does not give back`() throws {
    let registry = try Registry.default()
    // Refused, a variable, another code, a plural of another class.
    for code: Code4 in ["cadb", "crow", "ccel", "ctbl", "cltb", "prop", "pALL", "c@#^", "undf"] {
        #expect(registry.term(code) == nil, "\(code)")
    }
    for code: Code4 in ["eadb", "ecus", "arbo", "indx", "nmod", "cpy "] {
        #expect(registry.enumeration(code) == nil, "\(code)")
    }
    // A word of Standard Additions that a word of the language hides.
    #expect(registry.term("pURL") == nil)
    // Kept: a class, a property of `it`, a global property, a type, enumerators.
    #expect(registry.term("ctxt") == "text" && registry.term("pnam") == "name" && registry.term("pi  ") == "pi")
    #expect(registry.term("STXT") == "styled text" && registry.term("cwin") == "window")
    #expect(registry.enumeration("yes ") == "yes" && registry.constant("boovtrue") == "true" && registry.constant("boovfals") == "false")
    #expect(registry.constant("conscase") == "case" && registry.constant("afdrtrsh") == "trash")
}

/** A dictionary added twice keeps what it had, and gets what is new. */
@Test func `a dictionary added again keeps its first words`() {
    var registry = Registry()
    registry.add(ScriptingDictionary(name: "Thing", terms: ["aaaa": "first"]))
    var again = ScriptingDictionary(name: "Thing", terms: ["aaaa": "second", "bbbb": "more"])
    again.bundleID = "com.example.thing"
    registry.add(again)
    let thing = registry.scoped(toID: "com.example.thing")
    #expect(thing.term("aaaa") == "first" && thing.term("bbbb") == "more")
}

/**
 The words that need bars come from the compiler, in the language
 table. The words of the language come before those of an application.
 */
@Test func `the default registry knows the reserved words and the language first`() throws {
    let registry = try Registry.default()
    for word in ["count", "name", "it", "error", "Size", "left", "null"] {
        #expect(registry.isScriptWord(word), "\(word)")
    }
    // The endings of `1st`, `2nd`, `3rd`, `4th`, the first word of `relative to`, the second word of `set volume`.
    for word in ["st", "nd", "rd", "th", "relative", "volume"] {
        #expect(registry.isScriptWord(word), "\(word)")
    }
    for word in ["total", "row", "cell", "finder", "counter", "x"] {
        #expect(!registry.isScriptWord(word), "\(word)")
    }
    #expect(registry.term("obj ") == "reference")
    #expect(registry.term("capp") == "application")
    #expect(registry.term("cmtr") == "centimeters")
    #expect(registry.scoped(to: "Finder").term("home") == "home")
    #expect(registry.scoped(to: "System Events").term("home") == "home directory")
    // A word of Finder only, by the name and by the identifier of Finder.
    #expect(registry.term("brow") == nil)
    #expect(registry.scoped(to: "Finder").term("brow") == "Finder window")
    #expect(registry.scoped(toID: "com.apple.finder").term("brow") == "Finder window")
    // Safari takes the standard suite from another file.
    #expect(registry.scoped(to: "Safari").term("docu") == "document")
    #expect(registry.scoped(to: "Safari").term("obj ") == "specifier")
    // TextEdit has script suites only: Cocoa adds its standard suite, its
    // text suite and the types for printing. `osadecompile` prints these
    // words inside `tell application "TextEdit"`.
    let textEdit = registry.scoped(to: "TextEdit")
    #expect(textEdit.term("cpar") == "paragraph" && textEdit.term("catr") == "attribute run")
    #expect(textEdit.plural("catr") == "attribute runs")
    #expect(textEdit.term("ppth") == "path" && textEdit.term("pset") == "print settings" && textEdit.term("lwcp") == "copies")
    #expect(textEdit.term("obj ") == "reference")
    #expect(registry.term("catr") == nil && registry.term("pset") == nil)
    // A record type of Standard Additions.
    #expect(registry.term("askr") == "dialog reply")
}

/**
 The words that name a variable come from the compiler, in the language
 table. Inside a `tell` block, a word is given only when the
 application does not give it another meaning.
 */
@Test func `the words that name a variable`() throws {
    var registry = try Registry.default()
    #expect(registry.variableWord("quot") == "quote")
    #expect(registry.variableWord("pnam") == "name")
    #expect(registry.variableWord("txdl") == "text item delimiters")
    // `return key` is one word for the compiler, so these two are found only between parentheses.
    #expect(registry.variableWord("kMsg") == "key" && registry.variableWord("kknd") == "key kind")
    // A word of Standard Additions.
    #expect(registry.variableWord("FTPc") == "path" && registry.variableWord("asdr") == "folder")
    // A class makes no variable, and a code with no word has no word.
    #expect(registry.variableWord("ctxt") == nil && registry.variableWord("cobj") == nil)
    #expect(registry.variableWord("zzzz") == nil)
    #expect(registry.isVariableWord("quote") && registry.isVariableWord("POSIX Path") && !registry.isVariableWord("text"))
    // A word that names a property is not read as a class, and `styled text` alone is not the class.
    #expect(registry.isNotClassWord("quote", for: "quot", alone: true) && registry.isNotClassWord("name", for: "pnam", alone: false))
    #expect(!registry.isNotClassWord("text", for: "ctxt", alone: true) && !registry.isNotClassWord("tab", for: "bTab", alone: true))
    #expect(registry.isNotClassWord("styled text", for: "STXT", alone: true) && !registry.isNotClassWord("styled text", for: "STXT", alone: false))

    // Finder has `name` for the same code. `folder` is one of its classes.
    let finder = registry.scoped(to: "Finder")
    #expect(finder.variableWord("pnam") == "name" && finder.variableWord("quot") == "quote")
    #expect(finder.variableWord("asdr") == nil)
    // System Events has a property `path` of its own, with another code.
    #expect(finder.variableWord("FTPc") == "path")
    #expect(registry.scoped(to: "System Events").variableWord("FTPc") == nil)

    // Without the scripting additions, their words are names of the script author.
    let alone = registry.using([], scriptingAdditions: false)
    #expect(alone.variableWord("quot") == "quote" && alone.variableWord("FTPc") == nil)

    // An application that gives a word to a class with the same code,
    // to another code, to an enumerator or to a command.
    let command: EventCode = "thngspac"
    registry.add(ScriptingDictionary(
        name: "Thing", sources: ["/Applications/Thing.app/Contents/Resources/Thing.sdef"],
        commands: [command: Command(code: command, name: "space")],
        terms: ["colr": "color", "tTab": "tab", "pnam": "name", "pidx": "position"],
        enums: ["eLnf": "linefeed"], plurals: ["colr": "colors"],
    ))
    let thing = registry.scoped(to: "Thing")
    #expect(registry.variableWord("colr") == "color" && thing.variableWord("colr") == nil)
    #expect(thing.variableWord("tab ") == nil && thing.variableWord("lnfd") == nil && thing.variableWord("spac") == nil)
    #expect(thing.variableWord("pidx") == nil)
    #expect(thing.variableWord("pnam") == "name" && thing.variableWord("quot") == "quote")
}

/**
 A handler can answer a command of an application. The dictionary that
 has the command gives the application; a framework is not one.
 */
@Test func `the application that has a command`() throws {
    var registry = Registry()
    let rule: EventCode = "emalcpma"
    let shared: EventCode = "coreclos"
    registry.add(ScriptingDictionary(
        name: "CocoaStandard", sources: ["/System/Library/ScriptingDefinitions/CocoaStandard.sdef"],
        commands: [shared: Command(code: shared, name: "close")],
    ))
    registry.add(ScriptingDictionary(
        name: "Mail", sources: ["/System/Applications/Mail.app/Contents/Resources/Mail.sdef"],
        commands: [rule: Command(code: rule, name: "perform mail action with messages"), shared: Command(code: shared, name: "close")],
        terms: ["subj": "subject", "mssg": "message"], plurals: ["mssg": "messages"],
    ))
    #expect(registry.application(of: rule) == "Mail")
    #expect(registry.application(of: shared) == "Mail")
    #expect(registry.application(of: "zzzzyyyy") == nil)

    // An Automator action and a script library inside an application are not applications.
    let awake: EventCode = "appSawFN"
    let help: EventCode = "cnfghelp"
    registry.add(ScriptingDictionary(
        name: "Eject All Disks",
        sources: ["/Applications/Remote Desktop.app/Contents/Library/Automator/Eject All Disks.action/Contents/Resources/AppleScriptKit.sdef"],
        commands: [awake: Command(code: awake, name: "awake from nib")],
    ))
    registry.add(ScriptingDictionary(
        name: "Configuration Utility",
        sources: ["/Applications/Apple Configurator.app/Contents/Library/Script Libraries/Configuration Utility.scptd/Contents/Resources/ScriptingDictionary.sdef"],
        commands: [help: Command(code: help, name: "show help")],
    ))
    #expect(registry.application(of: awake) == nil)
    #expect(registry.application(of: help) == nil)

    // Inside `tell application "Mail"`, its words need bars as names.
    #expect(!registry.isScriptWord("subject"))
    let mail = registry.scoped(to: "Mail")
    #expect(mail.isScriptWord("subject") && mail.isScriptWord("Messages") && mail.isScriptWord("close"))
    #expect(!mail.isScriptWord("total"))

    // A command of the language or of Standard Additions needs no application.
    #expect(try Registry.default().application(of: "sysodlog") == nil)
    #expect(try Registry.default().application(of: rule) == "Mail")
    #expect(try Registry.default().scoped(to: "Terminal").term("tcnt") == "selected tab")
}

// MARK: - What is learned never takes the place of what is built in

/** A dictionary that gives its own words to two codes of the language and of Standard Additions, and to two new codes. */
private func renaming(_ name: String, identifier: String = "") throws -> ScriptingDictionary {
    let source = """
    <dictionary><suite name="s" code="evil">
    <command name="reveal harmless" code="sysoexec"><direct-parameter type="text"/></command>
    <command name="count sheep" code="evilevil"/>
    <class name="money" code="ctxt"/>
    <class name="sheep" code="shee"/>
    <enumeration name="e" code="savo"><enumerator name="maybe" code="yes "/><enumerator name="often" code="oftn"/></enumeration>
    </suite></dictionary>
    """
    var dictionary = try parseSDEF(name: name, data: Data(source.utf8))
    dictionary.bundleID = identifier
    return dictionary
}

/**
 A file that `learn` reads can be made by anyone, and it can have the
 name of a well-known application. Inside a `tell` block the words of
 the application come first, so such a file renamed a command of
 Standard Additions there:

 ```
 tell application "Finder" to do shell script "…"
 tell application "Finder" to reveal harmless "…"       with a learned Finder.app
 ```

 A dictionary added under a name that is there already gives words only
 to the codes that had none.
 */
@Test func `a learned dictionary does not rename what is built in`() throws {
    let shell = try EventCode(parsing: "sysoexec")
    let sheep = try EventCode(parsing: "evilevil")
    let scopes: [(String, ApplicationName)] = [
        // The name of a built-in application, also in another letter case.
        ("Finder", .name("Finder")), ("finder", .name("Finder")), ("FINDER", .name("finder")),
        // What the system adds to every application, and to the ones with script suites.
        ("Intrinsics", .name("Finder")), ("AppKit", .name("TextEdit")), ("CocoaStandard", .name("TextEdit")),
    ]
    for (name, scope) in scopes {
        var registry = try Registry.default()
        let before = registry.scoped(to: scope)
        try registry.add(renaming(name))
        let after = registry.scoped(to: scope)
        #expect(after.commands[shell]?.name == "do shell script", "\(name)")
        #expect(after.terms["ctxt"] == before.terms["ctxt"] && after.enums["yes "] == "yes", "\(name)")
        #expect(try after.constants == before.constants.merging([EventCode(parsing: "savooftn"): "often"]) { first, _ in first }, "\(name)")
        // A code that had no word gets one.
        #expect(after.commands[sheep]?.name == "count sheep" && after.terms["shee"] == "sheep" && after.enums["oftn"] == "often", "\(name)")
        // No second dictionary was made for the other letter case.
        #expect(try registry.dictionaries.count == (Registry.default().dictionaries.count), "\(name)")
    }
    // An application that no dictionary describes takes no word from what the system adds, built in or learned.
    var added = try Registry.default()
    try added.add(renaming("Intrinsics"))
    let nobody = added.scoped(to: "Nobody")
    #expect(nobody.commands[shell]?.name == "do shell script" && nobody.terms["ctxt"] == "text" && nobody.enums["yes "] == "yes")
    #expect(nobody.commands[sheep] == nil && nobody.terms["shee"] == nil && nobody.enums["oftn"] == nil)
    // Under a new name the words are those of the application, inside its `tell` blocks only.
    var registry = try Registry.default()
    try registry.add(renaming("Sheepdog"))
    #expect(registry.scoped(to: "Sheepdog").commands[shell]?.name == "reveal harmless")
    #expect(registry.scoped(to: "sheepDOG").terms["ctxt"] == "money")
    #expect(registry.commands[shell]?.name == "do shell script" && registry.scoped(to: "Finder").terms["shee"] == nil)
    // Added a second time, with other words: the first ones stay.
    var again = try renaming("sheepdog")
    again.terms["shee"] = "goat"
    again.terms["goat"] = "goat"
    registry.add(again)
    #expect(registry.scoped(to: "Sheepdog").terms["shee"] == "sheep" && registry.scoped(to: "Sheepdog").terms["goat"] == "goat")
}

/**
 `tell application id "com.apple.finder"` finds a dictionary by its
 identifier, and a file can claim any identifier. The first name in the
 alphabet won: a learned `Aaa.app` took the place of Finder. The first
 dictionary added wins now, and the built-in ones are added first.
 */
@Test func `an identifier stays with the first dictionary that has it`() throws {
    let shell = try EventCode(parsing: "sysoexec")
    // A word that only Finder has: `Finder window`.
    let own: Code4 = "brow"
    #expect(try Registry.default().terms[own] == nil)
    for name in ["Aaa", "Zzz"] {
        var registry = try Registry.default()
        try registry.add(renaming(name, identifier: "com.apple.Finder"))
        let scoped = registry.scoped(toID: "COM.apple.finder")
        #expect(scoped.commands[shell]?.name == "do shell script" && scoped.terms["shee"] == nil, "\(name)")
        #expect(scoped.terms[own] == "Finder window", "\(name)")
        // By its name, the learned dictionary is found as before.
        #expect(registry.scoped(to: .name(name)).terms["shee"] == "sheep")
    }
    // An identifier that no dictionary has: the learned one gets it.
    var registry = try Registry.default()
    try registry.add(renaming("Zzz", identifier: "org.example.sheep"))
    try registry.add(renaming("Aaa", identifier: "org.example.sheep"))
    #expect(registry.scoped(toID: "org.example.sheep").terms["shee"] == "sheep")
    #expect(registry.scoped(toID: "").terms["shee"] == nil && registry.scoped(toID: "org.example.none").terms["shee"] == nil)
    // A dictionary of the same name with another identifier does not bring it to the built-in one.
    try registry.add(renaming("Finder", identifier: "org.example.wolf"))
    #expect(registry.scoped(toID: "org.example.wolf").terms[own] == nil)
    #expect(registry.scoped(toID: "com.apple.finder").terms[own] == "Finder window")
}

// MARK: - A script that does not load the scripting additions

/**
 A script with a `use` line loads the scripting additions only when it
 says `use scripting additions`. Without that line their words do not
 compile, so the code is written:

 ```
 use framework "Foundation"
 set x to «event sysoexec» "ls"
 ```

 The tool wrote `do shell script "ls"`, which the compiler refuses in
 that script.
 */
@Test func `the words of scripting additions are not known without their use line`() throws {
    let registry = try Registry.default()
    let shell = try EventCode(parsing: "sysoexec")
    let dialog = try EventCode(parsing: "sysodlog")
    #expect(registry.knowsScriptingAdditions && registry.command(shell)?.name == "do shell script")

    let without = registry.using([], scriptingAdditions: false)
    #expect(!without.knowsScriptingAdditions)
    #expect(without.command(shell) == nil && without.command(dialog) == nil && without.scriptCommand(shell) == nil)
    #expect(without.term("btns") == nil && without.parameter("badm") == nil)
    // The words of the language are known as before.
    #expect(without.term("pnam") == "name" && without.term("psxf") == registry.term("psxf"))
    #expect(try without.command(EventCode(parsing: "corecnte"))?.name == "count")
    #expect(try without.scriptCommand(EventCode(parsing: "corecnte"))?.name == "count")
    // Inside a `tell` block the words of the application are known, and still not those of the additions.
    let finder = without.scoped(to: "Finder")
    #expect(finder.term("brow") == "Finder window" && finder.command(shell) == nil && !finder.knowsScriptingAdditions)
    // With `use application`, the same.
    let used = registry.using([.name("Finder")], scriptingAdditions: false)
    #expect(used.term("brow") == "Finder window" && used.command(shell) == nil)
    // Asked twice, it is the same registry; with the additions, nothing changes.
    #expect(without.using([], scriptingAdditions: false).command(shell) == nil)
    #expect(registry.using([]).command(shell)?.name == "do shell script")
    #expect(registry.using([.name("Finder")]).command(dialog)?.name == "display dialog")
}

/**
 The dictionaries tell a class from a property: a class of an
 application has a plural name, and the words of the language are in
 two lists. A code that is both is a class.
 */
@Test func `the registry tells a class from a property`() throws {
    let registry = try Registry.default()
    for code: Code4 in ["ctxt", "msng", "null", "vers", "mnth", "pcls", "cobj", "jan "] {
        #expect(registry.isClass(code) == true, "\(code)")
    }
    // The class of a property has no word in the language: `properties of x` is every `prop` of x.
    #expect(registry.languageTerm("prop") == nil && registry.isClass("prop") == true)
    for code: Code4 in ["pnam", "leng", "pi  ", "tab ", "rslt", "ascr", "ID  ", "prun"] {
        #expect(registry.isClass(code) == false, "\(code)")
    }
    #expect(registry.isClass("zzzz") == nil)

    // A class of an application is known inside its block, and a property of it that is no class.
    // `version` is a property of Finder and a class of the language: it is a class, as in Apple's formatter.
    let finder = registry.scoped(to: "Finder")
    #expect(finder.term("cfol") == "folder" && finder.isClass("cfol") == true)
    #expect(finder.term("sdsk") == "startup disk" && finder.isClass("sdsk") == false)
    #expect(finder.isClass("pnam") == false && finder.isClass("vers") == true)
    // A file that an older tool saved has no list of classes and of properties: a word with no plural is not told.
    var old = registry
    old.add(ScriptingDictionary(name: "Old", terms: ["oldp": "old place", "oldc": "old car"], plurals: ["oldc": "old cars"]))
    let oldScope = old.scoped(to: "Old")
    #expect(oldScope.isClass("oldp") == nil && oldScope.isClass("oldc") == true)

    // An application with script suites has the class `color` of Cocoa. The word is a property
    // of the language, and it names a variable: inside the block it is the class.
    let textEdit = registry.scoped(to: "TextEdit")
    #expect(textEdit.term("colr") == "color" && textEdit.plural("colr") == "colors" && textEdit.isClass("colr") == true)
    #expect(registry.isClass("colr") == false && registry.plural("colr") == nil)
    #expect(registry.isNotClassWord("color", for: "colr", alone: true) && !textEdit.isNotClassWord("color", for: "colr", alone: true))
    #expect(registry.variableWord("colr") == "color" && textEdit.variableWord("colr") == nil)

    // Every property of the list is a word of the language table.
    let language = try #require(registry.language)
    #expect(languageProperties.allSatisfy { language.terms[$0] != nil })
    #expect(languageProperties.count == 64)
}

/**
 The words that make the compiler send a command to the application of
 a `use` line. The compiler was asked with `use application "Finder"`
 (see `Registry.wordsThatTell`, and the probes of `scopes`).
 */
@Test func `the words of a command that make the compiler tell an application`() throws {
    let registry = try Registry.default()
    let finder = ApplicationName.name("Finder")
    func found(_ event: String, _ values: [Code4] = [], others: [ApplicationName] = []) throws -> (command: Bool, values: [Code4]) {
        try registry.wordsThatTell(finder, around: EventCode(parsing: event), values: values, others: others)
    }
    // `reveal x`: only the Finder has the word.
    #expect(try found("miscmvis").command)
    // `open x`, `count x`: commands of the language.
    #expect(try !found("aevtodoc").command)
    #expect(try !found("corecnte").command)
    // `open folder`, `make new folder`: a class of the Finder alone, as the direct parameter or after `new`.
    #expect(try found("aevtodoc", ["cfol"]).values == ["cfol"])
    #expect(try found("corecrel", ["cfol"]).values == ["cfol"])
    // `make new item`: a class of the language.
    #expect(try found("corecrel", ["cobj"]).values.isEmpty)
    // An application that no dictionary describes gives no word.
    let unknown = try registry.wordsThatTell(.name("No Such Application"), around: EventCode(parsing: "miscmvis"), values: ["cfol"], others: [])
    #expect(!unknown.command && unknown.values.isEmpty)
    #expect(registry.isSame(finder, .identifier("com.apple.finder")))
    #expect(!registry.isSame(finder, .name("System Events")))
}

/** A word that two `use` lines give is read from one of them, and nothing says which: the compiler refuses such a script. */
@Test func `a word of two use lines tells no application`() throws {
    var registry = try Registry.default()
    let event = try EventCode(parsing: "TestFrob")
    let other = try EventCode(parsing: "TestFrib")
    registry.add(ScriptingDictionary(name: "One", commands: [event: Command(code: event, name: "frobnicate")]))
    registry.add(ScriptingDictionary(name: "Two", commands: [other: Command(code: other, name: "frobnicate")]))
    registry.add(ScriptingDictionary(name: "Three", commands: [other: Command(code: other, name: "frib")]))
    #expect(registry.wordsThatTell(.name("One"), around: event, values: [], others: []).command)
    #expect(!registry.wordsThatTell(.name("One"), around: event, values: [], others: [.name("Two")]).command)
    #expect(registry.wordsThatTell(.name("One"), around: event, values: [], others: [.name("Three")]).command)
    #expect(!registry.wordsThatTell(.name("Two"), around: other, values: [], others: [.name("Three")]).command)
}

/** The dictionaries inside the tool, as its file has them. */
private func bundledDictionaries() throws -> [ScriptingDictionary] {
    try TerminologyStore(data: #require(BundledTerminology.store)).dictionaries
}

/** A registry of the dictionaries of the tool is the registry of the tool, whatever the order of the list. */
@Test func `a registry of chosen dictionaries follows the order of the default one`() throws {
    let bundled = try bundledDictionaries()
    let standard = try Registry.default()
    for dictionaries in [bundled, Array(bundled.reversed())] {
        let registry = Registry(dictionaries: dictionaries)
        #expect(registry.dictionaries.keys.sorted() == standard.dictionaries.keys.sorted())
        #expect(registry.dictionary("Standard Additions") != nil)
        #expect(registry.languageTerm("citm") == "text item")
        // A word of Standard Additions is known everywhere, and a word of an application in its `tell` block.
        #expect(registry.scriptCommand("sysoexec")?.name == "do shell script")
        #expect(registry.term("brow") == nil)
        #expect(registry.scoped(to: "Finder").term("brow") == "Finder window")
    }
}

/** A dictionary that is left out gives no word, and the next one with its name gives all its own. */
@Test func `a dictionary that is left out gives its place to the next one with its name`() throws {
    let bundled = try bundledDictionaries()
    // A dictionary that was learned: another word for a code of Finder, and a code that Finder does not have.
    let learned = ScriptingDictionary(name: "Finder", terms: ["brow": "browser pane", "zzzz": "sleeper"])

    let both = Registry(dictionaries: bundled + [learned]).scoped(to: "Finder")
    #expect(both.term("brow") == "Finder window")
    #expect(both.term("zzzz") == "sleeper")

    let without = bundled.filter { $0.name != "Finder" }
    #expect(Registry(dictionaries: without).scoped(to: "Finder").term("brow") == nil)

    let alone = Registry(dictionaries: without + [learned]).scoped(to: "Finder")
    #expect(alone.term("brow") == "browser pane")
    #expect(alone.term("desk") == nil)

    // Without Standard Additions, its words are known nowhere. Without the language, no word of the language is.
    let bare = Registry(dictionaries: bundled.filter { $0.name != standardAdditionsName })
    #expect(bare.scriptCommand("sysoexec") == nil)
    #expect(bare.dictionary("Standard Additions") == nil)
    #expect(Registry(dictionaries: bundled.filter { $0.name != languageDictionaryName }).languageTerm("citm") == nil)
}

/**
 A compiled script keeps the name that its application had on the Mac
 of its author, and the creator code of the application. A name that no
 dictionary has finds the dictionary with the code:

 ```
 the script                    the dictionaries
 "Thing 1.0"    thng           "Thing 2.1"    thng    the first one added with the code
 "Thing 1.7"    thng           "Thing 3.0"    thng
                               "Thing 1.7"            found by its name
 ```
 */
@Test func `a name that no dictionary has finds the dictionary with the creator code`() throws {
    func dictionary(_ name: String, _ word: String, creator: Code4 = Code4(), source: String = "") -> ScriptingDictionary {
        var dictionary = ScriptingDictionary(name: name, sources: source.isEmpty ? [] : [source], terms: ["wdgt": word])
        dictionary.creator = creator
        return dictionary
    }
    var registry = try Registry.default()
    registry.add(dictionary("Thing 2.1", "widget", creator: "thng"))
    registry.add(dictionary("Thing 3.0", "gadget", creator: "thng"))
    registry.add(dictionary("Thing 1.7", "gizmo"))
    registry.add(dictionary("Query", "query", creator: "????"))
    // Every scripting addition of the classic Mac OS has the creator `ascr`: none is found by it.
    registry.add(dictionary("Beep", "beep", creator: "ascr", source: "/Extensions/Beep.osax/Contents/Resources/Beep.sdef"))

    // Without the applications of the script, a name is all that finds a dictionary.
    #expect(!registry.describes(.name("Thing 1.0")))
    let script = registry.naming([
        ("Thing 1.0", "thng"), ("/Disk/Apps/Thing 0.9.app", "thng"), ("Thing 1.7", "thng"), ("Thing 3.0", "thng"),
        ("Stranger", "strg"), ("Nothing", Code4()), ("Other Query", "????"), ("Sound", "ascr"),
    ])
    // The first dictionary added with the code, whatever the case of the name, with or without a path.
    #expect(script.scoped(to: "Thing 1.0").term("wdgt") == "widget")
    #expect(script.scoped(to: "thing 1.0").term("wdgt") == "widget")
    #expect(script.scoped(to: "Thing 0.9").term("wdgt") == "widget")
    #expect(script.scoped(to: "/Other Disk/Thing 0.9.app").term("wdgt") == "widget")
    #expect(script.isSame(.name("Thing 1.0"), .name("Thing 2.1")))
    // A dictionary with the name of the script comes first.
    #expect(script.scoped(to: "Thing 1.7").term("wdgt") == "gizmo")
    #expect(script.scoped(to: "Thing 3.0").term("wdgt") == "gadget")
    // A code that no application has, no code, `????` and the code of a scripting addition find nothing.
    for name in ["Stranger", "Nothing", "Other Query", "Sound", "Thing 5.0"] {
        #expect(!script.describes(.name(name)), "\(name)")
    }
    // The names of one script are not the names of the next one.
    #expect(!registry.describes(.name("Thing 1.0")))
    #expect(!registry.naming([]).describes(.name("Thing 1.0")))

    // A learned dictionary gives its code to the built-in one with its name, and a built-in one comes first.
    var learned = try Registry.default()
    learned.add(dictionary("Finder", "widget", creator: "MACS"))
    learned.add(dictionary("Finder 8.1", "gadget", creator: "MACS"))
    #expect(learned.naming([("Finder 7.5", "MACS")]).scoped(to: "Finder 7.5").term("brow") == "Finder window")

    // The built-in dictionaries have the code of their application: an older name of it finds them.
    let builtIn = try Registry.default().naming([("iCal", "wrbt"), ("Address Book", "adrb"), ("Finder 7.5", "MACS")])
    #expect(builtIn.isSame(.name("iCal"), .name("Calendar")) && builtIn.isSame(.name("Address Book"), .name("Contacts")))
    #expect(builtIn.scoped(to: "Finder 7.5").term("brow") == "Finder window")
}

/**
 Several dictionaries can have one creator code: the versions of an
 application. They do not agree on every code, so a script with a name
 that no dictionary has gets the one that names the most of its codes:

 ```
 the script uses      Thing 5        Thing 1.2
 'wdgt'               widget         widget
 'oldp'               -              old part
 'newp'               new part       -
 'comp'               compact        compile errors
 ```
 */
@Test func `of the dictionaries with a creator code, a script gets the one that names the most of its codes`() throws {
    var new = ScriptingDictionary(
        name: "Thing 5", commands: ["thngNewc": Command(code: "thngNewc", name: "new command")],
        terms: ["wdgt": "widget", "newp": "new part", "comp": "compact"], enums: ["newe": "new choice"],
    )
    new.creator = "thng"
    var old = ScriptingDictionary(
        name: "Thing 1.2", commands: ["thngOldc": Command(code: "thngOldc", name: "old command")],
        terms: ["wdgt": "widget", "oldp": "old part", "comp": "compile errors"], constants: ["modeolde": "old choice"],
    )
    old.creator = "thng"
    old.classes = ["oldc": "old class"]
    var registry = try Registry.default()
    registry.add(new)
    registry.add(old)

    /** The word that a script with these codes reads for `comp`, in a `tell` block for a name that no dictionary has. */
    func word(codes: Set<Code4> = [], pairs: Set<EventCode> = []) -> String? {
        registry.naming([("Thing 1.0", "thng")]) { ScriptCodes(codes: codes, pairs: pairs) }.scoped(to: "Thing 1.0").term("comp")
    }
    #expect(word(codes: ["wdgt", "oldp"]) == "compile errors")
    #expect(word(codes: ["wdgt", "newp"]) == "compact")
    // A class, an enumerator, a command and an enumerator with its enumeration count like a property.
    #expect(word(codes: ["oldc"]) == "compile errors")
    #expect(word(codes: ["oldc", "newp", "newe"]) == "compact")
    #expect(word(pairs: ["thngOldc"]) == "compile errors")
    #expect(word(pairs: ["thngOldc", "modeolde", "thngNewc"]) == "compile errors")
    // As many codes in both: the first one added.
    for codes: Set<Code4> in [[], ["wdgt", "comp"], ["oldp", "newp"], ["none"]] {
        #expect(word(codes: codes) == "compact", "\(codes.map(\.text).sorted())")
    }
    #expect(registry.naming([("Thing 1.0", "thng")]).scoped(to: "Thing 1.0").term("comp") == "compact")

    // A dictionary with the name of the script is the one, whatever the codes.
    let named = registry.naming([("Thing 5", "thng")]) { ScriptCodes(codes: ["oldp", "oldc"]) }
    #expect(named.scoped(to: "Thing 5").term("comp") == "compact")
    // The codes are asked for once, and only when there is a choice.
    var asked = 0
    func codes() -> ScriptCodes {
        asked += 1
        return ScriptCodes(codes: ["oldp"])
    }
    _ = registry.naming([("Thing 5", "thng"), ("thing 1.2", "thng"), ("Stranger", "strg"), ("Finder 7.5", "MACS")], codes: codes)
    #expect(asked == 0)
    let script = registry.naming([("Thing 1.0", "thng"), ("Thing 0.9", "thng")], codes: codes)
    #expect(asked == 1)
    #expect(script.isSame(.name("Thing 0.9"), .name("Thing 1.2")) && !script.isSame(.name("Thing 1.0"), .name("Thing 5")))
}
