import Extensions
import Terminology

/**
 Cuts the source text of an AppleScript into tokens. The text is the
 one that its author wrote, in a file that holds no compiled script
 (`.applescript`): it can have any layout, and it can be text that is
 not AppleScript at all. The lexer never fails.

 It does not compile the text, and it does not read the grammar. The
 compiler knows what each word is; here a word is looked up in the
 dictionaries that the program has (`SourceWords`):

 ```
 -- text, # text, (* text *)     a comment; `(*` and `*)` can be inside one another
 "text"                          a string, with `\"` inside it
 «class furl»                    a raw code
 |my name|                       a name of the author, in bars
 12, 1.5E+3                      a number
 & + - = ≠ ( ) { } , : ¬         an operator
 display dialog                  the longest words that a dictionary has, as one token
 on greet(who), end greet        the name of a handler: after `on`, `to` or `end`, or in front of `(`
 every other word                a name of the author: a variable
 ```

 **The words of an application:** a word is read with the dictionary
 of the application that the text talks to, as the compiler does:

 ```
 use application "Finder"                    from this line on, in all of the text
 tell application "Finder"                   to the `end` of the block
 tell application "Finder" to …              to the end of the line
 using terms from application "Finder"       to the `end` of the block
 ```

 The blocks of the language are counted to find that `end`: `if … then`
 at the end of a line, `repeat`, `try`, a handler, `considering`,
 `ignoring`, `with timeout`, `with transaction`, `script`. A line of
 several `tell` opens a block when its last one has no `to`:

 ```
 tell application "System Events" to tell process "Finder"     a block: its `end tell` gives the words back
 tell application "System Events" to tell process "Finder" to click menu 1     one line
 ```

 A text that does not close its blocks keeps the words of the last
 application. An application that no dictionary describes gives no
 word.

 **The time:** the text is read once, in a time that grows as its
 size, whatever it holds. A `«` or a `|` that nothing closes on its
 line is looked for once for the line. The dictionaries of an
 application are read once for its name, and a text that names many
 applications has the words of the first ones only
 (`maximumApplications`).

 So the kinds are near what the compiler would say, and not the same:
 a word of a dictionary that the author uses as a name of a variable
 has the kind of the word, and a word of an application that the
 program does not know is a variable.

 The text is read as bytes of UTF-8. A token never starts or ends
 inside the bytes of a character.
 */
struct AppleScriptLexer {
    private let text: [UInt8]
    /** The dictionaries of the program: `nil` gives every word that is no keyword the kind of a variable. */
    private let base: Registry?
    /** The dictionaries of the whole text: those of the program, with the applications of its `use` lines. */
    private var registry: Registry?
    private var tokens: [SourceToken] = []
    private var position = 0

    /** The words that are read now. */
    private var words: SourceWords
    /** The words of the applications that were asked for, by name: a registry is scoped once for each. */
    private var scopes: [ApplicationName: SourceWords] = [:]
    /** The words of an application that no dictionary describes: they are the same for every name. */
    private var unknownScope: SourceWords?
    /** The blocks that are open: each one has the words that its `end` gives back. */
    private var blocks: [SourceWords] = []
    /** The applications of the `use` lines, each one once, with its name in lower case. */
    private var usedApplications: [ApplicationName] = []
    /** Where the search for a `»` and for a closing `|` ended with none: the end of a line. Nothing closes a `«` or a `|` before it. */
    private var unclosed = (chevron: 0, bar: 0)

    /**
     The most applications whose words are read, for the `use` lines
     and for the blocks: the words of an application are a table of
     thousands of words. A text of a person names a few applications.
     */
    static let maximumApplications = 32

    /** What was read of the line: see `endLine`. */
    private struct Line {
        /** The first words of the line, in lower case: a word of a dictionary with several parts is one of them. */
        var words: [String] = []
        /** The last token of the line that is no comment and no space. */
        var last = ""
        /** How many `tell` the line has, and how many `to` after its first word: a `tell` with its `to` is one line. */
        var tells = 0
        var tos = 0
        /** The words that were read before the line. */
        var wordsBefore = SourceWords()
        /** True after `application`, and after `application id`: a string that follows names the application. */
        var namesApplication = false
        var namesIdentifier = false
    }

