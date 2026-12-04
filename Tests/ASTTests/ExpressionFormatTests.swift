@testable import AST
import Extensions
import Terminology
import Testing

@Test func `word lists`() {
    #expect([SourceText]().wordList == "")
    #expect(["a"].wordList == "a")
    #expect(["a", "b"].wordList == "a and b")
    #expect(["a", "b", "c"].wordList == "a, b and c")
}

@Test func `literal record and specifier contracts`() throws {
    let f = try contractFormatter()
    let date = f.expr(DateLiteral(value: "1 January 2025"))
    #expect(date == #"date "1 January 2025""#, "date = \(date)")
    let record = Record(fields: [
        RecordField(label: StringLiteral(value: "safe_name"), value: NumberLiteral(integer: 1)),
        RecordField(label: StringLiteral(value: "not valid"), value: NumberLiteral(integer: 2)),
    ])
    let recordText = f.expr(record)
    #expect(recordText == "{safe_name:1, |not valid|:2}", "record = \(recordText)")
    let container = Variable(name: "values")
    let cases: [(node: any Expr, want: String)] = [
        (Specifier(kind: .index, object: Keyword(fallback: "item"), container: container, from: NumberLiteral(integer: 2)), "item 2 of values"),
        (Specifier(kind: .key, object: Keyword(fallback: "item"), container: Me(), from: NumberLiteral(integer: 7), keyName: "id"), "item id 7 of me"),
        (Specifier(kind: .key, object: Keyword(code: .four("cha ")), container: Me(), from: NumberLiteral(integer: 65), keyName: "id"), "character id 65"),
        (Specifier(kind: .index, object: Keyword(fallback: "item"), container: Me(), from: NumberLiteral(integer: 1)), "item 1 of me"),
        (Specifier(kind: .index, object: Keyword(fallback: "item"), container: It(), from: NumberLiteral(integer: 1)), "item 1"),
        (Specifier(kind: .property, object: Keyword(fallback: "name"), container: Me()), "name of me"),
        (Specifier(kind: .property, object: Keyword(fallback: "name"), container: It()), "name"),
        (Specifier(kind: .every, object: Keyword(fallback: "item"), container: It()), "every item"),
        (Specifier(kind: .range, object: Keyword(code: .four("cobj")), container: container, from: NumberLiteral(integer: 2), to: NumberLiteral(integer: 4)), "items 2 thru 4 of values"),
        (Specifier(kind: .key, object: Keyword(fallback: "item"), container: container, from: StringLiteral(value: "target"), keyName: "named"), #"item named "target" of values"#),
        (Specifier(kind: .key, object: Keyword(code: .four("cha ")), container: It(), from: NumberLiteral(integer: 65), keyName: "id"), "character id 65 of it"),
        (Specifier(kind: .property, object: Keyword(fallback: "name"), container: container), "name of values"),
        (Specifier(kind: .every, object: Keyword(fallback: "item"), container: container), "every item of values"),
        (Specifier(kind: .middle, object: Keyword(fallback: "item"), container: container), "middle item of values"),
        (Specifier(kind: .some, object: Keyword(fallback: "item"), container: container), "some item of values"),
        (Specifier(kind: .beginning, container: container), "beginning of values"),
        (Specifier(kind: .end, container: container), "end of values"),
        (Specifier(kind: .range, object: Keyword(fallback: "text"), container: Variable(name: "ret"), from: NumberLiteral(integer: 1), to: NumberLiteral(integer: -2)), "text 1 thru -2 of ret"),
    ]
    for test in cases {
        let got = f.expr(test.node)
        #expect(got == test.want, "\(test.node.nodeName) = \(got), want \(test.want)")
    }
    let whose = Whose(
        object: Specifier(kind: .property, object: Keyword(fallback: "name"), container: Specifier(
            kind: .index, object: Variable(name: "process"), container: It(), from: NumberLiteral(integer: 1),
        )),
        predicate: Binary(op: .equal, left: Keyword(fallback: "frontmost"), right: BooleanLiteral(value: true)),
    )
    let whoseText = f.expr(whose)
    #expect(whoseText == "name of process 1 whose frontmost = true", "whose = \(whoseText)")
}

@Test func `every expression operator`() throws {
    let f = try contractFormatter()
    let left = Variable(name: "a")
    let right = Variable(name: "b")
    let cases: [(op: BinaryKind, want: String)] = [
        (.equal, "a = b"), (.notEqual, "a ≠ b"),
        (.greater, "a > b"), (.greaterEqual, "a ≥ b"),
        (.less, "a < b"), (.lessEqual, "a ≤ b"),
        (.startsWith, "a starts with b"), (.endsWith, "a ends with b"),
        (.contains, "a contains b"), (.and, "a and b"), (.or, "a or b"),
        (.add, "a + b"), (.subtract, "a - b"), (.multiply, "a * b"),
        (.divide, "a / b"), (.quotient, "a div b"), (.remainder, "a mod b"),
        (.power, "a ^ b"), (.concatenate, "a & b"), (.of, "a of b"),
    ]
    for test in cases {
        let got = f.expr(Binary(op: test.op, left: left, right: right))
        #expect(got == test.want, "\(test.op.rawValue) = \(got), want \(test.want)")
    }
    let negate = f.expr(Unary(op: .negate, value: NumberLiteral(integer: 2)))
    #expect(negate == "-2", "negate = \(negate)")
    let not = f.expr(Unary(op: .not, value: BooleanLiteral(value: true)))
    #expect(not == "not true", "not = \(not)")
    let coerce = f.expr(Coerce(value: left, type: Keyword(fallback: "text")))
    #expect(coerce == "a as text", "coerce = \(coerce)")

    // Parentheses are printed only where the source needs them.
    let sum = Binary(op: .add, left: left, right: right)
    let item = Specifier(kind: .index, object: Keyword(fallback: "item"), container: left, from: NumberLiteral(integer: 3))
    let cases2: [(node: any Expr, want: String)] = [
        (Unary(op: .negate, value: left), "-a"),
        // A minus sign in front of anything else does not compile.
        (Unary(op: .negate, value: item), "-(item 3 of a)"),
        (Unary(op: .negate, value: HandlerCall(name: "f")), "-(f())"),
        (Unary(op: .negate, value: sum), "-(a + b)"),
        (Unary(op: .not, value: left), "not a"),
        (Unary(op: .not, value: Binary(op: .equal, left: left, right: right)), "not (a = b)"),
        // `not` binds less than a comparison.
        (Binary(op: .equal, left: Unary(op: .not, value: left), right: right), "(not a) = b"),
        (Binary(op: .and, left: Unary(op: .not, value: left), right: right), "not a and b"),
        // `as` binds less than `&`.
        (Binary(op: .concatenate, left: left, right: Coerce(value: right, type: Keyword(fallback: "text"))), "a & (b as text)"),
        (Coerce(value: Binary(op: .concatenate, left: left, right: right), type: Keyword(fallback: "text")), "a & b as text"),
        (Binary(op: .equal, left: Coerce(value: left, type: Keyword(fallback: "text")), right: right), "a as text = b"),
        (List(elements: [Coerce(value: left, type: Keyword(fallback: "text"))]), "{a as text}"),
        // A call to a handler of another object is one side of an operation.
        (Binary(op: .add, left: HandlerCall(name: "f", target: left), right: HandlerCall(name: "g")), "(a's f()) + g()"),
    ]
    for test in cases2 {
        let got = f.expr(test.node)
        #expect(got == test.want, "got \(got), want \(test.want)")
    }
}

/**
 A stored constant is one number. A number that fits in four bytes is a
 four-character code; a larger one takes the bytes it needs.
 */
@Test func `keyword codes from packed constants`() {
    #expect(KeywordCode(packed: 0x706e_616d) == .four("pnam"))
    #expect(KeywordCode(packed: 0) == .four(Code4()))
    #expect(KeywordCode(packed: 0x7361_766f_7965_7320) == .eight("savoyes "))
    #expect(KeywordCode(packed: 0x41_4243_4445) == .other([0x41, 0x42, 0x43, 0x44, 0x45]))
    #expect(KeywordCode(packed: 0x0041_4243_4445_4647) == .other([0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47]))
    // Eight bytes whose first four are zero cannot be told from four bytes.
    #expect(KeywordCode(packed: 0x0000_0000_7965_7320) == .four("yes "))
}

@Test func `keyword codes from bytes`() {
    #expect(KeywordCode(bytes: []) == nil)
    #expect(KeywordCode(bytes: Array("pnam".utf8)) == .four("pnam"))
    #expect(KeywordCode(bytes: Array("savoyes ".utf8)) == .eight("savoyes "))
    #expect(KeywordCode(bytes: [1, 2, 3]) == .other([1, 2, 3]))
    let samples: [[UInt8]] = [Array("pnam".utf8), Array("savoyes ".utf8), [1, 2, 3, 4, 5]]
    for bytes in samples {
        #expect(KeywordCode(bytes: bytes)?.bytes == bytes)
    }
}

/** Each kind of code has its own raw form when the terminology has no word for it. */
@Test func `keyword printing by kind of code`() {
    let formatter = SourceFormatter(terms: nil)
    #expect(formatter.expr(Keyword(code: .four("zzzz"))) == "«class zzzz»")
    #expect(formatter.expr(Keyword(code: .eight("testABCD"))) == "«constant testABCD»")
    #expect(formatter.expr(Keyword(code: .other([0x41, 0x42, 0x43, 0x44, 0x45]))) == "«constant 4142434445»")
    #expect(formatter.expr(Keyword(code: .four("zzzz"), fallback: "word")) == "word")
    #expect(formatter.expr(Keyword()) == "«constant »")
}

/**
 A class and an enumerator are two kinds of value, and each has its own
 words. `osacompile` makes «class msng» from `missing value`, not the
 enumerator, and `osadecompile` prints the three raw forms here as they
 are.
 */
@Test func `a class word is not printed for an enumerator`() throws {
    let formatter = try contractFormatter()
    // An enumerator, with its group or with any group.
    #expect(formatter.expr(Keyword(code: .eight("savoyes "))) == "yes")
    #expect(formatter.expr(Keyword(code: .eight("****yes "))) == "yes")
    #expect(formatter.expr(Keyword(code: .eight("conscase"))) == "case")
    // A class or a property.
    #expect(formatter.expr(Keyword(code: .four("PICT"))) == "picture")
    #expect(formatter.expr(Keyword(code: .four("msng"))) == "missing value")
    // The letters of a class in an enumerator, and the other way round.
    #expect(formatter.expr(Keyword(code: .eight("****msng"))) == "«constant ****msng»")
    #expect(formatter.expr(Keyword(code: .four("Kclk"))) == "«class Kclk»")
    #expect(formatter.expr(Keyword(code: .four("yes "))) == "«class yes »")
}

/**
 The dictionary tells the kind of a word, not the place of the word:
 Apple's formatter gives a word its style the same way. `missing value`
 is the class `msng`, and `pi` is a property of the language.
 */
@Test func `the dictionary tells the kind of a word`() throws {
    let formatter = try contractFormatter()
    #expect(pieces(formatter.expr(Keyword(code: .four("msng")))) == ["type:missing value"])
    #expect(pieces(formatter.expr(Keyword(code: .four("null")))) == ["type:null"])
    #expect(pieces(formatter.expr(MissingLiteral())) == ["type:missing value"])
    #expect(pieces(formatter.expr(Keyword(code: .four("ctxt")))) == ["type:text"])
    #expect(pieces(formatter.expr(Keyword(code: .four("****")))) == ["type:anything"])
    #expect(pieces(formatter.expr(Keyword(code: .eight("savoyes ")))) == ["constant:yes"])
    #expect(pieces(formatter.expr(BooleanLiteral(value: true))) == ["constant:true"])
    #expect(pieces(formatter.expr(CurrentApplication())) == ["constant:current application"])
    #expect(pieces(formatter.expr(Me())) == ["keyword:me"])
    #expect(pieces(formatter.expr(It())) == ["keyword:it"])

    // A global of the language is a property.
    let globals: [(Code4, String)] = [("pi  ", "pi"), ("tab ", "tab"), ("quot", "quote"), ("rslt", "result"), ("ascr", "AppleScript"), ("min ", "minutes")]
    for (code, word) in globals {
        let global = Keyword(code: .four(code))
        global.isGlobal = true
        #expect(pieces(formatter.expr(global)) == ["property:\(word)"])
    }

    // A code that is a class and a property is a class in the two places.
    func property(_ code: Code4, of owner: String) -> Specifier {
        Specifier(kind: .property, object: Keyword(code: .four(code)), container: Variable(name: owner))
    }
    let words = { (text: SourceText) in pieces(text).filter { !$0.hasPrefix("plain:") } }
    #expect(words(formatter.expr(property("vers", of: "x"))) == ["type:version", "keyword:of", "variable:x"])
    #expect(words(formatter.expr(property("mnth", of: "d"))) == ["type:month", "keyword:of", "variable:d"])
    #expect(words(formatter.expr(property("pcls", of: "x"))) == ["type:class", "keyword:of", "variable:x"])
    #expect(words(formatter.expr(property("pnam", of: "x"))) == ["property:name", "keyword:of", "variable:x"])
    #expect(words(formatter.expr(property("leng", of: "x"))) == ["property:length", "keyword:of", "variable:x"])
    // `properties of x` is every `prop` of x: the plural name of a class.
    let every = Specifier(kind: .property, object: Keyword(code: .four("prop"), fallback: "properties"), container: Variable(name: "x"))
    #expect(words(formatter.expr(every)) == ["type:properties", "keyword:of", "variable:x"])
    let coercion = Coerce(value: Variable(name: "x"), type: Keyword(code: .four("msng")))
    #expect(words(formatter.expr(coercion)) == ["variable:x", "keyword:as", "type:missing value"])

    // A variable that a word of a dictionary names keeps the kind of the word.
    #expect(pieces(formatter.variable("quote", code: "quot")) == ["property:quote"])
    #expect(pieces(formatter.variable("name", code: "pnam")) == ["property:name"])

    // The label of a parameter is a parameter. `user name` is also a property of Standard Additions, with one code.
    #expect(pieces(formatter.parameterLabel("buttons", "btns")) == ["parameter:buttons"])
    #expect(pieces(formatter.parameterLabel("user name", "RAun")) == ["property:user name"])
    // The label of a handler: a name of the author, or a word of a dictionary with its kind.
    #expect(pieces(formatter.givenLabel(.word("flag"))) == ["variable:flag"])
    #expect(pieces(formatter.givenLabel(.code("ptsz"))) == ["property:size"])
    #expect(pieces(formatter.givenLabel(.code("ctxt"))) == ["type:text"])

    // Without a dictionary, the place tells, and a code that no dictionary names stays raw.
    #expect(SourceFormatter().kind(of: "pnam", in: .word) == .property)
    #expect(SourceFormatter().kind(of: "pnam", in: .type) == .type)
    #expect(pieces(SourceFormatter().expr(Keyword(code: .four("msng")))) == ["raw:«class msng»"])
}

/**
 A name that the author made is a variable, also where it names a
 property of the script or labels a record: it is one where the script
 reads it. Only a word of a dictionary is a property.
 */
@Test func `a name of the author is a variable where it names a property`() throws {
    let formatter = try contractFormatter()
    #expect(pieces(formatter.propertyName(Property(name: "greeting"))) == ["variable:greeting"])
    #expect(pieces(formatter.propertyName(Property(name: "my name"))) == ["variable:|my name|"])
    #expect(pieces(formatter.propertyName(Property(keyword: Keyword(code: .four("pnam"))))) == ["property:name"])

    let record = Record(fields: [
        RecordField(label: StringLiteral(value: "total"), value: NumberLiteral(integer: 1)),
        RecordField(label: Keyword(code: .four("pnam")), value: Variable(name: "total")),
    ])
    #expect(pieces(formatter.expr(record)) == [
        "operator:{", "variable:total", "operator::", "number:1", "operator:,", "plain: ",
        "property:name", "operator::", "variable:total", "operator:}",
    ])

    // The declaration and the two places that read the property have one kind.
    let script = Script(
        properties: [Property(name: "greeting", value: StringLiteral(value: "Hello"))],
        handlers: [Handler(name: "f", body: [
            SetStmt(target: Variable(name: "x"), value: Variable(name: "greeting")),
            Return(value: Specifier(kind: .property, object: Variable(name: "greeting"), container: Me()), explicit: true),
        ])],
    )
    let text = try formatPieces(script, terms: Registry.default())
    #expect(try text == format(script, terms: Registry.default()))
    #expect(pieces(text).filter { $0.hasSuffix(":greeting") } == ["variable:greeting", "variable:greeting", "variable:greeting"])
}

