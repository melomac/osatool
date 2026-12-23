import Extensions
import Terminology

// MARK: Literals

package final class StringLiteral: Expr {
    package var hasArticle = false
    package var value: String

    package init(value: String = "") {
        self.value = value
    }
}

/** An integer, or a real when `isReal` is true. */
package final class NumberLiteral: Expr {
    package var hasArticle = false
    package var integer: Int64
    package var real: Double
    package var isReal: Bool

    package init(integer: Int64 = 0, real: Double = 0, isReal: Bool = false) {
        self.integer = integer
        self.real = real
        self.isReal = isReal
    }
}

package final class BooleanLiteral: Expr {
    package var hasArticle = false
    package var value: Bool

    package init(value: Bool = false) {
        self.value = value
    }
}

package final class MissingLiteral: Expr {
    package var hasArticle = false
    package init() {}
}

package final class DateLiteral: Expr {
    package var hasArticle = false
    package var value: String

    package init(value: String = "") {
        self.value = value
    }
}

/** Typed raw bytes, printed as `«data TYPEhex…»`. */
package final class RawDataLiteral: Expr {
    package var type: Code4
    package var data: [UInt8]

    package init(type: Code4 = Code4(), data: [UInt8] = []) {
        self.type = type
        self.data = data
    }
}

/**
 A runtime class and its bytes, when their meaning in source code is not
 known. It is printed as an explicit "unsupported" form on purpose.
 */
package final class OpaqueLiteral: Expr {
    package var runtimeType: UInt8
    package var data: [UInt8]

    package init(runtimeType: UInt8 = 0, data: [UInt8] = []) {
        self.runtimeType = runtimeType
        self.data = data
    }
}

/**
 The code of a keyword, as the script stores it:

 ```
 four    a class, a property or another term           'pnam'
 eight   an enumeration and its member, or an event    'savo' 'yes '
 other   another number of bytes: a damaged code
 ```
 */
package enum KeywordCode: Hashable, Sendable {
    case four(Code4)
    case eight(EventCode)
    case other([UInt8])

    /** Creates the code for some bytes. There is no code for no bytes. */
    package init?(bytes: [UInt8]) {
        switch bytes.count {
        case 0:
            return nil
        case 4:
            self = .four(Code4(bytes: bytes))
        case 8:
            self = .eight(EventCode(bytes: bytes))
        default:
            self = .other(bytes)
        }
    }

    /**
     Creates the code held by a stored constant: one number, with the
     first character in the highest byte, and the count of its bytes.

     ```
     0x706e_616d             4 bytes  →  four    'pnam'
     0x7361_766f_7965_7320   8 bytes  →  eight   'savo' 'yes '
     0x0000_0000_7965_7320   8 bytes  →  eight   00 00 00 00 'yes '
     0x41_4243_4445          5 bytes  →  other   41 42 43 44 45
     ```

     The count comes from the file. The number alone does not tell
     eight bytes that start with a zero byte from a shorter code. A
     count above eight gives the eight bytes that the number holds.
     */
    package init(packed value: UInt64, count: Int) {
        let width = min(max(count, 0), 8)
        let bytes = (0 ..< width).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64(width - 1 - $0))) }
        self = KeywordCode(bytes: bytes) ?? .four(Code4())
    }

    /** The bytes of the code. */
    package var bytes: [UInt8] {
        switch self {
        case let .four(code): code.bytes
        case let .eight(code): code.bytes
        case let .other(bytes): bytes
        }
    }
}

/**
 A term given by its code.

 When `fallback` is not empty it is printed as is. If not, the formatter
 looks the code up in the terminology. A keyword can also have a
 `fallback` and no code, for a fixed text such as `current application`.
 */
