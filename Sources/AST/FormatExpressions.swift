import Extensions
import Terminology

extension SourceFormatter {
    /**
     Prints an expression.

     `place` is the level that the place of the expression asks for
     (see `Precedence`). An expression with a lower level is put in
     parentheses:

     ```
     set x to count y           .statement    nothing has parentheses
     {(count y), a or b}        .value        a command call has them
     (a or b) and c             .and          `or` has them too
     ```

     This function calls itself for each expression inside another one,
     so it is kept small: it only finds the kind of the node. A node
     with nothing inside it is printed by `value`.
     */
    func expr(_ expression: any Expr?, _ place: Precedence = .value) -> SourceText {
        // The object that the source names once: see `unnamed`.
        if let unnamed = self.unnamed, expression === unnamed {
            return SourceText("it", .keyword)
        }
        if let expression, expression.hasArticle, expression !== self.withoutArticle, place != .negation, place != .term {
            return SourceText(syntax: "the") + " " + self.bare(expression, place)
        }
        return switch expression {
        case let node as List:
            (node.isLinked ? "[" : "{") + node.elements.map { self.expr($0) }.joined(separator: ", ") + (node.isLinked ? "]" : "}")
        case let node as Record:
            "{" + node.fields.map { self.field($0) }.joined(separator: ", ") + "}"
        case let node as Unary:
            self.unary(node, place)
        case let node as Binary:
            self.binary(node, place)
        case let node as Coerce:
            self.coerce(node, place)
        case let node as DefaultedPattern:
            self.expr(node.pattern) + " : " + self.expr(node.value)
        case let node as GetExpr:
            self.wrap("get " + self.expr(node.value), .value, in: place)
        case let node as Reference:
            // It takes all that follows: `a reference to x + y` is a
            // reference to the sum. So it is bare only where a value ends.
            self.wrap("a reference to " + self.referenced(node.value), .value, in: place)
        case let node as CopyExpr:
            .raw("«copy»") + " " + self.expr(node.value, .term)
        case let node as CommandCall where node.isTold:
            self.toldCommand(node)
        case let node as CommandCall:
            self.wrap(self.commandCall(node), .statement, in: self.startsWithAvoidedWord(node) ? .term : place)
        case let node as LabeledCall:
            self.wrap(self.labeledCall(node), .statement, in: place)
        case let node as HandlerCall:
            if self.isInterleaved(node) {
                self.wrap(self.handlerCall(node), .statement, in: self.insideRepeatWith ? .value : place)
            } else {
                self.handlerCall(node)
            }
        case let node as Specifier:
            self.specifier(node)
        case let node as ScriptObject:
            self.scriptObject(node, 0)
        case let node as ContinueExpr:
            self.wrap(self.continueCall(node), .statement, in: place)
        case let node as Whose:
            self.whose(node, place)
        default:
            self.value(expression)
        }
    }

    /**
     Prints an expression without the word `the` that the source has
     before it (`Expr.hasArticle`). The expressions inside it keep
     theirs.

     The stored source of an editable script keeps the word, and the
     code does not have it. The compiler was asked where the word
     changes nothing: before every kind of expression, in every place
     of a statement, but in three places.

     ```
     -the x                 does not compile
     item the y of x        is `item (y of x)`: after the class, the word takes all that follows
     the get x              does not compile
     ```

     So the word is not printed after a minus sign, nor where the
     source wants one term (see `term`, `selector`), and a `get` has
     none. `expr` prints it everywhere else.
     */
    func bare(_ expression: any Expr?, _ place: Precedence = .value) -> SourceText {
        var inner = self
        inner.withoutArticle = expression
        return inner.expr(expression, place)
    }

