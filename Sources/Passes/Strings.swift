import AST
import Extensions
import Terminology

/**
 The `strings` pass: puts back together text that was cut into pieces.

 Obfuscated scripts often build a string from small parts:

 ```
 set a to "cu"                         set a to "cu"
 set b to a & "rl " & (ASCII           set b to "curl -"
     character 45)                →
 do shell script b                     do shell script b
 ```

 AppleScript's `&` joins text, but it also joins lists and records. So
 the pass folds a chain of `&` only when every operand is proven to be
 text. A chain with an operand of unknown type is left as it is.

 A piece can also be a text made from code points, `string id {99, 117}`,
 or a call to a handler that builds text. See `TextIDs` and `StringDecoder`.
 */
package struct Strings: Pass {
    package init() {}

    package var name: String {
        "strings"
    }

    package func rewrite(_ script: Script) -> (Script, [Diagnostic]) {
        let finder = SharedNames(barred: script.barredNames)
        finder.read(script.members)
        var place = TextPlace(
            commandsHaveTell: script.uses.contains { $0.scriptingAdditions },
            changedConstants: finder.constants,
            ownCommands: finder.ownCommands,
        )
        // A handler that runs changes `result`: see `SharedNames.readsResult`.
        if !finder.readsResult {
            place.decoders = StringDecoder.find(in: script, names: finder)
        }
        let level = StringLevel(
            names: script.members.memberNames,
            shared: finder.names,
            ambiguous: finder.ambiguousKeys,
            trackLocals: true,
            place: place,
        )
        self.rewrite(&script.properties, script.handlers, level)
        script.objects.forEach { self.rewrite($0, inside: level) }
        return (script, [])
    }

    /**
     Rewrites a script object, and the script objects defined inside it.

     - `outer`: the level around the script object. Its names stay
       shared inside: a handler of the script object can set a property
       of the script around it.
     */
    func rewrite(_ object: ScriptObject, inside outer: StringLevel) {
        var level = outer
        level.names.formUnion(object.members.memberNames)
        // A call in the script object can reach a handler of the object, not the one of the script.
        level.place.decoders = [:]
        // The run handler of a script object has locals, not globals.
        level.shared = []
        self.rewrite(&object.properties, object.handlers, level)
        object.objects.forEach { self.rewrite($0, inside: level) }
    }

    /**
     Rewrites the values of some properties, then each handler with
     facts of its own.
     */
    func rewrite(_ properties: inout [Property], _ handlers: [Handler], _ level: StringLevel) {
        for index in properties.indices {
            properties[index].value = StringEnvironment(place: level.place).rewrite(properties[index].value)
        }
        for handler in handlers {
            let scope = StringScope(
                blocked: handler.blockedVariables(level),
                // Statements that may not run in the order printed tell nothing to the next ones.
                trackLocals: level.trackLocals && !handler.isUnstructured && !handler.body.letsLocalsEscape,
            )
            var place = level.place
            if handler.isUnstructured {
                // Such code can run inside a `tell` block that is not the one printed around it,
                // and with other values than the ones printed: no call is replaced by its text.
                place.known = min(place.known, .ofMe)
                place.decoders = [:]
            }
            StringEnvironment(place: place).rewrite(handler.body, scope)
        }
    }
}

/**
 What a script, or a script object, gives to the handlers written in it.

 ```
 property p : "a"            names of the script:  p, s, helper
 script s
     property q : 1          names inside s:       p, s, helper, q, f
     on f() … end f
 end script
 on helper() … end helper
 ```
 */
struct StringLevel {
    /**
     The names of this level and of the levels around it: properties,
     script objects and handlers. Another handler can change them, so a
     handler does not track them.
     */
    var names: Set<String>
    /** The globals that code outside the run handler of the script can change: see `SharedNames`. */
    var shared: Set<String>
    /** The keys that are those of two names of the file: see `SharedNames.ambiguousKeys`. No handler tracks them. */
    var ambiguous: Set<String> = []
    /** False inside a script object made in a handler, whose variables can come from that handler. */
    var trackLocals: Bool
    /** What the place of the script, or of the script object, tells about a text made from code points. */
    var place = TextPlace()
}

/**
 The forms of a text made from code points that are proven to be text
 at one place of the code.

 `character id 65` and `string id {104, 105}` are requests to an object.
 A script answers with the text. An application does not:

 ```
 set a to string id {104, 105}           "hi": the script is asked
 tell current application
     set b to string id {104, 105}       error -1728: the application is asked
     set c to character id 65            "A": the script is asked
 end tell
 ```

 The compiler writes the object in the code. It is `me` for one number
 that is written in the source, and for `my string id {…}`. It is `it`
 for every other form: a list, a variable. So a form with `me` is text
 in every block, and a form with `it` is text only where `it` is the
 script.

 The objects were read in the code that the compiler writes. The
 answers were checked with `osascript`, on small scripts that only
 compute text and numbers.
 */
enum TextIDs: Comparable {
    /** No form. In the test of a filter (`whose`), it is not known which object makes the text. */
    case none
    /** The forms with `me`. */
    case ofMe
    /** Also the forms with `it`: at this place, `it` is the script. */
    case all

    /**
     True when a specifier makes a text from code points at this place,
     or stops with an error: `character id n`, with any value for `n`.
     */
    func makesText(_ node: Specifier) -> Bool {
        guard
            node.kind == .key,
            node.keyName.isEmpty || node.keyName == "id",
            node.object.isKeyword(named: "character", "string", "Unicode text")
        else {
            return false
        }
        switch node.container {
        case is Me:
            return self >= .ofMe
        case is It:
            return self == .all
        default:
            return false
        }
    }
}

