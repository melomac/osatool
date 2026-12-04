@testable import AST
import Extensions
import Terminology
import Testing

/** The container of the references of these tests. */
private var x: Variable {
    Variable(name: "x")
}

private func keyword(_ code: Code4) -> Keyword {
    Keyword(code: .four(code))
}

private func item(_ code: Code4, _ index: Int64 = 1) -> Specifier {
    Specifier(kind: .index, object: keyword(code), container: x, from: NumberLiteral(integer: index))
}

private func property(_ code: Code4, of container: any Expr? = x) -> Specifier {
    Specifier(kind: .property, object: keyword(code), container: container)
}

private func key(_ code: Code4, _ name: String, _ value: any Expr) -> Specifier {
    Specifier(kind: .key, object: keyword(code), container: x, from: value, keyName: name)
}

private func formatter(for application: String) throws -> SourceFormatter {
    try SourceFormatter(terms: Registry.default().scoped(to: application))
}

/**
 Inside a `tell` block, the compiler reads a word of the application
 as what the application declares: `desktop` is a property of Finder,
 and no class. So the class with the code of a property keeps its
 code, in every place of a class.

 `osacompile` was asked for every word of Finder and of System Events,
 in 25 forms of a reference. It refuses `desktop 1 of x`, and it reads
 `desktop` alone as the property.
 */
@Test func `the class with the code of a property of an application keeps its code`() throws {
    let finder = try formatter(for: "Finder")
    #expect(finder.expr(item("desk")) == "«class desk» 1 of x")
    #expect(finder.expr(keyword("desk")) == "«class desk»")
    #expect(finder.expr(Coerce(value: x, type: keyword("desk"))) == "x as «class desk»")
    #expect(finder.expr(Specifier(kind: .every, object: keyword("desk"), container: x)) == "every «class desk» of x")
    #expect(finder.expr(List(elements: [keyword("desk"), keyword("cfol")])) == "{«class desk», folder}")
    // The property has its word, with a container and alone.
    #expect(finder.expr(property("desk")) == "desktop of x" && finder.expr(property("desk", of: It())) == "desktop")
    #expect(finder.expr(Record(fields: [RecordField(label: keyword("desk"), value: x)])) == "{desktop:x}")
    // A class of the application has its word.
    #expect(finder.expr(item("cfol")) == "folder 1 of x" && finder.expr(key("cfol", "id", NumberLiteral(integer: 5))) == "folder id 5 of x")
    #expect(finder.expr(Coerce(value: x, type: keyword("cfol"))) == "x as folder")
}

/**
 A code can name a class and a property, with two names. Finder has
 nine of them, for the icons of a file:

 ```
 icl4 1 of x                  the type
 large 4 bit icon of x        the property
 ```

 A name that the lexer of the compiler cannot read is not printed:
 `ICN#`, and `desktop-object`, which it reads as `desktop - object`.
 A keyword is not printed for another code: Finder has a type named
 `property`.
 */
@Test func `a class has its own name, when the compiler can read it`() throws {
    let finder = try formatter(for: "Finder")
    #expect(finder.expr(item("icl4")) == "icl4 1 of x" && finder.expr(property("icl4")) == "large 4 bit icon of x")
    #expect(finder.expr(Coerce(value: x, type: keyword("icl4"))) == "x as icl4" && finder.expr(keyword("icl4")) == "icl4")
    #expect(finder.expr(item("ICN#")) == "«class ICN#» 1 of x" && finder.expr(property("ICN#")) == "large monochrome icon and mask of x")
    #expect(finder.expr(item("cdsk")) == "«class cdsk» 1 of x" && finder.expr(Coerce(value: x, type: keyword("cdsk"))) == "x as «class cdsk»")
    #expect(finder.expr(keyword("prop")) == "«class prop»" && finder.expr(item("prop")) == "«class prop» 1 of x")
}

/**
 The lexer takes the longest word that it knows. `user ID` is a
 property of Standard Additions, so `user id 5 of x` is not the user
 with the id 5: the class keeps its code before `id`.
 */
@Test func `a class keeps its code before a word that makes a longer word with it`() throws {
    let events = try formatter(for: "System Events")
    #expect(events.expr(key("uacc", "id", NumberLiteral(integer: 5))) == "«class uacc» id 5 of x")
    #expect(events.expr(item("uacc")) == "user 1 of x")
    #expect(events.expr(key("uacc", "named", Variable(name: "y"))) == "user named y of x")
    #expect(events.expr(Specifier(kind: .every, object: keyword("uacc"), container: x)) == "every user of x")
    // `message id` is a property of Mail.
    let mail = try formatter(for: "Mail")
    #expect(mail.expr(key("mssg", "id", NumberLiteral(integer: 5))) == "«class mssg» id 5 of x" && mail.expr(item("mssg")) == "message 1 of x")
}

