import Extensions

/**
 Cuts JavaScript source into tokens. The source of a JavaScript for
 Automation script is the text that its author wrote, so it can have
 any layout, and it can be text that is not JavaScript at all: the
 lexer never fails.

 It does not read the grammar. What a few things are is told by what
 is around them:

 ```
 a / b         a division: `/` comes after a name, a number or `)`
 x = /a+/g     a regular expression: `/` comes after an operator or a keyword
 foo(1)        the name of a function: a `(` follows it
 app.name      the name of a property: a `.` comes before it
 ```

 A line ends at a line feed, at a carriage return, and at the two
 separators U+2028 and U+2029, which JavaScript reads as ends of line.
 So a `//` comment ends there, and the code that a file hides after
 such a separator does not have the kind of a comment.

 A template in backquotes is one string, with the code that it holds
 in `${…}`.

 The text is read as bytes of UTF-8. A token starts and ends between
 two characters.
 */
struct JavaScriptLexer {
    static let keywords: Set<String> = [
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default", "delete",
        "do", "else", "export", "extends", "finally", "for", "from", "function", "get", "if", "import", "in",
        "instanceof", "let", "new", "of", "return", "set", "static", "super", "switch", "this", "throw", "try",
        "typeof", "var", "void", "while", "with", "yield",
    ]

    static let constants: Set<String> = ["true", "false", "null", "undefined", "NaN", "Infinity", "arguments"]

    /** The size of the longest word of `keywords` and `constants`, in bytes. */
    static let longestWord = 10

    /** The text, in UTF-8. */
    let text: UnsafeBufferPointer<UInt8>
    /** The place that is read. */
    private(set) var position = 0
    /** True where a `/` starts a regular expression: at the start of the text, after an operator or a keyword. */
    private var takesRegex = true
    /** True after a `.` that reads a property: the name that follows is the name of that property. */
    private var followsDot = false
    /** The end of the line where a `/` was read to the end and nothing closed it: see `regex()`. */
    private var unclosedLineEnd = 0

    init(_ text: UnsafeBufferPointer<UInt8>) {
        self.text = text
    }

    /** The next token: its kind and its size in bytes. `nil` at the end of the text. */
    mutating func next() -> (kind: SourceToken.Kind, length: Int)? {
        guard self.position < self.text.count else {
            return nil
        }
        let start = self.position
        let kind = self.read()
        return (kind, self.position - start)
    }

    /** The byte at the place of the lexer plus `offset`, or `nil` after the end of the text. */
    private func peek(_ offset: Int = 0) -> UInt8? {
        let index = self.position + offset
        return index < self.text.count ? self.text[index] : nil
    }