/**
 What the place of an expression tells about a text that the script
 does not write as a literal: a text made from code points, and a
 constant of the language.
 */
struct TextPlace {
    /**
     The handlers of the script that build text, by the key of their
     name in a call (see `handlerKey`): see `StringDecoder.find`. It
     is empty where a call can reach another handler: in a script
     object, and in a handler whose code is not the one of a compiler.
     */
    var decoders: [String: StringDecoder] = [:]
    /**
     The allowance for the text that the pass copies: see
     `StringBudget`. It is one object for the whole script, and each
     copy of the place shares it: a branch, a loop, a script object.
     */
    let budget = StringBudget()
    /** The forms that are text at this place. A block inside can only have fewer forms. */
    var known = TextIDs.all
    /**
     True in a script with the line `use scripting additions`. In such a
     script the compiler puts a `tell current application` block, which
     the source does not have, around five commands of Standard
     Additions (see `commandsToldToCurrentApplication`). The values
     given to such a command are read inside that block, where `it` is
     not the script:

     ```
     use scripting additions
     offset of (string id {65}) in "xA"       error -1700
     ```
     */
    var commandsHaveTell = false
    /**
     The constants of the language that the file can give another
     value: they are not proven to hold text. This is the same at every
     place of the file: see `SharedNames.constants`.
     */
    var changedConstants: Set<String> = []
    /**
     The commands that a handler of the file answers: such a command is
     not read as the command of the system. This is the same at every
     place of the file: see `SharedNames.ownCommands`.
     */
    var ownCommands: Set<EventCode> = []
}

/**
 Finds what code in another place of the file can change: the globals
 of a script that more than one handler can reach, and the constants of
 the language.

 In the run handler of a script, a plain name is a global. Another
 handler does not see it under that name, but it has two ways to reach
 it:

 ```
 set a to "x"            on f()                 on g()
 f()                         global a               set my a to 5
 return a & "y"              set a to 5         end g
                         end f
 ```

 After `f()`, or `g()`, `a` is 5. So the run handler tracks a global
 only when no `global` line names it, anywhere in the script, and no
 code reads or sets it as a property of an object (`my a`, `a of me`,
 `a of x`, `a reference to a`).

 A script loaded from another file, and given this script as its
 parent, could still change a global. The pass does not see that.

 A constant of the language is a global too, and any code can give it
 another value. Then it can hold a list, and `&` does not join text:

 ```
 set space to {1}                    also in another handler
 copy {1} to space
 set {space, x} to {{1}, 2}
 set space of AppleScript to {1}     also `of me`, and in a `tell AppleScript` block
 property space : {1}                at the top level: the property is that global
 ```

 After each of these lines, `space & "c" & "d"` is `{1, "c", "d"}`. So
 a constant is taken out when the file has one of these forms for it,
 in any place: as the target of `set` or `copy`, as a property of an
 object (`space of x`, read or set), or as the name of a property of a
 script or of a script object. This is more than what changes the
 constant: a property of a script object does not. The rule is kept
 simple, and such a name is rare.

 A variable with the name of a constant is another thing: a parameter
 (`on f(space)`), or the variable of `repeat with space in …`. The
 code reads it as a variable, and the global keeps its value.

 Code that is not in the file can also change a constant: a handler of
 a script that is loaded from another file, or made from a text with
 `run script`. The pass does not see that.

 The same reading notes what tells whether a call to a handler can be
 replaced by its text: the names used as variables, the names that the
 script objects declare, and a read of `result` (see `StringDecoder`).

 The answers were checked with `osascript`, on small scripts that only
 build lists and text.
 */
final class SharedNames {
    /** The names found, as keys: see `variableKey`. */
    var names: Set<String> = []
    /**
     Every name that the file uses as a variable, as keys: a parameter,
     a name of a `local` line, the variable of a loop or of an
     `on error` line, and a name that is read or set. A handler is a
     value, and code can give its name another one:

     ```
     set joinParts to other        `joinParts(x)` now calls `other`
     ```

     So a handler with such a name is not read as a handler that
     builds text: see `StringDecoder.find`.
     */
    var variables: Set<String> = []
    /**
     The names that a script object of the file declares, as keys: its
     properties, its handlers and the script objects in it, at any
     depth, also for a script object that a handler makes. A call made
     through such an object reaches the handler of the object, or the
     one that its property holds, before the handler of the script:
     see `StringDecoder.find`.
     */
    var objectNames: Set<String> = []
    /**
     True when the file reads `result`, in any place.

     Each statement of a handler stores its value in `result`, and the
     code that called the handler finds it there, even in the middle
     of an expression:

     ```
     {joinParts({"a", "b"}), result}      {"ab", "ab"}
     {"ab", result}                       {"ab", the value of the statement before}
     ```

     So in such a file a call is not replaced by its text. Another
     handler can be the one that reads `result`: the whole file is
     read.
     */
    var readsResult = false
    /** The constants that the file can change, by their word: see `Keyword.textConstant`. */
    var constants: Set<String> = []
    /**
     The keys that are those of two names of the file.

     The key of a name is made without the case of its letters (see
     `variableKey`), as the compiler does for the names of one handler.
     But the system knows a name by the bytes that the file stores, and
     the file stores a name between bars with its capital letters (see
     `Script.barredNames`). So a file can hold two names with one key
     here:

     ```
     property Foo : "p"           stored as `foo`
     property |Foo| : "q"         stored as `Foo`: another property
     ```

     A handler that had the two names would have one fact for two
     variables. So no handler tracks a variable with such a key, and a
     handler that has one is not read as a handler that builds text.
     The compiler writes such a file only for names that the script
     declares twice, as above. A file changed by hand can have the two
     names in any place.
     */
    var ambiguousKeys: Set<String> = []
    /**
     The commands that a handler of the file answers, in a script or
     in a script object, at any depth.

     A command with no target goes to the script first. A handler
     with the name of the command answers it, and the system does not:

     ```
     ASCII character 65          "mine", not "A"

     on ASCII character n
         return "mine"
     end ASCII character
     ```

     A handler of the script answers the command for all the code of
     the file. A handler of a script object answers it for the code
     of the object, and for a handler of the script that is called
     through the object. The rule is kept simple: with such a handler
     in any place of the file, the pass reads the command in no
     place. It does not make a text of `ASCII character 65`, it does
     not take the result of `do shell script` for a text, and it does
     not read a handler that uses the command: see `StringSteps`.

     A script in another file can answer the command too, when it is
     the parent of this one. The pass does not see that.

     The answers were checked with `osascript`, on small scripts that
     only build text.
     */
    var ownCommands: Set<EventCode> = []
    /** The names of the file that are stored with a capital letter: see `Script.barredNames`. */
    private let barred: Set<String>
    /** The name that the file stores for each key that was met: see `key(of:)`. */
    private var storedNames: [String: String] = [:]