    /** Prints an expression that has no other expression inside it. */
    func value(_ expression: any Expr?) -> SourceText {
        switch expression {
        case nil, is MissingLiteral:
            SourceText("missing value", .type)
        case let node as StringLiteral:
            node.value.stringExpression
        case let node as NumberLiteral:
            node.isReal ? node.real.realText : SourceText(String(node.integer), .number)
        case let node as BooleanLiteral:
            SourceText(node.value ? "true" : "false", .constant)
        case let node as DateLiteral:
            // The tool wrote the text of the date: see `PieceKind.date`.
            SourceText("date", .type) + " " + node.value.stringLiteral(.date)
        case let node as RawDataLiteral:
            .raw("«data ") + node.type.bytes.rawCodeText + .raw(node.data.hex.uppercased() + "»")
        case let node as OpaqueLiteral:
            .raw("«unsupported runtime data type \(node.runtimeType): \(node.data.hex)»")
        case let node as Keyword:
            self.keyword(node, in: node.isGlobal ? .word : .value)
        case let node as Variable:
            self.variable(node)
        case let node as Application:
            SourceText("application", .type) + " " + node.name.stringLiteral
                + (node.machine.map { " of " + SourceText("machine", .type) + " " + $0.stringLiteral } ?? SourceText())
        case let node as ScriptLibrary:
            "script " + node.name.stringLiteral
        case is Me:
            SourceText("me", .keyword)
        case is It:
            SourceText("it", .keyword)
        case is CurrentApplication:
            SourceText("current application", .constant)
        case let node as CommandWord:
            self.commandTarget(node, of: nil)
        default:
            .raw("«unsupported " + (expression?.nodeName ?? "nothing") + "»")
        }
    }

    /**
     Prints a term given by its code. The word comes from the
     terminology; without a word, the raw form is printed:

     ```
     four    name            «class pnam»
     eight   yes             «constant savoyes »
     other                   «constant 4142434445»
     ```

     The two kinds do not share their words. A code of four bytes is a
     class or a property, and a code of eight bytes is an enumerator: the
     compiler makes another value from each. So the name of a class is
     never printed for an enumerator, or the other way round, even when
     both have the same four letters:

     ```
     «constant ****msng»     not `missing value`, which is «class msng»
     «class Kclk»            not `caps lock down`, which is «constant ****Kclk»
     ```

     Apple's tools print these two raw forms too.
     */
    func keyword(_ node: Keyword, in place: KeywordPlace = .word) -> SourceText {
        if node.isGlobal, case let .four(code)? = node.code, self.keepsCode(node, code) {
            return code.rawProperty
        }
        if node.keepsCode, case let .four(code)? = node.code {
            return code.rawClass
        }
        let word = self.word(of: node, in: place)
        // In the place of a name, a word that names a variable would
        // make one: `on f(quote)`. The constant keeps its code there.
        if node.isInPattern, let word, self.terms?.isVariableWord(word) == true, let code = node.code {
            return self.rawForm(of: code)
        }
        // A class whose word the compiler reads as something else keeps its code.
        if place != .word, let word, case let .four(code)? = node.code,
           self.terms?.isNotClassWord(word, for: code, alone: place == .value) == true
        {
            return code.rawClass
        }
        guard let word else {
            // A global whose word is read as something else here: `tab`
            // is a class inside `tell application "Safari"`. The raw
            // form of a property is compiled to the global.
            if node.isGlobal, case let .four(code)? = node.code {
                return code.rawProperty
            }
            return node.code.map { self.rawForm(of: $0) } ?? .raw("«constant »")
        }
        return SourceText(word, self.kind(of: node, word, in: place))
    }

    /**
     True for a global of the language whose word does not compile to
     the code that reads it. Thirteen codes are globals: the compiler
     was asked for the raw property of every word of the language, and
     for these it writes `PushGlobal`, not a property of `it`:

     ```
     AppleScript, result, pi, tab, space, quote, linefeed, return,
     minutes, hours, days, weeks, and the code 'scnd'
     ```

     Two of them have no word that is the global in every place:

     * **`seconds`:** The word is a class, the unit of a duration, and
       the compiler stores a class for it. Only `«property scnd»` is
       the global. So a global whose word names a class keeps its
       code.
     * **`return`:** The compiler reads the raw form as it reads a
       property, with `GetData`. It does not read the word:

       ```
       return {return, 1}             PushGlobal 'ret '
       return {«property ret », 1}    PushGlobal 'ret ', GetData
       ```

       `set` and `copy` read the value that they take, so the two
       forms compile to the same code there (see `State.assignPending`).
       A variable named `return` is read the same way (see `variable`).

       In the place of a part of an object, the word has a `Pop`
       before it, and the raw form has none, like the other globals
       (see `Keyword.isPart`):

       ```
       text 1 thru return of x              GCSwap, Pop, PushGlobal 'ret '
       text 1 thru «property ret » of x     GCSwap, PushGlobal 'ret '
       ```
     */
    func keepsCode(_ node: Keyword, _ code: Code4) -> Bool {
        (code == returnCode && (node.isRead || node.isPart)) || self.terms?.isClass(code) == true
    }

