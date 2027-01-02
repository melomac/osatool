import Extensions
import Terminology

extension SourceFormatter {
    /**
     Prints a command call, without parentheses around it:

     ```
     display dialog "x" buttons {"OK"} with hidden answer
     └ name ──────┘ └ direct, then each labeled argument ┘
     target's («event abcdefgh» 2 given «class kfil»:3)
     ```

     With a target, the call is in parentheses: the compiler refuses
     `target's frobnicate 3`.
     */
    func commandCall(_ node: CommandCall) -> SourceText {
        self.commandCall(node, withTarget: true)
    }

    /**
     Prints a command that the compiler sends to a target with a `tell`
     block of its own, where the block cannot be written: in the
     middle of a statement (see `CommandCall.isTold`).

     ```
     set c to f() & (tell script "Tools" to «event LibXFrob» 3)
     ```

     The compiler refuses a `tell` in an expression. So the line says
     what the code does, and nobody can take it for the source.
     */
    func toldCommand(_ node: CommandCall) -> SourceText {
        "(" + SourceText(syntax: "tell ") + self.expr(node.target, .or) + SourceText(syntax: " to ") + self.commandCall(node, withTarget: false) + ")"
    }

    func commandCall(_ node: CommandCall, withTarget: Bool) -> SourceText {
        // `get` and `set` are statements of the language, with their own
        // instructions. An event with their code can only be written raw.
        let isRawOnly = node.code == "coregetd" || node.code == "coresetd" || node.keepsCode
        let name = self.commandName(node)
        var call = name.isEmpty ? node.code.rawEvent : SourceText(name, .command)
        var given = node.arguments
        // `{current date, length} of x`: the command gets the object that the list
        // names once (see `unnamed`), and it has no direct parameter to write `it` in.
        if
            let unnamed = self.unnamed, let direct = given.first as? DirectArgument, direct.value === unnamed,
            self.terms?.command(node.code)?.hasDirectParameter == false
        {
            given.removeFirst()
        }
        // The labels of the command: a value that has one of them is in parentheses (see `hasLabel`).
        let labels = isRawOnly ? [] : (self.terms?.command(node.code)?.parameters.values.map(\.name) ?? [])
        let inside = self.inArguments(labels: labels)
        // After the word of a tight-binding function, the compiler reads one term: see `CommandCall.bindsTightly`.
        let direct: Precedence = node.bindsTightly && !name.isEmpty ? .reference : .or
        let arguments = inside.commandArguments(given, rawOnly: isRawOnly, labels: labels, direct: direct)
        if !arguments.isEmpty {
            call += " " + self.parts(arguments, barred: inside.barring.commandArguments(given, rawOnly: isRawOnly, labels: labels, direct: direct))
        }
        if withTarget, node.target != nil {
            call = self.expr(node.target, .term) + "'s (" + call + ")"
        }
        return call
    }

    /**
     A copy of the printer for the arguments of a call. A name of the
     user that is a label of the command gets bars there: see
     `labelNames`. A call to a handler has no such label.
     */
    func inArguments(labels: [String] = []) -> SourceFormatter {
        var copy = self
        copy.labelNames = Set(labels.filter { !$0.contains(" ") }.map { $0.lowercased() })
        return copy
    }

    /**
     The word of a command, or nothing for a command that is written
     with its code.
     */
    func commandName(_ node: CommandCall) -> String {
        if node.code == "coregetd" || node.code == "coresetd" || node.keepsCode {
            return ""
        }
        return node.name.isEmpty ? self.terms?.command(node.code)?.name ?? "" : node.name
    }

    /**
     True for a call that starts with the word of its command, when
     the compiler reads this word with the word before it (see
     `readable`). The call is then in parentheses:

     ```
     return key code 36          `return key` is an enumerator: the compiler refuses the line
     return (key code 36)        the same code as the call alone
     ```

     Parentheses change nothing in the code of a call. A command has
     no other form with the same code: its raw form compiles to the
     same event, but a label of the command is then not known.
     */
    func startsWithAvoidedWord(_ node: CommandCall) -> Bool {
        node.target == nil && self.isAvoided(self.commandName(node))
    }