    private var line = Line()

    init(_ source: String, registry: Registry?) {
        self.text = Array(source.utf8)
        self.base = registry
        self.registry = registry
        self.words = registry.map { SourceWords($0) } ?? SourceWords()
        self.line.wordsBefore = self.words
    }

    /** The tokens of the text, in its order: each one starts where the one before ends, and together they are all of the text. */
    mutating func read() -> [SourceToken] {
        while self.position < self.text.count {
            let start = self.position
            let kind = self.next()
            // A token is one byte at least: the text is always read to its end.
            self.position = max(self.position, start + 1)
            self.add(kind, start ..< min(self.position, self.text.count))
        }
        return self.tokens
    }

    private mutating func add(_ kind: SourceToken.Kind, _ range: Range<Int>) {
        if kind == .plain, let last = self.tokens.last, last.kind == .plain {
            self.tokens[self.tokens.count - 1].range = last.range.lowerBound ..< range.upperBound
        } else {
            self.tokens.append(SourceToken(kind: kind, range: range))
        }
    }

    private func byte(_ index: Int) -> UInt8? {
        index < self.text.count ? self.text[index] : nil
    }

    private func has(_ bytes: [UInt8], at index: Int) -> Bool {
        guard index + bytes.count <= self.text.count else {
            return false
        }
        for offset in bytes.indices where self.text[index + offset] != bytes[offset] {
            return false
        }
        return true
    }

    private func string(_ range: Range<Int>) -> String {
        String(decoding: self.text[range], as: UTF8.self)
    }

    // MARK: - One token

    private static let chevronOpen: [UInt8] = [0xc2, 0xab]
    private static let chevronClose: [UInt8] = [0xc2, 0xbb]
    private static let continuation: [UInt8] = [0xc2, 0xac]
    private static let noBreakSpace: [UInt8] = [0xc2, 0xa0]
    /** The operators that are no ASCII: ≠ ≤ ≥ ÷. */
    private static let longOperators: [[UInt8]] = [[0xe2, 0x89, 0xa0], [0xe2, 0x89, 0xa4], [0xe2, 0x89, 0xa5], [0xc3, 0xb7]]

    private mutating func next() -> SourceToken.Kind {
        let start = self.position
        let byte = self.text[start]
        switch byte {
        case UInt8(ascii: "\n"), UInt8(ascii: "\r"):
            self.position += self.has([UInt8(ascii: "\r"), UInt8(ascii: "\n")], at: start) ? 2 : 1
            self.endLine()
            return .plain
        case UInt8(ascii: " "), UInt8(ascii: "\t"):
            self.position += 1
            return .plain
        case UInt8(ascii: "#"):
            self.lineComment()
            return .comment
        case UInt8(ascii: "-") where self.byte(start + 1) == UInt8(ascii: "-"):
            self.lineComment()
            return .comment
        case UInt8(ascii: "(") where self.byte(start + 1) == UInt8(ascii: "*"):
            self.blockComment()
            return .comment
        case UInt8(ascii: "\""):
            self.quoted()
            self.noteString(start ..< self.position)
            return .string
        case UInt8(ascii: "|"):
            if let end = self.closing(UInt8(ascii: "|"), after: start) {
                self.position = end
                return self.significant(.variable, start)
            }
            self.position += 1
            return self.significant(.operator, start)
        case UInt8(ascii: "'") where self.byte(start + 1) == UInt8(ascii: "s") && !(self.byte(start + 2)?.continuesASCIIWord ?? false):
            self.position += 2
            return self.significant(.keyword, start)
        case UInt8(ascii: "0") ... UInt8(ascii: "9"):
            self.number()
            return self.significant(.number, start)
        default:
            break
        }
        // The signs that are no ASCII start with one of three bytes: most tokens are not looked at for them.
        if byte >= 0xc2 {
            if self.has(Self.chevronOpen, at: start) {
                if let end = self.chevronEnd(after: start) {
                    self.position = end
                    return self.significant(.raw, start)
                }
                self.position += 2
                return self.significant(.operator, start)
            }
            if self.has(Self.noBreakSpace, at: start) {
                self.position += 2
                return .plain
            }
            if self.has(Self.continuation, at: start) || self.has(Self.chevronClose, at: start) {
                self.position += 2
                return self.significant(.operator, start)
            }
            if let long = Self.longOperators.first(where: { self.has($0, at: start) }) {
                self.position += long.count
                return self.significant(.operator, start)
            }
        }
        if self.startsWord(at: start) {
            return self.word()
        }
        if byte < 0x80 {
            // `<=` and `>=` are one operator.
            let isPair = (byte == UInt8(ascii: "<") || byte == UInt8(ascii: ">")) && self.byte(start + 1) == UInt8(ascii: "=")
            self.position += isPair ? 2 : 1
            return self.significant(byte < 0x20 || byte == 0x7f ? .plain : .operator, start)
        }
        // A byte that starts no character, or goes on with none: it is text of no kind.
        self.position += 1
        while let next = self.byte(self.position), next & 0xc0 == 0x80 {
            self.position += 1
        }
        return .plain
    }