/** `application "X" is running` is stored as a comparison of the property with `true`. */
@Test func `is running`() throws {
    let f = try contractFormatter()
    let running = Specifier(kind: .property, object: Keyword(code: .four("prun"), fallback: "running"), container: Application(name: "Finder"))
    #expect(f.expr(Binary(op: .equal, left: running, right: BooleanLiteral(value: true))) == #"application "Finder" is running"#)
    #expect(f.expr(Binary(op: .notEqual, left: running, right: BooleanLiteral(value: true))) == #"application "Finder" is not running"#)
    // Another value, or another owner, is an ordinary comparison.
    #expect(f.expr(Binary(op: .equal, left: running, right: BooleanLiteral(value: false))) == #"running of application "Finder" = false"#)
    let other = Specifier(kind: .property, object: Keyword(code: .four("prun"), fallback: "running"), container: Variable(name: "x"))
    #expect(f.expr(Binary(op: .equal, left: other, right: BooleanLiteral(value: true))) == "running of x = true")
}

/**
 `text of x` is `every text of x` for the compiler, because `text` is
 its own plural. The short form is printed. Without a container the
 word alone is the class, so `every` stays.
 */
@Test func `a class that is its own plural is printed without every`() throws {
    let formatter = try contractFormatter()
    func every(_ code: Code4, _ container: any Expr?) -> Specifier {
        Specifier(kind: .every, object: Keyword(code: .four(code)), container: container)
    }
    let x = Variable(name: "x")
    #expect(formatter.expr(every("ctxt", x)) == "text of x")
    #expect(formatter.expr(every("STXT", x)) == "styled text of x")
    #expect(formatter.expr(every("ctxt", every("docu", x))) == "text of every document of x")
    // Not its own plural.
    #expect(formatter.expr(every("utxt", x)) == "every Unicode text of x")
    #expect(formatter.expr(every("cobj", x)) == "every item of x")
    // No container to name.
    #expect(formatter.expr(every("ctxt", It())) == "every text")
    #expect(formatter.expr(every("ctxt", nil)) == "every text")
    // A word of the user is not a class.
    #expect(formatter.expr(Specifier(kind: .every, object: Keyword(fallback: "text"), container: x)) == "every text of x")
    // Without terminology there is no word at all.
    #expect(SourceFormatter().expr(every("ctxt", x)) == "every «class ctxt» of x")

    // The property with that code cannot be written with the word: the
    // compiler would read `text of x` as every text of x.
    func property(_ code: Code4, _ container: any Expr?) -> Specifier {
        Specifier(kind: .property, object: Keyword(code: .four(code)), container: container)
    }
    #expect(formatter.expr(property("ctxt", x)) == "«property ctxt» of x")
    #expect(formatter.expr(property("ctxt", It())) == "«property ctxt»")
    #expect(formatter.expr(property("utxt", x)) == "Unicode text of x")
    #expect(formatter.expr(property("pnam", x)) == "name of x")
}