    /**
     Prints the arguments of a command call, in order.

     A label is written like a preposition, `to x`, only when the
     command gives it that word: the decompiler puts the word in the
     argument. Any other label can only be written after `given`, so
     these arguments come last. The word that another command has for
     the same code is not used: `as text` or `name v` after an unknown
     command would be read as something else. After `given`, and after
     `with`, a label is the word of its code, like any property:

     ```
     «event abcdefgh» 2 given «class kfil»:3, name:v
     «event abcdefgh» with «class flag» without name
     ```

     - `rawOnly`: no label is printed as a word.
     - `words`: the words of the labels of a statement of the language,
       which no dictionary gives: see `errorLabels`.
     - `labels`: every label that the command has, used here or not:
       see `hasLabel`.
     - `direct`: the level that the direct parameter must have to stand
       without parentheses. After most commands the compiler reads a
       whole expression there. After a tight-binding function it reads
       one term, with a minus sign and with the parts of a reference,
       and it stops at the first operator:

       ```
       do shell script a & b       .or          the command gets `a & b`
       ASCII character (a + 1)     .reference   without parentheses: `(ASCII character a) + 1`
       ASCII number item 1 of x    .reference   a reference needs none
       ASCII character -a          .reference   a minus sign needs none
       ```
     */
    func commandArguments(
        _ arguments: [any Argument], rawOnly: Bool, words: [Code4: String] = [:], labels: [String] = [], direct: Precedence = .or,
    ) -> [SourceText] {
        let labelWords = (labels + words.values).map { $0.lowercased().split(separator: " ").map(String.init) }.filter { !$0.isEmpty }
        /** A value, in parentheses when the compiler would read a part of it as a label of the command. */
        func guarded(_ text: SourceText) -> SourceText {
            self.hasLabel(text.text, labelWords) ? "(" + text + ")" : text
        }
        var args: [SourceText] = []
        var given: [SourceText] = []
        // `with a and b`: flags that follow each other with the same value.
        var flags: (enabled: Bool, labels: [SourceText])?
        func endFlags() {
            if let done = flags {
                args.append(SourceText(syntax: done.enabled ? "with " : "without ") + done.labels.wordList)
                flags = nil
            }
        }
        func addFlag(_ label: SourceText, _ enabled: Bool) {
            if let open = flags, open.enabled != enabled {
                endFlags()
            }
            flags = (enabled, (flags?.labels ?? []) + [label])
        }
        for argument in arguments {
            switch argument {
            case let value as DirectArgument:
                endFlags()
                // `x whose test` takes all that follows, so it has
                // parentheses: `count (every file whose size > 9)`.
                args.append(guarded(self.argumentValue(value.value, direct)))
            case let value as NamedArgument:
                // A label of the language itself, or the word that the command gives to the label.
                let name = value.name.isEmpty ? words[value.code].map { SourceText($0, .parameter) } : self.parameterLabel(value.name, value.code)
                if !rawOnly, let name {
                    endFlags()
                    args.append(name + " " + guarded(self.argumentValue(value.value, .value)))
                } else if let boolean = value.value as? BooleanLiteral {
                    // `given «class flag»:true` is `with «class flag»`.
                    addFlag(self.labelWord(value.code, rawOnly: rawOnly), boolean.value)
                } else {
                    given.append(self.labelWord(value.code, rawOnly: rawOnly) + ":" + self.expr(value.value, .term))
                }
            case let value as FlagArgument:
                addFlag(rawOnly || value.name.isEmpty ? self.labelWord(value.code, rawOnly: rawOnly) : self.parameterLabel(value.name, value.code), value.enabled)
            default:
                endFlags()
            }
        }
        endFlags()
        if !given.isEmpty {
            args.append("given " + given.joined(separator: ", "))
        }
        return args
    }

    /**
     Returns a label as it is written after `given` or `with`: the word
     of its code where the script is, or its raw form.
     */
    func labelWord(_ code: Code4, rawOnly: Bool) -> SourceText {
        rawOnly ? code.rawClass : self.terms?.term(code).map { SourceText($0, self.kind(of: code)) } ?? code.rawClass
    }

    /**
     Prints the word that a command gives to one of its parameters:
     `buttons`, `with icon`. It is a `parameter`.

     One case apart: the dictionary declares the same code, with the
     same word, as a class or a property. The word then has that kind,
     as Apple's formatter shows it. In Standard Additions, `user name`
     is a parameter of `do shell script` and a property of a URL, with
     one code:

     ```
     do shell script x user name "u" password "p"
                       └ property ┘  └ property ┘
     ```
     */
    func parameterLabel(_ name: String, _ code: Code4) -> SourceText {
        SourceText(name, self.terms?.term(code) == name ? self.kind(of: code) : .parameter)
    }

    /**
     The labels of the `error` statement. They are words of the
     language itself:

     ```
     error "text" number 42 partial result {1} from x to integer
     ```
     */
    var errorLabels: [Code4: String] {
        ["errn": "number", "ptlr": "partial result", "erob": "from", "errt": "to"]
    }