    /**
     Creates a reader of names.

     - `barred`: the names of the file that are stored with a capital
       letter: `Script.barredNames`.
     */
    init(barred: Set<String> = []) {
        self.barred = barred
    }

    /**
     Returns the key of a name that the file uses as a variable, or
     declares. A key that is met for a second name of the file is
     noted: see `ambiguousKeys`.
     */
    func key(of name: String) -> String {
        let key = name.variableKey
        // The file stores a name that is not in `barred` in lower case: its key here.
        let stored = self.barred.contains(name) ? name : key
        if let first = self.storedNames.updateValue(stored, forKey: key), first != stored {
            self.ambiguousKeys.insert(key)
        }
        return key
    }

    /** Reads the members of a script or of a script object, and what is inside them. */
    func read(_ members: [Member]) {
        for member in members {
            switch member {
            case let .use(use):
                _ = self.key(of: use.alias.text)
            case let .globals(line):
                self.names.formUnion(line.names.map(\.text).map(self.key))
            case let .property(property):
                _ = self.key(of: property.name.text)
                if let constant = property.keyword?.textConstant {
                    self.constants.insert(constant)
                }
                _ = self.read(property.value)
            case let .object(object):
                _ = self.key(of: object.name.text)
                self.readObject(object)
            case let .handler(handler):
                _ = self.key(of: handler.name.text)
                if let command = handler.eventCode {
                    self.ownCommands.insert(command)
                }
                self.variables.formUnion(handler.parameters.flatMap(\.names).map(self.key))
                self.read(handler.body)
            }
        }
    }

    /** Reads a script object: the names it declares (see `objectNames`), then its members. */
    func readObject(_ object: ScriptObject) {
        self.objectNames.formUnion(object.members.memberNames)
        self.read(object.members)
    }

    /** Reads some statements, and the blocks inside them. */
    func read(_ statements: [any Stmt]) {
        for statement in statements {
            switch statement {
            case let line as Declaration:
                if line.global {
                    self.names.formUnion(line.names.map(\.text).map(self.key))
                } else {
                    self.variables.formUnion(line.names.map(\.text).map(self.key))
                }
            case let loop as Repeat:
                self.variables.insert(self.key(of: loop.variable.text))
            case let block as Try:
                self.variables.formUnion(block.names.map(self.key))
            case let node as SetStmt:
                self.readTarget(node.target)
            case let node as Copy:
                self.readTarget(node.target)
            default:
                break
            }
            statement.rewriteExpressions(self.read)
            statement.bodies.forEach(self.read)
        }
    }

    /** Notes each constant in the target of `set` or `copy`, at any depth: `set {a, space} to …`. */
    func readTarget(_ target: any Expr?) {
        _ = target?.rewriteWithChildren { expression in
            if let constant = (expression as? Keyword)?.textConstant {
                self.constants.insert(constant)
            }
            return expression
        }
    }

    /** Reads an expression and its parts. It returns the expression unchanged. */
    func read(_ expression: any Expr?) -> any Expr? {
        guard let expression else {
            return nil
        }
        if let object = expression as? ScriptObject {
            self.readObject(object)
            return expression
        }
        switch expression {
        case let node as Variable:
            self.variables.insert(self.key(of: node.name.text))
        case let word as Keyword where Optional(word).isKeyword(named: "result"):
            self.readsResult = true
        case let node as Specifier where node.kind == .property:
            if let name = node.object as? Variable {
                self.names.insert(name.name.variableKey)
            }
            if let constant = (node.object as? Keyword)?.textConstant {
                self.constants.insert(constant)
            }
        case let node as Binary where node.op == .of:
            // The same property, in the form with two sides.
            if let constant = (node.left as? Keyword)?.textConstant {
                self.constants.insert(constant)
            }
        default:
            break
        }
        expression.rewriteChildren(self.read)
        return expression
    }
}