    /**
     What the word of a term is, for a reader. The dictionary tells it,
     not the place of the word:

     ```
     «value too large»      raw         a mark of the tool
     yes, ask               constant    a code of eight bytes: an enumerator
     window, text, version  type        a code of four bytes that names a class
     missing value, null    type        the classes `msng` and `null`
     name, length, pi, tab  property    a code of four bytes that names a property
     ```

     Apple's formatter gives a word its style the same way. So a word
     has one kind in every place: `version` is a type also in
     `version of x`, and `pi` is a property.
     */
    func kind(of node: Keyword, _ word: String, in place: KeywordPlace) -> PieceKind {
        if word.hasPrefix("«") {
            return .raw
        }
        switch node.code {
        case .eight?:
            return .constant
        case let .four(code)?:
            return self.kind(of: code, in: place)
        case .other?, nil:
            return place == .word ? .property : .type
        }
    }

    /**
     The kind of the word of a code of four bytes: a `type` for a class
     and a `property` for a property, as the dictionaries declare the
     code (`Registry.isClass`). Where they do not tell, the place of the
     word tells: a property is named (`KeywordPlace.word`), or a class.
     */
    func kind(of code: Code4, in place: KeywordPlace = .word) -> PieceKind {
        switch self.terms?.isClass(code) {
        case true?: .type
        case false?: .property
        case nil: place == .word ? .property : .type
        }
    }

    /**
     Prints what names a property, or labels a value: a term given by
     its code is printed with its word (`KeywordPlace.word`).
     */
    func propertyTerm(_ expression: any Expr?, _ place: Precedence = .reference) -> SourceText {
        (expression as? Keyword).map { self.keyword($0) } ?? self.expr(expression, place)
    }

    /**
     Prints what names a class: the class of items in a specifier, or
     the type after `as` (`KeywordPlace.type`).
     */
    func classTerm(_ expression: any Expr?, _ place: Precedence = .value) -> SourceText {
        (expression as? Keyword).map { self.keyword($0, in: .type) } ?? self.expr(expression, place)
    }

    /**
     The word of a term given by its code, or `nil` when no dictionary
     here has a word that the compiler reads as this term in this
     place.

     A code can have two words, one for the class and one for the
     property (see `Registry.classTerm`). And inside a `tell` block,
     the application can read the word of a property as something
     else (see `Registry.isNotPropertyWord`): the property then has no
     word there.
     */
    func word(of node: Keyword, in place: KeywordPlace = .word) -> String? {
        // A word that the compiler would read with the word before it is not written: see `readable`.
        self.knownWord(of: node, in: place).flatMap { self.isAvoided($0) ? nil : $0 }
    }

    /** The word of `word(of:in:)`, in any statement. */
    func knownWord(of node: Keyword, in place: KeywordPlace) -> String? {
        if !node.fallback.isEmpty {
            // A word that the tool has for a code with no dictionary: `running`, `path`.
            // An application can read it as something else, like any word of a property.
            if place == .word, case let .four(code)? = node.code, self.terms?.isNotPropertyWord(node.fallback, for: code) == true {
                return nil
            }
            return node.fallback
        }
        switch node.code {
        case let .four(code)?:
            return place == .word ? self.propertyWord(code) : self.terms?.classTerm(code)
        case let .eight(constant)?:
            // The whole code is tried first, then its second half alone.
            let word = self.terms?.constant(constant) ?? self.terms?.enumeration(constant.second)
            // An application can read the word as something else: a property, or another enumerator.
            return word.flatMap { self.terms?.isNotEnumeratorWord($0, for: constant) == true ? nil : $0 }
        case .other?, nil:
            return nil
        }
    }

    /** The word that names the property with `code` here, or `nil` when no word here is read as this property. */
    func propertyWord(_ code: Code4) -> String? {
        guard let word = self.terms?.term(code), self.terms?.isNotPropertyWord(word, for: code) != true else {
            return nil
        }
        return word
    }

