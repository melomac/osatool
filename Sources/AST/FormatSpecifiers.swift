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
        // `script "Tools"` is stored with `of me` too.
        if node.libraryName != nil {
            return self.specifier(node.withoutContainer)
        }
        // `application "Finder" of it`: without the container, the compiler stores one value.
        if let container = node.container, container is It, self.isNamedApplicationInContainer(node) {
            return self.specifier(node.withoutContainer) + " of " + self.expr(container, .reference)
        }
        return switch node.kind {
        case .range:
            self.inContainer(self.rangeClass(node) + " " + self.rangeBounds(node), node)
        case .index:
            if let ordinal = self.ordinal(node) {
                self.inContainer(ordinal + " " + self.referenceClass(node, .reference), node)
            } else {
                self.inContainer(self.referenceClass(node, .reference) + " " + self.selector(node.from), node)
            }
        case .key:
            self.keySpecifier(node)
        case .property:
            if let word = node.object as? CommandWord {
                self.commandTarget(word, of: node.container)
            } else if node.object is List || node.object is Record {
                self.partsOfObject(node)
            } else if let every = self.everyProperty(node) {
                every
            } else if let raw = self.rawPluralProperty(node) ?? self.rawTargetProperty(node) {
                self.inContainer(raw, node)
            } else if self.needsIts(node) {
                "its " + self.propertyTerm(node.object)
            } else {
                self.inContainer(self.propertyTerm(node.object), node)
            }
        case .every:
            self.inContainer(self.everyClass(node), node)
        case .before:
            self.relativeClass(node) + "before " + self.relativeBase(node.container)
        case .after:
            self.relativeClass(node) + "after " + self.relativeBase(node.container)
        case .beginning:
            "beginning of " + self.expr(node.container, .reference)
        case .end:
            "end of " + self.expr(node.container, .reference)
        case .middle:
            self.inContainer("middle " + self.referenceClass(node), node)
        case .some:
            self.inContainer("some " + self.referenceClass(node), node)
        }
    }

    /**
     Prints every `property` of an object, inside a `tell` block for
     an application, or returns `nil` for any other reference.

     The compiler stores `properties of x` as every `property` of x,
     and the tool prints the word (see `everySpecifier`). But every
     application has a property named `properties`, with another code
     (see `intrinsicsDictionaryName`). Inside its `tell` block the
     word is this property, so the class is written with its code:

     ```
     properties of x              outside a `tell` block
     every «class prop» of x      inside one
     ```
     */
    func everyProperty(_ node: Specifier) -> SourceText? {
        guard
            let keyword = node.object as? Keyword,
            keyword.code == .four("prop"),
            !keyword.fallback.isEmpty,
            self.terms?.isApplicationWord(keyword.fallback) == true
        else {
            return nil
        }
        return self.inContainer("every " + Code4("prop").rawClass, node)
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
     `Registry.isNotPropertyAlone`). A word that names a variable of
     the handler is one more: alone, it is that variable (see
     `Handler.variableCodes`).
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
            return self.variableCodes.contains(code)
                || self.terms?.isNotPropertyAlone(code, printedAs: keyword.fallback.isEmpty ? nil : keyword.fallback) == true
        }
        return false
    }

    /**
     True for `every text of x`, which is printed `text of x`: the
     compiler reads the word of the class as every object of the class
     there (see `Registry.isOwnPlural`), and it is the form people
     write. Without a container the word alone is the class, and
     `every` stays.

     `every` also stays for the class with the code `ctxt` before a
     constant: `text`, and `rich text` in Mail. There the compiler
     reads the word as the class, and it stores a reference with no
     code (see `Registry.isClassOfConstant`):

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

     `character id n of me`, with a key that is not a number of the
     source, is not one (see `isTextFromCodePoint`).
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
            node.container is Me && self.isTextFromCodePoint(node)
        default:
            false
        }
    }

    /**
     Returns the raw form of a property whose code is a class, when
     the compiler does not read the word of the class as the property
     (see `Registry.isNotPropertyAfterOf`), or `nil` for any other
     property:

     ```
     «property ctxt» of x     the property
     text of x                every text of x
     ```

     A reference that the file stores is the exception. The compiler
     made it from the class before a constant, and the raw form of the
     property before a constant is code (see `isBarePlural`). So it is
     written with the word of the class. Where the compiler reads this
     word as the plural, it is written with the raw form of the class:

     ```
     text of "abc"                a stored reference
     «property ctxt» of "abc"     MakeObjectAlias property
     «class STXT» of "abc"        a stored reference
     styled text of "abc"         MakeObjectAlias every
     ```
     */
    func rawPluralProperty(_ node: Specifier) -> SourceText? {
        guard
            let keyword = node.object as? Keyword,
            keyword.fallback.isEmpty,
            case let .four(code)? = keyword.code,
            self.terms?.isNotPropertyAfterOf(code) == true
        else {
            return nil
        }
        if node.isStored, let container = node.container, self.isConstant(container) {
            return self.terms?.isClassOfConstant(code) == true ? nil : code.rawClass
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
            case let .four(code)? = keyword.code,
            self.word(of: keyword) == nil
        else {
            return nil
        }
        return code.rawProperty
    }

    /**
     Prints several parts of one object, as a list or as a record:

     ```
     {name, it} of x
     {a:name of word 1, b:it} of x
     ```

     The compiler works `x` out once, and each item is made from a
     copy of it (see `State.sharedContainer`). So in the items the
     object is not named: see `unnamed`.
     */
    func partsOfObject(_ node: Specifier) -> SourceText {
        var inside = self
        // As an end of a range, the list is printed with no container
        // (see `rangeEnd`): its object is then the container of the range.
        inside.unnamed = node.container ?? self.unnamed
        let items = inside.expr(node.object)
        // The target of a `tell` block is named here. Without `of it`, each
        // item is a part of the target that the compiler works out by itself.
        // A list in such a list has the same object, which the outer list names.
        if let target = node.container as? It, !target.isTested, target !== self.unnamed {
            return items + " of " + self.expr(target, .reference)
        }
        return self.inContainer(items, node)
    }

    /**
     Adds ` of container` to `text`, when there is a container to name.
     `of it` is not printed: inside a `tell` block the target is implied.
     The object that the printer does not name is not printed either
     (see `unnamed`).
     */
    func inContainer(_ text: SourceText, _ node: Specifier) -> SourceText {
        guard
            let container = node.container,
            container !== self.unnamed
        else {
            return text
        }
        if let target = container as? It {
            return target.isPossessive && !self.plainContainers ? "its " + text : text
        }
        if let owner = container as? Me, owner.isPossessive, !self.plainContainers {
            return "my " + text
        }
        if node.containerForm == .possessive, !self.plainContainers {
            return self.owner(container, ofPart: true) + "'s " + text
        }
        // `out of x` is the property `out`: `|out| of x` (see `before`).
        let word: SourceText = node.containerForm == .inside ? "in" : "of"
        let head = self.before(text, word, barred: self.barring.specifier(node.withoutContainer))
        return head + " " + word + " " + self.expr(container, .reference)
    }

    /**
     Prints the object that a relative form starts from: `window 1` in
     `window after window 1`.

     There the compiler reads `x's` with all that is before it:

     ```
     item after item 1 of x       the item after one item of x
     item after x's item 1        item 1 of (item after x)
     ```

     So no container is written `x's` in that object, whatever the
     stored source says: see `plainContainers`.
     */
    func relativeBase(_ base: any Expr?) -> SourceText {
        var inside = self
        inside.plainContainers = true
        return inside.expr(base, .reference)
    }

    /**
     Prints the class of every object of a class: `every item`, or the
     plural name, `items`.

     The two are the same code, and the stored source of an editable
     script says which one the author wrote (`Specifier.isPlural`).
     The plural name is printed only when the dictionaries have one
     for the word of the class, and when that name is nothing else
     there (see `Registry.isOnlyPlural`). From the code alone, `every`
     is printed, but for a class that is its own plural (see
     `isBarePlural`).
     */
    func everyClass(_ node: Specifier) -> SourceText {
        if node.isPlural == true, let plural = self.pluralClass(node) {
            return plural
        }
        // A class that is its own plural has one word for the two: `text of x`.
        if node.isPlural != false, self.isBarePlural(node) {
            return self.classTerm(node.object)
        }
        return "every " + self.referenceClass(node)
    }

    /** The plural name of the class of a reference, or `nil` when it has none that can be printed: see `everyClass`. */
    func pluralClass(_ node: Specifier) -> SourceText? {
        let name = self.referenceClass(node)
        guard
            let keyword = node.object as? Keyword, keyword.fallback.isEmpty, case let .four(code)? = keyword.code,
            let terms = self.terms, terms.term(code) == name.text, let plural = terms.plural(code),
            plural.lowercased() != name.text.lowercased(), terms.isOnlyPlural(plural, of: code)
        else {
            return nil
        }
        return SourceText(plural, .type)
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
        return self.referenceClass(node) + " "
    }

    /**
     Prints the two ends of a range:

     ```
     items 2 thru 4                         two numbers
     items (i + 1) thru (count of x)        each end is one term
     text from word 2 to word 4             each end is a part of the container
     text 1 thru length                     one end is a part of the container
     text from word 2 to 9
     ```

     For a part, the compiler stores `word 2 of x`, with the container
     itself (the same object) in the end. The source names the
     container once, after the range (see `rangeEnd`).

     `from` and `to` are written when the first end is a part:
     `text word 2 thru 9 of x` is `text (words 2 thru 9) of x` for the
     compiler.
     */
    func rangeBounds(_ node: Specifier) -> SourceText {
        let container = node.container ?? self.unnamed
        // An end is a part of the container, which it does not name: its words are the ones of the code.
        var plain = self
        plain.plainContainers = true
        let from = plain.rangeEnd(node.from, in: container)
        let to = plain.rangeEnd(node.to, in: container)
        if let container, self.part(node.from, of: container) != nil {
            return "from " + from + " to " + to
        }
        return from + " thru " + to
    }

    /**
     Prints one end of a range. The compiler keeps a copy of the
     container for each end, and what the end is tells what its code
     does with the copy:

     ```
     text 1 thru 3 of x              a value: `Pop` removes the copy
     text 1 thru length of x         a part: the copy is its container
     text 1 thru it of x             `it`: the end is the copy itself
     text 1 thru tab of x            a global: the copy stays (see `Keyword.isPart`)
     text 1 thru (get it) of x       the target of the `tell` block: `Pop`, `PushIt`
     text 1 thru (length of x) of x  a property of `x`, read a second time
     ```

     So a part is written without its container, the container itself
     is `it`, and the target of the block gets a `get` (see
     `gettingTarget`).

     A part can be a range too. Its ends are then parts of the same
     container, which this range does not name:

     ```
     text from words 1 thru length to 9 of x
     ```

     - `container`: the container of the range, or the one of the
       range around it for a range that is printed as a part.
     */
    func rangeEnd(_ end: any Expr?, in container: any Expr?) -> SourceText {
        if let container {
            if end === container {
                return SourceText("it", .keyword)
            }
            if let part = self.part(end, of: container) {
                var inside = self
                inside.unnamed = container
                return inside.specifier(part)
            }
        }
        if let global = end as? Keyword, global.isPart {
            return self.bare(global)
        }
        return self.term(self.gettingTarget(end) { $0 === container } ?? end)
    }

    /**
     Returns a value as a part of a container, without that container:
     `word 2` for `word 2 of x`, and `name of word 2` for
     `name of word 2 of x`. Returns `nil` when the value is no such
     part. The container must be the same object, not one that is
     written the same way.
     */
    func part(_ value: any Expr?, of container: any Expr) -> Specifier? {
        guard let value = value as? Specifier, let inner = value.container else {
            return nil
        }
        if inner === container {
            return value.withoutContainer
        }
        guard let above = self.part(inner, of: container) else {
            return nil
        }
        let copy = Specifier(kind: value.kind, object: value.object, container: above, from: value.from, to: value.to, keyName: value.keyName)
        copy.takeForms(of: value)
        return copy
    }

    /**
     Returns a value with `get` around the target of the block, when
     the value is that target or a part of it. Returns `nil` for any
     other value.

     In an end of a range and in a side of the test of a filter, the
     word `it` names the object of that place, and a part with no
     container is a part of that object. For the target of the `tell`
     block, the compiler removes the copy of that object and pushes
     the target (`Pop`, `PushIt`). The source says it with `get`:

     ```
     text 1 thru (get it) of x
     every item of x whose name = name of (get it)
     ```

     Inside another expression the words have their usual sense:
     `(get name)` and `-(length)` are about the target, and they are
     printed as in any other place.

     - `isPlace`: true for the `it` that is the object of the place.
     */
    func gettingTarget(_ value: any Expr?, unless isPlace: (It) -> Bool) -> (any Expr)? {
        if let target = value as? It {
            return isPlace(target) ? nil : GetExpr(value: target)
        }
        guard let part = value as? Specifier, let above = self.gettingTarget(part.container, unless: isPlace) else {
            return nil
        }
        let copy = Specifier(kind: part.kind, object: part.object, container: above, from: part.from, to: part.to, keyName: part.keyName)
        copy.takeForms(of: part)
        return copy
    }

    /**
     The word that says the place of an object before its class, when
     the source wrote the object that way (see `IndexSpelling`), or
     `nil` for the form with the number after the class.

     ```
     first word of x      word 1 of x          1st word of x       front word of x
     last word of x       word -1 of x         -1th word of x      back word of x
     ```

     The compiler was asked: each form compiles to the same code as
     the number after the class. The stored source is data of the
     file, so a form is used only where the code has what it needs:

     - the class is a word, or a code between `«` and `»`. After
       `first` the compiler wants the name of a class: `first |a| of x`
       does not compile;
     - the place is a whole number that is written in the code, and
       the form can say it: `first` … `tenth` for 1 … 10, `last` and
       `back` for -1, `front` for 1.

     - the class is not its own plural (see `Registry.isOwnPlural`).
       For such a class the compiler takes `first text of x` and
       refuses `last text of x`, `front text of x` and
       `back styled text of x`: "Expected class name but found plural
       class name." So such a class keeps the number after it.

     The number form ends as Apple's tools end it: `1st`, `2nd`,
     `3rd`, `11th`, `21st`, and `th` for a number that is not above 0.
     */
    func ordinal(_ node: Specifier) -> SourceText? {
        guard
            let spelling = node.indexSpelling, node.kind == .index, let keyword = node.object as? Keyword,
            let place = node.from?.wholeNumber
        else {
            return nil
        }
        // With no dictionary, the class is printed with its code, which every form takes.
        if case let .four(code)? = keyword.code, let terms = self.terms {
            if terms.isOwnPlural(code) {
                return nil
            }
            // A class of an application with one word for one and for many.
            if let name = terms.term(code), terms.plural(code)?.lowercased() == name.lowercased() {
                return nil
            }
        }
        let word: String
        switch spelling {
        case .word:
            let words = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
            if place == -1 {
                word = "last"
            } else if place >= 1, place <= 10 {
                word = words[Int(place) - 1]
            } else {
                return nil
            }
        case .number:
            let ending = if place <= 0 || (11 ... 13).contains(place % 100) {
                "th"
            } else {
                switch place % 10 {
                case 1: "st"
                case 2: "nd"
                case 3: "rd"
                default: "th"
                }
            }
            word = "\(place)" + ending
        case .front:
            guard place == 1 else {
                return nil
            }
            word = "front"
        case .back:
            guard place == -1 else {
                return nil
            }
            word = "back"
        }
        return SourceText(syntax: word)
    }

    /**
     Prints the class of a range. It is written with the plural name of
     the class, when the terminology has one: `items 2 thru 4`.
     Without one, the name of the class is written:
     `POSIX file 2 thru 4`.
     */
    func rangeClass(_ node: Specifier) -> SourceText {
        let name = self.referenceClass(node)
        if let keyword = node.object as? Keyword, keyword.fallback.isEmpty, case let .four(code)? = keyword.code,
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
            return self.bare(expression)
        }
        // A word given by its code is one term. So is a property of the
        // target, written as its word alone: `character id of x`.
        if expression is Keyword {
            return self.bare(expression)
        }
        if let property = expression as? Specifier, property.kind == .property, property.container == nil || property.container is It,
           !self.needsIts(property), self.rawPluralProperty(property) == nil
        {
            // The word alone: `character its id of x` does not compile.
            var plain = self
            plain.plainContainers = true
            return plain.bare(expression)
        }
        return self.term(expression)
    }

    /** Prints an object given by a key: `window id 7 of x`, `item named "a" of x`. */
    func keySpecifier(_ node: Specifier) -> SourceText {
        // The word of the form is an enumerator for Apple's formatter, and so a constant here.
        let keyName = SourceText(node.keyName.isEmpty ? "id" : node.keyName, .constant)
        let text = self.referenceClass(node, .reference) + " " + keyName + " " + self.selector(node.from)
        // `character id 65` makes text from a code point. With a number
        // as the key, the compiler gives it `me` as its container, which
        // the source does not have. So for that form, `of it` is the
        // container that must be printed.
        if self.isTextFromCodePoint(node) {
            if node.container is Me {
                return text
            }
            if node.container is It {
                return text + " of it"
            }
        }
        return self.inContainer(text, node)
    }

    /**
     True for the form that makes text from one code point, written as
     a number: `character id 65`. The compiler knows the text of this
     form, and it gives the form the container `me` when the source
     has none. With any other key, the form has the container `it`,
     like every reference:

     ```
     character id 65              character id 65 of me
     character id 65.5            character id 65.5 of me       "B"
     character id {72, 105}       character id {72, 105} of it
     character id n               character id n of it
     character id -5              character id -5 of it         no code point
     character id 55296           character id 55296 of it      no code point
     ```

     The compiler rounds a real number to the nearest whole number,
     and to the even one from the middle: `-0.5` is the code point 0.
     The four classes of `textClasses` are alike here.
     */
    func isTextFromCodePoint(_ node: Specifier) -> Bool {
        guard
            node.kind == .key,
            node.keyName.isEmpty || node.keyName == "id",
            (node.object as? Keyword)?.code.map(textClasses.contains) == true,
            let number = self.writtenNumber(node.from)
        else {
            return false
        }
        let point = number.rounded(.toNearestOrEven)
        return (0 ... 0xd7ff).contains(point) || (0xe000 ... 0x10ffff).contains(point)
    }

    /** The number that the source writes, with its sign, or `nil` for anything else: `65`, `65.5`, `-0.5`. */
    func writtenNumber(_ expression: any Expr?) -> Double? {
        if let minus = expression as? Unary, minus.op == .negate, minus.value is NumberLiteral {
            return self.writtenNumber(minus.value).map { -$0 }
        }
        guard let number = expression as? NumberLiteral else {
            return nil
        }
        return number.isReal ? number.real : Double(number.integer)
    }

    /**
     Prints the class of a reference. A few words of the language are
     not the name of a class for the compiler in every form (see
     `Registry.isNotClassWord(_:for:in:)`). There the class keeps its
     code:

     ```
     «class ctxt» id 5 of x      not `text id 5 of x`
     some «class STXT» of x      not `some styled text of x`
     «class obj » 2 of x         not `reference 2 of x`
     ```
     */
    func referenceClass(_ node: Specifier, _ place: Precedence = .value) -> SourceText {
        if let form = node.kind.form, let keyword = node.object as? Keyword, case let .four(code)? = keyword.code,
           let word = self.word(of: keyword, in: .type)
        {
            if self.terms?.isNotClassWord(word, for: code, in: form) == true {
                return code.rawClass
            }
            // The word after the class can make a longer word with it: `user id 5 of x`.
            if let next = node.wordAfterClass, self.terms?.isContinued(word, by: next) == true {
                return code.rawClass
            }
        }
        return self.classTerm(node.object, place)
    }
}