extension [Member] {
    /** The names declared at this level: properties, script objects and handlers. */
    var memberNames: Set<String> {
        var names: Set<String> = []
        for member in self {
            switch member {
            case .use, .globals:
                break
            case let .property(property):
                names.insert(property.name.variableKey)
            case let .object(object):
                names.insert(object.name.variableKey)
            case let .handler(handler):
                names.insert(handler.name.variableKey)
            }
        }
        return names
    }
}

/**
 What is known about a variable: it holds text. When `constant` is true,
 the exact text is also known and is in `value`.
 */
struct StringFact: Equatable {
    var value = ""
    var constant = false

    /**
     Two facts are equal when their texts have the same code points.

     Swift compares two strings by their meaning: for Swift, "é" in one
     code point is equal to "e" with an accent after it. AppleScript
     gives them other code points, and a handler can read them (`id
     of`). So the bytes are compared.
     */
    static func == (left: Self, right: Self) -> Bool {
        left.constant == right.constant && left.value.utf8.elementsEqual(right.value.utf8)
    }
}

/**
 What is known about a variable: it holds text (see `StringFact`), or
 it holds this whole number. A number can be a code point, or what a
 handler adds to each code point: see `stringInteger`.
 */
enum StringBinding: Equatable {
    case text(StringFact)
    case integer(Int32)
}

/** What stays the same while one handler is rewritten. */
struct StringScope {
    /** The variables whose value is not tracked: see `Handler.blockedVariables`. */
    var blocked: Set<String>
    /** False when a local can change without a visible assignment. */
    var trackLocals: Bool
}

/**
 The facts known at one point of a handler: variable name → fact.

 It is a class because a block and the blocks nested in it (`tell`,
 `considering`, `with timeout`) work on the same set of facts.
 */
final class StringEnvironment {
    var facts: [String: StringBinding]
    /**
     The variables that hold a list which no other name can reach yet,
     by their key, each with the list as the code writes it.

     A list is an object that code can change, and a second name can
     reach it:

     ```
     set codes to {79, 75}
     set other to codes              `other` is the same list
     set item 1 of other to 72
     set t to string id codes        "HK", not "OK"
     ```

     So a list is kept up to the first read of its name, among
     statements that run once and in order. A branch, a loop and a
     `try` block start with no list: this table is not copied (see
     `clone`).
     */
    var freshLists: [String: List] = [:]
    /** What this point tells about a text made from code points. */
    var place: TextPlace

    init(_ facts: [String: StringBinding] = [:], place: TextPlace = TextPlace()) {
        self.facts = facts
        self.place = place
    }

    /** An environment for the same place, with the same facts and with no list: see `freshLists`. */
    func clone() -> StringEnvironment {
        StringEnvironment(self.facts, place: self.place)
    }

    /** An environment for the same place, with no fact. */
    func withoutFacts() -> StringEnvironment {
        StringEnvironment(place: self.place)
    }

    func clear() {
        self.facts.removeAll()
        self.freshLists.removeAll()
    }

    /** Keeps only the facts that are the same in the two branches. */
    func keepCommon(_ left: StringEnvironment, _ right: StringEnvironment) {
        self.clear()
        for (name, value) in left.facts {
            if let other = right.facts[name], other == value {
                self.facts[name] = value
            }
        }
    }

    /**
     Rewrites the statements of a block, in order, and keeps the facts up
     to date after each assignment.

     Control flow decides what stays known after a block:

     ```
     if / else     keep only the facts that both branches agree on
     repeat        forget everything (the body may run many times)
     try           forget everything (the body may stop anywhere)
     tell, …       same facts as the surrounding block
     ```

     One loop keeps the facts: a loop that only appends the items of
     a known list to a known text. See `appended`.

     A `tell` block also changes `it`, for the texts made from code
     points: see `TextIDs`. `tell me` and `tell it` do not.
     */
    func rewrite(_ statements: [any Stmt], _ scope: StringScope) {
        for statement in statements {
            switch statement {
            case let node as SetStmt:
                node.target = self.rewriteTarget(node.target)
                node.value = self.rewrite(node.value)
                self.assign(node.target, node.value, scope)
            case let node as Copy:
                node.source = self.rewrite(node.source)
                node.target = self.rewriteTarget(node.target)
                self.assign(node.target, node.source, scope)
            case is Expression, is ErrorStmt, is Return:
                statement.rewriteExpressions(self.rewrite)
            case let node as Declaration:
                for name in node.names {
                    self.facts[name.variableKey] = nil
                    self.freshLists[name.variableKey] = nil
                }
            case let node as If:
                node.condition = self.rewrite(node.condition)
                let thenEnvironment = self.clone()
                let elseEnvironment = self.clone()
                thenEnvironment.rewrite(node.then, scope)
                elseEnvironment.rewrite(node.else, scope)
                self.keepCommon(thenEnvironment, elseEnvironment)
            case let node as Repeat:
                // The list of the loop, when no other name can reach it: reading the header forgets it.
                let grown = self.appended(by: node, scope)
                // The header is read with no fact: the loop can change any variable.
                node.rewriteExpressions(self.withoutFacts().rewrite)
                self.withoutFacts().rewrite(node.body, scope)
                if let grown {
                    // The loop only appends to one variable: the others keep what is known.
                    self.facts[grown.key] = .text(StringFact(value: grown.text, constant: true))
                    self.facts[node.variable.variableKey] = nil
                    // The variable of the loop is a reference to an item of the list.
                    self.freshLists.removeAll()
                } else {
                    self.clear()
                }
            case let node as Try:
                self.clone().rewrite(node.body, scope)
                self.withoutFacts().rewrite(node.errorBody, scope)
                self.clear()
            case let node as Tell:
                // The body runs once, in order: it works on the same facts.
                node.rewriteExpressions(self.rewrite)
                // Inside the block, `it` is the target of the block.
                let outer = self.place.known
                if !(node.target is Me || node.target is It) {
                    self.place.known = min(outer, .ofMe)
                }
                node.bodies.forEach { self.rewrite($0, scope) }
                self.place.known = outer
            case is Considering, is Timeout, is UsingTerms:
                // The body runs once, in order: it works on the same facts.
                statement.rewriteExpressions(self.rewrite)
                statement.bodies.forEach { self.rewrite($0, scope) }
            case is ExitRepeat, is Comment, is SourceComment, is Blank:
                // These statements contain no expressions and cannot change facts.
                break
            default:
                // Keep newly added statement kinds safe until their control-flow
                // and mutation behavior is handled explicitly.
                self.clear()
            }
        }
    }