/**
 Before a constant, the compiler reads `text` as the class: it makes no
 code for `text of "abc"`, and it stores a reference. So `every` stays
 there, and the stored reference is printed with the word.

 ```
 every text of "abc"      code: every text of the constant
 text of "abc"            a stored reference
 ```
 */
@Test func `text before a constant keeps every`() throws {
    let formatter = try contractFormatter()
    func every(_ code: Code4, _ container: any Expr?) -> Specifier {
        Specifier(kind: .every, object: Keyword(code: .four(code)), container: container)
    }
    func stored(_ code: Code4, _ container: any Expr?) -> Specifier {
        let node = Specifier(kind: .property, object: Keyword(code: .four(code)), container: container)
        node.isStored = true
        return node
    }
    let abc = StringLiteral(value: "abc")
    // Code that asks for every text of a constant.
    #expect(formatter.expr(every("ctxt", abc)) == "every text of \"abc\"")
    #expect(formatter.expr(every("ctxt", CurrentApplication())) == "every text of current application")
    #expect(formatter.expr(every("ctxt", MissingLiteral())) == "every text of missing value")
    #expect(formatter.expr(every("ctxt", Keyword(code: .four("TEXT")))) == "every text of string")
    // A value that code works out is not a constant.
    #expect(formatter.expr(every("ctxt", Variable(name: "x"))) == "text of x")
    #expect(formatter.expr(every("ctxt", Me())) == "text of me")
    #expect(formatter.expr(every("ctxt", List(elements: [abc]))) == "text of {\"abc\"}")
    // Only `text`: the compiler reads `styled text` as every one of them there too.
    #expect(formatter.expr(every("STXT", abc)) == "styled text of \"abc\"")
    // The reference that the file stores is written with the word.
    #expect(formatter.expr(stored("ctxt", abc)) == "text of \"abc\"")
    #expect(formatter.expr(stored("ctxt", stored("pcls", abc))) == "text of class of \"abc\"")
    #expect(formatter.expr(every("ctxt", stored("ctxt", abc))) == "every text of text of \"abc\"")
    // `character id 65` is code with `me`, but the compiler knows its value there.
    let letter = Specifier(kind: .key, object: Keyword(code: .four("cha ")), container: Me(), from: NumberLiteral(integer: 65), keyName: "id")
    #expect(formatter.expr(every("ctxt", letter)) == "every text of character id 65")
    letter.container = It()
    #expect(formatter.expr(every("ctxt", letter)) == "text of character id 65 of it")
    // The property in code keeps its raw form, and a stored reference to anything else too.
    #expect(formatter.expr(Specifier(kind: .property, object: Keyword(code: .four("ctxt")), container: abc)) == "«property ctxt» of \"abc\"")
    #expect(formatter.expr(stored("ctxt", Variable(name: "x"))) == "«property ctxt» of x")
    // `styled text` is the plural in every place: the stored reference needs the raw form of the class.
    #expect(formatter.expr(stored("STXT", abc)) == "«class STXT» of \"abc\"")
}