/**
 An application can give a word of the language to another code.
 Inside its `tell` block the word is the one of the application, so
 the code of the language keeps its raw form:

 ```
 tell application "System Events"
     «class psxp» of x        `POSIX path` is the property 'posx' there
     «class cmnu» 1 of x      `menu` is the class 'menE' there
 ```
 */
@Test func `a word that an application gives to another code is not printed for the first code`() throws {
    let events = try formatter(for: "System Events")
    #expect(events.expr(property("psxp")) == "«class psxp» of x" && events.expr(property("posx")) == "POSIX path of x")
    #expect(events.expr(property("psxp", of: It())) == "«property psxp»")
    #expect(events.expr(Record(fields: [RecordField(label: keyword("psxp"), value: x)])) == "{«class psxp»:x}")
    #expect(events.expr(item("cmnu")) == "«class cmnu» 1 of x" && events.expr(item("menE")) == "menu 1 of x")
    #expect(events.expr(item("PICT")) == "«class PICT» 1 of x" && events.expr(property("picP")) == "picture of x")
    // `keystroke` is a command there.
    #expect(events.expr(property("kprs")) == "«class kprs» of x")
    // An enumerator named `text` is the keyword for the compiler.
    #expect(events.expr(Keyword(code: .eight("savfctxt"))) == "«constant savfctxt»")
    // Outside the block the words are the ones of the language.
    let plain = try contractFormatter()
    #expect(plain.expr(property("psxp")) == "POSIX path of x" && plain.expr(item("cmnu")) == "menu 1 of x")

    // A word that the tool has with no dictionary is asked too: `running` is the property 'runn' there.
    func fixed(_ code: Code4, _ word: String, of container: any Expr? = x) -> Specifier {
        Specifier(kind: .property, object: Keyword(code: .four(code), fallback: word), container: container)
    }
    #expect(events.expr(fixed("prun", "running")) == "«class prun» of x" && events.expr(fixed("prun", "running", of: It())) == "«property prun»")
    #expect(events.expr(fixed("FTPc", "path")) == "«class FTPc» of x" && events.expr(fixed("pnam", "name")) == "name of x")
    #expect(events.expr(property("runn")) == "running of x" && plain.expr(fixed("prun", "running")) == "running of x")
    let finder = try formatter(for: "Finder")
    #expect(finder.expr(fixed("prun", "running")) == "running of x" && finder.expr(fixed("vers", "version")) == "version of x")
}

/**
 The compiler stores `properties of x` as every `property` of x. But
 every application has a property named `properties`, and inside a
 `tell` block the word is this property.
 */
@Test func `every property of an object is written with its code inside a tell block`() throws {
    let all = Specifier(kind: .property, object: Keyword(code: .four("prop"), fallback: "properties"), container: x)
    #expect(try contractFormatter().expr(all) == "properties of x")
    #expect(try formatter(for: "Finder").expr(all) == "every «class prop» of x")
    #expect(try formatter(for: "System Events").expr(all) == "every «class prop» of x")
    // The property of the application is the word.
    #expect(try formatter(for: "Finder").expr(property("pALL")) == "properties of x")
}

/**
 A word can have two codes in one dictionary. `desktop pictures
 folder` of System Events is 'dtp$', and 'dtpQ' with a `synonym`
 element. The compiler has one table of names, and it keeps the first
 code of the file (`TTermEntry::ShouldReplaceTerm`). So the word is
 the first code, and the second code keeps its raw form.
 */
@Test func `the second code of a word keeps its raw form`() throws {
    let events = try formatter(for: "System Events")
    #expect(events.expr(property("dtp$")) == "desktop pictures folder of x" && events.expr(property("dtpQ")) == "«class dtpQ» of x")
    #expect(events.expr(property("dtpQ", of: It())) == "«property dtpQ»")
    #expect(events.expr(property("scr$")) == "scripts folder of x" && events.expr(property("scrQ")) == "«class scrQ» of x")
    // Calendar includes the standard suite first, so `id` is 'ID  ' there. Its own property has the second code.
    let calendar = try formatter(for: "Calendar")
    #expect(calendar.expr(property("ID  ")) == "id of x" && calendar.expr(property("wr10")) == "«class wr10» of x")
}