    /** Notes a token that is no space and no comment, as the last one of its line. */
    private mutating func significant(_ kind: SourceToken.Kind, _ start: Int) -> SourceToken.Kind {
        self.line.last = self.string(start ..< self.position).lowercased()
        self.line.namesApplication = false
        self.line.namesIdentifier = false
        return kind
    }

    private mutating func lineComment() {
        while let byte = self.byte(self.position), !byte.endsLine {
            self.position += 1
        }
    }

    /** A comment in `(*` and `*)`, with the comments inside it. One that is not closed goes to the end of the text. */
    private mutating func blockComment() {
        var depth = 0
        while self.position < self.text.count {
            if self.has([UInt8(ascii: "("), UInt8(ascii: "*")], at: self.position) {
                depth += 1
                self.position += 2
            } else if self.has([UInt8(ascii: "*"), UInt8(ascii: ")")], at: self.position) {
                depth -= 1
                self.position += 2
                if depth == 0 {
                    return
                }
            } else {
                self.position += 1
            }
        }
    }

    /** A string in quotes: a `\` takes the character after it. One that is not closed goes to the end of the text. */
    private mutating func quoted() {
        self.position += 1
        while let byte = self.byte(self.position) {
            self.position += byte == UInt8(ascii: "\\") ? 2 : 1
            if byte == UInt8(ascii: "\"") {
                return
            }
        }
        self.position = self.text.count
    }

    /**
     The end of a name in bars, on the line of its first bar: after
     the bar that closes it. A `\` takes the character after it, but
     not the end of the line.

     A bar that nothing closes is looked for once: the bars after it
     on the line are the ones that a `\` took, and nothing closes
     them either (`unclosed`). So a line of `\|` is read in a time
     that grows as its size.
     */
    private mutating func closing(_ bar: UInt8, after start: Int) -> Int? {
        guard start >= self.unclosed.bar else {
            return nil
        }
        var index = start + 1
        while let byte = self.byte(index), !byte.endsLine {
            if byte == UInt8(ascii: "\\"), self.byte(index + 1)?.endsLine == false {
                index += 2
            } else if byte == bar {
                return index + 1
            } else {
                index += 1
            }
        }
        self.unclosed.bar = index
        return nil
    }

    /** The end of a raw code, on the line of its `«`: after its `»`. One that nothing closes is looked for once for the line, as a bar. */
    private mutating func chevronEnd(after start: Int) -> Int? {
        guard start >= self.unclosed.chevron else {
            return nil
        }
        var index = start + 2
        while let byte = self.byte(index), !byte.endsLine {
            if self.has(Self.chevronClose, at: index) {
                return index + 2
            }
            index += 1
        }
        self.unclosed.chevron = index
        return nil
    }