    /** The raw form of a code: `«class pnam»`, `«constant savoyes »`, `«constant 4142434445»`. */
    func rawForm(of code: KeywordCode) -> SourceText {
        switch code {
        case let .four(code):
            code.rawClass
        case let .eight(constant):
            .raw("«constant ") + constant.first.bytes.rawCodeText + constant.second.bytes.rawCodeText + .raw("»")
        case let .other(bytes):
            .raw("«constant " + bytes.hex + "»")
        }
    }

    /**
     Prints the name of a variable. A name of the script author is
     printed by `name`. A name that the compiler stored as a code is
     the word that names the variable here, or the raw form of the
     code, which compiles everywhere:

     ```
     on join(quote, «property zzzz»)
     ```

     A word is known for the words of the language and of Standard
     Additions (see `Registry.variableWord`). It keeps the kind that
     the dictionary gives it: in `on join(quote, name)` the two words
     are properties, as Apple's formatter shows them.

     The word `return` is one case apart. The compiler reads the value
     of every other such variable where it reads a property (`GetData`),
     and it does so for the raw form of this one, but not for the word:

     ```
     set x to return             the variable is not read
     set x to «property ret »    the variable is read
     ```

     - `code`: the code that names the variable, when it has one.
     - `isRead`: the compiler read the value of the variable.
     */
    func variable(_ name: String, code: Code4?, isRead: Bool = false) -> SourceText {
        guard let code else {
            return self.name(name)
        }
        if code == returnCode, isRead {
            return code.rawProperty
        }
        guard let word = self.terms?.variableWord(code), !self.isAvoided(word) else {
            return code.rawProperty
        }
        return SourceText(word, self.kind(of: code))
    }

    func variable(_ node: Variable) -> SourceText {
        self.variable(node.name, code: node.code, isRead: node.isRead)
    }

    /**
     Prints one field of a record: `label:value`. A label that is text
     is a user word, and is printed as an identifier. It is a variable,
     as it is where the script reads the field: `total of r`.
     */
    func field(_ field: RecordField) -> SourceText {
        var label = self.propertyTerm(field.label, .value)
        if let text = field.label as? StringLiteral {
            label = self.name(text.value)
        }
        return label + ":" + self.expr(field.value)
    }

    /** Puts `text` in parentheses when its level is lower than what its place asks for. */
    func wrap(_ text: SourceText, _ level: Precedence, in place: Precedence) -> SourceText {
        level < place ? "(" + text + ")" : text
    }

    /**
     Prints `object whose test`. The test takes all that follows, so
     with an operator the whole has parentheses:
     `(every item of x whose n = 1) as text`.

     As the container of something it has parentheses too. Without
     them the text is another tree, the one the compiler makes for a
     filter on the whole reference:

     ```
     name of (every file whose n = 1)     the name of each file that passes
     name of every file whose n = 1       a filter on `name of every file`
     ```
     */
    func whose(_ node: Whose, _ place: Precedence) -> SourceText {
        self.wrap(self.expr(node.object) + " whose " + self.expr(self.test(node.predicate)), .value, in: place)
    }

    /**
     Returns the test of a filter as the source says it. In each side
     of a comparison, the word `it` names the tested object. So the
     target of the block gets a `get` there (see `gettingTarget`):

     ```
     every item of x whose name = it              the tested object
     every item of x whose name = (get it)        the target of the block
     ```

     `and`, `or` and `not` join comparisons. A test with no such side
     is returned as it is.
     */
    func test(_ predicate: any Expr?) -> (any Expr)? {
        switch predicate {
        case let node as Unary where node.op == .not:
            let value = self.test(node.value)
            return value === node.value ? node : Unary(op: .not, value: value)
        case let node as Binary where node.op == .and || node.op == .or:
            let (left, right) = (self.test(node.left), self.test(node.right))
            return left === node.left && right === node.right ? node : Binary(op: node.op, left: left, right: right)
        case let node as Binary:
            let left = self.gettingTarget(node.left, unless: \.isTested)
            let right = self.gettingTarget(node.right, unless: \.isTested)
            return left == nil && right == nil ? node : Binary(op: node.op, left: left ?? node.left, right: right ?? node.right)
        default:
            return predicate
        }
    }

