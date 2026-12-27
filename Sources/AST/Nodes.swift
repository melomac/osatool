import Extensions
import Terminology

/**
 The syntax tree of a decompiled script.

 ```
 Script
 ├─ uses         use framework "Foundation"
 ├─ properties   property x : 1
 ├─ objects      script Helper … end script
 └─ handlers     on run … end run
        └─ body: [Stmt]
               └─ expressions: Expr
 ```

 Nodes are classes: the decompiler and the passes change them in place,
 and the decompiler compares nodes by identity (`===`).

 A property typed `(any Expr)?` can be `nil`. The formatter prints a
 missing expression as `missing value`.

 The `set` statement is named `SetStmt`, so it does not hide Swift's `Set`.
 */
package protocol Node: AnyObject {}

/** A node that produces a value. */
package protocol Expr: Node {
    /**
     Replaces each expression directly inside this one with
     `rewrite(child)`, in order. A node without children does nothing.
     */
    func rewriteChildren(_ rewrite: (any Expr?) -> any Expr?)

    /**
     True when the source has the word `the` before the expression:
     `the x`, `the name of x`. The word changes nothing of the code,
     and the stored source of an editable script keeps it (see
     `SourceFormatter.article`). A node of a kind that has no such
     word is always false.
     */
    var hasArticle: Bool { get set }
}

package extension Expr {
    func rewriteChildren(_: (any Expr?) -> any Expr?) {}

    var hasArticle: Bool {
        get { false }
        set {}
    }
}

/** A node that is one statement line or one block. */
package protocol Stmt: Node {
    /**
     Replaces each expression the statement holds directly with
     `rewrite(expression)`, in order.
     */
    func rewriteExpressions(_ rewrite: (any Expr?) -> any Expr?)

    /** The lists of statements inside this one: a body, `else`, `on error`. */
    var bodies: [[any Stmt]] { get }
}

package extension Stmt {
    func rewriteExpressions(_: (any Expr?) -> any Expr?) {}

    var bodies: [[any Stmt]] {
        []
    }
}

/**
 One declaration of a script, or of a script object.

 A script keeps its members in one list, in the order of the source:

 ```
 global g                .globals
 property p : 1          .property
 on f() … end f          .handler
 script s … end script   .object
 ```

 `properties`, `handlers` and the other lists of a script are views of
 that list: they give the members of one kind, in order.
 */
package enum Member {
    case use(Use)
    /** A `global` line outside every handler. */
    case globals(Declaration)
    case property(Property)
    case object(ScriptObject)
    case handler(Handler)

    package var use: Use? {
        if case let .use(value) = self {
            value
        } else {
            nil
        }
    }

    package var property: Property? {
        if case let .property(value) = self {
            value
        } else {
            nil
        }
    }

    package var object: ScriptObject? {
        if case let .object(value) = self {
            value
        } else {
            nil
        }
    }

    /** The comments and the empty lines of the source around the declaration. A `global` line that the tool adds has none. */
    package var comments: Comments {
        switch self {
        case let .use(value): value.comments
        case .globals: Comments()
        case let .property(value): value.comments
        case let .object(value): value.comments
        case let .handler(value): value.comments
        }
    }

    package var handler: Handler? {
        if case let .handler(value) = self {
            value
        } else {
            nil
        }
    }
}

package extension [Member] {
    /**
     Sets the members of one kind to `values`. Each value takes the
     place of the old member of that kind with the same rank; values
     that are left go to the end of the list. So adding one value to a
     view adds a member after all the others.

     - `kind`: reads a member of the kind (`\.property`).
     - `make`: builds a member of the kind (`Member.property`).
     */
    mutating func replace<Value>(_ values: [Value], _ kind: (Member) -> Value?, _ make: (Value) -> Member) {
        var left = values[...]
        var result: [Member] = []
        for member in self {
            if kind(member) == nil {
                result.append(member)
            } else if let value = left.popFirst() {
                result.append(make(value))
            }
        }
        result.append(contentsOf: left.map(make))
        self = result
    }
}

/** A line of the source that has no code: a comment, or an empty line. */
package enum SourceLine {
    case comment(SourceComment)
    case empty

    /** The comment of the line, or `nil` for an empty line. */
    package var comment: SourceComment? {
        if case let .comment(comment) = self {
            comment
        } else {
            nil
        }
    }
}

