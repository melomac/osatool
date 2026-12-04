import Extensions
import Terminology

extension SourceFormatter {
    /**
     Prints an object specifier: what is asked for, then ` of container`.

     ```
     property    name of x                  beginning   beginning of x
     index       item 3 of x                end         end of x
     key         window id 7 of x           every       every item of x
     range       items 2 thru 4 of x        middle      middle item of x
     before      window before window 2     some        some item of x
     after       window after window 1
     ```
     */
    func specifier(_ node: Specifier) -> SourceText {
        // `application id "x"` is stored with `of me`, which the source does not have.
        if node.applicationName != nil, !self.isNamedApplicationInContainer(node) {
            return self.specifier(node.withoutContainer)
        }
        // `application "Finder" of it`: without the container, the compiler stores one value.
        if let container = node.container, container is It, self.isNamedApplicationInContainer(node) {
            return self.specifier(node.withoutContainer) + " of " + self.expr(container, .reference)
        }
        return switch node.kind {
        case .range:
            self.inContainer(self.rangeClass(node.object) + " " + self.rangeBounds(node), node)
        case .index:
            self.inContainer(self.classTerm(node.object, .reference) + " " + self.selector(node.from), node)
        case .key:
            self.keySpecifier(node)
        case .property:
            if let word = node.object as? CommandWord {
                self.commandTarget(word, of: node.container)
            } else if let raw = self.rawPluralProperty(node) ?? self.rawTargetProperty(node) {
                self.inContainer(raw, node)
            } else if self.needsIts(node) {
                "its " + self.propertyTerm(node.object)
            } else {
                self.inContainer(self.propertyTerm(node.object), node)
            }
        case .every:
            self.inContainer(self.isBarePlural(node) ? self.classTerm(node.object) : "every " + self.classTerm(node.object), node)
        case .before:
            self.relativeClass(node) + "before " + self.expr(node.container, .reference)
        case .after:
            self.relativeClass(node) + "after " + self.expr(node.container, .reference)
        case .beginning:
            "beginning of " + self.expr(node.container, .reference)
        case .end:
            "end of " + self.expr(node.container, .reference)
        case .middle:
            self.inContainer("middle " + self.classTerm(node.object), node)
        case .some:
            self.inContainer("some " + self.classTerm(node.object), node)
        }
    }

    /**
     True for an application that is given by a plain name and that
     has `me` or `it` as its container in the code. The source had
     this container: for a plain name alone, the compiler stores one
     value and makes no code.

     ```
     application "Finder"                  one value, no code
     application "Finder" of me            code, written so in the source
     application "/path/Finder.app"        code with `me`, which the source does not have
     application id "com.apple.finder"     code with `me`, which the source does not have
     ```

     A name with `/` or `:` is a path.
     */
    func isNamedApplicationInContainer(_ node: Specifier) -> Bool {
        guard
            node.container is Me || node.container is It,
            node.kind == .index || (node.kind == .key && node.keyName == "named"),
            (node.object as? Keyword)?.code == .four("capp"),
            let name = (node.from as? StringLiteral)?.value
        else {
            return false
        }
        return !name.contains("/") && !name.contains(":")
    }

    /**
     Prints the target of `copy` or `set` that is named by the word of
     a command (see `CommandWord`). The word is printed as in a call:
     with the word of the dictionary, or with its raw form.

     ```
     copy x to duplicate
     copy x to «event abcdefgh» of y
     ```

     The compiler stores no container for the word alone. So a
     container is always printed, `it` too: `duplicate of it` and
     `duplicate` do not compile to the same code.
     */
    func commandTarget(_ word: CommandWord, of container: any Expr?) -> SourceText {
        // As in `commandCall`: the events of `get` and `set` have no word.
        let isRawOnly = word.code == "coregetd" || word.code == "coresetd"
        let name = isRawOnly ? "" : word.name.isEmpty ? self.terms?.command(word.code)?.name ?? "" : word.name
        let text = name.isEmpty ? word.code.rawEvent : SourceText(name, .command)
        guard let container else {
            return text
        }
        return text + " of " + self.expr(container, .reference)
    }

    /**
     Prints the target of `set`. A target named by the word of a
     command has parentheses, in the statement itself: without them the
     compiler reads a call to the command. In a pattern it needs none.

     ```
     set (duplicate) to x          not `set duplicate to x`
     set (duplicate of y) to x
     set {duplicate, y} to x
     ```
     */
    func setTarget(_ target: any Expr?) -> SourceText {
        let text = self.expr(target)
        if (target as? Specifier)?.object is CommandWord {
            return "(" + text + ")"
        }
        return text
    }