/**
 The rule of `text` before a constant is a rule of the code `ctxt`, so
 it holds for the word of an application: `rich text` in Mail. A class
 that is named like its plural, with another code, is a property
 before `of`: `every` stays for it.

 Measured with `osacompile`: for Mail, and for a dictionary made for
 the test, with a class `sheep` whose plural is `sheep`.
 */
@Test func `the word of an application for text before a constant keeps every`() throws {
    var registry = try Registry.default()
    registry.add(ScriptingDictionary(name: "Farm", terms: ["shep": "sheep", "ctxt": "ink"], plurals: ["shep": "sheep", "ctxt": "inks"]))
    func every(_ code: Code4, _ container: any Expr?) -> Specifier {
        Specifier(kind: .every, object: Keyword(code: .four(code)), container: container)
    }
    func property(_ code: Code4, _ container: any Expr?, stored: Bool = false) -> Specifier {
        let node = Specifier(kind: .property, object: Keyword(code: .four(code)), container: container)
        node.isStored = stored
        return node
    }
    let (abc, x) = (StringLiteral(value: "abc"), Variable(name: "x"))

    let mail = SourceFormatter(terms: registry.scoped(to: "Mail"))
    #expect(mail.expr(every("ctxt", x)) == "rich text of x")
    #expect(mail.expr(every("ctxt", abc)) == "every rich text of \"abc\"")
    #expect(mail.expr(property("ctxt", abc, stored: true)) == "rich text of \"abc\"")
    #expect(mail.expr(property("ctxt", x)) == "«property ctxt» of x")

    let farm = SourceFormatter(terms: registry.scoped(to: "Farm"))
    // `sheep of x` is the property, so every sheep is written with `every`.
    #expect(farm.expr(every("shep", x)) == "every sheep of x")
    #expect(farm.expr(every("shep", abc)) == "every sheep of \"abc\"")
    #expect(farm.expr(property("shep", x)) == "«property shep» of x")
    #expect(farm.expr(property("shep", abc, stored: true)) == "«class shep» of \"abc\"")
    // A class with the code of `text` and another plural: `ink of x` is every ink.
    #expect(farm.expr(every("ctxt", x)) == "every ink of x")
    #expect(farm.expr(every("ctxt", abc)) == "every ink of \"abc\"")
    #expect(farm.expr(property("ctxt", x)) == "«property ctxt» of x")
    #expect(farm.expr(property("ctxt", abc, stored: true)) == "«class ctxt» of \"abc\"")
}