package final class Keyword: Expr {
    package var hasArticle = false
    package var code: KeywordCode?
    package var fallback: String
    /**
     True for a constant in the place of a name: in a parameter
     pattern, or in an `on error` line. Its word is printed only when
     that word names no variable there (see `SourceFormatter.keyword`).
     */
    package var isInPattern: Bool
    /**
     True for a word that the code reads or sets as a global: `quote`,
     `pi`. It is not the constant with the same code, which is the
     class `«class quot»` (see `SourceFormatter.keyword`).
     */
    package var isGlobal = false
    /**
     True when the compiler read the value of a global by itself
     (`GetData` just after `PushGlobal`). Only the global `return`
     needs it: its word is never read that way, and its raw form is
     (see `SourceFormatter.keepsCode`).
     */
    package var isRead = false
    /**
     True for a global in the place of a part of an object, an end of
     a range or a side of the test of a filter, when the code has no
     `Pop` before it: `text 1 thru tab of x` (see
     `State.pushGlobal`). Only the global `return` needs it: its word
     has the `Pop`, and its raw form has none.
     */
    package var isPart = false
    /**
     The event of a command, for a literal that is an event identifier.
     Such a literal names a property in one place: the target of `copy`
     or of `set` (see `CommandWord`). In any other place it is a value
     that no source has, and `fallback` says so.
     */
    package var event: EventCode?
    /**
     True for a class that is a value of a command, where its word
     would make the compiler send the command to the application of a
     `use` line, and the code does not (see `State.keepCodes`).
     */
    package var keepsCode = false

    package init(code: KeywordCode? = nil, fallback: String = "", isInPattern: Bool = false) {
        self.code = code
        self.fallback = fallback
        self.isInPattern = isInPattern
    }
}

/**
 A variable. Its name is a word of the script author, or a word that
 names a property, which the compiler stores as a code:

 ```
 on join(parts, quote)       the name "parts", and the code 'quot'
 repeat with name in x       the code 'pnam'
 ```

 With a code, `name` is only a key that no other variable has: the
 printer writes the word of the code, or its raw form (see
 `SourceFormatter.variable`).
 */
package final class Variable: Expr {
    package var hasArticle = false
    package var name: String
    /** The code that names the variable, when the compiler stored one. */
    package var code: Code4?
    /** True when the compiler read the value of a variable named by a code (`GetData`). */
    package var isRead = false

    package init(name: String = "") {
        self.name = name
    }

    /** Creates a variable whose name is stored as a code. */
    package init(code: Code4) {
        self.name = Self.key(for: code)
        self.code = code
    }

    /**
     The `name` of a variable whose name is stored as `code`: the code
     as it is written, and as a number. The names of a script are
     compared whatever the case of their letters, and the number keeps
     two codes apart there too: `FTPc` is not `ftpc`.

     The key is only printed when a file changed by hand gives one code
     to two variables: see `Decompiler.distinctNames`.
     */
    package static func key(for code: Code4) -> String {
        "«property " + code.bytes.rawCode + " " + code.bytes.hex + "»"
    }
}

/**
 An application that the source names with a text: `application
 "Finder"`. With a machine, it is an application on another computer:

 ```
 application "Finder" of machine "eppc://example.com"
 ```

 The compiler stores this last form as one value when the two texts
 are in the source: the address of the machine, a `/`, and the name.
 */
package final class Application: Expr {
    package var hasArticle = false
    package var name: String
    /** The address of the computer that has the application, or `nil` for one of this computer. */
    package var machine: String?

    package init(name: String = "", machine: String? = nil) {
        self.name = name
        self.machine = machine
    }
}

package extension Expr {
    /**
     The application this expression names with a text of the script,
     or `nil`:

     ```
     application "Finder"
     application "/System/Library/CoreServices/Finder.app"
     application id "com.apple.finder"
     ```

     The compiler stores the first form as one value, and the two
     others as `application "…" of me`. The source has no `of me`
     there. With a variable, as in `application x`, the compiler does
     not know the application, and the result is `nil`.
     */
    var applicationName: ApplicationName? {
        if let application = self as? Application {
            return .name(application.name)
        }
        guard
            let node = self as? Specifier,
            node.container is Me,
            let keyword = node.object as? Keyword,
            keyword.code == .four("capp"),
            let text = (node.from as? StringLiteral)?.value
        else {
            return nil
        }
        switch (node.kind, node.keyName) {
        case (.index, _), (.key, "named"):
            return .name(text)
        case (.key, "id"), (.key, ""):
            return .identifier(text)
        default:
            return nil
        }
    }
}

