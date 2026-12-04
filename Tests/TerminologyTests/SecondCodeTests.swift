import Extensions
import Foundation
@testable import Terminology
import Testing

/**
 A scripting definition with words that have two codes, and with the
 types that have a plural name:

 ```
 size             a property of two classes, with two codes
 nest             a property with a `synonym` code
 pen              a class of two suites, with two codes
 light, standard  enumerators of two enumerations
 size             an enumerator with the name of a property
 corner, shed     a value type and a record type: `corners`, `sheds info`
 mark four, mk4   a property and a class with one code: `mk4s`
 ```
 */
private let twiceDefinition = """
<?xml version="1.0"?>
<dictionary>
<suite name="Farm Suite" code="FARM">
  <class name="hen" code="henn">
    <property name="size" code="hsiz" type="integer"/>
    <property name="mark four" code="mrk4" type="text"/>
    <property name="nest" code="nest" type="text"><synonym code="nesQ"/></property>
  </class>
  <class name="pen" code="pen1"/>
  <class name="egg" code="eggg" plural="eggs">
    <property name="size" code="esiz" type="integer"/>
    <property name="Size" code="hsiz" type="integer"/>
  </class>
  <class name="mk4" code="mrk4"/>
  <value-type name="corner" code="crnr"/>
  <record-type name="shed info" code="shed" plural="sheds info"/>
  <enumeration name="day looks" code="dayl">
    <enumerator name="light" code="lite"/>
    <enumerator name="standard" code="stnd"/>
  </enumeration>
</suite>
<suite name="Yard Suite" code="YARD">
  <class name="pen" code="pen2"/>
  <enumeration name="night looks" code="nite">
    <enumerator name="Light" code="lite"/>
    <enumerator name="dark" code="dark"/>
    <enumerator name="size" code="size"/>
  </enumeration>
</suite>
</dictionary>
"""

private func constant(_ text: String) throws -> EventCode {
    try EventCode(parsing: text)
}

/**
 The compiler has one table of names. Between two terms of one kind
 with one name, the first one of the file stays
 (`TTermEntry::ShouldReplaceTerm`): the word compiles to the first
 code. The dictionary notes each other code.
 */
@Test func `a scripting definition tells the second code of a word`() throws {
    let dictionary = try parseSDEF(name: "Twice", data: Data(twiceDefinition.utf8))
    #expect(dictionary.secondCodes == ["esiz", "nesQ", "pen2"])
    #expect(try dictionary.secondConstants == [constant("nitelite")])
    // The second code has the word in the lists: the tool still knows what it names.
    #expect(dictionary.terms["esiz"] == "size" && dictionary.terms["nesQ"] == "nest" && dictionary.classes["pen2"] == "pen")
    // The same code with the same name, a second time, is no second code.
    #expect(!dictionary.secondCodes.contains("hsiz") && dictionary.terms["hsiz"] == "size")

    let readings = dictionary.readings()
    #expect(readings["size"] == .property("hsiz") && readings["nest"] == .property("nest") && readings["pen"] == .classTerm("pen1"))
    #expect(try readings["light"] == .enumerator(constant("dayllite")) && readings["dark"] == .enumerator(constant("nitedark")))
    // A property stays before an enumerator with its name.
    #expect(readings["size"] != nil && dictionary.firstCodes.properties["size"] == "hsiz")
    #expect(try dictionary.firstCodes.constants["light"] == constant("dayllite") && dictionary.firstCodes.classes["pen"] == "pen1")
}

/**
 Each class has a plural name, also a `value-type` and a `record-type`
 (`TTermEntry::ScanNode`): the one that the element gives, or its name
 with an "s". A class that shares its code with a property has the
 plural of its own name.
 */
@Test func `a value type and a record type have a plural name`() throws {
    let dictionary = try parseSDEF(name: "Twice", data: Data(twiceDefinition.utf8))
    #expect(dictionary.plurals == [
        "henn": "hens", "pen1": "pens", "pen2": "pens", "eggg": "eggs", "mrk4": "mk4s", "crnr": "corners", "shed": "sheds info",
    ])
    #expect(dictionary.words.contains("corners") && dictionary.words.contains("mk4") && dictionary.words.contains("mk4s"))
    #expect(dictionary.readings()["corners"] == .other && dictionary.readings()["mk4"] == .classTerm("mrk4"))
}