/**
 A word of the language that the compiler does not read as a class
 name in a form of a reference is written with the code of the class
 there. `osacompile` refuses the word in these forms:

 ```
 text id 5 of x              Expected end of line but found number.
 some text of x              Expected class name but found “text”.
 some styled text of x       Expected class name but found plural class name.
 reference 2 of x            Expected “to”, etc. but found number.
 every key of x              Expected class name but found property.
 ```
 */
@Test func `a word that is not a class name in a form keeps its code there`() throws {
    let formatter = try contractFormatter()
    let x = Variable(name: "x")
    func reference(_ kind: SpecifierKind, _ code: Code4, from: any Expr? = nil, to: any Expr? = nil, key: String = "") -> Specifier {
        Specifier(kind: kind, object: Keyword(code: .four(code)), container: x, from: from, to: to, keyName: key)
    }
    func forms(_ code: Code4, in formatter: SourceFormatter) -> [String] {
        let (one, three, y) = (NumberLiteral(integer: 1), NumberLiteral(integer: 3), Variable(name: "y"))
        return [
            reference(.index, code, from: one), reference(.index, code, from: StringLiteral(value: "a")),
            reference(.range, code, from: one, to: three), reference(.every, code), reference(.middle, code),
            reference(.key, code, from: NumberLiteral(integer: 5), key: "id"), reference(.key, code, from: y, key: "named"),
            reference(.some, code), reference(.before, code), reference(.after, code),
        ].map { formatter.expr($0).text }
    }
    #expect(forms("ctxt", in: formatter) == [
        "text 1 of x", "text \"a\" of x", "text 1 thru 3 of x", "text of x", "middle text of x",
        "«class ctxt» id 5 of x", "«class ctxt» named y of x", "some «class ctxt» of x", "«class ctxt» before x", "«class ctxt» after x",
    ])
    #expect(forms("STXT", in: formatter) == [
        "styled text 1 of x", "styled text \"a\" of x", "styled text 1 thru 3 of x", "styled text of x", "middle styled text of x",
        "«class STXT» id 5 of x", "«class STXT» named y of x", "some «class STXT» of x", "«class STXT» before x", "«class STXT» after x",
    ])
    #expect(forms("obj ", in: formatter) == [
        "«class obj » 1 of x", "«class obj » \"a\" of x", "references 1 thru 3 of x", "every reference of x", "middle reference of x",
        "«class obj » id 5 of x", "«class obj » named y of x", "some «class obj » of x", "«class obj » before x", "«class obj » after x",
    ])
    // A class name in every form, with a plural name for the range.
    #expect(forms("TEXT", in: formatter) == [
        "string 1 of x", "string \"a\" of x", "strings 1 thru 3 of x", "every string of x", "middle string of x",
        "string id 5 of x", "string named y of x", "some string of x", "string before x", "string after x",
    ])
    // The word of Mail for the code of `text` is a class name.
    let mail = try SourceFormatter(terms: Registry.default().scoped(to: "Mail"))
    #expect(forms("ctxt", in: mail) == [
        "rich text 1 of x", "rich text \"a\" of x", "rich text 1 thru 3 of x", "rich text of x", "middle rich text of x",
        "rich text id 5 of x", "rich text named y of x", "some rich text of x", "rich text before x", "rich text after x",
    ])
    // `key` is a property and no class, in every place.
    #expect(forms("kMsg", in: formatter).allSatisfy { $0.contains("«class kMsg»") })
    #expect(formatter.expr(Coerce(value: x, type: Keyword(code: .four("kknd")))) == "x as «class kknd»")
    #expect(formatter.expr(Keyword(code: .four("kMsg"))) == "«class kMsg»")
}