package extension Expr {
    /**
     The name of the script library that the expression names with a
     text of the source, or `nil` for another expression:

     ```
     script "Tools"
     ```

     The compiler stores it as `script "Tools" of me`, and the value of
     a `use` line with a name as one value.
     */
    var libraryName: String? {
        if let library = self as? ScriptLibrary {
            return library.name
        }
        guard
            let node = self as? Specifier,
            node.kind == .index,
            node.container is Me,
            let keyword = node.object as? Keyword,
            keyword.code == .four("scpt")
        else {
            return nil
        }
        return (node.from as? StringLiteral)?.value
    }
}

package final class ScriptLibrary: Expr {
    package var name: String

    package init(name: String = "") {
        self.name = name
    }
}

package final class Me: Expr {
    package var hasArticle = false
    /** True when the source wrote `my x` for `x of me`: see `ContainerForm`. */
    package var isPossessive = false

    package init() {}
}

package final class It: Expr {
    package var hasArticle = false
    /**
     True for the object that the test of a filter is about: inside
     `whose`, the word `it` names this object and not the target of
     the `tell` block (see `SourceFormatter.test`).
     */
    package var isTested: Bool
    /** True when the source wrote `its x` for `x of it`: see `ContainerForm`. */
    package var isPossessive = false

    package init(isTested: Bool = false) {
        self.isTested = isTested
    }
}

/**
 `current application`: the application that runs the script. The
 compiler stores it as the constant 'misc' 'cura'.
 */
package final class CurrentApplication: Expr {
    package var hasArticle = false
    package init() {}
}

/**
 A list. The language has two kinds, and the file tells them apart:

 ```
 {a, b}     a vector: `MakeVector` in the code, a block of class 4 as a stored value
 [a, b]     a linked list: `MakeList` in the code, a chain of cells as a stored value
 ```
 */
package final class List: Expr {
    package var hasArticle = false
    package var elements: [any Expr?]
    /** True for the linked list, which the source writes with square brackets. */
    package var isLinked: Bool

    package init(elements: [any Expr?] = [], isLinked: Bool = false) {
        self.elements = elements
        self.isLinked = isLinked
    }
}

package struct RecordField {
    package var label: any Expr?
    package var value: any Expr?

    package init(label: any Expr? = nil, value: any Expr? = nil) {
        self.label = label
        self.value = value
    }
}

package final class Record: Expr {
    package var hasArticle = false
    package var fields: [RecordField]

    package init(fields: [RecordField] = []) {
        self.fields = fields
    }
}

// MARK: - Operators

package enum UnaryKind: String, Sendable {
    case not
    case negate = "-"
}

package final class Unary: Expr {
    package var hasArticle = false
    package var op: UnaryKind
    package var value: any Expr?
    /**
     True for a `not` that the source wrote inside the operator that
     it negates: `a does not contain b`, `a is not in b`. The code is
     the one of `not (a contains b)` (see `SourceFormatter.negated`).
     */
    package var isJoined = false

    package init(op: UnaryKind, value: any Expr? = nil) {
        self.op = op
        self.value = value
    }
}

/** A binary operator. The raw value is the text printed in the source. */
package enum BinaryKind: String, Sendable {
    case equal = "="
    case notEqual = "≠"
    case greater = ">"
    case greaterEqual = "≥"
    case less = "<"
    case lessEqual = "≤"
    case startsWith = "starts with"
    case endsWith = "ends with"
    case contains
    case and
    case or
    case add = "+"
    case subtract = "-"
    case multiply = "*"
    case divide = "/"
    case quotient = "div"
    case remainder = "mod"
    case power = "^"
    case concatenate = "&"
    case of
}

/**
 How the source wrote a comparison. The code is the same for each
 form, and the stored source of an editable script says which one the
 author wrote. The raw value is the type of its record:

 ```
                words (1)                      short (3)    other (256)                        order (257)
 =              is equal to                    is
 ≠              is not equal to                             is not
 <              is less than                                is not greater than or equal to    comes before
 >              is greater than                             is not less than or equal to       comes after
 ≤              is less than or equal to                    is not greater than                does not come after
 ≥              is greater than or equal to                 is not less than                   does not come before
 starts with                                                begins with
 contains       is in, with its two sides
                the other way round
 ```

 The source has more forms than these: `a equals b`, `a isn't b`,
 `a is contained by b`. The compiler keeps one type for each row, and
 Apple's tools print the words above.
 */