/**
 The comments and the empty lines of the source around a declaration:
 a property, a handler, a script object.

 ```
 -- makes a counter                       before
                                          before: an empty line
 script counter -- one for each window    opening
     property n : 0
     -- nothing more yet                  inside
 end script -- counter                    closing
 ```

 A property is one line: it has `before` and `opening` only. For a
 whole script, `inside` holds the lines that come after its last line
 of code.

 When the declarations are printed in the order of the source, the
 lines before each one are printed as they are: the script has the
 empty lines of its author (see `Script.keepsLayout`).

 If not, the printer puts one empty line between two declarations by
 itself (see `SourceFormatter.members`). An empty line of the source
 then says one thing: that two lines which the printer would put
 together are apart, like two properties, or a comment and the handler
 after it.
 */
package struct Comments {
    /** The lines before the declaration. */
    package var before: [SourceLine] = []
    /** The comment at the end of the first line of the declaration. */
    package var opening: SourceComment?
    /** The lines after everything else inside the declaration. */
    package var inside: [SourceLine] = []
    /** The comment at the end of the last line of the declaration. */
    package var closing: SourceComment?
    /**
     The place of the declaration among the lines of the source: a
     number that grows from one declaration to the next. `nil` when the
     source is not kept, or does not have the declaration.
     */
    package var order: Int?

    package init() {}

    package var isEmpty: Bool {
        self.before.isEmpty && self.opening == nil && self.inside.isEmpty && self.closing == nil
    }

    /** Every comment, without the empty lines. */
    package var all: [SourceComment] {
        self.before.compactMap(\.comment) + [self.opening].compactMap(\.self) + self.inside.compactMap(\.comment) + [self.closing].compactMap(\.self)
    }
}

package final class Script: Node {
    /** The declarations of the script, in the order of the source. */
    package var members: [Member]
    /** The comments after the last line of code of the script: see `Comments.inside`. */
    package var comments = Comments()
    /**
     True when the declarations are printed with the empty lines that
     the source has between them, and no other. It needs the source of
     each declaration, and the declarations in the order of the source:
     the tool prints the statements of a script after its handlers, and
     its `use` lines first, wherever the author wrote them.
     */
    package var keepsLayout = false
    /**
     The names of the file that are printed between bars in every
     place, because the file stores them with a capital letter: `Foo`
     for `|Foo|`. See `Document.barredNames`. Only the script of a
     whole file has them, for itself and for the script objects in it.
     */
    package var barredNames: Set<String> = []

    package var uses: [Use] {
        get { self.members.compactMap(\.use) }
        set { self.members.replace(newValue, \.use, Member.use) }
    }

    package var properties: [Property] {
        get { self.members.compactMap(\.property) }
        set { self.members.replace(newValue, \.property, Member.property) }
    }

    package var objects: [ScriptObject] {
        get { self.members.compactMap(\.object) }
        set { self.members.replace(newValue, \.object, Member.object) }
    }

    package var handlers: [Handler] {
        get { self.members.compactMap(\.handler) }
        set { self.members.replace(newValue, \.handler, Member.handler) }
    }

    package init(uses: [Use] = [], properties: [Property] = [], objects: [ScriptObject] = [], handlers: [Handler] = []) {
        self.members = uses.map(Member.use) + properties.map(Member.property) + objects.map(Member.object) + handlers.map(Member.handler)
    }
}

/**
 A `use` line:

 ```
 use AppleScript version "2.4"       version, with the number in `name`
 use scripting additions             scriptingAdditions
 use framework "Foundation"          framework
 use AppleScript                     version, with no number
 use application "Finder"            application
 use application id "com.apple.x"    application, isIdentifier
 use script "Tools"                  a script library
 use tools : script "Tools"          a script library, with its alias
 use script "Tools" version "1.2"    a script library or an application, with `versionText`
 ```
 */
package struct Use {
    package var name: String
    package var alias: String
    package var framework: Bool
    package var scriptingAdditions: Bool
    package var application: Bool
    /** True when `name` is the identifier of the application, not its name. */
    package var isIdentifier: Bool
    package var version: Bool
    /** The version that the line asks of a script library or of an application. Empty when it asks none. */
    package var versionText: String
    /** The comments of the source before the line and at its end. */
    package var comments = Comments()
    /** Where the file stores the line: its item of the list of imports, and its entry of the table when it has a name. Empty for a line that was not read from a file. */
    package var stored: [StoredSlot] = []

    package init(
        name: String = "", alias: String = "", framework: Bool = false, scriptingAdditions: Bool = false,
        application: Bool = false, isIdentifier: Bool = false, version: Bool = false, versionText: String = "",
    ) {
        self.name = name
        self.alias = alias
        self.framework = framework
        self.scriptingAdditions = scriptingAdditions
        self.application = application
        self.isIdentifier = isIdentifier
        self.version = version
        self.versionText = versionText
    }

    /** True for the line of a script library: `use script "Tools"`. */
    package var isLibrary: Bool {
        !self.framework && !self.scriptingAdditions && !self.application && !self.version
    }

    /** The application of a `use application` line, or `nil` for another kind of line. */
    package var applicationName: ApplicationName? {
        guard self.application else {
            return nil
        }
        return self.isIdentifier ? .identifier(self.name) : .name(self.name)
    }

    /**
     What gives its words to the script with this line: the application,
     or the script library, whose dictionary has the name of the library.
     */
    package var dictionaryName: ApplicationName? {
        self.isLibrary ? .name(self.name) : self.applicationName
    }
}

