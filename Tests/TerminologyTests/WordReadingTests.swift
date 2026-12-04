import Extensions
import Foundation
@testable import Terminology
import Testing

/**
 A scripting definition with the words that the compiler does not read
 as the tool printed them before:

 ```
 barn                 a property that is no class
 big mark, XY#        a property and a class with one code and two names
 mark four, mk4       the same, with a class name that the compiler reads
 hen id               a property whose name starts with the name of a class
 nest                 a property with a second code
 POSIX path, menu     words of the language, with other codes
 yard-object          a class name with a hyphen
 property, text       keywords of the language
 ```

 The compiler was asked with bundles of ours that have such words, and
 with Finder and System Events.
 */
private let farmDefinition = """
<?xml version="1.0"?>
<dictionary><suite name="Farm Suite" code="FARM">
  <command name="feed" code="FARMfeed"><direct-parameter type="specifier"/></command>
  <class name="hen" code="henn" plural="hens">
    <property name="hen id" code="hnid" type="text"/>
    <property name="barn" code="barn" type="text"/>
    <property name="big mark" code="XY#4" type="text"/>
    <property name="mark four" code="mrk4" type="text"/>
    <property name="nest" code="nest" type="text"><synonym code="nesQ"/></property>
    <property name="POSIX path" code="hpth" type="text"/>
    <contents name="eggs" code="eggs" type="text"/>
  </class>
  <class name="XY#" code="XY#4"/>
  <class name="mk4" code="mrk4"/>
  <class name="yard-object" code="yobj"/>
  <class name="property" code="prpc"/>
  <class name="menu" code="hmnu"/>
  <class-extension extends="hen"><property name="roost" code="rost" type="text"/></class-extension>
  <record-type name="gate info" code="gtin"><property name="width" code="gtwd" type="integer"/></record-type>
  <value-type name="gate" code="gate"/>
  <enumeration name="looks" code="look">
    <enumerator name="read/write" code="rdwr"/>
    <enumerator name="black &amp; white" code="bkwh"/>
    <enumerator name="text" code="ltxt"/>
  </enumeration>
</suite></dictionary>
"""

/**
 The compiler sorts the elements of a definition: a class, a record
 type and a value type are classes, and what is inside one is a
 property (`TTerminology::ScanScriptingDefinition`,
 `TTermEntry::DoSubNodes`). The dictionary keeps the two lists.
 */
@Test func `a scripting definition tells a class from a property`() throws {
    let dictionary = try parseSDEF(name: "Farm", data: Data(farmDefinition.utf8))
    #expect(dictionary.classes == [
        "henn": "hen", "XY#4": "XY#", "mrk4": "mk4", "yobj": "yard-object", "prpc": "property", "hmnu": "menu",
        "gtin": "gate info", "gate": "gate",
    ])
    // The second code of a property is a property too.
    #expect(dictionary.properties == ["hnid", "barn", "XY#4", "mrk4", "nest", "nesQ", "hpth", "eggs", "rost", "gtwd"])
    // A code has one word, the first one of the file. The class keeps its own name.
    #expect(dictionary.terms["XY#4"] == "big mark" && dictionary.terms["mrk4"] == "mark four" && dictionary.terms["henn"] == "hen")
    #expect(dictionary.className("mrk4") == "mk4" && dictionary.className("barn") == nil)
}

/** The script suites of Cocoa: a class and a synonym are classes, an attribute and a relationship are properties. */
@Test func `a script suite tells a class from a property`() throws {
    let suite = """
    { "Name" = "Thing"; "AppleEventCode" = "thng"; "Classes" = { "Widget" = { "AppleEventCode" = "wdgt";
        "Attributes" = { "weight" = { "AppleEventCode" = "wght"; "Type" = "NSNumber"; }; };
        "ToManyRelationships" = { "parts" = { "AppleEventCode" = "part"; "Type" = "Part"; }; }; }; }; }
    """
    let terminology = """
    { "Name" = "Thing suite"; "Classes" = { "Widget" = { "Name" = "widget"; "PluralName" = "widgets";
        "Attributes" = { "weight" = { "Name" = "weight"; }; };
        "ToManyRelationships" = { "parts" = { "Name" = "part"; }; }; }; };
      "Synonyms" = { "slce" = { "Name" = "slice"; "PluralName" = "slices"; }; }; }
    """
    let dictionary = try parseScriptSuite(name: "Thing", suite: Data(suite.utf8), terminology: Data(terminology.utf8))
    #expect(dictionary.classes == ["wdgt": "widget", "slce": "slice"])
    #expect(dictionary.properties == ["wght", "part"])
}