package enum ComparisonWording: UInt16, Sendable {
    case words = 1
    case short = 3
    case other = 256
    case order = 257
}

package final class Binary: Expr {
    package var hasArticle = false
    package var op: BinaryKind
    package var left: any Expr?
    package var right: any Expr?
    /** How the source wrote the comparison, when the stored source says it: see `ComparisonWording`. */
    package var wording: ComparisonWording?

    package init(op: BinaryKind, left: any Expr? = nil, right: any Expr? = nil) {
        self.op = op
        self.left = left
        self.right = right
    }
}

/**
 A parameter with a default value, in the first line of a handler:
 `name : "?"` in `on greet given firstName:name : "?"`. The handler can
 be called without it, and the parameter then has that value.
 */
package final class DefaultedPattern: Expr {
    package var pattern: any Expr?
    package var value: any Expr?

    package init(pattern: any Expr? = nil, value: any Expr? = nil) {
        self.pattern = pattern
        self.value = value
    }
}

/** `value as type`. */
package final class Coerce: Expr {
    package var hasArticle = false
    package var value: any Expr?
    package var type: any Expr?

    package init(value: any Expr? = nil, type: any Expr? = nil) {
        self.value = value
        self.type = type
    }
}

/**
 `get value`: the object a reference points at, read at once.

 ```
 countThem(every item of desktop)        the handler receives a reference
 countThem(get every item of desktop)    the handler receives a list
 ```

 `get` leaves a trace only for a reference, and only where the compiler
 does not read the value by itself (see `State.read`).
 */
package final class GetExpr: Expr {
    package var value: any Expr?

    package init(value: any Expr? = nil) {
        self.value = value
    }
}

/** `a reference to value`. */
package final class Reference: Expr {
    package var hasArticle = false
    package var value: any Expr?

    package init(value: any Expr? = nil) {
        self.value = value
    }
}

/**
 A copy of a value, as `copy value to x` makes one before it stores it.

 The decompiler finds it on the stack between the instruction that
 copies and the one that stores, and makes the statement `Copy` from
 it. The language has no expression for it: in a tree read from good
 bytecode there is none left.
 */
package final class CopyExpr: Expr {
    package var value: any Expr?

    package init(value: any Expr? = nil) {
        self.value = value
    }
}

// MARK: - Calls

/** One argument of a command call. */
package protocol Argument {}

/** The direct (unnamed) argument: `open theFile`. */
package struct DirectArgument: Argument {
    package var value: any Expr?

    package init(value: any Expr? = nil) {
        self.value = value
    }
}

/** A labeled argument: `with prompt "…"`. */
package struct NamedArgument: Argument {
    package var code: Code4
    package var name: String
    package var value: any Expr?

    package init(code: Code4 = Code4(), name: String = "", value: any Expr? = nil) {
        self.code = code
        self.name = name
        self.value = value
    }
}

/** A boolean argument written as `with name` or `without name`. */
package struct FlagArgument: Argument {
    package var code: Code4
    package var name: String
    package var enabled: Bool

    package init(code: Code4 = Code4(), name: String = "", enabled: Bool = false) {
        self.code = code
        self.name = name
        self.enabled = enabled
    }
}