/**
 A range is written with the plural name of the class. A class with
 no plural name is written with its name. `osacompile` refuses
 `POSIX files 1 thru 3 of x`, and it reads `classes 1 thru 3 of x`
 as a range of `class`, not of `type class`.
 */
@Test func `a range of a class with no plural name has the name of the class`() throws {
    let formatter = try contractFormatter()
    func range(_ code: Code4) -> Specifier {
        let (one, three) = (NumberLiteral(integer: 1), NumberLiteral(integer: 3))
        return Specifier(kind: .range, object: Keyword(code: .four(code)), container: Variable(name: "x"), from: one, to: three)
    }
    #expect(formatter.expr(range("psxf")) == "POSIX file 1 thru 3 of x")
    #expect(formatter.expr(range("url ")) == "URL 1 thru 3 of x")
    #expect(formatter.expr(range("type")) == "type class 1 thru 3 of x")
    #expect(formatter.expr(range("pcls")) == "classes 1 thru 3 of x")
    #expect(formatter.expr(range("html")) == "web pages 1 thru 3 of x")
}

/**
 `character id 65` makes text from a code point. The compiler gives
 the form the container `me` when the key is a number of the source,
 and `it` with any other key, as for every reference. The source has
 neither. Measured with `osacompile`, with `of me` and `of it`, for
 `character`, `string`, `Unicode text` and `«class ctxt»`:

 ```
 character id 65            the same file as `character id 65 of me`
 character id 65.0          the same file as `character id 65.0 of me`
 character id n             the same file as `character id n of it`
 character id {72, 105}     the same file as `character id {72, 105} of it`
 character id -5            the same file as `character id -5 of it`
 character id 55296         the same file as `character id 55296 of it`
 ```

 The number must be a code point. A real number is rounded to the
 nearest whole number, and to the even one from the middle: with
 `-0.5` and `57343.5` the form has `me`, with `-0.6`, `55295.5` and
 `1114111.5` it has `it`.
 */
