import Extensions
import Terminology

extension SourceFormatter {
    /**
     Prints one handler: its header, its statements, and its `end` line.
     See `handlerHeader` for the forms of the header. A comment of the
     source can end the first line and the last one, and the first line
     starts with `to` when the source has that word.
     */
    func handler(_ handler: Handler, _ indent: Int) -> SourceText {
        let opening = self.endComment(handler.comments.opening)
        let closing = self.endComment(handler.comments.closing)
        // The compiler can read the name with `on`, as one word: `on styles` is a
        // property of the language. Then the two lines have the name between bars.
        var lines = self.lines(of: handler, indent)
        let found = self.wordsReadLonger(in: lines.first)
        if !found.isEmpty {
            lines = self.avoiding(found).lines(of: handler, indent)
        }
        let body = self.inside(handler).statements(handler.body, indent + 1)
        return self.noting(handler, lines.first + opening + "\n" + body + lines.last + closing, indent)
    }

    /** The first line of a handler and its `end` line, with no comment. */
    func lines(of handler: Handler, _ indent: Int) -> (first: SourceText, last: SourceText) {
        let prefix = self.margin(indent) + SourceText(syntax: handler.startsWithTo ? "to" : "on")
        let last = self.margin(indent) + "end"
        if let (header, end) = self.colonHeader(handler) {
            return ("\(prefix) \(header)", "\(last) \(end)")
        }
        let (name, parameters) = self.handlerHeader(handler)
        return ("\(prefix) \(name)\(parameters)", "\(last) \(name)")
    }

    /**
     Prints a handler. One that answers a command of an application is
     printed inside `using terms from`, where the words of the command
     compile:

     ```
     using terms from application "Mail"
         on perform mail action with messages theMessages for rule theRule
             …
         end perform mail action with messages
     end using terms from
     ```

     Outside the handlers the block itself leaves nothing in the
     compiled script (inside one, see `UsingTerms`), but the event does: it says whether the source had the words or the code
     (see `EventIdentifier.isRawForm`). The dictionary that has the
     command gives the application. When no dictionary has it, or a
     label has no word, the raw form is printed.

     The same block, for the scripting additions, is around a handler
     that names one of their commands by its word in a script that does
     not load them: see `Handler.usesWordsOfAdditions`.
     */
    func handlerBlock(_ handler: Handler, _ indent: Int) -> SourceText {
        // A handler that names a command of a scripting addition, in a script that does not load them.
        if handler.usesWordsOfAdditions, let additions = self.additionsTerms {
            var inner = self
            inner.allTerms = additions
            inner.terms = additions
            let prefix = self.margin(indent)
            return prefix + "using terms from " + SourceText("scripting additions", .type) + "\n" + inner.handler(handler, indent + 1)
                + "\n" + prefix + "end using terms from"
        }
        guard
            let code = handler.eventCode,
            !handler.isRunHandler,
            !handler.isRawEvent,
            let all = self.allTerms ?? self.terms,
            let application = all.application(of: code)
        else {
            return self.handler(handler, indent)
        }
        var inner = self
        inner.allTerms = all
        inner.terms = all.scoped(to: application)
        inner.usingTerms = true
        guard !inner.handlerHeader(handler).name.text.hasPrefix("«") else {
            return self.handler(handler, indent)
        }
        let prefix = self.margin(indent)
        return prefix + "using terms from " + SourceText("application", .type) + " " + application.stringLiteral + "\n" + inner.handler(handler, indent + 1)
            + "\n" + prefix + "end using terms from"
    }

    /**
     Returns the header of a handler written with colons, and the name
     after `end`:

     ```
     on tableView:tv objectValueForTableColumn:c row:r
         …
     end tableView:objectValueForTableColumn:row:
     ```

     This is the form of a handler whose name has one `_` for each
     parameter: `tableView_objectValueForTableColumn_row_(tv, c, r)`.
     Apple's tools always print it with colons.

     The compiler writes the name of this form in lower case in the
     file. A name that the file stores with a capital letter is another
     name (see `Script.barredNames`): it keeps its parentheses, and it
     is written between bars.

     - Returns: `nil` for any other handler.
     */
    func colonHeader(_ handler: Handler) -> (header: SourceText, end: SourceText)? {
        guard
            !handler.isRunHandler,
            handler.eventCode == nil,
            handler.name.text.hasSuffix("_"),
            !self.barredNames.contains(handler.name.text),
            !handler.parameters.isEmpty,
            handler.parameters.allSatisfy({ $0.label == nil })
        else {
            return nil
        }
        let parts = handler.name.text.split(separator: "_", omittingEmptySubsequences: false).dropLast()
        guard
            parts.count == handler.parameters.count,
            parts.allSatisfy({ !$0.isEmpty })
        else {
            return nil
        }
        // Before a colon too, a word of the language needs bars: `|error|:`, `|count|:`.
        let names = parts.map { self.name(Name(String($0)), .function) }
        let header = zip(names, handler.parameters).map { $0 + ":" + self.parameter($1) }.joined(separator: " ")
        return (header, names.map { $0 + ":" }.joined())
    }