/**
 The classes for which `id` makes text from code points:
 `character id 65`, `string id {72, 105}`.
 */
let textClasses: Set<KeywordCode> = [.four("cha "), .four("utxt"), .four("TEXT"), .four("ctxt")]

private extension SpecifierKind {
    /** The form of a reference of this kind, or `nil` for a kind that names no class. */
    var form: ReferenceForm? {
        switch self {
        case .index: .index
        case .key: .key
        case .range: .range
        case .every: .every
        case .before, .after: .relative
        case .middle: .middle
        case .some: .some
        case .property, .beginning, .end: nil
        }
    }
}

private extension Specifier {
    /**
     The word that the source has just after the class of the
     reference, when the form has one: `id` in `window id 7`, `before`
     in `window before x`.
     */
    var wordAfterClass: String? {
        switch self.kind {
        case .key: self.keyName.isEmpty ? "id" : self.keyName
        case .before: "before"
        case .after: "after"
        default: nil
        }
    }

    /** A copy that names no container: `word 2 of x` gives `word 2`. */
    var withoutContainer: Specifier {
        let copy = Specifier(kind: self.kind, object: self.object, container: nil, from: self.from, to: self.to, keyName: self.keyName)
        copy.takeForms(of: self)
        return copy
    }
}

extension Expr {
    /** The whole number that the expression writes, `3` or `-1`, or `nil` for a real number and for any other expression. */
    var wholeNumber: Int64? {
        if let number = self as? NumberLiteral {
            return number.isReal ? nil : number.integer
        }
        if let minus = self as? Unary, minus.op == .negate, let number = minus.value as? NumberLiteral, !number.isReal, number.integer != .min {
            return -number.integer
        }
        return nil
    }
}