    /**
     Prints what `a reference to` points at. The compiler stores a
     variable `x` there as `x of me`, and the source has only the name.

     The word `return` there is stored the same way, as `return of
     me`. So the global with that code keeps its raw form, which is
     the global (see `keepsCode`).
     */
    func referenced(_ value: any Expr?) -> SourceText {
        if let node = value as? Specifier, node.kind == .property, node.container is Me, let name = node.object as? Variable {
            return self.variable(name)
        }
        if let global = value as? Keyword, global.isGlobal, global.code == .four(returnCode) {
            return returnCode.rawProperty
        }
        return self.expr(value, .term)
    }

    /** Prints `continue call`, without parentheses around it. */
    func continueCall(_ node: ContinueExpr) -> SourceText {
        "continue " + (node.call == nil ? .raw("«unresolved»") : self.expr(node.call, .statement))
    }

    /**
     Prints `not x` or `-x`.

     The operand of `not` is always one term: `not (a = b)` is easier to
     read than `not a = b`, which means the same.
     */
    func unary(_ node: Unary, _ place: Precedence) -> SourceText {
        if node.op == .not {
            if let text = self.negated(node) {
                return self.wrap(text, .comparison, in: place)
            }
            return self.wrap("not " + self.expr(node.value, .term), .not, in: place)
        }
        // A minus sign can only be put in front of a name or a number:
        // `-item 3 of x` and `-f(x)` do not compile. And two minus
        // signs start a comment: the opposite of -5 is `-(-5)`.
        let text = self.bare(node.value)
        if node.value is Variable || node.value is NumberLiteral, !text.text.hasPrefix("-") {
            return "-" + text
        }
        return "-(" + text + ")"
    }

    /**
     Prints `left op right`.

     The right side asks for more than the level of the operator. The
     left side asks for the level itself when the operator groups from
     the left (see `groupsFromLeft`), and for more when it does not:

     ```
     a - b - c        `(a - b) - c` needs no parentheses
     a - (b - c)      the right side asks for more than `-`
     (a = b) = c      both sides ask for more than `=`
     ```
     */
    func binary(_ node: Binary, _ place: Precedence) -> SourceText {
        let level = node.op.precedence
        if let text = self.runningTest(node) {
            return self.wrap(text, level, in: place)
        }
        var left = node.left
        var right = node.right
        if node.op == .and || node.op == .or {
            left = left?.withoutBooleanCoercion
            right = right?.withoutBooleanCoercion
        }
        if let words = self.comparisonWords(node.op, node.wording) {
            // `a is in b` is `b contains a`.
            let isTurned = node.op == .contains
            if let text = self.comparison(isTurned ? right : left, words, isTurned ? left : right, of: node.op) {
                return self.wrap(text, level, in: place)
            }
        }
        let text = self.operand(left, node.op.groupsFromLeft ? level : level.next, of: node.op, isRight: false) + " "
            + SourceText(syntax: node.op.rawValue) + " " + self.operand(right, level.next, of: node.op, isRight: true)
        return self.wrap(text, level, in: place)
    }

    /**
     The words of a comparison that the source wrote in another form
     than the one of the code alone (see `ComparisonWording`), or
     `nil` when the stored source gives none, or one that this
     comparison does not have.
     */
    func comparisonWords(_ op: BinaryKind, _ wording: ComparisonWording?) -> String? {
        switch (op, wording) {
        case (.equal, .words): "is equal to"
        case (.equal, .short): "is"
        case (.notEqual, .words): "is not equal to"
        case (.notEqual, .other): "is not"
        case (.less, .words): "is less than"
        case (.less, .other): "is not greater than or equal to"
        case (.less, .order): "comes before"
        case (.greater, .words): "is greater than"
        case (.greater, .other): "is not less than or equal to"
        case (.greater, .order): "comes after"
        case (.lessEqual, .words): "is less than or equal to"
        case (.lessEqual, .other): "is not greater than"
        case (.lessEqual, .order): "does not come after"
        case (.greaterEqual, .words): "is greater than or equal to"
        case (.greaterEqual, .other): "is not less than"
        case (.greaterEqual, .order): "does not come before"
        case (.startsWith, .other): "begins with"
        case (.contains, .words): "is in"
        default: nil
        }
    }