/** A call to a command defined by terminology (an Apple event). */
package final class CommandCall: Expr {
    package var hasArticle = false
    package var code: EventCode
    package var name: String
    package var target: any Expr?
    package var arguments: [any Argument]
    /**
     True where the word of the command would make the compiler send
     it to what a `use` line names, and the code does not: the command
     is printed with its code, and so are its labels (see
     `State.keepCodes`).
     */
    package var keepsCode = false
    /**
     True when `target` is the target of a `tell` block that the
     compiler added around the command, in a place where no statement
     can stand. No source has that form, and the printer writes one
     that does not compile (see `SourceFormatter.toldCommand`).
     */
    package var isTold = false
    /**
     True when the compiler reads one term after the word of the
     command, and not a whole expression: the dictionary marks the
     command as a tight-binding function (see `tightBindingCommands`).
     An operation is then the direct parameter only in parentheses:

     ```
     ASCII character (a + 1)     the character of the sum
     ASCII character a + 1       (ASCII character a) + 1
     ```

     The code of the command has no such rule: `«event sysontoc» a + 1`
     is the character of the sum.
     */
    package var bindsTightly = false

    package init(code: EventCode = EventCode(), name: String = "", target: any Expr? = nil, arguments: [any Argument] = []) {
        self.code = code
        self.name = name
        self.target = target
        self.arguments = arguments
    }
}

/**
 The word of a command where the source uses it as the name of a
 property. That is the target of `copy` or of `set`, and nothing else:
 anywhere else the compiler reads the word as a call.

 ```
 copy x to duplicate           the word alone
 copy x to duplicate of y      the property of a `Specifier`
 set (count of y) to x
 ```

 The code holds the event identifier of the command, which
 `MakeObjectAlias` takes as the property (see
 `State.propertySpecifier`). `name` is the word where the script is,
 or nothing when no dictionary there has the command.

 An event identifier in another place is not this node: it is a
 `Keyword` that is printed as a value that the tool cannot write.
 */
package final class CommandWord: Expr {
    package var code: EventCode
    package var name: String

    package init(code: EventCode = EventCode(), name: String = "") {
        self.code = code
        self.name = name
    }
}

/** One labeled argument of a `LabeledCall`. */
package struct LabeledArgument {
    package var label: Label
    package var value: any Expr?

    package init(label: Label, value: any Expr? = nil) {
        self.label = label
        self.value = value
    }
}

/**
 A call to a user handler that has labeled parameters:

 ```
 findNumbers of numberList above 1 given rounding:true
             └─ direct ──┘ └─ arguments ─────────────┘
 ```

 A handler of another object is called with a `tell` block around the
 call, so there is no target here.
 */
package final class LabeledCall: Expr {
    package var hasArticle = false
    package var name: String
    package var direct: any Expr?
    package var arguments: [LabeledArgument]

    package init(name: String = "", direct: any Expr? = nil, arguments: [LabeledArgument] = []) {
        self.name = name
        self.direct = direct
        self.arguments = arguments
    }
}

/** A call to a user handler: `name(a, b)`. */
package final class HandlerCall: Expr {
    package var hasArticle = false
    package var name: String
    package var target: any Expr?
    package var arguments: [any Expr?]

    package init(name: String = "", target: any Expr? = nil, arguments: [any Expr?] = []) {
        self.name = name
        self.target = target
        self.arguments = arguments
    }
}

// MARK: - Object specifiers

package enum SpecifierKind: String, Sendable {
    case property
    case every
    case some
    case index
    case key
    case range
    case beginning
    case end
    case middle
    /** `object before container`, also written `in front of`. */
    case before
    /** `object after container`, also written `behind`. */
    case after
}

/**
 How the source wrote an object that is given by its place. The code
 is the same for each form, and the stored source of an editable
 script says which one the author wrote:

 ```
 item 1 of x          the form that the tool prints from the code alone
 first item of x      word       first … tenth for 1 … 10, last for -1
 1st item of x        number     any whole number: 2nd, 3rd, 11th, 21st
 front item of x      front      for 1
 back item of x       back       for -1
 ```

 A form is printed only where the code has what it needs: a class
 that is a word, and a place that the form can say (see
 `SourceFormatter.ordinal`).
 */
package enum IndexSpelling: Sendable {
    case word
    case number
    case front
    case back
}

/**
 How the source named the container of a part of an object. The code
 is the same for each form, and the stored source of an editable
 script says which one the author wrote:

 ```
 name of x        the form that the tool prints from the code alone
 name in x        inside
 x's name         possessive
 my name          the same for `me`: it is noted on the node of `me` (`Me.isPossessive`)
 its name         and for `it` (`It.isPossessive`)
 ```
 */