@Test func `text from a code point has the container that the compiler gives it`() throws {
    let formatter = try contractFormatter()
    func made(_ code: Code4, _ key: any Expr, of container: any Expr?) -> SourceText {
        formatter.expr(Specifier(kind: .key, object: Keyword(code: .four(code)), container: container, from: key, keyName: "id"))
    }
    let (number, real, n) = (NumberLiteral(integer: 65), NumberLiteral(real: 65, isReal: true), Variable(name: "n"))
    let list = List(elements: [NumberLiteral(integer: 72), NumberLiteral(integer: 105)])
    for (code, word) in [("cha ", "character"), ("TEXT", "string"), ("utxt", "Unicode text"), ("ctxt", "«class ctxt»")] as [(Code4, String)] {
        // A number: `me` is what the source leaves out.
        #expect(made(code, number, of: Me()).text == word + " id 65")
        #expect(made(code, number, of: It()).text == word + " id 65 of it")
        #expect(made(code, real, of: Me()).text == word + " id 65.0")
        // Any other key: `it` is what the source leaves out.
        #expect(made(code, n, of: It()).text == word + " id n")
        #expect(made(code, n, of: Me()).text == word + " id n of me")
        #expect(made(code, list, of: It()).text == word + " id {72, 105}")
        #expect(made(code, list, of: Me()).text == word + " id {72, 105} of me")
    }
    // A number that is no code point: `it` is what the source leaves out.
    func realNumber(_ value: Double) -> NumberLiteral {
        NumberLiteral(real: value, isReal: true)
    }
    let minus = Unary(op: .negate, value: NumberLiteral(integer: 5))
    for key in [minus, NumberLiteral(integer: -5), NumberLiteral(integer: 55296), NumberLiteral(integer: 1_114_112), realNumber(-0.6), realNumber(55295.5), realNumber(1_114_111.5)] as [any Expr] {
        let text = formatter.expr(key).text
        #expect(made("cha ", key, of: It()).text == "character id " + text)
        #expect(made("cha ", key, of: Me()).text == "character id " + text + " of me")
    }
    for key in [NumberLiteral(integer: 0), NumberLiteral(integer: 1_114_111), realNumber(-0.5), realNumber(57343.5), realNumber(65.5)] {
        let text = formatter.expr(key).text
        #expect(made("cha ", key, of: Me()).text == "character id " + text)
        #expect(made("cha ", key, of: It()).text == "character id " + text + " of it")
    }
    // Another class has `it` with a number too.
    #expect(made("cobj", number, of: It()) == "item id 65")
    #expect(made("cobj", number, of: Me()) == "item id 65 of me")
    // The compiler knows the value only for a number: `every` stays before it.
    func everyText(of container: any Expr) -> SourceText {
        formatter.expr(Specifier(kind: .every, object: Keyword(code: .four("ctxt")), container: container))
    }
    func letter(_ code: Code4, _ key: any Expr) -> Specifier {
        Specifier(kind: .key, object: Keyword(code: .four(code)), container: Me(), from: key, keyName: "id")
    }
    #expect(everyText(of: letter("TEXT", number)) == "every text of string id 65")
    #expect(everyText(of: letter("ctxt", number)) == "every text of «class ctxt» id 65")
    #expect(everyText(of: letter("cha ", n)) == "text of character id n of me")
}