/** The two lists are saved with a dictionary and read back. A file with no list is read as before. */
@Test func `the saved file keeps what a word names`() throws {
    let dictionary = try parseSDEF(name: "Farm", data: Data(farmDefinition.utf8))
    let written = TerminologyStore(system: "test system", dictionaries: [dictionary]).data()
    let read = try TerminologyStore(data: written)
    let copy = try #require(read.dictionaries.first)
    #expect(copy.classes == dictionary.classes && copy.properties == dictionary.properties && copy.terms == dictionary.terms)
    #expect(read.data() == written)

    // A file that an older version of the tool wrote.
    let old = try TerminologyStore(data: Data(#"""
    { "schema_version": 1, "dictionaries": [{ "name": "Old",
        "terms": [{ "code": "oldp", "name": "old place" }, { "code": "oldc", "name": "old car" }],
        "plurals": [{ "code": "oldc", "name": "old cars" }] }] }
    """#.utf8))
    let first = try #require(old.dictionaries.first)
    #expect(first.terms["oldp"] == "old place" && first.classes.isEmpty && first.properties.isEmpty)
    // There, a code with a plural name is a class, and no other code is told.
    #expect(first.className("oldc") == "old car" && first.className("oldp") == nil)
    #expect(first.readings()["old car"] == .classTerm("oldc") && first.readings()["old place"] == .term("oldp"))
    let text = String(decoding: old.data(), as: UTF8.self)
    #expect(!text.contains("\"classes\"") && !text.contains("\"properties\"") && !text.contains("\"keywords\""))

    // Two files of one application: the first name of a class stays, and the properties of both are kept.
    var one = ScriptingDictionary(name: "A", terms: ["aaaa": "one"])
    one.classes = ["aaaa": "one"]
    var two = ScriptingDictionary(name: "A", terms: ["aaaa": "uno", "bbbb": "two"])
    two.classes = ["aaaa": "uno"]
    two.properties = ["bbbb"]
    one.merge(two)
    #expect(one.classes == ["aaaa": "one"] && one.properties == ["bbbb"] && one.terms == ["aaaa": "one", "bbbb": "two"])
}

/**
 What the compiler reads each word of an application as. It keeps one
 table of names, and between two terms with one name the class stays
 before the property (`TTermEntry::ShouldReplaceTerm`).
 */
@Test func `what the compiler reads a word of an application as`() throws {
    let dictionary = try parseSDEF(name: "Farm", data: Data(farmDefinition.utf8))
    let readings = dictionary.readings()
    #expect(readings["hen"] == .classTerm("henn") && readings["gate"] == .classTerm("gate") && readings["gate info"] == .classTerm("gtin"))
    #expect(readings["barn"] == .property("barn") && readings["hen id"] == .property("hnid") && readings["eggs"] == .property("eggs"))
    // A code with two names: each name has its own reading.
    #expect(readings["mk4"] == .classTerm("mrk4") && readings["mark four"] == .property("mrk4"))
    #expect(readings["xy#"] == .classTerm("XY#4") && readings["big mark"] == .property("XY#4"))
    // A word with two codes is read as the first one. A plural name, a command and an enumerator.
    #expect(readings["nest"] == .property("nest") && dictionary.secondCodes == ["nesQ"])
    #expect(readings["hens"] == .other && readings["feed"] == .other)
    #expect(try readings["black & white"] == .enumerator(EventCode(parsing: "lookbkwh")))
    // The names are in lower case: the compiler does not tell the case.
    #expect(readings["posix path"] == .property("hpth") && readings["POSIX path"] == nil)

    // A class and a property with one name: the class stays.
    var both = ScriptingDictionary(name: "Both", terms: ["clsb": "thing", "prpb": "thing"])
    both.classes = ["clsb": "thing"]
    both.properties = ["prpb"]
    #expect(both.readings()["thing"] == .classTerm("clsb"))
    // A class that is its own plural is the class.
    var sheep = ScriptingDictionary(name: "Sheep", terms: ["shep": "sheep"], plurals: ["shep": "sheep"])
    sheep.classes = ["shep": "sheep"]
    #expect(sheep.readings()["sheep"] == .classTerm("shep"))

    // A word that the compiler cannot read has no reading.
    let registry = try Registry.default()
    let read = dictionary.readings(canRead: registry.canRead)
    #expect(read["xy#"] == nil && read["yard-object"] == nil && read["property"] == nil && read["read/write"] == nil && read["text"] == nil)
    #expect(try read["hen"] == .classTerm("henn") && read["black & white"] == .enumerator(EventCode(parsing: "lookbkwh")))
}

/**
 The lexer of the compiler cuts the source into parts, and it looks
 for the parts of a name with one space between them
 (`TASLexer::NextToken`). The compiler was asked for each of these
 names, as an enumerator of a bundle of ours.
 */
@Test func `the names that the compiler can read`() {
    let read = [
        "large 4 bit icon", "Name & Extension panel", "bit4", "x_y", "_lead", "a__b", "one + two", "a / b", "a - b", "a = b", "a * b",
        "Q & A", "x 12 y", "x 1.5 y",
    ]
    for name in read {
        #expect(name.isReadableTerm, "\(name)")
    }
    let notRead = [
        "4bit", "a.b", "rock'n roll", "café", "ünder", "日本", "é", "re-do", "C++", "No. 5", "#1", "a/b", "50%", "Q&A", "one, two",
        "big (old)", "a=b", "up^", "tag:x", "a|b", "x \"q\" y", "a*b", "a  b", "desktop-object", "read/write", "ICN#", "", " a", "a ",
    ]
    for name in notRead {
        #expect(!name.isReadableTerm, "\(name)")
    }
    #expect("text item delimiters".wordStarts == ["text item", "text item delimiters"] && "Name".wordStarts.isEmpty)
}

/**
 The keywords of the language are in its table. The compiler looks
 among them before it looks in a dictionary
 (`TASLexer::CheckIdentifier`), so a dictionary cannot give one of
 them another meaning.
 */
@Test func `the language has the keywords of the compiler`() throws {
    let registry = try Registry.default()
    for word in ["property", "text", "script", "a reference", "using terms from", "whose", "end tell"] {
        #expect(registry.keywords.contains(word), "\(word)")
    }
    #expect(registry.keywords.count > 100 && !registry.keywords.contains("folder") && !registry.keywords.contains("name"))
    #expect(!registry.canRead("property") && !registry.canRead("Text") && !registry.canRead("desktop-object"))
    #expect(registry.canRead("folder") && registry.canRead("large 4 bit icon"))
    // The words of the language are not asked: a keyword is its own word.
    #expect(registry.term("ctxt") == "text" && registry.term("scpt") == "script")
}

/** Inside a `tell` block, the registry knows what each word of the application names. */
@Test func `the registry knows what a word of an application names`() throws {
    var registry = try Registry.default()
    try registry.add(parseSDEF(name: "Farm", data: Data(farmDefinition.utf8)))
    let farm = registry.scoped(to: "Farm")

    // A word that the compiler cannot read is not known: the code keeps its raw form.
    #expect(farm.term("yobj") == nil && farm.term("prpc") == nil && farm.plural("yobj") == nil)
    #expect(try farm.constant(EventCode(parsing: "lookrdwr")) == nil && farm.constant(EventCode(parsing: "lookltxt")) == nil)
    #expect(try farm.constant(EventCode(parsing: "lookbkwh")) == "black & white")

    // A class, a property, and a code that is both with two names.
    #expect(farm.isClass("henn") == true && farm.isClass("gate") == true && farm.isClass("gtin") == true)
    // A code that is both is a class: Apple's formatter gives it the style of a class.
    #expect(farm.isClass("barn") == false && farm.isClass("XY#4") == false && farm.isClass("mrk4") == true)
    #expect(farm.term("mrk4") == "mark four" && farm.classTerm("mrk4") == "mk4" && farm.classTerm("henn") == "hen")

    // The word of a property is not the name of the class with the same code.
    #expect(farm.isNotClassWord("barn", for: "barn", alone: true) && farm.isNotClassWord("barn", for: "barn", alone: false))
    #expect(farm.isNotClassWord("big mark", for: "XY#4", alone: false))
    #expect(!farm.isNotClassWord("hen", for: "henn", alone: false) && !farm.isNotClassWord("mk4", for: "mrk4", alone: true))
    #expect(!farm.isNotClassWord("gate", for: "gate", alone: true))

    // A word of the language that the application gives to another code.
    #expect(farm.isNotPropertyWord("POSIX path", for: "psxp") && !farm.isNotPropertyWord("POSIX path", for: "hpth"))
    #expect(farm.isNotClassWord("menu", for: "cmnu", alone: false) && !farm.isNotClassWord("menu", for: "hmnu", alone: false))
    #expect(farm.isNotPropertyWord("feed", for: "barn") && !farm.isNotPropertyWord("name", for: "pnam"))
    // A word with two codes is the word of the first one: the compiler reads it as that code.
    #expect(!farm.isNotPropertyWord("nest", for: "nest") && farm.isNotPropertyWord("nest", for: "nesQ"))
    // Outside the block the words of the language are its own.
    #expect(!registry.isNotPropertyWord("POSIX path", for: "psxp") && !registry.isApplicationWord("hen"))

    // The lexer takes the longest word it knows: `hen id` is a property.
    #expect(farm.isContinued("hen", by: "id") && farm.isContinued("Hen", by: "ID") && !farm.isContinued("hen", by: "named"))
    #expect(!farm.isContinued("gate", by: "id") && farm.isContinued("gate", by: "info"))

    // Every application has a property named `properties`.
    #expect(farm.isApplicationWord("properties") && farm.isApplicationWord("hen") && !registry.isApplicationWord("properties"))
}

/** The same for Finder and System Events, which have the words of every case. */
@Test func `the registry knows what the words of Finder and System Events name`() throws {
    let registry = try Registry.default()
    let finder = registry.scoped(to: "Finder")
    #expect(finder.term("desk") == "desktop" && finder.isNotClassWord("desktop", for: "desk", alone: true))
    #expect(!finder.isNotClassWord("folder", for: "cfol", alone: false) && !finder.isNotPropertyWord("desktop", for: "desk"))
    // The types of an icon: a class named by its code, and a property with a long name.
    #expect(finder.term("icl4") == "large 4 bit icon" && finder.classTerm("icl4") == "icl4")
    #expect(!finder.isNotClassWord("icl4", for: "icl4", alone: false) && finder.isNotClassWord("large 4 bit icon", for: "icl4", alone: false))
    // `ICN#` cannot be read, `desktop-object` has a hyphen, and `property` is a keyword.
    #expect(finder.classTerm("ICN#") == "large monochrome icon and mask" && finder.isNotClassWord("large monochrome icon and mask", for: "ICN#", alone: false))
    #expect(finder.term("cdsk") == nil && finder.term("prop") == nil)
    #expect(!finder.isContinued("folder", by: "id"))

    let events = registry.scoped(to: "System Events")
    #expect(events.isNotPropertyWord("POSIX path", for: "psxp") && !events.isNotPropertyWord("POSIX path", for: "posx"))
    #expect(events.isNotPropertyWord("running", for: "prun") && !events.isNotPropertyWord("running", for: "runn"))
    #expect(events.isNotClassWord("menu", for: "cmnu", alone: false) && !events.isNotClassWord("menu", for: "menE", alone: false))
    #expect(events.isNotClassWord("picture", for: "PICT", alone: false) && !events.isNotPropertyWord("picture", for: "picP"))
    // `keystroke` is a command there.
    #expect(events.isNotPropertyWord("keystroke", for: "kprs"))
    // `user ID` is a property of Standard Additions.
    #expect(events.isContinued("user", by: "id") && !events.isContinued("user", by: "named") && !events.isNotClassWord("user", for: "uacc", alone: false))
    // An enumerator named `text` is not known: the compiler reads the keyword.
    #expect(try events.constant(EventCode(parsing: "savfctxt")) == nil)
    // A second code of a word, here by a synonym, is not what the word is read as.
    #expect(events.isNotPropertyWord("desktop pictures folder", for: "dtpQ") && !events.isNotPropertyWord("desktop pictures folder", for: "dtp$"))
}