    /**
     True for a property of `it` that must be written `its name`, and
     not with the word alone. In a `tell` block:

     ```
     n            a variable of the script      its n            a property of the target
     container    the class named `container`   its container    a property of the target
     pi           a global of AppleScript       its pi           a property of the target
     name         the property, both ways
     ```

     So `its` is kept for a word of the user, and for a word that the
     compiler reads as something else when it is alone: the name of a
     class, or a global of AppleScript (see
     `Registry.isNotPropertyAlone`).
     */
    func needsIts(_ node: Specifier) -> Bool {
        guard
            node.kind == .property,
            node.container is It
        else {
            return false
        }
        if node.object is Variable {
            return true
        }
        if let keyword = node.object as? Keyword, case let .four(code)? = keyword.code {
            return self.terms?.isNotPropertyAlone(code, printedAs: keyword.fallback.isEmpty ? nil : keyword.fallback) == true
        }
        return false
    }

    /**
     True for `every text of x`, which is printed `text of x`: the name
     of the class is also its plural (see `Registry.isOwnPlural`), so
     the compiler reads the short form the same way, and it is the form
     people write. Without a container the word alone is the class, and
     `every` stays.

     `every` also stays for `text` before a constant. There the
     compiler reads the word as the class, and it stores a reference
     with no code (see `Registry.isClassOfConstant`):

     ```
     every text of "abc"      MakeObjectAlias every
     text of "abc"            a stored reference: the class `text` of "abc"
     ```
     */
    func isBarePlural(_ node: Specifier) -> Bool {
        guard
            let container = node.container,
            !(container is It),
            let keyword = node.object as? Keyword,
            keyword.fallback.isEmpty,
            case let .four(code)? = keyword.code
        else {
            return false
        }
        if self.terms?.isClassOfConstant(code) == true, self.isConstant(container) {
            return false
        }
        return self.terms?.isOwnPlural(code) == true
    }

    /**
     True for a value that the compiler knows when it reads the source:
     a text, a number, a date, a constant, `current application`, an
     application, a reference that the file stores. Any expression
     that code works out is not one: a variable, `me`, a list, a call.

     Two forms are code, but the compiler knows their value where it
     looks for a constant. They are the forms that the source writes
     with no `of me` (see `specifier` and `keySpecifier`):

     ```
     application id "com.apple.finder"
     character id 65
     ```
     */
    func isConstant(_ expression: any Expr) -> Bool {
        switch expression {
        case is StringLiteral, is NumberLiteral, is BooleanLiteral, is MissingLiteral, is DateLiteral, is RawDataLiteral, is OpaqueLiteral,
             is CurrentApplication, is Application:
            true
        case let node as Keyword:
            !node.isGlobal
        case let node as Specifier where node.isStored:
            true
        case let node as Specifier where node.applicationName != nil:
            !self.isNamedApplicationInContainer(node)
        case let node as Specifier:
            node.kind == .key && node.container is Me && (node.object as? Keyword)?.code.map(textClasses.contains) == true
        default:
            false
        }
    }

    /**
     Returns the raw form of a property whose code is a class that is
     its own plural, or `nil` for any other property. The compiler
     reads the word as the plural, so the word cannot name the property:

     ```
     «property ctxt» of x     the property
     text of x                every text of x
     ```

     A reference that the file stores is the exception. The compiler
     made it from the word before a constant, and the raw form before
     a constant is code (see `isBarePlural`):

     ```
     text of "abc"                a stored reference
     «property ctxt» of "abc"     MakeObjectAlias property
     ```
     */
    func rawPluralProperty(_ node: Specifier) -> SourceText? {
        guard
            let keyword = node.object as? Keyword,
            keyword.fallback.isEmpty,
            case let .four(code)? = keyword.code,
            self.terms?.isOwnPlural(code) == true
        else {
            return nil
        }
        if node.isStored, self.terms?.isClassOfConstant(code) == true, let container = node.container, self.isConstant(container) {
            return nil
        }
        return code.rawProperty
    }

    /**
     Returns the raw form of a property of the target whose code has no
     word here, or `nil` for any other property. With no container to
     name, the raw form of a class would be the class itself, which is
     another value:

     ```
     «property sdsk»     the property of the target
     «class sdsk»        the class
     ```

     With a container the two forms compile to the same code, and
     `«class sdsk» of x` is what Apple's tools print.
     */
    func rawTargetProperty(_ node: Specifier) -> SourceText? {
        guard
            node.container == nil || node.container is It,
            let keyword = node.object as? Keyword,
            keyword.fallback.isEmpty,
            case let .four(code)? = keyword.code,
            self.terms?.term(code) == nil
        else {
            return nil
        }
        return code.rawProperty
    }