/**
 What selects one object is one term. A reference there has
 parentheses: `of` would take it apart. `osacompile` makes another
 script from `item item i of order of names`.
 */
@Test func `a selector that is not one term has parentheses`() throws {
    let formatter = try contractFormatter()
    let (x, i, order) = (Variable(name: "x"), Variable(name: "i"), Variable(name: "order"))
    func item(_ selector: any Expr, of container: any Expr = Variable(name: "x")) -> Specifier {
        Specifier(kind: .index, object: Keyword(code: .four("cobj")), container: container, from: selector)
    }
    #expect(formatter.expr(item(NumberLiteral(integer: 3))) == "item 3 of x")
    #expect(formatter.expr(item(NumberLiteral(integer: -1))) == "item -1 of x")
    #expect(formatter.expr(item(Unary(op: .negate, value: i))) == "item -i of x")
    #expect(formatter.expr(item(i)) == "item i of x")
    #expect(formatter.expr(item(StringLiteral(value: "a"))) == #"item "a" of x"#)
    #expect(formatter.expr(item(item(i, of: order))) == "item (item i of order) of x")
    #expect(formatter.expr(item(Binary(op: .add, left: i, right: NumberLiteral(integer: 1)))) == "item (i + 1) of x")
    #expect(formatter.expr(item(HandlerCall(name: "pick", target: Me(), arguments: [x]))) == "item (my pick(x)) of x")
    let length = Specifier(kind: .property, object: Keyword(code: .four("leng")), container: x)
    #expect(formatter.expr(item(length)) == "item (length of x) of x")
    // A property of the target, written as its word alone, is one term.
    let own = Specifier(kind: .property, object: Keyword(code: .four("leng")), container: It())
    #expect(formatter.expr(item(own)) == "item length of x")
    // The same for a key.
    let key = Specifier(kind: .key, object: Keyword(code: .four("cwin")), container: x, from: Specifier(kind: .property, object: Keyword(code: .four("ID  ")), container: i), keyName: "id")
    #expect(formatter.expr(key) == "window id (id of i) of x")
}

/**
 The opposite of a negative number is written with parentheses: two
 minus signs start a comment.
 */
@Test func `two minus signs are never printed`() {
    let formatter = SourceFormatter()
    #expect(formatter.expr(Unary(op: .negate, value: NumberLiteral(integer: -5))) == "-(-5)")
    #expect(formatter.expr(Unary(op: .negate, value: NumberLiteral(real: -0.5, isReal: true))) == "-(-0.5)")
    #expect(formatter.expr(Unary(op: .negate, value: NumberLiteral(integer: 5))) == "-5")
    #expect(formatter.expr(Unary(op: .negate, value: Unary(op: .negate, value: Variable(name: "x")))) == "-(-x)")
}

/** One pair of parentheses around all the rest, not one at each end. */
@Test func `a text in parentheses`() {
    for text in ["(a)", "(a + (b))", #"(a & ")")"#, "(|a)b|)", #"("\"(" & x)"#] {
        #expect(text.isParenthesized, "\(text)")
    }
    for text in ["a", "(a) + (b)", "(a)'s b()", "((a)'s b)'s c()", #"(a) & ")""#, "(a", "", "()x"] {
        #expect(!text.isParenthesized, "\(text)")
    }
    // An argument that only starts and ends with a parenthesis gets its own.
    let formatter = SourceFormatter()
    let inner = HandlerCall(name: "f", target: Binary(op: .add, left: Variable(name: "a"), right: Variable(name: "b")), arguments: [])
    #expect(formatter.term(inner) == "((a + b)'s f())")
}