/**
 The compiler reads an included file at the place of its `include`
 element. So a word of that file is the first one for what comes after
 the element, and the second one for what comes before.
 */
@Test func `an included definition is read at the place of its element`() throws {
    let standard = try parseSDEF(name: "Standard", data: Data("""
    <dictionary><suite name="Standard Suite" code="core">
      <class name="item" code="cobj"><property name="id" code="ID  " type="text"/></class>
      <enumeration name="printing" code="enum"><enumerator name="standard" code="lwst"/></enumeration>
    </suite></dictionary>
    """.utf8))
    func parse(_ text: String) throws -> (dictionary: ScriptingDictionary, includes: [String]) {
        try parseSDEFDocument(name: "App", data: Data(text.utf8)) { href in
            href == "file:///Standard.sdef" ? standard : nil
        }
    }
    let own = """
    <suite name="Own Suite" code="OWNS">
      <class name="event" code="evnt"><property name="id" code="wr10" type="text"/></class>
      <enumeration name="styles" code="ftss"><enumerator name="standard" code="stnd"/></enumeration>
    </suite>
    """
    let include = #"<xi:include href="file:///Standard.sdef" xpointer="xpointer(/dictionary/suite)"/>"#
    let open = #"<dictionary xmlns:xi="http://www.w3.org/2003/XInclude">"#
    let includedFirst = try parse(open + include + own + "</dictionary>")
    #expect(includedFirst.includes == ["file:///Standard.sdef"])
    #expect(includedFirst.dictionary.secondCodes == ["wr10"] && includedFirst.dictionary.terms["ID  "] == "id")
    #expect(try includedFirst.dictionary.secondConstants == [constant("ftssstnd")])
    #expect(includedFirst.dictionary.readings()["id"] == .property("ID  "))

    let includedLast = try parse(open + own + include + "</dictionary>")
    #expect(includedLast.dictionary.secondCodes == ["ID  "] && includedLast.dictionary.readings()["id"] == .property("wr10"))
    #expect(try includedLast.dictionary.secondConstants == [constant("enumlwst")])

    // With no file to read, the element is only listed.
    let alone = try parseSDEFDocument(name: "App", data: Data((open + include + own + "</dictionary>").utf8))
    #expect(alone.includes == ["file:///Standard.sdef"] && alone.dictionary.secondCodes.isEmpty && alone.dictionary.terms["ID  "] == nil)
}