    /** Rewrites an expression: its parts first, then the expression itself. */
    func rewrite(_ expression: any Expr?) -> any Expr? {
        guard let expression else {
            return nil
        }
        if let chain = expression as? Binary, chain.op == .concatenate {
            // The chain is read as a whole: its operands are rewritten there.
            return self.fold(chain)
        }
        switch expression {
        case let object as ScriptObject:
            // A nested script may capture bindings from its containing handler.
            // Rewrite context-free expressions, but do not propagate its locals.
            Strings().rewrite(object, inside: StringLevel(names: [], shared: [], trackLocals: false, place: self.place))
        case let filter as Whose:
            filter.object = self.rewrite(filter.object)
            filter.predicate = self.rewrite(filter.predicate, knowing: .none)
        case let reference as Reference where self.isTextRequest(reference.value):
            // `a reference to character id 65` is a reference to that object, not to a text.
            self.rewriteInside(reference.value)
        case let node as ContinueExpr:
            // The call goes to the handler of the parent: it stays a call, and that handler can change a list.
            self.rewriteInside(node.call)
            self.freshLists.removeAll()
        case let variable as Variable:
            // A read can give the list another name.
            self.freshLists[variable.name.variableKey] = nil
        case let word as Keyword where Optional(word).isKeyword(named: "result"):
            // The assignment before gave its list to `result` too.
            self.freshLists.removeAll()
        case let node as Specifier where self.place.known.makesText(node):
            let list = self.freshList(node.from)
            node.rewriteChildren(self.rewrite)
            if let text = self.textOfIDs(list ?? node.from) {
                return StringLiteral(value: text)
            }
        case let call as HandlerCall:
            let list = self.freshList(call.arguments.first ?? nil)
            call.rewriteChildren(self.rewrite)
            if let text = self.decoded(call, list: list) {
                return StringLiteral(value: text)
            }
            // A handler can change a list that it did not receive: it reaches the last one through `result`.
            self.freshLists.removeAll()
        case let call as CommandCall:
            self.rewriteArguments(of: call)
            self.freshLists.removeAll()
        case is LabeledCall:
            expression.rewriteChildren(self.rewrite)
            self.freshLists.removeAll()
        default:
            expression.rewriteChildren(self.rewrite)
        }
        if let call = expression as? CommandCall, self.place.ownCommands.contains(call.code) {
            // A handler of the file answers this command: it is not `ASCII character` of the system.
            return expression
        }
        return expression.foldedText(using: self.facts)
    }

    /**
     Rewrites the target and the values of a command. In a script with
     `use scripting additions`, five commands read their values in a
     `tell` block of the compiler: see `TextPlace.commandsHaveTell`.
     */
    func rewriteArguments(of call: CommandCall) {
        if self.place.commandsHaveTell, commandsToldToCurrentApplication.contains(call.code) {
            call.rewriteChildren { self.rewrite($0, knowing: .ofMe) }
        } else {
            call.rewriteChildren(self.rewrite)
        }
    }

    /**
     Rewrites what is inside a request that stays a request: the
     arguments of a call, the parts of a specifier.

     ```
     continue show("a" & "b")            continue show("ab")
     a reference to show("a" & "b")      a reference to show("ab")
     ```

     The request itself is not replaced by a text. A call can change
     a list, so the lists are forgotten after it: see `freshLists`.
     */
    func rewriteInside(_ request: any Expr?) {
        switch request {
        case let node as Specifier:
            node.rewriteChildren(self.rewrite)
        case let call as CommandCall:
            self.rewriteArguments(of: call)
            self.freshLists.removeAll()
        case is HandlerCall, is LabeledCall:
            request?.rewriteChildren(self.rewrite)
            self.freshLists.removeAll()
        default:
            break
        }
    }

    /** Rewrites an expression at a place where at most the forms of `limit` are text: see `TextIDs`. */
    func rewrite(_ expression: any Expr?, knowing limit: TextIDs) -> any Expr? {
        let outer = self.place.known
        self.place.known = min(outer, limit)
        defer {
            self.place.known = outer
        }
        return self.rewrite(expression)
    }

    /**
     Rewrites the target of `set` or of `copy`. A text made from code
     points is not read there, and a call is not replaced by its text:
     `set character id 65 to x` does not become `set "A" to x`. Each
     item of a pattern is a target too:

     ```
     set {a, character id 65} to …
     ```
     */
    func rewriteTarget(_ target: any Expr?) -> any Expr? {
        if target is Variable {
            // The name is written, not read: its list gets no other name here.
            return target
        }
        if self.isTextRequest(target) {
            self.rewriteInside(target)
            return target
        }
        if target is List || target is Record {
            target?.rewriteChildren(self.rewriteTarget)
            return target
        }
        return self.rewrite(target)
    }