    /**
     Prints the value of an argument of a command. A coercion has
     parentheses. Without them the compiler reads `as` as a parameter
     of the command, or as a coercion of what the command gives back:

     ```
     do shell script (x as text)     not `do shell script x as text`
     write x to (f as alias)         not `write x to f as alias`
     ```

     A word alone takes no `the` there (see `bare`). For a class that
     only a `use` line gives, the compiler sends the command to the
     application of that line, with a `tell` block of its own, and
     with `the` before the class it does not:

     ```
     use application "Finder"
     count folder             in a block for application "Finder"
     count the folder         no block
     ```
     */
    func argumentValue(_ value: any Expr?, _ place: Precedence) -> SourceText {
        let text = value is Keyword ? self.bare(value, place) : self.expr(value, place)
        // After a label, `get x` and `a reference to x` are not read as a value: "Expected expression but found “get”".
        // A place that asks for more than a coercion has put the coercion in parentheses already.
        let needsParentheses = (value is Coerce && place <= .coercion) || (place == .value && (value is GetExpr || value is Reference))
        return needsParentheses ? "(" + text + ")" : text
    }

    /**
     True when the text of a value has a label of its command outside
     parentheses. The compiler reads a label wherever it finds one in
     the line of a command, also inside a value:

     ```
     offset of "a" in name of x              "The of parameter is specified more than once."
     error "a" number number of s            "Expected expression but found parameter name."
     set volume output volume output volume of s
     read x before item before item 1 of y
     ```

     In parentheses the value is read first, and the code is the same:

     ```
     offset of "a" in (name of x)
     error "a" number (number of s)
     ```

     What is in parentheses, in braces, in a text, between bars or in
     a raw form is not read as a label.

     - `labels`: each label of the command as its words, in lower case.
     */
    func hasLabel(_ text: String, _ labels: [[String]]) -> Bool {
        guard !labels.isEmpty else {
            return false
        }
        // The words outside every pair, with an empty one where two words do not follow each other.
        var words: [String] = []
        var word = ""
        var depth = 0
        var closing: Character?
        func endWord() {
            if !word.isEmpty {
                words.append(word.lowercased())
                word = ""
            }
        }
        func separate() {
            endWord()
            if words.last?.isEmpty == false {
                words.append("")
            }
        }
        var escaped = false
        for character in text {
            if let end = closing {
                // A text ends at a quote that has no backslash before it.
                if escaped {
                    escaped = false
                } else if character == "\\", end == "\"" {
                    escaped = true
                } else if character == end {
                    closing = nil
                }
                continue
            }
            switch character {
            case "\"": separate(); closing = "\""
            case "|": separate(); closing = "|"
            case "«": separate(); closing = "»"
            case "(", "{", "[": separate(); depth += 1
            case ")", "}", "]": separate(); depth = max(depth - 1, 0)
            case " ", "\t", "\n":
                endWord()
            default:
                if depth > 0 {
                    continue
                }
                if character.isLetter || character.isNumber || character == "_" {
                    word.append(character)
                } else {
                    separate()
                }
            }
        }
        endWord()
        return labels.contains { label in
            guard label.count <= words.count else {
                return false
            }
            return (0 ... words.count - label.count).contains { Array(words[$0 ..< $0 + label.count]) == label }
        }
    }

    /**
     True for a call that is printed with a colon after each part of the
     name: `text's stringByAppendingString:other`. A method of an
     Objective-C object has one `_` in its name for each argument.

     Not a name that the file stores with a capital letter: see
     `colonHeader`.
     */
    func isInterleaved(_ node: HandlerCall) -> Bool {
        guard
            node.target != nil,
            !node.arguments.isEmpty,
            node.name.text.hasSuffix("_"),
            !self.barredNames.contains(node.name.text)
        else {
            return false
        }
        let parts = node.name.text.split(separator: "_", omittingEmptySubsequences: false).dropLast()
        return parts.count == node.arguments.count && parts.allSatisfy { !$0.isEmpty }
    }

    /**
     Prints a call to a user handler, without parentheses around it:

     ```
     name(a, b)                        no target
     my name(a, b)                     the target is `me`
     target's name(a, b)
     target's first:a second:b         see `isInterleaved`
     ```
     */
    func handlerCall(_ node: HandlerCall) -> SourceText {
        let call: SourceText
        let inside = self.inArguments()
        if self.isInterleaved(node) {
            let parts = node.name.text.split(separator: "_", omittingEmptySubsequences: false).dropLast()
            // Before a colon too, a word of the language needs bars: `|error|:`, `|count|:`.
            call = zip(parts, node.arguments).map { self.name(Name(String($0)), .function) + ":" + inside.term($1) }.joined(separator: " ")
        } else {
            call = self.name(node.name, .function) + "(" + node.arguments.map { inside.expr($0) }.joined(separator: ", ") + ")"
        }
        guard let target = node.target else {
            return call
        }
        // `{f(1), length} of me`: there the owner is the object of the list, which is `it` (see `unnamed`).
        if target is Me, target !== self.unnamed {
            return "my " + call
        }
        return self.owner(target) + "'s " + call
    }

