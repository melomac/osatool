import Extensions
import Terminology

/**
 How many blocks deep a line is indented at most. A deeper line starts
 at the same column as a line of this depth.

 The spaces in front of a line grow with its depth, so the size of a
 source grows with the depth times the number of lines. Apple's
 compiler accepts more than 1,000 blocks, one inside the other
 (`INTERNALS.md` 10.5): code of 61 KB with 1,024 blocks and 60,000
 statements inside them gave 252 MB of source, and it gives 17 MB with
 this limit.

 The deepest line of the scripts of macOS and of the test files is 11
 blocks deep.
 */
let maximumIndent = 64

/** The names that `SourceFormatter.name` notes while a script is printed: see `SourceFormatter.script`. */
final class NameNotes {
    var names: Set<String> = []
}

/**
 Prints a syntax tree as AppleScript source text.

 `terms` is used to turn codes into words. Without it, codes are printed
 in their raw form, for example `«class pnam»`.

 The printer is in several files, one for each part of the language:

 ```
 Format.swift              a script, its members, a script object
 FormatHandlers.swift      the header of a handler
 FormatStatements.swift    statements and blocks
 FormatExpressions.swift   values and operators
 Precedence.swift          where parentheses are needed
 FormatCalls.swift         calls to commands and to handlers
 FormatSpecifiers.swift    object specifiers: `item 1 of x`
 FormatText.swift          strings, names and raw codes
 FormatWords.swift         a word that the compiler reads with the word before it
 ```
 */