    /**
     True for an expression that the pass can replace by a text where
     a value is read: a text made from code points, at this place, and
     a call to a handler. As the object of `a reference to`, and as a
     target, it is a request that is not sent yet: it stays as it is
     written.
     */
    func isTextRequest(_ value: any Expr?) -> Bool {
        if let node = value as? Specifier {
            return self.place.known.makesText(node)
        }
        return value is HandlerCall
    }

    /** The list that a variable holds, when no other name can reach it yet: see `freshLists`. */
    func freshList(_ value: any Expr?) -> List? {
        guard let variable = value as? Variable else {
            return nil
        }
        return self.freshLists[variable.name.variableKey]
    }

    /**
     Rewrites a chain of `&`, with its operands, and folds every part of
     it whose operands are all proven to be text.

     Such a part is made flat, then literals that touch each other are
     joined:

     ```
     "a" & "b" & x & "c" & "d"     (x is text, value unknown)
       →  "ab" & x & "cd"
     ```

     A part with an operand that is not proven to be text keeps its
     shape. With `l` a list, `l & "c" & "d"` is not `l & "cd"`:

     ```
     "a" & "b" & l & "c" & "d"     →  "ab" & l & "c" & "d"
     ```

     The whole chain is read once. Reading it again at each `&` took a
     time that grew with the cube of its length: 14 seconds for 2,000
     operands.
     */
    func fold(_ expression: Binary) -> any Expr {
        var operands: [any Expr?] = []
        let whole = self.chainSide(expression, &operands)
        return (whole.isText ? self.joined(operands[...]) : whole.side) ?? expression
    }

    /**
     Rewrites one side of a `&`, and tells whether it is proven to be text.

     When it is, its operands are added to `operands`, from left to
     right, a variable with a known text being replaced by that text.
     The `&` nodes of such a side are not kept: the caller joins the
     operands again. When it is not, `operands` is left as it was.

     - Returns: the side, rewritten, and true when it is text.
     */
    func chainSide(_ side: any Expr?, _ operands: inout [any Expr?]) -> (side: any Expr?, isText: Bool) {
        guard
            let node = side as? Binary,
            node.op == .concatenate
        else {
            let operand = self.rewrite(side)
            guard let fact = self.fact(of: operand) else {
                return (operand, false)
            }
            if fact.constant, operand is Variable, self.place.budget.take(fact.value.utf8.count) {
                operands.append(StringLiteral(value: fact.value))
            } else {
                operands.append(operand)
            }
            return (operand, true)
        }
        let start = operands.count
        let leftIsChain = (node.left as? Binary)?.op == .concatenate
        let rightIsChain = (node.right as? Binary)?.op == .concatenate
        let left = self.chainSide(node.left, &operands)
        let middle = operands.count
        let right = self.chainSide(node.right, &operands)
        if left.isText, right.isText {
            return (node, true)
        }
        // One side is not text: this `&` stays, and a side that is a
        // chain of text is folded on its own.
        node.right = right.isText && rightIsChain ? self.joined(operands[middle...]) : right.side
        node.left = left.isText && leftIsChain ? self.joined(operands[start ..< middle]) : left.side
        operands.removeSubrange(start...)
        return (node, false)
    }

    /**
     Builds `a & b & c`, grouped from the left, from operands that are
     all text. Literals that touch each other become one literal.
     */
    func joined(_ operands: ArraySlice<any Expr?>) -> any Expr? {
        var result: any Expr?
        var text = ""
        var hasText = false
        func add(_ operand: any Expr?) {
            result = result == nil ? operand : Binary(op: .concatenate, left: result, right: operand)
        }
        for operand in operands {
            if let literal = operand as? StringLiteral {
                text += literal.value
                hasText = true
                continue
            }
            if hasText {
                add(StringLiteral(value: text))
                (text, hasText) = ("", false)
            }
            add(operand)
        }
        if hasText {
            add(StringLiteral(value: text))
        }
        return result
    }

    /**
     Decides whether an expression is text.

     - Returns: `nil` when this is not proven. If not `nil`, a fact; its
       `constant` flag tells whether the exact text is known.

     Proven text: a string literal, a tracked variable, a chain of `&` over
     text, `x as string|text|Unicode text`, the result of `do shell script`
     (when no handler of the file answers it: see `SharedNames.ownCommands`),
     `quoted form of x`, `POSIX path of x`, the constants `space`, `tab`,
     `linefeed`, `return` and `quote` where the file does not change
     them (see `isTextConstant`), and a text made from code points
     (`character id n`) where the script makes it: see `TextIDs.makesText`.

     The text of a constant is not taken: only its type is used.
     */
    func fact(of expression: any Expr?) -> StringFact? {
        switch expression {
        case let node as StringLiteral:
            return StringFact(value: node.value, constant: true)
        case let node as Variable:
            // A variable with a known number is not text.
            guard case let .text(fact) = self.facts[node.name.variableKey] else {
                return nil
            }
            return fact
        case let node as Binary:
            if node.op == .of, node.left.isKeyword(named: "quoted form", "POSIX path") {
                return StringFact()
            }
            guard
                node.op == .concatenate,
                self.fact(of: node.left) != nil,
                self.fact(of: node.right) != nil
            else {
                return nil
            }
            // A chain whose parts are all known is one literal already: see `fold`. This one has a
            // part that is not known, or a variable whose text the allowance did not let copy:
            // see `StringBudget`. It is text, and its value is not taken.
            return StringFact()
        case let node as Coerce:
            return node.type.isKeyword(named: "string", "text", "Unicode text") ? StringFact() : nil
        case let node as CommandCall:
            return node.isScriptCommand("sysoexec") && !self.place.ownCommands.contains(node.code) ? StringFact() : nil
        case let node as Specifier:
            return node.object.isKeyword(named: "quoted form", "POSIX path") || self.place.known.makesText(node) ? StringFact() : nil
        case let node as Keyword:
            return self.isTextConstant(node) ? StringFact() : nil
        default:
            return nil
        }
    }