/** The two lists are saved with a dictionary and read back. A file with no list tells no order: see the next test. */
@Test func `the saved file keeps the second codes of a word`() throws {
    let dictionary = try parseSDEF(name: "Twice", data: Data(twiceDefinition.utf8))
    let written = TerminologyStore(system: "test system", dictionaries: [dictionary]).data()
    let text = String(decoding: written, as: UTF8.self)
    #expect(text.contains("\"second_codes\": [\n        \"esiz\",\n        \"nesQ\",\n        \"pen2\"\n      ]"))
    #expect(text.contains("\"second_constants\": [\n        \"nitelite\"\n      ]"))
    let copy = try #require(try TerminologyStore(data: written).dictionaries.first)
    #expect(copy.secondCodes == dictionary.secondCodes && copy.secondConstants == dictionary.secondConstants)
    #expect(copy.readings() == dictionary.readings())

    // A file that an older version of the tool wrote has no order of its words: a word with two codes has no reading.
    let old = try TerminologyStore(data: Data(#"""
    { "schema_version": 1, "dictionaries": [{ "name": "Old",
        "terms": [{ "code": "hsiz", "name": "size" }, { "code": "esiz", "name": "size" }],
        "properties": ["esiz", "hsiz"] }] }
    """#.utf8))
    let first = try #require(old.dictionaries.first)
    #expect(first.secondCodes.isEmpty && first.readings()["size"] == .several)
    #expect(!String(decoding: old.data(), as: UTF8.self).contains("second_"))

    // A code of the language is taken out of a dictionary, also from the two lists.
    var cut = ScriptingDictionary(name: "Cut", terms: ["hsiz": "size", "pnam": "size"])
    cut.properties = ["hsiz", "pnam"]
    cut.secondCodes = ["pnam"]
    cut.constants = try [constant("dayllite"): "light", constant("savoyes "): "light"]
    cut.secondConstants = try [constant("savoyes ")]
    try cut.removeWords(knownTo: Registry.default())
    #expect(cut.terms == ["hsiz": "size"] && cut.secondCodes.isEmpty && cut.secondConstants.isEmpty && cut.constants.count == 1)
}

/** Two files of one application: a name of the second file that the first one has is a second code. */
@Test func `a second file of an application gives second codes`() throws {
    var one = ScriptingDictionary(name: "A", terms: ["aaaa": "thing", "pppp": "weight"])
    one.classes = ["aaaa": "thing"]
    one.properties = ["pppp"]
    one.constants = try [constant("enumaaaa"): "plain"]
    var two = ScriptingDictionary(name: "A", terms: ["bbbb": "Thing", "qqqq": "weight", "rrrr": "height", "aaaa": "thing"])
    two.classes = ["bbbb": "Thing", "aaaa": "thing"]
    two.properties = ["qqqq", "rrrr"]
    two.constants = try [constant("enumbbbb"): "plain", constant("enumcccc"): "fancy", constant("enumaaaa"): "plain"]
    one.merge(two)
    #expect(one.secondCodes == ["bbbb", "qqqq"])
    #expect(try one.secondConstants == [constant("enumbbbb")])
    #expect(one.readings()["thing"] == .classTerm("aaaa") && one.readings()["weight"] == .property("pppp"))
    #expect(try one.readings()["plain"] == .enumerator(constant("enumaaaa")) && one.readings()["fancy"] == .enumerator(constant("enumcccc")))
}

/**
 Inside a `tell` block the registry says when the word of an
 enumerator is not read as this enumerator: the word names a class or a
 property, or it is first the word of another enumerator.
 */
@Test func `the registry knows when a word is not an enumerator`() throws {
    var registry = try Registry.default()
    try registry.add(parseSDEF(name: "Twice", data: Data(twiceDefinition.utf8)))
    let twice = registry.scoped(to: "Twice")
    #expect(try !twice.isNotEnumeratorWord("light", for: constant("dayllite")) && twice.isNotEnumeratorWord("light", for: constant("nitelite")))
    #expect(try twice.isNotEnumeratorWord("size", for: constant("nitesize")) && !twice.isNotEnumeratorWord("dark", for: constant("nitedark")))
    #expect(twice.isNotPropertyWord("size", for: "esiz") && !twice.isNotPropertyWord("size", for: "hsiz"))
    #expect(twice.isNotClassWord("pen", for: "pen2", alone: false) && !twice.isNotClassWord("pen", for: "pen1", alone: false))

    // The same in Finder and in System Events.
    let events = registry.scoped(to: "System Events")
    #expect(try events.isNotEnumeratorWord("light", for: constant("dystlite")) && !events.isNotEnumeratorWord("light", for: constant("ftsslite")))
    #expect(try events.isNotEnumeratorWord("standard", for: constant("ftssstnd")) && !events.isNotEnumeratorWord("standard", for: constant("enumlwst")))
    let finder = registry.scoped(to: "Finder")
    #expect(try finder.isNotEnumeratorWord("creation date", for: constant("sortascd")) && !finder.isNotEnumeratorWord("not arranged", for: constant("earrnarr")))
    // Standard Additions has `frontmost application` twice: the second one is known with no block.
    #expect(try registry.isNotEnumeratorWord("frontmost application", for: constant("afdmegfp")))
    #expect(try !registry.isNotEnumeratorWord("frontmost application", for: constant("appfegfp")))
    // Calendar includes the standard suite before its own: `id` is the standard property there.
    let calendar = try #require(registry.dictionary("Calendar"))
    #expect(calendar.terms["ID  "] == "id" && calendar.secondCodes.contains("wr10"))
}

/**
 A dictionary does not always tell which code of a word the compiler
 meets first. A file that an older tool saved has no list of second
 codes. Then the word is not known to be any of its codes: the
 registry says so for each of them, and the printer keeps the code.
 */
@Test func `a word with two codes and no order is the word of none of them`() throws {
    var old = ScriptingDictionary(name: "Old", terms: ["hsiz": "size", "esiz": "size", "pen1": "pen", "pen2": "pen", "nest": "nest"])
    old.properties = ["hsiz", "esiz", "nest"]
    old.classes = ["pen1": "pen", "pen2": "pen"]
    old.constants = try [constant("dayllite"): "light", constant("nitelite"): "light", constant("nitedark"): "dark"]
    #expect(old.readings()["size"] == .several && old.readings()["pen"] == .several && old.readings()["light"] == .several)

    var registry = try Registry.default()
    registry.add(old)
    let scope = registry.scoped(to: "Old")
    #expect(scope.isNotPropertyWord("size", for: "hsiz") && scope.isNotPropertyWord("size", for: "esiz"))
    #expect(scope.isNotClassWord("pen", for: "pen1", alone: false) && scope.isNotClassWord("pen", for: "pen2", alone: false))
    #expect(try scope.isNotEnumeratorWord("light", for: constant("dayllite")) && scope.isNotEnumeratorWord("light", for: constant("nitelite")))
    // A word with one code is the word of that code.
    #expect(try !scope.isNotPropertyWord("nest", for: "nest") && !scope.isNotEnumeratorWord("dark", for: constant("nitedark")))
    // The word is still a word of the application: a variable with this name needs bars.
    #expect(scope.isApplicationWord("size") && scope.isApplicationWord("pen") && scope.isApplicationWord("light"))
}

/**
 The files of a script suite give no order either. The compiler does
 not read them: it asks the application, and Cocoa builds the
 terminology there (`-[NSScriptSuiteRegistry aeteResource:]`). The
 suites come in the order in which the application loaded them, the
 classes are sorted by name, and the enumerations come in the order
 of the keys of a dictionary. So no code of a script suite is noted
 as a second code, between two suites of one application and between
 its suites and those of Cocoa. A word with two codes there is the
 word of none.
 */
@Test func `the suites of an application give no order of a word`() throws {
    func suite(_ file: String, class code: Code4, enumeration: String) throws -> ScriptingDictionary {
        var dictionary = ScriptingDictionary(
            name: "Suites", sources: ["/Suites.app/Contents/Resources/\(file).scriptSuite", "/Suites.app/Contents/Resources/\(file).scriptTerminology"],
            terms: [code: "thing"],
        )
        dictionary.classes = [code: "thing"]
        dictionary.constants = try [constant(enumeration + "blue"): "blue"]
        return dictionary
    }
    var suites = ScriptingDictionary(name: "Suites")
    try suites.merge(suite("One", class: "aaaa", enumeration: "appe"))
    try suites.merge(suite("Two", class: "bbbb", enumeration: "hico"))
    // The application gives the word `document` to a class of its own.
    suites.terms["mydc"] = "document"
    suites.classes["mydc"] = "document"
    #expect(suites.usesCocoaSuites && suites.secondCodes.isEmpty && suites.secondConstants.isEmpty)
    #expect(suites.readings()["thing"] == .several && suites.readings()["blue"] == .several)

    var registry = try Registry.default()
    registry.add(suites)
    let scope = registry.scoped(to: "Suites")
    #expect(scope.isNotClassWord("thing", for: "aaaa", alone: false) && scope.isNotClassWord("thing", for: "bbbb", alone: false))
    #expect(try scope.isNotEnumeratorWord("blue", for: constant("appeblue")) && scope.isNotEnumeratorWord("blue", for: constant("hicoblue")))
    // The class `document` of Cocoa and the one of the application: no order between them.
    #expect(scope.isNotClassWord("document", for: "mydc", alone: false) && scope.isNotClassWord("document", for: "docu", alone: false))
    #expect(!scope.isNotClassWord("window", for: "cwin", alone: false))

    // A definition file has an order: the same words there have a first code.
    var defined = ScriptingDictionary(name: "Defined", sources: ["/Defined.app/Contents/Resources/Defined.sdef"], terms: ["mydc": "document"])
    defined.classes = ["mydc": "document"]
    registry.add(defined)
    let ordered = registry.scoped(to: "Defined")
    #expect(!ordered.isNotClassWord("document", for: "mydc", alone: false))

    // The suite of the Appearance pane of the system has `blue` in two enumerations.
    let appearance = registry.scoped(to: "Appearance")
    #expect(try appearance.isNotEnumeratorWord("blue", for: constant("appeblue")) && appearance.isNotEnumeratorWord("blue", for: constant("hicoblue")))
    #expect(try !appearance.isNotEnumeratorWord("pink", for: constant("hicopink")))
}