    /**
     Prints a comparison with words between its two sides, or returns
     `nil` when the words would not be read as they are printed.

     The compiler was asked: each form of `ComparisonWording` compiles
     to the same code as the sign. But words can be read with the word
     that follows them, or with the one before:

     ```
     a is running        the test of an application, not `a = running`
     a is not b          `a ≠ b`, not `a = (not b)`: the printer writes these parentheses
     a is in b           `b contains a`, not `a = in …`
     ```

     So a right side that starts with such a word keeps the sign, and
     so does a left side whose last word starts a longer word of a
     dictionary with the first word of the operator.
     */
    func comparison(_ left: any Expr?, _ words: String, _ right: any Expr?, of op: BinaryKind) -> SourceText? {
        let level = op.precedence
        let before = self.operand(left, level.next, of: op, isRight: false)
        let after = self.operand(right, level.next, of: op, isRight: true)
        let next = after.text.prefix { $0.isLetter }.lowercased()
        if wordsAfterComparison.contains(next) {
            return nil
        }
        let first = String(words.prefix { $0 != " " })
        let last = String(String(before.text.reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }).reversed())
        if !last.isEmpty, self.terms?.isContinued(last, by: first) == true {
            return nil
        }
        return before + " " + SourceText(syntax: words) + " " + after
    }

    /**
     Prints `a does not contain b` for `not (a contains b)`, where the
     source wrote the `not` inside the operator (`Unary.isJoined`), or
     returns `nil` for any other `not`.

     ```
     a does not contain b         not (a contains b)
     a is not in b                not (b contains a), written `a is in b`
     a does not start with b      not (a starts with b)
     a does not end with b        not (a ends with b)
     ```

     The compiler was asked: the two forms are the same code. The
     stored source keeps no other form: for `a does not begin with b`,
     Apple's tools print `a does not start with b`.
     */
    func negated(_ node: Unary) -> SourceText? {
        guard node.isJoined, let test = node.value as? Binary else {
            return nil
        }
        switch (test.op, test.wording) {
        case (.contains, .words):
            return self.comparison(test.right, "is not in", test.left, of: test.op)
        case (.contains, nil):
            return self.comparison(test.left, "does not contain", test.right, of: test.op)
        case (.startsWith, _):
            return self.comparison(test.left, "does not start with", test.right, of: test.op)
        case (.endsWith, nil):
            return self.comparison(test.left, "does not end with", test.right, of: test.op)
        default:
            return nil
        }
    }

    /**
     Prints one side of the operation `op`.

     Apple's tools write parentheses around some operands of an
     arithmetic operator (`+ - * / div mod ^`) that the compiler does not
     need. The printer writes the same, so that its source is printed
     unchanged by them:

     ```
     (name of x) + 1         a reference, on each side (see `isReference`)
     (my size()) * 2
     2 * (size())            a call or a power, on the right of
     2 * (a ^ b)             `* / div mod ^`
     name of x & "!"         no parentheses with the other operators
     ```

     They do the same for a coercion beside `contains`, `starts with`
     and `ends with`, on each side. The compiler reads `as` first there
     with or without them, but their printer has `as` below these three:

     ```
     a contains (b as text)       typed as `a contains b as text`
     (a as text) starts with b
     a = b as text                no parentheses with `=` and `<`
     ```
     */
    func operand(_ expression: any Expr?, _ place: Precedence, of op: BinaryKind, isRight: Bool) -> SourceText {
        let text = self.expr(expression, place)
        if op == .contains || op == .startsWith || op == .endsWith, expression is Coerce {
            return "(" + text + ")"
        }
        guard op.isArithmetic else {
            return text
        }
        if self.isReference(expression) {
            return "(" + text + ")"
        }
        // On the right of `* / div mod ^`: a call, and a power.
        if isRight, op != .add, op != .subtract {
            if let call = expression as? HandlerCall, !self.isInterleaved(call) {
                return "(" + text + ")"
            }
            if let power = expression as? Binary, power.op == .power, !text.text.isParenthesized {
                return "(" + text + ")"
            }
        }
        return text
    }

    /**
     Prints an expression where the source wants one term: an end of a
     range, an argument written after a colon. A name, a number, a text
     or a list is written as it is. Anything else is in parentheses, as
     Apple's tools write it:

     ```
     items i thru (count of x)
     x's setValue:(missing value) forKey:(name of y)
     ```
     */
    func term(_ expression: any Expr?) -> SourceText {
        switch expression {
        case is Variable, is StringLiteral, is NumberLiteral, is BooleanLiteral, is List, is Record, is Me, is It:
            return self.bare(expression)
        default:
            let text = self.expr(expression, .term)
            return text.text.isParenthesized ? text : "(" + text + ")"
        }
    }

    /**
     True for an expression that names something inside something else,
     or that is asked to another object:

     ```
     name of x      item 1 of x     x's size()      application "Finder"
     item 1         window id 7     my size()       script "Tools"
     ```

     `name`, `every item` and `items 1 thru 2` alone, with no container
     written, are not: Apple's tools print them bare.
     */
    func isReference(_ expression: any Expr?) -> Bool {
        switch expression {
        case is Application, is ScriptLibrary:
            true
        case let node as Specifier:
            switch node.kind {
            case .index, .key, .beginning, .end, .before, .after:
                true
            default:
                (node.container != nil && !(node.container is It)) || self.needsIts(node)
            }
        case let node as HandlerCall:
            node.target != nil && !self.isInterleaved(node)
        case let node as Binary:
            node.op == .of
        default:
            false
        }
    }

    /**
     Prints `value as type`. The type is one term: what comes after it
     is never read as a part of the type.
     */
    func coerce(_ node: Coerce, _ place: Precedence) -> SourceText {
        self.wrap(self.expr(node.value, .coercion) + " as " + self.classTerm(node.type, .term), .coercion, in: place)
    }

    /**
     Prints `application "X" is running`. The compiler stores it as a
     comparison of the property `running` with `true`.

     - Returns: `nil` when the operation is not this test.
     */
    func runningTest(_ node: Binary) -> SourceText? {
        guard
            node.op == .equal || node.op == .notEqual,
            (node.right as? BooleanLiteral)?.value == true,
            let property = node.left as? Specifier,
            property.kind == .property,
            (property.object as? Keyword)?.code == .four("prun"),
            let target = property.container as? Application
        else {
            return nil
        }
        // `running` is the word of the property, as in `running of x`.
        return self.expr(target, .reference) + (node.op == .equal ? " is " : " is not ") + SourceText("running", .property)
    }
}