    /**
     Adds ` of container` to `text`, when there is a container to name.
     `of it` is not printed: inside a `tell` block the target is implied.
     */
    func inContainer(_ text: SourceText, _ node: Specifier) -> SourceText {
        guard
            let container = node.container,
            !(container is It)
        else {
            return text
        }
        // `out of x` is the property `out`: `|out| of x` (see `before`).
        let head = self.before(text, "of", barred: self.barring.specifier(node.withoutContainer))
        return head + " of " + self.expr(container, .reference)
    }

    /**
     Prints the class of a relative form, with a space after it:
     `window ` in `window after window 1`. A place to put something,
     as in `make new folder at after file 1`, has no class to name.
     */
    func relativeClass(_ node: Specifier) -> SourceText {
        if (node.object as? Keyword)?.code == .four("insl") {
            return SourceText()
        }
        return self.classTerm(node.object) + " "
    }

    /**
     Prints the two ends of a range:

     ```
     items 2 thru 4                         two numbers
     items (i + 1) thru (count of x)        each end is one term
     text from word 2 to word 4             each end is an object of the container
     ```

     In the last form the compiler stores `word 2 of x thru word 4 of
     x`, with the container itself (the same object) in each end.
     */
    func rangeBounds(_ node: Specifier) -> SourceText {
        if let container = node.container, let from = node.from as? Specifier, let to = node.to as? Specifier,
           from.container === container, to.container === container
        {
            return "from " + self.specifier(from.withoutContainer) + " to " + self.specifier(to.withoutContainer)
        }
        return self.term(node.from) + " thru " + self.term(node.to)
    }

    /**
     Prints the class of a range. It is written with the plural name of
     the class, when the terminology has one: `items 2 thru 4`.
     */
    func rangeClass(_ object: any Expr?) -> SourceText {
        let name = self.classTerm(object)
        if let keyword = object as? Keyword, keyword.fallback.isEmpty, case let .four(code)? = keyword.code,
           self.terms?.term(code) == name.text, let plural = self.terms?.plural(code)
        {
            return SourceText(plural, .type)
        }
        return name
    }

    /**
     Prints what selects one object: the index in `item 3 of x`, the name
     in `window "a" of x`, the key in `window id 7 of x`.

     A name, a number or a text is written as it is. Anything else is in
     parentheses, because `of` would take it apart:

     ```
     item (item i of order) of names     not `item item i of order of names`,
                                         which is item (item i of (order of names))
     window (name of w) of x
     item (i + 1) of x
     item -1 of x
     character id of x                   a property of the target, with no `of`
     ```
     */
    func selector(_ expression: any Expr?) -> SourceText {
        if let minus = expression as? Unary, minus.op == .negate, minus.value is NumberLiteral || minus.value is Variable {
            return self.expr(expression)
        }
        // A word given by its code is one term. So is a property of the
        // target, written as its word alone: `character id of x`.
        if expression is Keyword {
            return self.expr(expression)
        }
        if let property = expression as? Specifier, property.kind == .property, property.container == nil || property.container is It,
           !self.needsIts(property), self.rawPluralProperty(property) == nil
        {
            return self.expr(expression)
        }
        return self.term(expression)
    }

    /** Prints an object given by a key: `window id 7 of x`, `item named "a" of x`. */
    func keySpecifier(_ node: Specifier) -> SourceText {
        // The word of the form is an enumerator for Apple's formatter, and so a constant here.
        let keyName = SourceText(node.keyName.isEmpty ? "id" : node.keyName, .constant)
        let text = self.classTerm(node.object, .reference) + " " + keyName + " " + self.selector(node.from)
        // `character id 65` makes text from a code point. The compiler
        // gives it `me` as its container, which the source does not have.
        // So for that form, `of it` is the container that must be printed.
        if let code = (node.object as? Keyword)?.code, textClasses.contains(code) {
            if node.container is Me {
                return text
            }
            if node.container is It {
                return text + " of it"
            }
        }
        return self.inContainer(text, node)
    }
}

/** The classes for which `id` makes text from code points: `character id 65`. */
let textClasses: Set<KeywordCode> = [.four("cha "), .four("utxt")]

private extension Specifier {
    /** A copy that names no container: `word 2 of x` gives `word 2`. */
    var withoutContainer: Specifier {
        Specifier(kind: self.kind, object: self.object, container: nil, from: self.from, to: self.to, keyName: self.keyName)
    }
}