package enum ContainerForm: Sendable {
    case inside
    case possessive
}

/**
 An object specifier: `object … of container`.

 Which fields are used depends on `kind`:

 ```
 property    object of container
 every       every object of container
 index       object from of container            (item 3 of x)
 key         object keyName from of container    (window id 7 of x)
 range       object from thru to of container    (items 1 thru 3 of x)
 beginning   beginning of container
 before      object before container             (window before window 2)
 ```
 */
package final class Specifier: Expr {
    package var hasArticle = false
    package var kind: SpecifierKind
    package var object: any Expr?
    package var container: any Expr?
    package var from: any Expr?
    package var to: any Expr?
    package var keyName: String
    /**
     True for a reference that the file stores as a value: the compiler
     made it from the source, and no code builds it. `class of "abc"`
     is one, and so is the value of `property r : a reference to q`.
     */
    package var isStored = false
    /** How the source wrote an object given by its place, when the stored source says it: see `IndexSpelling`. */
    package var indexSpelling: IndexSpelling?
    /**
     How the source wrote every object of a class, when the stored
     source says it: true for the plural name, `items of x`, and false
     for `every item of x`. The code is the same.
     */
    package var isPlural: Bool?
    /** How the source named the container, when the stored source says it: see `ContainerForm`. */
    package var containerForm: ContainerForm?

    /** Takes the forms that the stored source gave to `other`: the copy is printed as `other` was written. */
    package func takeForms(of other: Specifier) {
        self.indexSpelling = other.indexSpelling
        self.isPlural = other.isPlural
        self.containerForm = other.containerForm
    }

    package init(
        kind: SpecifierKind, object: any Expr? = nil, container: any Expr? = nil,
        from: any Expr? = nil, to: any Expr? = nil, keyName: String = "",
    ) {
        self.kind = kind
        self.object = object
        self.container = container
        self.from = from
        self.to = to
        self.keyName = keyName
    }
}

/** `object whose predicate`. */
package final class Whose: Expr {
    package var hasArticle = false
    package var object: any Expr?
    package var predicate: any Expr?

    package init(object: any Expr? = nil, predicate: any Expr? = nil) {
        self.object = object
        self.predicate = predicate
    }
}

package final class ScriptObject: Expr {
    package var name: String
    /** The declarations of the script object, in the order of the source. */
    package var members: [Member]
    /** The comments of the source around the script object, and after its last declaration. */
    package var comments = Comments()
    /** True when its declarations are printed with the empty lines of the source: see `Script.keepsLayout`. */
    package var keepsLayout = false
    /**
     Where the file stores a script object that it holds whole: the
     offset of the first byte of its block, and the slot of its name in
     the table around it. `nil` and empty for an object that a handler
     makes, which is code.
     */
    package var block: Int?
    package var stored: [StoredSlot] = []
    /**
     For an object that a handler makes: all of the code of its
     initializer, and the statement of the initializer around it that
     makes this one, when it is inside another such object. See
     `MemberCode`.
     */
    package var initializer: MemberCode?
    package var definition: MemberCode?

    package var properties: [Property] {
        get { self.members.compactMap(\.property) }
        set { self.members.replace(newValue, \.property, Member.property) }
    }

    /** The script objects defined inside this one. */
    package var objects: [ScriptObject] {
        get { self.members.compactMap(\.object) }
        set { self.members.replace(newValue, \.object, Member.object) }
    }

    package var handlers: [Handler] {
        get { self.members.compactMap(\.handler) }
        set { self.members.replace(newValue, \.handler, Member.handler) }
    }

    package init(
        name: String = "", properties: [Property] = [], objects: [ScriptObject] = [],
        handlers: [Handler] = [],
    ) {
        self.name = name
        self.members = properties.map(Member.property) + objects.map(Member.object) + handlers.map(Member.handler)
    }
}

/**
 `continue call`, used for its result: `"<" & (continue label(x)) & ">"`.

 A `continue` that stands alone is the statement `Continue`.
 */
package final class ContinueExpr: Expr {
    package var call: any Expr?

    package init(call: any Expr? = nil) {
        self.call = call
    }
}