package extension [Use] {
    /**
     True when the script loads the scripting additions: it has no
     `use` line, or one of them is `use scripting additions`. With any
     other `use` line the compiler does not know their words.
     */
    var loadScriptingAdditions: Bool {
        self.isEmpty || self.contains { $0.scriptingAdditions }
    }
}

/**
 A property of a script or of a script object.

 The name is a user word (`name`), or a word of the language or of an
 application (`keyword`), which the compiler stores as a code:

 ```
 property label : "x"        name "label"
 property size : 3           keyword with the code 'ptsz'
 ```
 */
package struct Property {
    package var name: String
    package var keyword: Keyword?
    package var value: any Expr?
    /** The comments of the source before the property and at the end of its line. */
    package var comments = Comments()
    /** Where the file stores the property: the slot of its name, and the slot of its value. Empty for a property that a handler sets when it makes its script object, which is code. */
    package var stored: [StoredSlot] = []
    /** The instructions that give the property its value, for a property of a script object that a handler makes. `nil` for a property that the file stores as data. */
    package var code: MemberCode?

    package init(name: String = "", keyword: Keyword? = nil, value: any Expr? = nil) {
        self.name = name
        self.keyword = keyword
        self.value = value
    }
}

/**
 The instructions that a line of a script object was made from, when a
 handler makes the object. The system then runs a function of the
 object, its initializer, which gives each property its value and
 defines each handler:

 ```
 script counter                 the initializer: all of the code of its function
     property n : start         0x00 ..< 0x07    PushParentVariable, PopVariable, StoreResult
     on bump() … end bump       0x07 ..< 0x0a    DefineProcedure: the handler is another function
 end script
 ```

 - `offset`: the offset in the file of the first byte of the code of
   the initializer.
 - `range`: the instructions, as offsets in that code.
 */
package struct MemberCode: Sendable, Equatable {
    package var offset: Int
    package var range: Range<Int>

    package init(offset: Int, range: Range<Int>) {
        self.offset = offset
        self.range = range
    }
}

/**
 Where a handler is in the code of the file: the code of its function,
 and in it the instructions of each statement.

 ```
 on f(x)                   the function: at 0x1a4 in the file, 0x17 bytes
     set y to x + 1        0x00 ..< 0x06
     if y > 2 then         0x06 ..< 0x15    its test, its statements, its jumps
         log y             0x0a ..< 0x12
     end if
     return y              0x15 ..< 0x17
 end f
 ```

 The range of a statement starts at the first instruction that was read
 for it, and ends after the last one. A block has the instructions of
 its statements in its range: the ones that are of no statement inside
 it are its own, like the test of an `if` and its jumps.

 The compiler writes a few instructions between two statements that are
 of none of them. They are in the range of the statement that follows.

 Not every statement has a range: a comment of the source, an empty
 line, a `global` line and a comment of the tool are no code.

 The table keeps each statement that it names: a statement that a pass
 takes out of the tree stays alive, so that no other node can be taken
 for it.
 */
package struct HandlerCode {
    /** The instructions of one statement, as offsets in the code of the function. */
    package struct Statement {
        package let node: any Stmt
        package var range: Range<Int>

        package init(node: any Stmt, range: Range<Int>) {
            self.node = node
            self.range = range
        }
    }

    /** The offset in the file of the first byte of the code of the function. */
    package var offset: Int
    /** The size of the code of the function, in bytes. */
    package var size: Int
    package var statements: [ObjectIdentifier: Statement]

    package init(offset: Int, size: Int, statements: [ObjectIdentifier: Statement] = [:]) {
        self.offset = offset
        self.size = size
        self.statements = statements
    }

    /** The instructions of a statement, or `nil` for a statement that is no code. */
    package func range(of statement: any Stmt) -> Range<Int>? {
        self.statements[ObjectIdentifier(statement)]?.range
    }
}

