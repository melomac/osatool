import Extensions
import Terminology

extension SourceFormatter {
    /**
     Prints a command call, without parentheses around it:

     ```
     display dialog "x" buttons {"OK"} with hidden answer
     └ name ──────┘ └ direct, then each labeled argument ┘
     target's «event abcdefgh» 2 given «class kfil»:3
     ```
     */
    func commandCall(_ node: CommandCall) -> SourceText {
        // `get` and `set` are statements of the language, with their own
        // instructions. An event with their code can only be written raw.
        let isRawOnly = node.code == "coregetd" || node.code == "coresetd"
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
        let arguments = self.commandArguments(given, rawOnly: isRawOnly)
        if !arguments.isEmpty {
            call += " " + self.parts(arguments, barred: self.barring.commandArguments(given, rawOnly: isRawOnly))
        }
        if node.target != nil {
            call = self.expr(node.target, .term) + "'s " + call
        }
        return call
    }

    /**
     The word of a command, or nothing for a command that is written
     with its code.
     */
    func commandName(_ node: CommandCall) -> String {
        if node.code == "coregetd" || node.code == "coresetd" {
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
     */
    func commandArguments(_ arguments: [any Argument], rawOnly: Bool, words: [Code4: String] = [:]) -> [SourceText] {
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
                args.append(self.argumentValue(value.value, .or))
            case let value as NamedArgument:
                // A label of the language itself, or the word that the command gives to the label.
                let name = value.name.isEmpty ? words[value.code].map { SourceText($0, .parameter) } : self.parameterLabel(value.name, value.code)
                if !rawOnly, let name {
                    endFlags()
                    args.append(name + " " + self.argumentValue(value.value, .value))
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
     */
    func argumentValue(_ value: any Expr?, _ place: Precedence) -> SourceText {
        let text = self.expr(value, place)
        return value is Coerce ? "(" + text + ")" : text
    }

    /**
     True for a call that is printed with a colon after each part of the
     name: `text's stringByAppendingString:other`. A method of an
     Objective-C object has one `_` in its name for each argument.
     */
    func isInterleaved(_ node: HandlerCall) -> Bool {
        guard
            node.target != nil,
            !node.arguments.isEmpty,
            node.name.hasSuffix("_")
        else {
            return false
        }
        let parts = node.name.split(separator: "_", omittingEmptySubsequences: false).dropLast()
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
        if self.isInterleaved(node) {
            let parts = node.name.split(separator: "_", omittingEmptySubsequences: false).dropLast()
            // Before a colon too, a word of the language needs bars: `|error|:`, `|count|:`.
            call = zip(parts, node.arguments).map { self.name(String($0), .function) + ":" + self.term($1) }.joined(separator: " ")
        } else {
            call = self.name(node.name, .function) + "(" + node.arguments.map { self.expr($0) }.joined(separator: ", ") + ")"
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
     */
    func owner(_ expression: any Expr) -> SourceText {
        if let node = expression as? Specifier, node.kind == .property, let container = node.container, !(container is It) {
            return self.owner(container) + "'s " + self.propertyTerm(node.object)
        }
        let text = self.expr(expression, .term)
        return expression is Specifier ? "(" + text + ")" : text
    }

    /**
     Prints a call to a user handler with labeled parameters, without
     parentheses around it.

     The parts come in the order the language asks for:

     ```
     name of direct  above 1 under 2  with a and b  without c  given d:1, e:2
          └ direct ┘ └ prepositions ┘ └ true ─────┘ └ false ─┘ └ other values ┘
     ```

     A value that is an operation is put in parentheses, so that it
     cannot be read as part of the next label.
     */
    func labeledCall(_ node: LabeledCall) -> SourceText {
        self.parts(self.labeledCallParts(node), barred: self.barring.labeledCallParts(node))
    }

    /** The parts of a labeled call, in order: the name, then each group of parameters with its word. */
    func labeledCallParts(_ node: LabeledCall) -> [SourceText] {
        var call = [self.name(node.name, .function)]
        if node.direct != nil {
            call.append("of " + self.expr(node.direct, .term))
        }
        var enabled: [SourceText] = []
        var disabled: [SourceText] = []
        var given: [SourceText] = []
        for argument in node.arguments {
            if case let .code(code) = argument.label, let word = handlerPrepositions[code] {
                call.append(SourceText(word, .parameter) + " " + self.expr(argument.value, .term))
                continue
            }
            let label = self.givenLabel(argument.label)
            if let boolean = argument.value as? BooleanLiteral {
                if boolean.value {
                    enabled.append(label)
                } else {
                    disabled.append(label)
                }
            } else {
                given.append(label + ":" + self.expr(argument.value, .term))
            }
        }
        if !enabled.isEmpty {
            call.append("with " + enabled.wordList)
        }
        if !disabled.isEmpty {
            call.append("without " + disabled.wordList)
        }
        if !given.isEmpty {
            call.append("given " + given.joined(separator: ", "))
        }
        return call
    }
}