    private mutating func number() {
        func digits() {
            while let byte = self.byte(self.position), byte.isDigit {
                self.position += 1
            }
        }
        digits()
        if self.byte(self.position) == UInt8(ascii: "."), self.byte(self.position + 1)?.isDigit == true {
            self.position += 1
            digits()
        }
        if let exponent = self.byte(self.position), exponent == UInt8(ascii: "E") || exponent == UInt8(ascii: "e") {
            var index = self.position + 1
            if let sign = self.byte(index), sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") {
                index += 1
            }
            if self.byte(index)?.isDigit == true {
                self.position = index
                digits()
            }
        }
    }

    // MARK: - Words

    /** True for a byte that is no part of a word, though it is no ASCII: the start of `«`, `»`, `¬`, a no-break space, `≠`, `≤`, `≥`, `÷`. */
    private func startsSign(at index: Int) -> Bool {
        self.has(Self.chevronOpen, at: index) || self.has(Self.chevronClose, at: index) || self.has(Self.continuation, at: index)
            || self.has(Self.noBreakSpace, at: index) || Self.longOperators.contains { self.has($0, at: index) }
    }

    private func startsWord(at index: Int) -> Bool {
        guard let byte = self.byte(index) else {
            return false
        }
        return byte.startsASCIIWord || (byte >= 0xc2 && !self.startsSign(at: index))
    }

    /** The end of the word that starts at a place: letters, digits and `_`, and the characters that are no ASCII and no sign. */
    private func wordEnd(from start: Int) -> Int {
        var index = start
        while let byte = self.byte(index) {
            if byte.continuesASCIIWord {
                index += 1
            } else if byte >= 0x80, !self.startsSign(at: index) {
                index += 1
            } else {
                break
            }
        }
        return index
    }

    /**
     Reads a word, and the words after it while a dictionary has a
     longer word that starts with them: `text item delimiters` is one
     token. The parts of such a word have spaces or tabs between them,
     on one line.
     */
    private mutating func word() -> SourceToken.Kind {
        let start = self.position
        var end = self.wordEnd(from: start)
        var phrase = self.string(start ..< end).lowercased()
        var best = (end: end, phrase: phrase, kind: self.words.kind(of: phrase))
        while self.words.isStart(phrase) {
            var next = end
            while let byte = self.byte(next), byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") {
                next += 1
            }
            guard next > end, self.startsWord(at: next) else {
                break
            }
            end = self.wordEnd(from: next)
            phrase += " " + self.string(next ..< end).lowercased()
            if let kind = self.words.kind(of: phrase) {
                best = (end, phrase, kind)
            }
        }
        self.position = best.end
        let isFirst = self.line.words.isEmpty
        if self.line.words.count < 3 {
            self.line.words.append(best.phrase)
        }
        let wasApplication = self.line.namesApplication
        defer {
            self.line.last = best.phrase
            // `application "Finder"`, `application id "com.apple.finder"`.
            self.line.namesIdentifier = wasApplication && best.phrase == "id"
            self.line.namesApplication = best.phrase == "application" || best.phrase == "app" || self.line.namesIdentifier
        }
        if let kind = best.kind {
            if kind == .keyword, best.phrase == "tell" {
                self.line.tells += 1
            } else if kind == .keyword, best.phrase == "to", !isFirst {
                self.line.tos += 1
            }
            switch kind {
            case .keyword: return .keyword
            case .command: return .command
            case .parameter: return .parameter
            case .type: return .type
            case .property: return .property
            case .constant: return .constant
            }
        }
        // The name of a handler: `on greet`, `to greet`, `end greet`, and a name in front of `(`.
        // After `end`, a word of the language closes a block (`end tell`): it has its kind already.
        if self.line.words.count == 2, ["on", "to", "end"].contains(self.line.words[0]) {
            return .function
        }
        var after = self.position
        while let byte = self.byte(after), byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") {
            after += 1
        }
        return self.byte(after) == UInt8(ascii: "(") && !self.has([UInt8(ascii: "("), UInt8(ascii: "*")], at: after) ? .function : .variable
    }

    // MARK: - The words of an application

    /** A string after `application`, on a line that chooses the words of an application. */
    private mutating func noteString(_ range: Range<Int>) {
        let names = (application: self.line.namesApplication, identifier: self.line.namesIdentifier)
        self.line.last = "\""
        self.line.namesApplication = false
        self.line.namesIdentifier = false
        guard names.application, let registry = self.registry, let first = self.line.words.first else {
            return
        }
        // A string that the text does not close has no quote at its end.
        let isClosed = range.count >= 2 && self.text[range.upperBound - 1] == UInt8(ascii: "\"")
        var name = self.string(range.lowerBound + 1 ..< range.upperBound - (isClosed ? 1 : 0))
        name.removeAll { $0 == "\\" }
        let application = names.identifier ? ApplicationName.identifier(name) : ApplicationName.name(name)
        // The case of the letters does not matter in the name of an application.
        let key = names.identifier ? ApplicationName.identifier(name.lowercased()) : ApplicationName.name(name.lowercased())
        if first == "use" {
            // The words of the application are known in all of the text from here on. A line that names it again changes nothing.
            guard !self.usedApplications.contains(key), self.usedApplications.count < Self.maximumApplications, let base = self.base else {
                return
            }
            self.usedApplications.append(key)
            // The registry of the program is asked for all of them: one that has applications already takes their words for words of the language.
            let used = base.using(self.usedApplications)
            self.registry = used
            self.scopes = [:]
            self.unknownScope = nil
            self.words = SourceWords(used)
            self.line.wordsBefore = self.words
        } else if first == "tell" || first.hasPrefix("using terms from") {
            self.words = self.scope(of: application, key, in: registry) ?? self.words
        }
    }

    /**
     The words inside a block for an application: they are made once
     for its name. `nil` for one application too many
     (`maximumApplications`): the words do not change then.
     */
    private mutating func scope(of application: ApplicationName, _ key: ApplicationName, in registry: Registry) -> SourceWords? {
        if let known = self.scopes[key] {
            return known
        }
        guard registry.describes(application) else {
            // Every application that no dictionary describes has the same words: a text can name thousands of them.
            if self.unknownScope == nil {
                self.unknownScope = SourceWords(registry.scoped(to: application))
            }
            return self.unknownScope
        }
        guard self.scopes.count < Self.maximumApplications else {
            return nil
        }
        let words = SourceWords(registry.scoped(to: application))
        self.scopes[key] = words
        return words
    }

    /**
     Ends a line: a line that opens a block keeps the words that the
     `end` of the block gives back, and a line that closes one takes
     them. A line that ends with `¬` goes on with the next one.
     */
    private mutating func endLine() {
        if self.line.last == "¬" {
            // The next line goes on with this one: what was read of it is kept.
            self.line.last = ""
            return
        }
        let first = self.line.words.first ?? ""
        let second = self.line.words.count > 1 ? self.line.words[1] : ""
        let before = self.line.wordsBefore
        switch first {
        case "tell":
            if self.line.tos >= self.line.tells {
                // `tell application "Finder" to …`: the words are those of the line only.
                self.words = before
            } else {
                // The last `tell` of the line has no `to`: it opens a block, also after `tell … to`.
                self.blocks.append(before)
            }
        case "if":
            if self.line.last == "then" {
                self.blocks.append(before)
            }
        case "repeat", "try", "considering", "ignoring", "script":
            self.blocks.append(before)
        case "with":
            if second == "timeout" || second == "transaction" {
                self.blocks.append(before)
            }
        case "on", "to":
            // `on error` is a part of a `try` block, and opens none.
            if second != "error" {
                self.blocks.append(before)
            }
        default:
            if first.hasPrefix("using terms from") {
                self.blocks.append(before)
            } else if first == "end" || first.hasPrefix("end ") {
                self.words = self.blocks.popLast() ?? self.words
            }
        }
        self.line = Line()
        self.line.wordsBefore = self.words
    }
}

private extension UInt8 {
    var endsLine: Bool {
        self == UInt8(ascii: "\n") || self == UInt8(ascii: "\r")
    }

    var isDigit: Bool {
        self >= UInt8(ascii: "0") && self <= UInt8(ascii: "9")
    }

    var startsASCIIWord: Bool {
        (self >= UInt8(ascii: "a") && self <= UInt8(ascii: "z")) || (self >= UInt8(ascii: "A") && self <= UInt8(ascii: "Z")) || self == UInt8(ascii: "_")
    }

    var continuesASCIIWord: Bool {
        self.startsASCIIWord || self.isDigit
    }
}