package final class Handler: Node {
    package var name: String
    /** Set when the handler answers an Apple event, not a named call. */
    package var eventCode: EventCode?
    package var parameters: [Parameter]
    package var body: [any Stmt]
    package var isRunHandler: Bool
    /**
     True for a run handler printed without `on run` and `end run`: its
     statements are at the top level of the script.
     */
    package var isImplicit: Bool
    /**
     The codes that name a variable of the handler, or a global of its
     `global` line. In the handler the word of such a code, alone, is
     that variable, so the property of `it` keeps `its`:

     ```
     on f(name)
         return {name, its name}
     end f
     ```
     */
    package var variableCodes: Set<Code4> = []
    /** True when the source named the event by its code: `on «event emalcpma»`. */
    package var isRawEvent = false
    /**
     True when the handler names a command of a scripting addition by
     its word, in a script that does not load them, with no block of
     its own for that: the source has the block around the handler.

     ```
     use AppleScript

     using terms from scripting additions
         on f()
             display dialog "x"
         end f
     end using terms from
     ```

     A run handler that is printed as statements has the block around
     its statements: the two are the same code.
     */
    package var usesWordsOfAdditions = false
    /**
     True when the jumps of the code are not those a compiler writes,
     or when it does not use the stack as a compiler does: the
     statements may not run in the order of `body`, or not with the
     values that are in it. A pass must not take what one statement
     does as known by the next one.
     */
    package var isUnstructured = false
    /**
     The comments of the source before the handler, and at the end of
     its first and of its last line. Those between its statements are
     in `body`.
     */
    package var comments = Comments()
    /**
     True when the source starts the handler with `to`, not `on`:
     `to polish(x)`. It is the same code, so only the stored source of
     the script says it.
     */
    package var startsWithTo = false
    /**
     Where the handler is in the code of the file. `nil` for a handler
     that was not read from the code of a file.
     */
    package var code: HandlerCode?
    /** The instruction that defines the handler, for a handler of a script object that a handler makes: see `MemberCode`. */
    package var definition: MemberCode?

    package init(
        name: String = "", eventCode: EventCode? = nil, parameters: [Parameter] = [],
        body: [any Stmt] = [], isRunHandler: Bool = false, isImplicit: Bool = false,
    ) {
        self.name = name
        self.eventCode = eventCode
        self.parameters = parameters
        self.body = body
        self.isRunHandler = isRunHandler
        self.isImplicit = isImplicit
    }
}

/**
 The label of a handler parameter, or of an argument of a call to a
 handler.

 ```
 polish to x                  code 'to  '     a preposition
 describe given size:n        code 'ptsz'     a word of the language
 display dialog m buttons b   code 'btns'     a parameter of a command
 describe given flag:f        word "flag"     a word of the script author
 ```
 */
package enum Label: Equatable {
    case code(Code4)
    case word(String)
}

/**
 A handler parameter.

 ```
 on mix(a, b)                 two parameters, no label
 on run argv                  the direct parameter: no label
 on polish to x               label 'to  '
 on pat(a, {b, c})            the second parameter is a pattern
 ```

 A parameter without a label that comes with labeled ones is the direct
 parameter: `on findNumbers of numberList above minLimit`.

 `pattern` is a list or a record of names. When it is set, it is
 printed in place of `name`.
 */
package struct Parameter {
    package var name: String
    package var pattern: any Expr?
    package var label: Label?

    /** The code of the label, when the label is a code. */
    package var code: Code4? {
        if case let .code(code) = label {
            return code
        }
        return nil
    }

    package init(name: String = "", pattern: any Expr? = nil, label: Label? = nil) {
        self.name = name
        self.pattern = pattern
        self.label = label
    }

    package init(name: String, code: Code4) {
        self.init(name: name, label: .code(code))
    }

    /** The variables the parameter sets: its name, or every name of its pattern. */
    package var names: [String] {
        self.pattern.map(\.patternNames) ?? [self.name]
    }
}

package extension Expr {
    /**
     The names of the variables that a pattern sets: `a`, `b` and `c`
     for `{a, {b, x:c}}`. A value in a pattern sets nothing.
     */
    var patternNames: [String] {
        switch self {
        case let node as Variable:
            [node.name]
        case let node as List:
            node.elements.flatMap { $0?.patternNames ?? [] }
        case let node as Record:
            node.fields.flatMap { $0.value?.patternNames ?? [] }
        case let node as Coerce:
            // A parameter with a type: `x as integer`.
            node.value?.patternNames ?? []
        case let node as DefaultedPattern:
            node.pattern?.patternNames ?? []
        default:
            []
        }
    }
}

package extension Node {
    /** The name of the kind of the node, for messages: `Keyword`, `SetStmt`, … */
    var nodeName: String {
        String(describing: type(of: self))
    }
}
