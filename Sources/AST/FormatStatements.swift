extension SourceFormatter {
    /**
     Prints statements, one after the other, each ended by a line feed.

     A comment of the source that is at the end of a line is added to
     the last line of the statement before it:

     ```
     set x to 1 -- one
     if x > 0 then
         log x
     end if -- done
     ```

     With no statement before it to take it, it is printed on a line of
     its own. So is the comment of the first line of a block that no
     block has taken (see `headerComment`).
     */
    func statements(_ statements: [any Stmt], _ indent: Int) -> SourceText {
        var out = SourceText()
        guard !self.leavesOutStatements else {
            return out
        }
        // True when the text ends with the last line of a statement of the code.
        var takesComment = false
        for statement in statements {
            if let comment = statement as? SourceComment {
                if comment.place == .endOfLine, takesComment {
                    out.removeLast()
                    out += " " + comment.printed + "\n"
                } else {
                    out += self.margin(indent) + comment.printed + "\n"
                }
                takesComment = false
                continue
            }
            out += self.stmt(statement, indent)
            out += "\n"
            takesComment = !(statement is Blank || statement is Comment || statement is Unreached || statement is JumpLabel)
        }
        return out
    }

    /**
     Prints one statement, with its margin, as the compiler can read it
     (see `readable(_:_:)`). Its text is noted with its instructions:
     see `noting`.
     */
    func stmt(_ statement: any Stmt, _ indent: Int) -> SourceText {
        self.noting(statement, self.readable(statement, indent), indent)
    }

    /**
     Prints one statement, with its margin. A statement is a block, with
     statements inside it, or one line (see `line`).
     */
    func printed(_ statement: any Stmt, _ indent: Int) -> SourceText {
        switch statement {
        case let node as If:
            self.oneLine(node, indent) ?? self.ifBlock(node, indent)
        case let node as Repeat:
            self.inside(node).block(self.repeatHeader(node), node.body, end: "end repeat", indent)
        case let node as Try:
            self.tryBlock(node, indent)
        case let node as Tell:
            self.oneLine(node, indent) ?? self.inside(node).block("tell " + self.expr(node.target, .or), node.body, end: "end tell", indent)
        case let node as Considering:
            self.consideringBlock(node, indent)
        case let node as Timeout:
            self.block("with timeout of " + self.expr(node.seconds) + " " + SourceText("seconds", .type), node.body, end: "end timeout", indent)
        case let node as Transaction:
            self.block("with transaction" + (node.session.map { " " + self.expr($0) } ?? SourceText()), node.body, end: "end transaction", indent)
        case let node as UsingTerms:
            self.inside(node).block(self.usingTermsHeader(node), node.body, end: "end using terms from", indent)
        case is Blank:
            SourceText()
        case let node as SourceComment:
            // Alone, a comment of the source is a line of its own: see `statements`.
            self.margin(indent) + node.printed
        case let node as Unreached:
            self.unreached(node, indent)
        default:
            if let object = (statement as? Expression)?.value as? ScriptObject {
                self.scriptObject(object, indent)
            } else {
                self.margin(indent) + self.line(statement)
            }
        }
    }

    /**
     The printer for the statements of a `tell` block. The compiler
     knows the words of an application only inside a `tell` block for
     it, and the printer follows it:

     ```
     tell application "Finder"                 the words of Finder
         tell application "System Events"      those of System Events, not of Finder
             tell me                           no change
             tell process 1                    no change
             tell current application          no application
     ```

     The application can be given by its name, its path or its
     identifier (see `applicationName`), not by a variable.
     */
    func inside(_ node: Tell) -> SourceFormatter {
        var inner = self
        let all = self.allTerms ?? self.terms
        inner.allTerms = all
        if let application = node.target?.applicationName {
            // Not the words of the scripting additions, in a script that does not load them.
            inner.terms = (self.scriptTerms ?? all)?.scoped(to: application)
        } else if node.target is CurrentApplication {
            inner.terms = all
        } else {
            return self
        }
        return inner
    }

    /**
     The printer for the statements of a `using terms from` block: the
     words of its application, or of its script library, are known
     there. Inside `using terms from scripting additions`, those of no
     application are, whatever block is around it.

     A script with a `use` line and no `use scripting additions` knows
     the words of the scripting additions only inside this last block.
     The compiler was asked: inside the block, `tell current
     application` keeps them, and a `tell` block for an application
     takes them away again.
     */
    func inside(_ node: UsingTerms) -> SourceFormatter {
        var inner = self
        let all = self.allTerms ?? self.terms
        inner.allTerms = all
        if let library = node.application?.libraryName {
            inner.terms = (self.scriptTerms ?? all)?.scoped(toLibrary: library)
            inner.usingTerms = true
            return inner
        }
        guard let application = node.application?.applicationName else {
            // Without an application, the block is the one of the scripting additions; a block for
            // an application that is not known, like one given by a variable, changes nothing.
            if node.application == nil {
                // In a script that does not load them, their words are known from here.
                inner.allTerms = self.additionsTerms ?? all
                inner.terms = inner.allTerms
                inner.usingTerms = false
            }
            return inner
        }
        inner.terms = (self.scriptTerms ?? all)?.scoped(to: application)
        inner.usingTerms = true
        return inner
    }

    /** The first line of a `using terms from` block. */
    func usingTermsHeader(_ node: UsingTerms) -> SourceText {
        "using terms from " + (node.application.map { self.expr($0, .or) } ?? SourceText("scripting additions", .type))
    }

    /** The printer for the statements of a loop: see `insideRepeatWith`. */
    func inside(_ node: Repeat) -> SourceFormatter {
        guard node.kind == .in || node.kind == .range else {
            return self
        }
        var inner = self
        inner.insideRepeatWith = true
        return inner
    }

    /**
     Returns the one statement that a block has, when it can follow the
     first line of the block on the same line: `if x then y`, `tell x to
     y`. `nil` for a block of no statement, or of more than one line: a
     comment and an empty line are lines too.

     The compiler takes any one statement there, also a block, which
     then ends on its own last line:

     ```
     if a then repeat 2 times
         log 1
     end repeat
     ```
     */
    func oneStatement(_ body: [any Stmt]) -> any Stmt? {
        guard
            body.count == 1,
            let statement = body.first
        else {
            return nil
        }
        switch statement {
        case is SourceComment, is Comment, is Blank, is Unreached, is JumpLabel, is JumpTo, is UsingTerms, is Declaration:
            return nil
        default:
            return (statement as? Expression)?.value is ScriptObject ? nil : statement
        }
    }

    /**
     Prints an `if` statement on one line, when the source has it so
     and the block is one statement with no `else` part. `nil` when it
     is printed as a block.
     */
    func oneLine(_ node: If, _ indent: Int) -> SourceText? {
        guard let statement = self.oneLineStatement(node) else {
            return nil
        }
        let prefix = self.margin(indent)
        return self.oneLineStart(node, indent) + self.stmt(statement, indent).dropFirst(prefix.text.count)
    }

    /** Prints a `tell` statement on one line, when the source has it so and the block is one statement: see `oneLine`. */
    func oneLine(_ node: Tell, _ indent: Int) -> SourceText? {
        guard let statement = self.oneLineStatement(node) else {
            return nil
        }
        let prefix = self.margin(indent)
        return self.oneLineStart(node, indent) + self.inside(node).stmt(statement, indent).dropFirst(prefix.text.count)
    }

    /** The one statement of an `if` statement that is printed on one line: `nil` when it is printed as a block. */
    func oneLineStatement(_ node: If) -> any Stmt? {
        node.isOnOneLine && node.else.isEmpty ? self.oneStatement(node.then) : nil
    }

    /** The one statement of a `tell` statement that is printed on one line: `nil` when it is printed as a block. */
    func oneLineStatement(_ node: Tell) -> any Stmt? {
        node.isOnOneLine ? self.oneStatement(node.body) : nil
    }

    /** The start of an `if` statement on one line, with its margin: the text before its one statement. */
    func oneLineStart(_ node: If, _ indent: Int) -> SourceText {
        self.margin(indent) + "if " + self.expr(node.condition) + " then "
    }

    /** The start of a `tell` statement on one line, with its margin: the text before its one statement. */
    func oneLineStart(_ node: Tell, _ indent: Int) -> SourceText {
        self.margin(indent) + "tell " + self.expr(node.target, .or) + " to "
    }

    /**
     The size of the text before the one statement of a statement that
     is printed on one line, in bytes: `nil` for another statement.
     */
    func sizeOfOneLineStart(_ statement: any Stmt, _ indent: Int) -> Int? {
        if let node = statement as? If, self.oneLineStatement(node) != nil {
            return self.oneLineStart(node, indent).size
        }
        if let node = statement as? Tell, self.oneLineStatement(node) != nil {
            return self.oneLineStart(node, indent).size
        }
        return nil
    }

    /**
     True for a statement that is printed with statements inside it,
     on lines of their own: a block, the statement that makes a script
     object, and a statement on one line that has one of them.
     */
    func holdsStatements(_ statement: any Stmt) -> Bool {
        var statement = statement
        while true {
            switch statement {
            case let node as If:
                guard let inner = self.oneLineStatement(node) else {
                    return true
                }
                statement = inner
            case let node as Tell:
                guard let inner = self.oneLineStatement(node) else {
                    return true
                }
                statement = inner
            case is Repeat, is Try, is Considering, is Timeout, is Transaction, is UsingTerms, is Unreached:
                return true
            default:
                return (statement as? Expression)?.value is ScriptObject
            }
        }
    }

    /**
     Prints a block: its first line, its statements one level deeper,
     and its last line. A comment of the source can end the first line
     (see `headerComment`).
     */
    func block(_ header: SourceText, _ body: [any Stmt], end: SourceText, _ indent: Int) -> SourceText {
        let prefix = self.margin(indent)
        let (comment, rest) = self.headerComment(body)
        return prefix + header + comment + "\n" + self.statements(rest, indent + 1) + prefix + end
    }

    /** Prints a statement that is one line, without its margin. */
    func line(_ statement: any Stmt) -> SourceText {
        switch statement {
        case let node as SetStmt:
            "set " + self.setTarget(node.target) + " to " + self.expr(node.value, .statement)
        case let node as Copy:
            "copy " + self.expr(node.source, .or) + " to " + self.expr(node.target)
        case let node as Expression:
            self.expressionStatement(node)
        case let node as ErrorStmt:
            self.parts(
                ["error"] + self.commandArguments(node.arguments, rawOnly: false, words: errorLabels),
                barred: ["error"] + self.barring.commandArguments(node.arguments, rawOnly: false, words: errorLabels),
            )
        case let node as Declaration:
            SourceText(syntax: node.global ? "global " : "local ") + node.names.map { self.variable($0, code: node.codes[$0.text]) }.joined(separator: ", ")
        case let node as Continue:
            "continue " + (node.call == nil ? .raw("«unresolved»") : self.expr(node.call, .statement))
        case let node as Return:
            node.value == nil ? "return" : "return " + self.expr(node.value, .statement)
        case is ExitRepeat:
            "exit repeat"
        case let node as Comment:
            // A comment of the tool can name a handler or a variable of the file: it stays one line.
            .marking("-- " + node.text, .note)
        case let node as JumpLabel:
            .raw("«label \(node.number)»")
        case let node as JumpTo:
            // A mark of the tool: the test inside it is printed as the code has it.
            .raw("«jump to " + (node.label.map { "label \($0)" } ?? node.place))
                + (node.unless.map { .raw(" unless ") + self.expr($0) } ?? SourceText()) + .raw("»")
        default:
            SourceText("-- unsupported statement " + statement.nodeName, .note)
        }
    }

    /**
     Prints statements that no run reaches as comments, one for each
     line they take, under a line that says what they are.
     */
    func unreached(_ node: Unreached, _ indent: Int) -> SourceText {
        let prefix = self.margin(indent)
        var lines = [prefix + SourceText("-- never reached:", .note)]
        for line in self.statements(node.body, 1).text.split(separator: "\n") where !line.allSatisfy(\.isWhitespace) {
            lines.append(prefix + SourceText("-- " + line, .note))
        }
        return lines.joined(separator: "\n")
    }

    /**
     Prints a `considering` or `ignoring` block:

     ```
     considering case, diacriticals and punctuation
     ignoring white space
     considering case but ignoring white space
     ```
     */
    func consideringBlock(_ node: Considering, _ indent: Int) -> SourceText {
        // `case`, `white space`: constants of the language.
        let ignored = node.ignored.map { SourceText($0, .constant) }.wordList
        if node.options.isEmpty, !node.ignored.isEmpty {
            return self.block("ignoring " + ignored, node.body, end: "end ignoring", indent)
        }
        var header = "considering " + node.options.map { SourceText($0, .constant) }.wordList
        if !node.ignored.isEmpty {
            header += " but ignoring " + ignored
        }
        return self.block(header, node.body, end: "end considering", indent)
    }

    /**
     Prints an `if` block. An `else` part that is one `if` and nothing
     more is printed as `else if`:

     ```
     if a then
         …
     else if b then
         …
     else
         …
     end if
     ```

     Each `else if` part is an `if` statement of its own in the code.
     Its text is noted with its instructions: from its line to the line
     before `end if`.
     */
    func ifBlock(_ node: If, _ indent: Int) -> SourceText {
        let prefix = self.margin(indent)
        var out = SourceText()
        var branch = node
        // The `else if` parts, each with the place where its line starts.
        var chained: [(node: If, start: Int)] = []
        /** Adds one part: its first line, with the comment of the source that ends it, and its statements. */
        func part(_ line: SourceText, _ body: [any Stmt]) {
            let (comment, rest) = self.headerComment(body)
            out += prefix + line + comment + "\n"
            out += self.statements(rest, indent + 1)
        }
        part("if \(self.expr(branch.condition)) then", branch.then)
        while branch.else.count == 1, let next = branch.else[0] as? If {
            chained.append((next, out.size + prefix.size))
            part("else if \(self.expr(next.condition)) then", next.then)
            branch = next
        }
        if !branch.else.isEmpty {
            part("else", branch.else)
        }
        // The last part first: it is inside the ones before it.
        for (inner, start) in chained.reversed() {
            if let code = self.code, let range = code.range(of: inner) {
                out.note(function: code.offset, code: range, from: start, to: out.size - 1)
            }
        }
        out += "\(prefix)end if"
        return out
    }

    /**
     Prints the first line of a `repeat` block:

     ```
     repeat                          repeat with x in list
     repeat 3 times                  repeat with i from 1 to 9
     repeat while a                  repeat with i from 1 to 9 by 2
     repeat until a
     ```
     */
    func repeatHeader(_ node: Repeat) -> SourceText {
        switch node.kind {
        case .times:
            "repeat " + self.expr(node.times) + " times"
        case .while:
            "repeat while " + self.expr(node.condition)
        case .until:
            "repeat until " + self.expr(node.condition)
        case .in:
            "repeat with " + self.variable(node.variable, code: node.variableCode) + " in " + self.expr(node.collection, .or)
        case .range:
            self.parts(self.repeatRangeParts(node), barred: self.barring.repeatRangeParts(node))
        case .forever:
            "repeat"
        }
    }

    /** The parts of the first line of `repeat with i from 1 to 9 by 2`, each one with its word. */
    func repeatRangeParts(_ node: Repeat) -> [SourceText] {
        var header: [SourceText] = ["repeat with " + self.variable(node.variable, code: node.variableCode), "from " + self.expr(node.from), "to " + self.expr(node.to)]
        // The compiler always stores a step: 1 when the source has none.
        if let step = node.by, (step as? NumberLiteral).map({ $0.isReal || $0.integer != 1 }) ?? true {
            header.append("by " + self.expr(step))
        }
        return header
    }

    /**
     Prints an expression that is a statement. One that starts with the
     word `return` is put in parentheses, or it would be a `return`
     statement. `return` is a text constant, and it can also be the
     name of a variable (see `variable`):

     ```
     (return & "a")
     ```
     */
    func expressionStatement(_ node: Expression) -> SourceText {
        let text = self.expr(node.value, .statement)
        if node.hasGet {
            return "get " + text
        }
        let word = "return"
        guard
            text.text.hasPrefix(word),
            text.text.unicodeScalars.dropFirst(word.count).first.map({ !($0.isLetter || $0.isDecimalDigit || $0 == "_") }) ?? true
        else {
            return text
        }
        return "(" + text + ")"
    }

    /** The parts of the line `on error message number n from f`, each one with its word. */
    func errorHeaderParts(_ node: Try) -> [SourceText] {
        var header: [SourceText] = ["on error"]
        if let pattern = node.errorPattern {
            header.append(self.expr(pattern, .term))
        } else if !node.errorName.isEmpty {
            header.append(self.name(node.errorName))
        }
        for parameter in node.parameters {
            header.append(SourceText(parameter.label.rawValue, .parameter) + " " + self.expr(parameter.value, .term))
        }
        return header
    }

    /**
     Prints a `try` block. The `on error` line is printed when the block
     has statements for an error, or a variable that receives one:

     ```
     try
         …
     on error message number n partial result p from f to t
         …
     end try
     ```
     */
    func tryBlock(_ node: Try, _ indent: Int) -> SourceText {
        let prefix = self.margin(indent)
        let (comment, body) = self.headerComment(node.body)
        var out = prefix + "try" + comment + "\n" + self.statements(body, indent + 1)
        if !node.errorBody.isEmpty || !node.errorName.isEmpty || node.errorPattern != nil || !node.parameters.isEmpty {
            let (errorComment, errorBody) = self.headerComment(node.errorBody)
            out += prefix + self.parts(self.errorHeaderParts(node), barred: self.barring.errorHeaderParts(node)) + errorComment + "\n"
            out += self.statements(errorBody, indent + 1)
        }
        out += prefix + "end try"
        return out
    }
}