    /** Reads one token from the place of the lexer, which is not the end of the text. */
    private mutating func read() -> SourceToken.Kind {
        let byte = self.text[self.position]
        let wasDot = self.followsDot
        if self.isSpace(at: self.position) {
            while self.position < self.text.count, self.isSpace(at: self.position) {
                self.position += self.text.width(at: self.position)
            }
            return .plain
        }
        self.followsDot = false
        if byte == UInt8(ascii: "/"), self.peek(1) == UInt8(ascii: "/") {
            while self.position < self.text.count, !self.text.endsLine(at: self.position) {
                self.position += 1
            }
            self.followsDot = wasDot
            return .comment
        }
        if byte == UInt8(ascii: "/"), self.peek(1) == UInt8(ascii: "*") {
            self.blockComment()
            self.followsDot = wasDot
            return .comment
        }
        if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") || byte == UInt8(ascii: "`") {
            self.string(quote: byte)
            self.takesRegex = false
            return .string
        }
        if byte == UInt8(ascii: "/"), self.takesRegex, self.regex() {
            self.takesRegex = false
            return .string
        }
        if byte.isDigit || (byte == UInt8(ascii: ".") && self.peek(1)?.isDigit == true) {
            while let next = self.peek(), next.continuesASCIIWord || next == UInt8(ascii: ".") {
                self.position += 1
            }
            self.takesRegex = false
            return .number
        }
        if self.startsWord(at: self.position) {
            return self.word(afterDot: wasDot)
        }
        if byte < 0x80, Self.isOperator(byte) {
            // `...` is not a `.` that reads a property.
            let isAlone = self.peek(1) != UInt8(ascii: ".") && (self.position == 0 || self.text[self.position - 1] != UInt8(ascii: "."))
            self.followsDot = byte == UInt8(ascii: ".") && isAlone
            self.position += 1
            self.takesRegex = byte != UInt8(ascii: ")") && byte != UInt8(ascii: "]") && byte != UInt8(ascii: "}")
            return .operator
        }
        // A character that is no part of JavaScript, or one of a text that is not JavaScript.
        self.position += self.text.width(at: self.position)
        return .plain
    }

    /** Reads a name, and tells what it is. */
    private mutating func word(afterDot: Bool) -> SourceToken.Kind {
        let start = self.position
        while self.position < self.text.count, self.continuesWord(at: self.position) {
            self.position += self.text.width(at: self.position)
        }
        // After a `.`, a word of the language is the name of a property: `x.default`, `x.return`.
        if !afterDot, self.position - start <= Self.longestWord {
            let word = String(decoding: UnsafeBufferPointer(rebasing: self.text[start ..< self.position]), as: UTF8.self)
            if Self.keywords.contains(word) {
                self.takesRegex = true
                return .keyword
            }
            if Self.constants.contains(word) {
                self.takesRegex = false
                return .constant
            }
        }
        self.takesRegex = false
        // Spaces can be between the name of a function and its `(`.
        var after = self.position
        while after < self.text.count, self.text[after] == 0x20 || self.text[after] == 0x09 {
            after += 1
        }
        if after < self.text.count, self.text[after] == UInt8(ascii: "(") {
            return .function
        }
        return afterDot ? .property : .variable
    }

    /** Reads a block comment. One that is not closed goes to the end of the text. */
    private mutating func blockComment() {
        self.position += 2
        while let byte = self.peek() {
            if byte == UInt8(ascii: "*"), self.peek(1) == UInt8(ascii: "/") {
                self.position += 2
                return
            }
            self.position += 1
        }
    }

    /**
     Reads a text in quotes, where `\` takes the character after it. A
     text in `"` or `'` that is not closed ends with its line; a
     template in backquotes can have many lines.
     */
    private mutating func string(quote: UInt8) {
        self.position += 1
        while let byte = self.peek() {
            if quote != UInt8(ascii: "`"), self.text.endsLine(at: self.position) {
                return
            }
            self.position += 1
            if byte == UInt8(ascii: "\\"), let taken = self.peek() {
                // A `\` at the end of a line goes on with the next line, and a line can end with two characters.
                let endsWithTwo = taken == 0x0d && self.peek(1) == 0x0a
                self.position += endsWithTwo ? 2 : self.text.width(at: self.position)
            } else if byte == quote {
                return
            }
        }
    }

    /**
     Reads a regular expression with its flags, when the `/` at the
     place of the lexer starts one that is closed on its line. When
     not, nothing is read and the result is false: the `/` is an
     operator.

     A line is read to its end once only. When a `/` was not closed,
     the next `/` of the line is read up to the first `[` or `]`. From
     there the two readings are the same, and the first one found
     nothing. So a line of many `/` takes time in proportion to its
     length: `[/[/[/…` would take the square of it.
     */
    private mutating func regex() -> Bool {
        var index = self.position + 1
        var inClass = false
        let wasUnclosed = index <= self.unclosedLineEnd
        while index < self.text.count, !self.text.endsLine(at: index) {
            let byte = self.text[index]
            if byte == UInt8(ascii: "\\") {
                index += 1
                if index < self.text.count, !self.text.endsLine(at: index) {
                    index += self.text.width(at: index)
                }
                continue
            }
            if byte == UInt8(ascii: "[") || byte == UInt8(ascii: "]") {
                if wasUnclosed {
                    return false
                }
                inClass = byte == UInt8(ascii: "[")
            } else if byte == UInt8(ascii: "/"), !inClass {
                self.position = index + 1
                while let flag = self.peek(), flag.continuesASCIIWord {
                    self.position += 1
                }
                return true
            }
            index += 1
        }
        self.unclosedLineEnd = index
        return false
    }

    /** True for a space, a tab, or the end of a line. Every other space is a hidden character: see `SourceToken.Kind.hidden`. */
    private func isSpace(at index: Int) -> Bool {
        let byte = self.text[index]
        return byte == 0x20 || byte == 0x09 || self.text.endsLine(at: index)
    }

    /** True for a character that a name can start with: a letter of any script, `_` or `$`. */
    private func startsWord(at index: Int) -> Bool {
        let byte = self.text[index]
        if byte < 0x80 {
            return byte.startsASCIIWord
        }
        return self.text.scalar(at: index).scalar.properties.isIDStart
    }

    /** True for a character that a name can hold. A name can hold a joiner: a name in Persian is written with one. */
    private func continuesWord(at index: Int) -> Bool {
        let byte = self.text[index]
        if byte < 0x80 {
            return byte.continuesASCIIWord
        }
        let scalar = self.text.scalar(at: index).scalar
        return scalar.properties.isIDContinue || scalar.properties.isJoinControl
    }

    private static func isOperator(_ byte: UInt8) -> Bool {
        switch Unicode.Scalar(byte) {
        case "+", "-", "*", "/", "%", "=", "!", "<", ">", "&", "|", "^", "~", "?", ":", ";", ",", ".", "(", ")", "[", "]", "{", "}":
            true
        default:
            false
        }
    }
}

private extension UInt8 {
    /** True for `0` to `9`. */
    var isDigit: Bool {
        self >= 0x30 && self <= 0x39
    }

    /** True for an ASCII letter, `_` or `$`. */
    var startsASCIIWord: Bool {
        (self | 0x20 >= 0x61 && self | 0x20 <= 0x7a) || self == UInt8(ascii: "_") || self == UInt8(ascii: "$")
    }

    var continuesASCIIWord: Bool {
        self.startsASCIIWord || self.isDigit
    }
}

extension UnsafeBufferPointer<UInt8> {
    /** The size in bytes of the character that starts at `index`, in text that is UTF-8. */
    func width(at index: Int) -> Int {
        let byte = self[index]
        let width = byte < 0xc0 ? 1 : byte < 0xe0 ? 2 : byte < 0xf0 ? 3 : 4
        return Swift.min(width, self.count - index)
    }

    /** The character that starts at `index`, in text that is UTF-8, and its size in bytes. */
    func scalar(at index: Int) -> (scalar: Unicode.Scalar, width: Int) {
        let width = self.width(at: index)
        guard width > 1 else {
            return (Unicode.Scalar(UInt32(self[index])) ?? "\u{fffd}", 1)
        }
        var value = UInt32(self[index]) & (0xff >> UInt32(width + 1))
        for offset in 1 ..< width {
            value = value << 6 | UInt32(self[index + offset] & 0x3f)
        }
        return (Unicode.Scalar(value) ?? "\u{fffd}", width)
    }

    /** True when a line of JavaScript ends at `index`: at a line feed, a carriage return, U+2028 or U+2029. */
    func endsLine(at index: Int) -> Bool {
        let byte = self[index]
        if byte == 0x0a || byte == 0x0d {
            return true
        }
        // U+2028 is E2 80 A8 in UTF-8, and U+2029 is E2 80 A9.
        return byte == 0xe2 && index + 2 < self.count && self[index + 1] == 0x80 && (self[index + 2] == 0xa8 || self[index + 2] == 0xa9)
    }
}