    /**
     Prints the owner in `owner's name`. A property of something is
     written the same way, so that no parentheses are needed:
     `current application's NSString's …`.

     - `ofPart`: true for the owner of a part of an object. A
       reference there has parentheses only when it needs them.
     */
    func owner(_ expression: any Expr, ofPart: Bool = false) -> SourceText {
        if let node = expression as? Specifier, node.kind == .property, let container = node.container, !(container is It) {
            // `my q's name`, where the source wrote `my`: see `Me.isPossessive`.
            if let me = container as? Me, me.isPossessive, !self.plainContainers, me !== self.unnamed {
                return "my " + self.propertyTerm(node.object)
            }
            return self.owner(container, ofPart: ofPart) + "'s " + self.propertyTerm(node.object)
        }
        let text = self.expr(expression, .term)
        // The owner of a part, in the form of the stored source (see `inContainer`). The compiler
        // reads `'s` with the whole reference before it, when that reference has no container
        // after `of`: `x's item 1's name`, `desktop's items`, `its name's length`.
        if ofPart, expression is Specifier, !self.hasLabel(text.text, wordsBeforeOwner) {
            return text
        }
        return expression is Specifier || (expression as? Application)?.machine != nil ? "(" + text + ")" : text
    }

    /**
     Prints a call to a user handler with labeled parameters, without
     parentheses around it.

     The parameters come in the order of the file, which is the order
     of the source: the compiler keeps it, and it works the values out
     in that order.

     ```
     name of direct  above 1  with a and b  under 2  without c  given d:1, e:false
          └ direct ┘ └ a preposition, or names with `true` or `false` ┘ └ any value ┘
     ```

     The language has one rule for the order: nothing comes after the
     `given` part. So that part starts at the first value that is
     neither `true` nor `false` and has no preposition, and a `true`
     or a `false` after it is written there: `given d:1, e:false`. A
     preposition after it has no source. It is written before the
     `given` part, which compiles to another file.

     A value that is an operation is put in parentheses, so that it
     cannot be read as part of the next label.
     */
    func labeledCall(_ node: LabeledCall) -> SourceText {
        self.parts(self.labeledCallParts(node), barred: self.barring.labeledCallParts(node))
    }

    /** The parts of a labeled call, in order: the name, then each group of parameters with its word. */
    func labeledCallParts(_ node: LabeledCall) -> [SourceText] {
        var call = [self.name(node.name, .function)]
        let inside = self.inArguments()
        if node.direct != nil {
            call.append("of " + inside.expr(node.direct, .term))
        }
        func preposition(_ argument: LabeledArgument) -> String? {
            if case let .code(code) = argument.label {
                return handlerPrepositions[code]
            }
            return nil
        }
        let start = node.arguments.firstIndex { preposition($0) == nil && !($0.value is BooleanLiteral) } ?? node.arguments.count
        var flags: [SourceText] = []
        var enabled = true
        func endFlags() {
            if !flags.isEmpty {
                call.append((enabled ? "with " : "without ") + flags.wordList)
                flags = []
            }
        }
        var given: [SourceText] = []
        for (index, argument) in node.arguments.enumerated() {
            if let word = preposition(argument) {
                endFlags()
                call.append(SourceText(word, .parameter) + " " + inside.expr(argument.value, .term))
            } else if index >= start {
                given.append(self.givenLabel(argument.label) + ":" + inside.expr(argument.value, .term))
            } else if let boolean = argument.value as? BooleanLiteral {
                // The names with one value that follow each other share one word: `with a and b`.
                if boolean.value != enabled {
                    endFlags()
                }
                enabled = boolean.value
                flags.append(self.givenLabel(argument.label))
            }
        }
        endFlags()
        if !given.isEmpty {
            call.append("given " + given.joined(separator: ", "))
        }
        return call
    }
}

/**
 The words of a reference that the compiler does not read as a part of
 the owner in `owner's name`: after one of them, `'s` belongs to what
 follows the word.

 ```
 item 1 of x's name        item 1 of (name of x)
 x's item 1's name         name of (item 1 of x)
 ```

 A reference with one of these words outside parentheses has
 parentheses as an owner: see `SourceFormatter.owner`.
 */
let wordsBeforeOwner: [[String]] = [
    ["of"], ["in"], ["whose"], ["where"], ["thru"], ["through"], ["from"], ["to"], ["before"], ["after"], ["behind"], ["as"],
]