/**
 An enumerator follows the same rule. System Events has `light` in two
 enumerations: the word is the first one of the file. An enumerator
 with the name of a property is not the word either: the compiler
 keeps the property (`creation date` in Finder).

 `osacompile` was asked for the 152 enumerators of Finder and of
 System Events, inside a `tell` block.
 */
@Test func `an enumerator keeps its code where its word is another term`() throws {
    func constant(_ code: String) throws -> Keyword {
        try Keyword(code: .eight(EventCode(parsing: code)))
    }
    let events = try formatter(for: "System Events")
    #expect(try events.expr(constant("ftsslite")) == "light" && events.expr(constant("dystlite")) == "«constant dystlite»")
    #expect(try events.expr(constant("enumlwst")) == "standard" && events.expr(constant("ftssstnd")) == "«constant ftssstnd»")
    let finder = try formatter(for: "Finder")
    #expect(try finder.expr(constant("sortascd")) == "«constant sortascd»" && finder.expr(constant("sortphys")) == "«constant sortphys»")
    #expect(try finder.expr(constant("earrnarr")) == "not arranged")
    // With no `tell` block: Standard Additions has `frontmost application` twice.
    let plain = try contractFormatter()
    #expect(try plain.expr(constant("appfegfp")) == "frontmost application" && plain.expr(constant("afdmegfp")) == "«constant afdmegfp»")
}

/**
 A dictionary from script suites does not tell which of two codes is
 the first one for a word, and a file that an older tool saved does
 not either (see `WordReading.several`). The word compiles to one of
 the codes only, so each code is written as a code. The suite of the
 Appearance pane has `blue` and `graphite` in two enumerations.
 */
@Test func `a word with two codes and no order is written as a code for each`() throws {
    func constant(_ code: String) throws -> Keyword {
        try Keyword(code: .eight(EventCode(parsing: code)))
    }
    let appearance = try formatter(for: "Appearance")
    #expect(try appearance.expr(constant("appeblue")) == "«constant appeblue»" && appearance.expr(constant("hicoblue")) == "«constant hicoblue»")
    #expect(try appearance.expr(constant("hicogrft")) == "«constant hicogrft»" && appearance.expr(constant("hicopink")) == "pink")

    var registry = try Registry.default()
    var old = ScriptingDictionary(name: "Old", terms: ["hsiz": "size", "esiz": "size", "pen1": "pen", "pen2": "pen", "nest": "nest"])
    old.properties = ["hsiz", "esiz", "nest"]
    old.classes = ["pen1": "pen", "pen2": "pen"]
    registry.add(old)
    let scope = SourceFormatter(terms: registry.scoped(to: "Old"))
    #expect(scope.expr(property("hsiz")) == "«class hsiz» of x" && scope.expr(property("esiz")) == "«class esiz» of x")
    #expect(scope.expr(item("pen1")) == "«class pen1» 1 of x" && scope.expr(item("pen2")) == "«class pen2» 1 of x")
    #expect(scope.expr(property("nest")) == "nest of x")
    // A variable with the name of such a word has bars, as for any word of the application.
    #expect(scope.expr(Variable(name: "size")) == "|size|" && scope.expr(Variable(name: "pen")) == "|pen|")
}

/**
 The compiler gives a plural name to a `value-type` and to a
 `record-type`, as it does to a class (`TTermEntry::ScanNode`). So
 `points` is a word inside a `tell` block for System Events, and a
 variable with that name needs bars there. The name of a class is a
 word too, also the one that shares its code with a property: `icl4`.
 */
@Test func `a name of the user gets bars when it is the plural of a value type`() throws {
    let events = try formatter(for: "System Events")
    let finder = try formatter(for: "Finder")
    #expect(events.expr(Variable(name: "points")) == "|points|" && finder.expr(Variable(name: "points")) == "|points|")
    #expect(finder.expr(Variable(name: "icl4")) == "|icl4|" && finder.expr(Variable(name: "icl4s")) == "|icl4s|")
    // With no block, the name is a plain name.
    #expect(try contractFormatter().expr(Variable(name: "points")) == "points")
    // A range of a value type has the plural.
    let range = Specifier(kind: .range, object: keyword("QDpt"), container: x, from: NumberLiteral(integer: 1), to: NumberLiteral(integer: 2))
    #expect(events.expr(range) == "points 1 thru 2 of x")
}