extension Expr {
    /**
     The value without `as boolean` around it: `(x as boolean)` gives `x`.
     A coercion of nothing gives `nil`.
     */
    var withoutBooleanCoercion: any Expr? {
        var value: any Expr? = self
        while let coerce = value as? Coerce, let keyword = coerce.type as? Keyword, keyword.code == .four("bool") {
            value = coerce.value
        }
        return value
    }
}

/**
 Where a term given by its code stands. The compiler does not read a
 word the same way in each place, so the printer does not write it the
 same way (see `SourceFormatter.keyword`):

 ```
 word     the name of a property, a label, a global     name of x, {name:1}, quote
 type     the class of items, the type after `as`       every item of x, x as text
 value    a class that is a value by itself             set x to text
 ```

 A word that names a property is only right in the first place. In the
 two others the code is the class, and it is written as a code:
 `x as «class pnam»`, `set x to «class quot»`.

 The place does not give the kind of the word: the dictionary does.
 Only for a word that the dictionaries do not declare as a class or as a
 property, the place tells (see `SourceFormatter.kind`).
 */
enum KeywordPlace {
    case word
    case type
    case value
}

/**
 The words that a comparison written with words is read with, when
 one of them starts its right side: `is not`, `is in`, `is equal to`,
 `is less than`, `is greater than`, `is contained by`, `is running`,
 `in front of`, `in back of`. See `SourceFormatter.comparison`.
 */
let wordsAfterComparison: Set<String> = ["back", "contained", "equal", "equals", "front", "greater", "in", "less", "not", "or", "running", "than", "to"]

/** The code of the word `return`: see `SourceFormatter.variable`. */
let returnCode: Code4 = "ret "