    /**
     Returns the two parts of a handler header: the name, and the
     parameters with a space in front when there are some.

     ```
     on run argv                                     run handler
     on open theFiles                                event, no label
     on display dialog msg buttons btns              event, labels known
     on «event xxxxyyyy» direct given «class c»:v    event, other labels
     on name(a, b)                                   user handler
     on name of direct above x given flag:f          user handler, labels
     ```
     */
    func handlerHeader(_ handler: Handler) -> (name: SourceText, parameters: SourceText) {
        let labeled = handler.parameters.filter { $0.label != nil }
        let unlabeled = handler.parameters.filter { $0.label == nil }
        if handler.isRunHandler {
            return (SourceText("run", .command), self.directParameters(unlabeled))
        }
        if let eventCode = handler.eventCode {
            return self.eventHeader(eventCode, unlabeled, labeled)
        }
        let name = self.name(handler.name, .function)
        if labeled.isEmpty {
            return (name, "(" + unlabeled.map { self.parameter($0) }.joined(separator: ", ") + ")")
        }
        // `on |contained| by x`: see `before`.
        let parameters = self.labeledParameters(unlabeled.first, labeled)
        let barred = self.barring.labeledParameters(unlabeled.first, labeled)
        return (self.before(name, parameters.first ?? SourceText(), barred: self.barring.name(handler.name, .function)), " " + self.parts(parameters, barred: barred))
    }

    /** Prints the parameters that have no label, each with a space in front. */
    func directParameters(_ unlabeled: [Parameter]) -> SourceText {
        unlabeled.map { " " + self.parameter($0) }.joined()
    }

    /**
     Returns the header of a handler that answers an Apple event.

     The labels are printed as words only for a command that a script
     can use without a `tell` block. For a command of an application the
     words would not compile there, so the raw form is used, unless the
     handler is printed inside `using terms from` (see `handlerBlock`).
     */
    func eventHeader(_ eventCode: EventCode, _ unlabeled: [Parameter], _ labeled: [Parameter]) -> (name: SourceText, parameters: SourceText) {
        let direct = self.directParameters(unlabeled)
        if labeled.isEmpty {
            let command = self.terms?.scriptCommand(eventCode) ?? self.terms?.command(eventCode)
            return (command.map { SourceText($0.name, .command) } ?? eventCode.rawEvent, direct)
        }
        if let command = self.usingTerms ? self.terms?.command(eventCode) : self.terms?.scriptCommand(eventCode),
           let words = self.eventParameters(command, unlabeled, labeled)
        {
            return (SourceText(command.name, .command), " " + self.parts(words, barred: self.barring.eventParameters(command, unlabeled, labeled) ?? words))
        }
        let given = labeled.map { self.givenLabel($0.label, raw: true) + ":" + self.parameter($0) }
        return (eventCode.rawEvent, direct + " given " + given.joined(separator: ", "))
    }

    /**
     The parameters of a handler that answers an Apple event, each
     labeled one with its word: `f`, `after receiving x`. `nil` when a
     label has no word.
     */
    func eventParameters(_ command: Command, _ unlabeled: [Parameter], _ labeled: [Parameter]) -> [SourceText]? {
        let words = labeled.compactMap { parameter in
            parameter.code.flatMap { code in command.parameters[code].map { self.parameterLabel($0.name, code) } }.map { $0 + " " + self.parameter(parameter) }
        }
        return words.count == labeled.count ? unlabeled.map { self.parameter($0) } + words : nil
    }

    /**
     Prints the parameters of a user handler that has labels:

     ```
     on name of direct above x given flag:f
            └────────────────────────────┘
     ```

     A label that is a preposition is written before its parameter. The
     other labels come after `given`. Each group is one part of the
     result: `of direct`, `above x`, `given flag:f`.
     */
    func labeledParameters(_ direct: Parameter?, _ labeled: [Parameter]) -> [SourceText] {
        var parameters: [SourceText] = direct.map { ["of " + self.parameter($0)] } ?? []
        var given: [SourceText] = []
        for parameter in labeled {
            if let word = parameter.code.flatMap({ handlerPrepositions[$0] }) {
                parameters.append(SourceText(word, .parameter) + " " + self.parameter(parameter))
            } else {
                given.append(self.givenLabel(parameter.label) + ":" + self.parameter(parameter))
            }
        }
        if !given.isEmpty {
            parameters.append("given " + given.joined(separator: ", "))
        }
        return parameters
    }

    /** Prints what receives a parameter: a name, or a pattern such as `{a, b}`. */
    func parameter(_ parameter: Parameter) -> SourceText {
        if let pattern = parameter.pattern {
            return self.expr(pattern)
        }
        return self.name(parameter.name)
    }

    /**
     Prints a label that is used after `given`, `with` or `without`. A
     label that the author made is a name of the author, and a label
     that is a word of a dictionary has the kind of that word:

     ```
     given flag:x      variable
     given size:x      property
     given text:x      type
     ```

     - `raw`: print a code as `«class xxxx»` also when the terminology
       has a word for it.
     */
    func givenLabel(_ label: Label?, raw: Bool = false) -> SourceText {
        switch label {
        case let .word(word):
            self.name(word)
        case let .code(code):
            raw ? code.rawClass : self.keyword(Keyword(code: .four(code)))
        case nil:
            self.name("")
        }
    }
}

/**
 The prepositions that can label a parameter of a user handler, by
 their code. They are words of the language itself:

 ```
 on polish to x
 findNumbers of numberList above 1
 ```
 */
let handlerPrepositions: [Code4: String] = [
    "abou": "about", "abve": "above", "agst": "against", "aprt": "apart from", "arnd": "around",
    "asdf": "aside from", "at  ": "at", "belw": "below", "bnth": "beneath", "bsid": "beside",
    "btwn": "between", "by  ": "by", "for ": "for", "from": "from", "isto": "instead of",
    "into": "into", "on  ": "on", "onto": "onto", "outo": "out of", "over": "over",
    "snce": "since", "thgh": "through", "thru": "thru", "to  ": "to", "undr": "under",
]