    /**
     True when the keyword is a constant of the language that is proven
     to hold text: `space`, `tab`, `linefeed`, `return` or `quote`.

     Two things are needed:

     - The code reads the word as a global (`PushGlobal`). The same
       code as a value is a class, `«class spac»`, and `&` makes a
       list with it.
     - No code of the file can give the constant another value: see
       `SharedNames`.
     */
    func isTextConstant(_ node: Keyword) -> Bool {
        guard node.isGlobal, let constant = node.textConstant else {
            return false
        }
        return !self.place.changedConstants.contains(constant)
    }

    /**
     Updates the facts after `set target to value` (or `copy value to target`).

     Only a plain local variable is tracked: it gets a text, a whole
     number (see `stringInteger`), or a list of literals (see
     `freshLists`). Any other target removes what was known about
     every variable it names:

     ```
     set item 1 of x to …        x
     set {a, {b, c}} to …        a, b and c: each one gets a part of the value
     set {p:a, q:b} to …         a and b
     set a of x to …             x, and a
     ```

     So does an assignment to a blocked variable, or with tracking
     turned off.
     */
    func assign(_ target: any Expr?, _ value: any Expr?, _ scope: StringScope) {
        guard let variable = target as? Variable else {
            for key in target?.namedVariables ?? [] {
                self.facts[key] = nil
                self.freshLists[key] = nil
            }
            return
        }
        let key = variable.name.variableKey
        self.freshLists[key] = nil
        guard
            scope.trackLocals,
            !scope.blocked.contains(key)
        else {
            self.facts[key] = nil
            return
        }
        if let number = stringInteger(value, self.facts) {
            self.facts[key] = .integer(number)
        } else {
            // A text or a number cannot change, so the variable can keep it. A list can
            // change: it is kept apart, and for a short time only. See `freshLists`.
            self.facts[key] = self.fact(of: value).map(StringBinding.text)
            if let list = value as? List, !list.isLinked, list.elements.allSatisfy({ $0 is StringLiteral || $0 is NumberLiteral }) {
                self.freshLists[key] = list
            }
        }
    }
}

extension Handler {
    /**
     Returns the variables whose value must not be tracked in the handler:
     the names of the level (another handler may change them) and the
     globals. A parameter or a `local` with the same name hides a name
     of the level.

     In the run handler of the script, a name with no `local` line is a
     global, and the shared ones are not tracked either. A script
     object has a run handler too, but its names are locals: the
     compiler was asked.

     A key that two names of the file have is never tracked, also for
     a parameter and for a `local`: see `SharedNames.ambiguousKeys`.
     */
    func blockedVariables(_ level: StringLevel) -> Set<String> {
        var blocked = level.names
        blocked.subtract(self.parameters.flatMap(\.names).map(\.variableKey))
        if self.isRunHandler {
            blocked.formUnion(level.shared)
        }
        let (locals, globals) = self.body.declaredVariables
        return blocked.subtracting(locals).union(globals).union(level.ambiguous)
    }
}

extension [any Stmt] {
    /**
     True when a handler lets a local variable be reached from outside its
     normal flow: `a reference to x`, or a nested script object. In that case
     the value of a local can change without a visible assignment.
     */
    var letsLocalsEscape: Bool {
        var found = false
        self.rewriteEveryExpression { expression in
            if expression is Reference || expression is ScriptObject {
                found = true
            }
            return expression
        }
        return found
    }

    /**
     The names declared with `local` and with `global`, in the blocks
     the pass reads: not inside `with transaction`.
     */
    var declaredVariables: (locals: Set<String>, globals: Set<String>) {
        var locals: Set<String> = []
        var globals: Set<String> = []
        func visit(_ statements: [any Stmt]) {
            for statement in statements {
                if let node = statement as? Declaration {
                    let names = node.names.map(\.variableKey)
                    if node.global {
                        globals.formUnion(names)
                    } else {
                        locals.formUnion(names)
                    }
                }
                if !(statement is Transaction) {
                    statement.bodies.forEach(visit)
                }
            }
        }
        visit(self)
        return (locals, globals)
    }
}

extension Name {
    /** The key of the name of a variable: see `String.variableKey`. */
    var variableKey: String {
        self.text.variableKey
    }

    /** The key of the name of a handler in a call: see `String.handlerKey`. */
    var handlerKey: String {
        self.text.handlerKey
    }
}