package struct SourceFormatter {
    /**
     The words known where the printer is: those of the language and of
     scripting additions, and inside a `tell` block those of the
     application (see `inside(_:)`).
     */
    package var terms: Registry?
    /** The words outside every `tell` block, once a block is entered. */
    var allTerms: Registry?
    /** True inside `using terms from`: a command of the application can be named with its words. */
    var usingTerms = false
    /**
     The words of the script outside every block, set by `script`: a
     `tell` block for an application adds its words to these.
     */
    var scriptTerms: Registry?
    /**
     The same words with those of the scripting additions, in a script
     that does not load them. Their words are known only inside `using
     terms from scripting additions`: see `inside(_:)`, and
     `Handler.usesWordsOfAdditions` for a block that the code does not
     show. `nil` in any other script.
     */
    var additionsTerms: Registry?

    /**
     True while the statements of a `repeat with` loop are printed.
     There, Apple's tools put every call written with colons in
     parentheses: `(a's addObject:i)`.
     */
    var insideRepeatWith = false
    /** The expression that is printed without the word `the` before it: see `bare`. */
    var withoutArticle: any Expr?
    /**
     True where a container is written with `of` only, whatever the
     stored source says: no `x's`, no `my`, no `its` (see
     `inContainer`). These are the places where the compiler reads such
     a word with what is before it: the object after `before` or
     `after`, an end of a range, a property that is a key or an index.
     */
    var plainContainers = false

    /** True in the copy that prints a piece again with every name of `joiningWords` between bars: see `before`. */
    var barsJoiningNames = false
    /**
     The names that have bars everywhere in the script: those that the
     file stores with a capital letter (`Script.barredNames`), and
     those that `script` finds.
     */
    var barredNames: Set<String> = []
    /** Where `name` notes the names for `barredNames`, while a script is printed the first time. */
    var notes: NameNotes?
    /**
     The words that this printer does not write as they are, in lower
     case: a name of the user gets bars, and a term keeps its code. It
     is the printer of the second print of a statement (see `readable`).
     */
    var avoided: Set<String> = []
    /**
     True for the printer that writes the lines of a block without the
     statements inside it: `statements` then prints nothing. These
     lines are read alone before the block is printed (see
     `readable(_:_:)`).
     */
    var leavesOutStatements = false
    /**
     Counts the bytes that `wordsReadLonger` looks at, for a test that
     asks for it: the printer must read each line once.
     */
    var readCount: ReadCount?
    /**
     The codes that name a variable where this printer is: those of
     the handler that it prints (see `Handler.variableCodes`). Not
     those of a handler around it: in a script object made in a
     handler, the word of a variable of that handler is the property
     of `it` again, in the values of the properties and in the
     handlers.
     */
    var variableCodes: Set<Code4> = []
    /**
     The labels of one word that the command has whose arguments this
     printer writes, in lower case. There the compiler reads such a
     word as the label, so a name of the user gets bars, as Apple's
     formatter writes it:

     ```
     display dialog "a" buttons |buttons| of s        `buttons` is a label of `display dialog`
     set z to buttons of s                            a plain name in any other place
     display dialog "a" buttons f(buttons)            and in the arguments of a call inside
     ```
     */
    var labelNames: Set<String> = []
    /**
     The object that this printer does not name. The compiler worked
     it out once for several parts, and the source names it once:

     ```
     text 1 thru length of x       an end of a range (see `rangeEnd`)
     {it, name of word 1} of x     the items of a list (see `partsOfObject`)
     ```

     In the copy that prints such a part, the object itself is `it`,
     and a part of it has no ` of x`. A range with no container has
     its ends in this object.
     */
    var unnamed: any Expr?
    /**
     Where the handler that is printed is in the code of the file. With
     it, the text of each statement is noted with its instructions
     (`SourceText.places`). `nil` outside the handlers, and for a
     handler that was not read from a file.
     */
    var code: HandlerCode?

    package init(terms: Registry? = nil) {
        self.terms = terms
    }

    /**
     Prints a whole script: its members, in order. The words of an
     application named by a `use` line are known in all of it.

     A name that is a word of an application has bars only inside the
     `tell` block of that application. With a capital letter that is two
     variables for the compiler: `Subject` and `|Subject|`. So the
     script is printed once to find these names (see `name`), and once
     more with bars around them everywhere.

     A name that the file stores with a capital letter has bars
     everywhere from the first print: see `Script.barredNames`.
     */
    package func script(_ script: Script) -> SourceText {
        var whole = self
        whole.barredNames = script.barredNames
        whole.terms = self.terms?.using(script.uses.compactMap(\.dictionaryName), scriptingAdditions: script.uses.loadScriptingAdditions)
        whole.scriptTerms = whole.terms
        whole.additionsTerms = script.uses.loadScriptingAdditions ? nil : self.terms?.using(script.uses.compactMap(\.dictionaryName))
        let notes = NameNotes()
        whole.notes = notes
        func text() -> SourceText {
            whole.declarations(script.members, then: script.comments.inside, 0, keepsLayout: script.keepsLayout, isScript: true).joined(separator: "\n") + "\n"
        }
        let first = text()
        if notes.names.isEmpty {
            return first
        }
        whole.notes = nil
        whole.barredNames.formUnion(notes.names)
        return text()
    }

    /**
     The lines of the declarations of a script, or of a script object,
     then those of the source that come after its last line of code.

     With the layout of the source (`Script.keepsLayout`), the lines
     before each declaration are printed as the source has them, every
     empty line and no other:

     ```
     property p : 1
     property q : 2
                         an empty line of the source
     on f()
     end f
     on g()              none in the source, and none here
     end g
     ```

     If not, the declarations are blocks, with one empty line between
     two of them (`blocks`).

     - `isScript`: for a whole script, whose last lines are the end of
       the file: the empty lines after them are not printed.
     */
    func declarations(_ members: [Member], then last: [SourceLine], _ indent: Int, keepsLayout: Bool, isScript: Bool) -> [SourceText] {
        guard keepsLayout else {
            let blocks = self.blocks(members, then: last, indent)
            return blocks.isEmpty ? [] : [blocks.joined(separator: "\n\n")]
        }
        /** Lines of the source as they are: each comment with its margin, and an empty text for each empty line. */
        func asTheyAre(_ lines: [SourceLine]) -> [SourceText] {
            lines.map { $0.comment.map { self.margin(indent) + $0.printed } ?? SourceText() }
        }
        var lines: [SourceText] = []
        for member in members {
            lines += asTheyAre(member.comments.before)
            if let text = self.member(member, indent) {
                lines.append(text)
            }
        }
        lines += asTheyAre(last)
        while isScript, lines.last?.isEmpty == true {
            lines.removeLast()
        }
        return lines
    }

    /**
     Prints one declaration, without the lines of the source before it:
     a line, or a block. `nil` for a run handler that is written as
     statements and has none.
     */
    func member(_ member: Member, _ indent: Int) -> SourceText? {
        let prefix = self.margin(indent)
        switch member {
        case let .use(use):
            return prefix + self.noting(use.stored, self.use(use)) + self.endComment(use.comments.opening)
        // A line is read again as the lexer reads it: see `readable`.
        case let .globals(declaration):
            return prefix + self.readable { $0.line(declaration) }
        case let .property(property):
            var line = self.readable { "property " + $0.propertyName(property) + " : " + $0.expr(property.value) }
            // A property of an object that a handler makes is a statement of the initializer of the object.
            if let code = property.code {
                line.note(function: code.offset, code: code.range, from: 0)
            }
            return prefix + self.noting(property.stored, line) + self.endComment(property.comments.opening)
        case let .object(object):
            var text = self.scriptObject(object, indent)
            // An object that the initializer of another one makes: its statement there, then its own initializer.
            if let code = object.definition {
                text.note(function: code.offset, code: code.range, from: prefix.size)
            }
            return self.notingInitializer(of: object, text, indent)
        case let .handler(handler):
            var inner = self
            inner.variableCodes = handler.variableCodes
            if !handler.isImplicit {
                var text = inner.handlerBlock(handler, indent)
                // Noted after the handler, with the same text: the place is around the handler, which keeps its lines.
                if let code = handler.definition {
                    text.note(function: code.offset, code: code.range, from: prefix.size)
                }
                return text
            }
            if handler.body.isEmpty {
                return nil
            }
            // The statements of a script that name a command of a scripting addition: see `Handler.usesWordsOfAdditions`.
            let body: [any Stmt] = handler.usesWordsOfAdditions && self.additionsTerms != nil ? [UsingTerms(body: handler.body)] : handler.body
            // The statements of the script are all that is printed of its run handler.
            return self.noting(handler, inner.inside(handler).statements(body, indent).dropLast(), indent)
        }
    }

    /** The printer for the statements of a handler: it knows where their code is. */
    func inside(_ handler: Handler) -> SourceFormatter {
        var inner = self
        inner.code = handler.code
        return inner
    }

    /**
     Notes that `text` is a handler, with all of the code of its
     function: the text after the margin of its first line.
     */
    func noting(_ handler: Handler, _ text: SourceText, _ indent: Int) -> SourceText {
        // A function with no code has no bytes in the file.
        guard let code = handler.code, code.size > 0 else {
            return text
        }
        var text = text
        text.note(function: code.offset, code: 0 ..< code.size, isHandler: true, from: self.margin(indent).size)
        return text
    }

    /**
     Notes that `text` is a declaration that the file stores in
     `slots`, or in the block at `block`, and that is no code: a
     property, a `use` line, a line of a script object. The text has no
     margin, and no comment of the source at its end.
     */
    func noting(_ slots: [StoredSlot], block: Int? = nil, _ text: SourceText) -> SourceText {
        var text = text
        text.note(slots: slots, block: block, from: 0)
        return text
    }

    /**
     Notes that `text` is a script object that a handler makes, with
     all of the code of its initializer: the text after the margin of
     its first line.

     The statement that makes the object has the same text, and it is
     noted before: this place is around it. So the lines of the object
     stay those of the statement, and the instructions of the
     initializer that are of no property lead to all of the object:

     ```
     script counter             the statement of the handler: DefineActor
         property n : start     a statement of the initializer
     end script
                                the initializer: its function, its Return
     ```
     */
    func notingInitializer(of object: ScriptObject, _ text: SourceText, _ indent: Int) -> SourceText {
        guard let code = object.initializer, !code.range.isEmpty else {
            return text
        }
        var text = text
        text.note(function: code.offset, code: code.range, isHandler: true, from: self.margin(indent).size)
        return text
    }

    /**
     Notes that `text` is a statement, with its instructions: the text
     after the margin of its first line. Nothing is noted for a
     statement that is no code.
     */
    func noting(_ statement: any Stmt, _ text: SourceText, _ indent: Int) -> SourceText {
        guard
            let code = self.code,
            let range = code.range(of: statement)
        else {
            return text
        }
        var text = text
        text.note(function: code.offset, code: range, from: self.margin(indent).size)
        // The statement that makes a script object: the initializer of the object is noted around it.
        if let object = (statement as? Expression)?.value as? ScriptObject {
            return self.notingInitializer(of: object, text, indent)
        }
        return text
    }

    /**
     The blocks of a script, or of a script object: those of its
     members, then the comments of the source that come after its last
     line of code.

     These comments follow the statements of the script with no empty
     line, when the statements are what is printed last and the source
     has no empty line there. If not, they are a block of their own.
     */
    func blocks(_ members: [Member], then last: [SourceLine], _ indent: Int) -> [SourceText] {
        var blocks = self.members(members, indent)
        let comments = self.lastSourceLines(last, indent).joined(separator: "\n")
        if comments.isEmpty {
            return blocks
        }
        let isApart = last.first?.comment == nil
        if let handler = members.last?.handler, handler.isImplicit, !handler.body.isEmpty, !blocks.isEmpty, !isApart {
            blocks[blocks.count - 1] += "\n" + comments
        } else {
            blocks.append(comments)
        }
        return blocks
    }

    /**
     Prints a name of the user: a variable, a handler, a label. A word
     that the language or Standard Additions uses is written between
     bars, like any text that is not a plain word: `|count|`, `|my name|`.
     */
    func name(_ name: Name, _ kind: PieceKind = .variable) -> SourceText {
        let text = name.text
        let plain = text.identifier(kind)
        guard plain == text else {
            return plain
        }
        let barred = SourceText("|" + text + "|", kind)
        let hasCapital = text != text.lowercased()
        let joins = joiningWords[text.lowercased()] != nil
        // The compiler would read the name with the word before it (see `readable`),
        // or as a label of the command around it (see `labelNames`).
        if self.isAvoided(text) || self.labelNames.contains(text.lowercased()) {
            if hasCapital {
                self.notes?.names.insert(text)
            }
            return barred
        }
        if self.terms?.isScriptWord(text) == true {
            // A word of the application of this `tell` block only.
            if hasCapital, let all = self.allTerms, !all.isScriptWord(text) {
                self.notes?.names.insert(text)
            }
            return barred
        }
        // The compiler takes `Start` and `|Start|` for two variables
        // when the name has a capital letter. So a name like that has
        // bars everywhere when it has bars somewhere: in the source that
        // was compiled (see `Script.barredNames`), in front of `with`
        // (see `before`), or in a `tell` block (see `script`).
        if hasCapital, joins || self.barredNames.contains(text) {
            return barred
        }
        return self.barsJoiningNames && joins ? barred : plain
    }

    /**
     Returns `text` as it must be written in front of `next`, the word
     that follows it on the line.

     A few keywords are two words, and the first one alone is a plain
     name: `start with`, `contained by` (see `joiningWords`). A name
     like that needs no bars, except in front of the second word:

     ```
     display dialog start                     a variable
     display dialog |start| with icon 1       not `start with`
     repeat with i from 1 to |contained| by 2
     ```

     Only a name gets bars, not the last word of a term such as
     `arrow at start`: between bars it would be a name of the user.
     `barred` tells them apart. It is the same text, printed by
     `barring`: it ends with the word between bars when the word is a
     name.
     */
    func before(_ text: SourceText, _ next: SourceText, barred: @autoclosure () -> SourceText) -> SourceText {
        let scalars = Array(text.text.unicodeScalars)
        var start = scalars.count
        while start > 0, scalars[start - 1].isLetter || scalars[start - 1].isDecimalDigit || scalars[start - 1] == "_" {
            start -= 1
        }
        var word = String.UnicodeScalarView()
        word.append(contentsOf: scalars[start...])
        let last = String(word)
        guard
            let seconds = joiningWords[last.lowercased()],
            let second = next.text.split(separator: " ").first,
            seconds.contains(second.lowercased()),
            barred().text.hasSuffix("|" + last + "|")
        else {
            return text
        }
        // The word is the end of a name: with its bars it is the same name.
        var kept = text
        kept.removeLast(utf8: last.utf8.count)
        return kept + SourceText("|" + last + "|", text.lastKind ?? .variable)
    }

    /** A copy of the printer that writes every name of `joiningWords` between bars: see `before`. */
    var barring: SourceFormatter {
        var copy = self
        copy.barsJoiningNames = true
        return copy
    }

    /**
     Joins the parts of a line with a space, each one written as it must
     be in front of the next (see `before`). `barred` is the same parts,
     printed by `barring`.
     */
    func parts(_ parts: [SourceText], barred: @autoclosure () -> [SourceText]) -> SourceText {
        var printed: [SourceText]?
        func barredPart(_ index: Int) -> SourceText {
            let all = printed ?? barred()
            printed = all
            return index < all.count ? all[index] : parts[index]
        }
        var line = SourceText()
        for (index, part) in parts.enumerated() {
            let next = index + 1 < parts.count ? parts[index + 1] : SourceText()
            if index > 0 {
                line += " "
            }
            line += self.before(part, next, barred: barredPart(index))
        }
        return line
    }

    /** The spaces in front of a line that is `indent` blocks deep: see `maximumIndent`. */
    func margin(_ indent: Int) -> SourceText {
        .plain(String(repeating: "    ", count: min(indent, maximumIndent)))
    }

    /**
     Prints the members of a script or of a script object, as blocks.
     The caller puts one empty line between two blocks.

     `use` lines and properties that follow each other are one block.
     A script object or a handler is a block of its own. The statements
     of an implicit run handler are a block too, with no `on run` line.

     The comments of the source before a declaration are the first
     lines of its block:

     ```
     -- how many times
     property n : 0 -- none yet

     -- adds one
     on bump()
     ```

     An empty line of the source ends the block of lines before it: two
     properties with one between them are two blocks. Before a handler
     or a script object, it sets the comments above it apart.
     */
    func members(_ members: [Member], _ indent: Int) -> [SourceText] {
        let prefix = self.margin(indent)
        var blocks: [SourceText] = []
        var lines: [SourceText] = []
        /** Ends the block of `use` lines and properties, when there is one. */
        func endLines() {
            if !lines.isEmpty {
                blocks.append(lines.joined(separator: "\n"))
                lines = []
            }
        }
        /** Adds a block, under the lines of the source that come before it. */
        func add(_ block: SourceText, after before: [SourceLine]) {
            blocks.append((self.sourceLines(before, indent) + [block]).joined(separator: "\n"))
        }
        for member in members {
            guard let text = self.member(member, indent) else {
                // A run handler with no statement prints nothing, and still ends the block of lines before it.
                endLines()
                continue
            }
            switch member {
            case .use, .globals, .property:
                // One line, with the comments of the source above it. An empty line there ends the block.
                for line in member.comments.before {
                    if let comment = line.comment {
                        lines.append(prefix + comment.printed)
                    } else {
                        endLines()
                    }
                }
                lines.append(text)
            case .object:
                endLines()
                add(text, after: member.comments.before)
            case let .handler(handler):
                endLines()
                if handler.isImplicit {
                    blocks.append(text)
                } else {
                    add(text, after: member.comments.before)
                }
            }
        }
        endLines()
        return blocks
    }

    /**
     Prints a `use` line:

     ```
     use AppleScript version "2.4"
     use application "Finder"
     use application id "com.apple.finder"
     use framework "Foundation"
     use scripting additions
     use tools : script "Tools"
     use script "Tools"
     ```
     */
    func use(_ use: Use) -> SourceText {
        // The version that a line asks of a library or of an application.
        let asked = use.versionText.isEmpty ? SourceText() : " " + SourceText("version", .parameter) + " " + use.versionText.stringLiteral
        return if use.version {
            // `use AppleScript` asks for no version.
            "use " + SourceText("AppleScript", .property) + (use.name.isEmpty ? SourceText() : " " + SourceText("version", .parameter) + " " + use.name.stringLiteral)
        } else if use.application {
            "use " + SourceText("application", .type) + " " + (use.isIdentifier ? SourceText("id", .constant) + " " : SourceText()) + use.name.stringLiteral + asked
        } else if use.framework {
            "use " + SourceText("framework", .type) + " " + use.name.stringLiteral
        } else if use.scriptingAdditions {
            "use " + SourceText("scripting additions", .type)
        } else if !use.alias.isEmpty {
            "use " + self.name(use.alias) + " : script " + use.name.stringLiteral + asked
        } else {
            "use script " + use.name.stringLiteral + asked
        }
    }

    /**
     Prints the name of a property: a user word, or a word given by its
     code. A user word is a variable here, as it is where the script
     reads the property:

     ```
     property greeting : "Hello"     variable
     set x to greeting               variable
     property name : "x"             property: a word of a dictionary
     ```
     */
    func propertyName(_ property: Property) -> SourceText {
        if let keyword = property.keyword {
            return self.keyword(keyword)
        }
        return self.name(property.name)
    }

    /**
     Prints a script object, from `script name` to `end script`. A
     comment of the source can end these two lines, and the comments
     after its last declaration are a block before `end script`.

     The two lines of an object that the file stores whole are noted
     with its block (`ScriptObject.block`): they are no code.
     */
    func scriptObject(_ node: ScriptObject, _ indent: Int) -> SourceText {
        let prefix = self.margin(indent)
        // The word of a variable of the handler around is a property again in the object: see `variableCodes`.
        var inner = self
        inner.variableCodes = []
        let lines = inner.declarations(node.members, then: node.comments.inside, indent + 1, keepsLayout: node.keepsLayout, isScript: false)
        let body = lines.isEmpty ? SourceText() : lines.joined(separator: "\n") + "\n"
        // A script object made in a handler can have no name.
        // `script code` is a property of the language: see `readable`.
        var header: SourceText = node.name.isEmpty ? "script" : self.readable { "script " + $0.name(node.name) }
        var end: SourceText = "end script"
        // An object that the file stores whole is no code: its two lines are its block.
        header = self.noting(node.stored, block: node.block, header)
        end = self.noting(node.stored, block: node.block, end)
        return prefix + header + self.endComment(node.comments.opening) + "\n" + body + prefix + end + self.endComment(node.comments.closing)
    }
}

/** Prints a script as AppleScript source text. See `SourceFormatter`. */
package func format(_ script: Script, terms: Registry?) -> String {
    formatPieces(script, terms: terms).text
}

/** The same, with the kind of each piece of the text: see `SourceText`. */
package func formatPieces(_ script: Script, terms: Registry?) -> SourceText {
    // A text is cut around a character that is not shown as it is, and a name has a mark
    // for it (see `String.stringExpression`). What is left, in a word of a terminology
    // that was learned for example, is given a mark here.
    SourceFormatter(terms: terms).script(script).marked()
}