extension String {
    /**
     The key of a name: two names with one key are one variable.

     In the code of one handler, the compiler takes two names for one
     variable when only the case of the letters A to Z differs. It
     changes no other letter, and it does not put an accent in another
     form:

     ```
     total, Total, |TOTAL|       one variable
     |é|, |É|                    two variables
     |k|, |K|                    two variables, when the second is the kelvin sign (U+212A)
     |é|, |é|                    two variables, when the second is `e` and an accent (U+0301)
     ```

     Swift does more: its lower case of the kelvin sign is `k`, and it
     takes the two forms of `é` for equal texts. So the key is made
     here, and it holds ASCII only: see `nameKey`.

     A file can still store two names with one key here, `foo` and
     `Foo`: the pass tracks no variable with such a key. See
     `SharedNames.ambiguousKeys`.

     The answers were checked with `osascript`, on small scripts that
     only build text.
     */
    var variableKey: String {
        self.nameKey(lowercase: true)
    }

    /**
     The key of the name of a handler in a call: the name letter for
     letter.

     A call reaches a handler when the file stores one name for the
     two. The compiler stores a name without bars in lower case, so
     the case of the letters does not count there. It stores a name
     between bars as it is typed:

     ```
     my joinparts(x), with `on joinParts(x)`     one name: the handler runs
     my foo(x), with `on |Foo|(x)`               two names: error -1708
     my |Foo|(x), with `on Foo(x)`               two names: error -1708
     ```

     The tree has one name for each name that the file stores: the
     name `Foo` is the one between bars, and the parser shows the
     other one as `foo` when the file has the two (see
     `Script.barredNames`). So a call is replaced by a text only when
     the tree has the same name for the call and for the handler.
     */
    var handlerKey: String {
        self.nameKey(lowercase: false)
    }

    /**
     The name in ASCII, so that two keys are equal only when the names
     have the same code points: a character that is not ASCII is
     written `\u{…}` with its number, and `\` is written `\\`.

     - `lowercase`: true to write the letters A to Z in lower case.
     */
    private func nameKey(lowercase: Bool) -> String {
        var key = ""
        for scalar in self.unicodeScalars {
            switch scalar {
            case "\\":
                key += "\\\\"
            case "A" ... "Z" where lowercase:
                key.unicodeScalars.append(Unicode.Scalar(UInt8(scalar.value) + 0x20))
            case _ where scalar.isASCII:
                key.unicodeScalars.append(scalar)
            default:
                key += "\\u{" + String(scalar.value, radix: 16) + "}"
            }
        }
        return key
    }
}

extension Expr {
    /** The keys of all the variables named in the expression, at any depth. */
    var namedVariables: Set<String> {
        var names: Set<String> = []
        _ = self.rewriteWithChildren { expression in
            if let variable = expression as? Variable {
                names.insert(variable.name.variableKey)
            }
            return expression
        }
        return names
    }

    /**
     The expression after the rewrites that need no context:

     - `"a" & "b"` becomes `"ab"`;
     - `ASCII character n` (0 ≤ n ≤ 127) becomes the one-character string.

     Lists are not collapsed on purpose: that would change their shape.
     A text made from code points needs the place of the expression: see
     `StringEnvironment.textOfIDs`.
     */
    var foldedText: any Expr {
        self.foldedText(using: [:])
    }

    /**
     The same rewrites, where `n` can also be a variable with a known
     whole number: see `stringInteger`.

     - `facts`: what is known about the variables.
     */
    func foldedText(using facts: [String: StringBinding]) -> any Expr {
        switch self {
        case let node as Binary:
            if node.op == .concatenate, let left = node.left as? StringLiteral, let right = node.right as? StringLiteral {
                return StringLiteral(value: left.value + right.value)
            }
        case let node as CommandCall:
            if let text = node.asciiCharacter(facts) {
                return StringLiteral(value: text)
            }
        default:
            break
        }
        return self
    }
}

extension CommandCall {
    /**
     True when the call is the Standard Additions command with this event
     code, sent to the script itself (no target, or `me`).
     */
    func isScriptCommand(_ code: EventCode) -> Bool {
        self.code == code && (self.target == nil || self.target is Me)
    }
}

extension any Expr? {
    /**
     True when the expression is a keyword with one of the given names.

     The raw code decides when there is one (its last four bytes). The
     printed `fallback` text is used only for a keyword without a code.
     */
    func isKeyword(named names: String...) -> Bool {
        guard let keyword = self as? Keyword else {
            return false
        }
        let bytes = keyword.code?.bytes ?? []
        let code = bytes.count >= 4 ? Array(bytes.suffix(4)) : bytes
        if let keywordName = stringKeywordNames[String(decoding: code, as: UTF8.self)] {
            return names.contains { $0.lowercased() == keywordName.lowercased() }
        }
        if keyword.code != nil {
            return false
        }
        return names.contains { $0.lowercased() == keyword.fallback.lowercased() }
    }
}

extension Keyword {
    /**
     The word of the keyword when it is one of the constants of the
     language that hold text. If not, `nil`.
     */
    var textConstant: String? {
        textConstants.first { Optional(self).isKeyword(named: $0) }
    }
}

/** The constants of the language that hold text, by their word. */
let textConstants = ["space", "tab", "linefeed", "return", "quote"]

/** The names of the keywords the pass knows, by their code. */
let stringKeywordNames: [String: String] = [
    "strq": "quoted form",
    "psxp": "POSIX path",
    "spac": "space",
    "tab ": "tab",
    "lnfd": "linefeed",
    "ret ": "return",
    "quot": "quote",
    "cha ": "character",
    "TEXT": "string",
    "ctxt": "text",
    "utxt": "Unicode text",
    "ID  ": "id",
    "pcnt": "contents",
    "leng": "length",
    "rslt": "result",
]
