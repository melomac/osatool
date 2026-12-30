import AST
import Extensions

/**
 One piece of a source text: what it is, and where it is. A program
 that shows the source gives a colour to each kind.

 ```swift
 let result = try decompile(script)

 // The text of each token, in the order of the source.
 result.readTokens { token, text in
     view.append(text, style: theme[token.kind])
 }

 // Or the tokens alone. A range counts bytes of UTF-8.
 for token in result.tokens() {
     let bytes = result.sourceData[token.range]
 }
 ```

 The tokens come in the order of the text, each one starts where the
 one before ends, and together they are all of the text.

 The source of an AppleScript is written by the tool, which knows what
 each word is when it writes it: no text is read again. A word of a
 dictionary has the kind of what the dictionary declares for its code,
 as Script Editor shows it: `name` is a property and `text` is a type,
 wherever they stand. The source of a
 JavaScript for Automation script is the text of its author: its
 tokens are read from the text, without the grammar of the language.

 A source text that is no compiled script is read from the text too,
 in both languages (`sourceTokens`): its kinds are near these, and a
 hidden character is no token of its own there.
 */
public struct SourceToken: Sendable, Hashable {
    /**
     What a token is.

     ```
     kind        AppleScript                         JavaScript
     plain       spaces and ends of lines            the same, and what is no token
     keyword     if, tell, contains, of              if, function, return
     operator    & + - = ≠ ( ) { } , :               + - = ( ) { } , ;
     comment     a comment of the file               // text, /* text */
     note        a comment that the tool wrote
     string      "text", and the text of a date      "text", 'text', `text`, /regex/
     number      12, 1.5E+3                          12, 0x1f, 1.5e3
     constant    true, ask, current application      true, null, undefined
     command     display dialog, make
     parameter   with prompt, above, number
     type        window, text, missing value
     property    name, length, pi, tab               a name after a `.`
     function    the name of a handler               a name in front of `(`
     variable    every other name of the author      every other name
     raw         «class furl», «event sysoexec»
     mark        «U+202E», 0x00ce0003
     hidden      a no-break space                    the same, and an escape
     ```

     In an AppleScript, a `property` is a word of a dictionary. A name
     that the author made is a `variable`, also where it names a
     property of the script or labels a record:
     `property greeting : "Hello"`, `{total:1}`.

     A word of a dictionary keeps its kind where it names a variable or
     labels a parameter: `on join(quote)`, `given size:x`.
     */
    public enum Kind: String, Sendable, CaseIterable {
        case plain
        case keyword
        case `operator`
        /** A comment of the file: text of its author, not checked against the code. */
        case comment
        /** A comment that the tool wrote: `-- never reached:`. */
        case note
        case string
        case number
        /** An enumerator of a dictionary: `true`, `ask`. In JavaScript, a value that has a name. */
        case constant
        case command
        /** The label of a parameter of a command, of a handler or of a statement of the language. */
        case parameter
        /** The name of a class: `text`, `window`, `missing value`. */
        case type
        /** The name of a property that a dictionary declares: `name`, `pi`. In JavaScript, a name after a `.`. */
        case property
        case function
        case variable
        /** A code that no dictionary names, in its raw form. */
        case raw
        /**
         Text that the tool wrote in place of a character that changes
         how the text around it is shown: `«U+202E»`. The character is
         not in the source text.

         A code with a control byte is such a text too, inside its raw
         form: `0x00ce0003` in `«constant pSEL0x00ce0003»`. The
         compiler reads only the bytes themselves there, so a source
         with a mark does not compile to the same script.
         */
        case mark
        /**
         One character of the file that is in the source text as it is,
         and that a reader does not see as it is: see `HiddenCharacter`.
         A token of this kind is always one character, also when two
         of them follow each other.
         */
        case hidden
    }

    public var kind: Kind
    /** Where the token is in the source text, in bytes of UTF-8: `sourceData[range]`. */
    public var range: Range<Int>

    public init(kind: Kind, range: Range<Int>) {
        self.kind = kind
        self.range = range
    }
}

public extension DecompileResult {
    /**
     The tokens of the source text.

     The list is made at each call, and it can be large: a token is
     three words of memory, and some texts have a token for each
     character. `readTokens` gives the same tokens one by one.

     A result that `decompile` did not make, or whose `source` was
     changed, has no kinds for an AppleScript: its tokens are plain
     text and hidden characters.
     */
    func tokens() -> [SourceToken] {
        var tokens: [SourceToken] = []
        var start = 0
        self.readPieces { kind, length in
            tokens.append(SourceToken(kind: kind, range: start ..< start + length))
            start += length
        }
        return tokens
    }

    /** Reads the source text token by token, from its start to its end, and gives the text of each one. */
    func readTokens(_ body: (SourceToken, Substring) -> Void) {
        let utf8 = self.source.utf8
        var index = utf8.startIndex
        var start = 0
        self.readPieces { kind, length in
            let end = utf8.index(index, offsetBy: length)
            body(SourceToken(kind: kind, range: start ..< start + length), self.source[index ..< end])
            index = end
            start += length
        }
    }

    /**
     Gives the kind and the size in bytes of each token, in the order
     of the text. Two pieces of the same kind that follow each other
     are one token, but not two hidden characters.
     */
    internal func readPieces(_ body: (SourceToken.Kind, Int) -> Void) {
        var pending: (kind: SourceToken.Kind, length: Int)?
        func give(_ kind: SourceToken.Kind, _ length: Int) {
            if let last = pending {
                if last.kind == kind, kind != .hidden {
                    pending = (kind, last.length + length)
                    return
                }
                body(last.kind, last.length)
            }
            pending = (kind, length)
        }
        if self.language == .javaScript {
            self.readJavaScript(give)
        } else if !self.pieces.isEmpty, self.pieces.reduce(0, { $0 + Int($1.length) }) == self.source.utf8.count {
            for piece in self.pieces {
                give(piece.kind.tokenKind, Int(piece.length))
            }
        } else {
            self.source.readSource(shown: { give(.plain, $0.utf8.count) }, hidden: { give(.hidden, UTF8.width($0)) })
        }
        if let last = pending {
            body(last.kind, last.length)
        }
    }

    /**
     The codes that the source of an AppleScript has in hexadecimal,
     each one once, in the order of their numbers: `0x00ce0003`.

     Such a code has a control byte, and the tool wrote it as a mark
     inside a raw form (see `SourceToken.Kind.mark`). The two codes of
     a constant follow each other, so they can be one token.
     */
    package var codesInHexadecimal: [String] {
        guard self.language == .appleScript, self.source.contains("0x") else {
            return []
        }
        var codes: Set<String> = []
        self.readTokens { token, text in
            guard token.kind == .mark, text.hasPrefix("0x") else {
                return
            }
            for digits in text.split(separator: "0x") {
                codes.insert("0x" + digits)
            }
        }
        return codes.sorted()
    }

    /**
     Reads JavaScript source with `JavaScriptLexer`, and makes a token
     of each hidden character: `String.readSource` tells which ones
     they are. A hidden character in a comment cuts the comment in two.
     */
    private func readJavaScript(_ give: (SourceToken.Kind, Int) -> Void) {
        let bytes = Array(self.source.utf8)
        var lexer = JavaScriptLexer(bytes)
        var reader = SourceReader()
        var start = 0
        while let token = lexer.next() {
            let end = start + token.length
            var runStart = start
            var index = start
            while index < end {
                // Most of a source text is printable ASCII.
                if bytes[index] >= 0x20, bytes[index] < 0x7f {
                    reader.passASCII()
                    index += 1
                    continue
                }
                let (scalar, width) = bytes.scalar(at: index)
                let following = index + width < bytes.count ? bytes.scalar(at: index + width).scalar : nil
                if reader.hides(scalar, before: following) {
                    if runStart < index {
                        give(token.kind, index - runStart)
                    }
                    give(.hidden, width)
                    runStart = index + width
                }
                index += width
            }
            if runStart < end {
                give(token.kind, end - runStart)
            }
            start = end
        }
    }
}

extension SourceText {
    /**
     Reads a text that the tool wrote, piece by piece, from its start
     to its end: each piece is a token, and it comes with its text. A
     listing and a tree are read this way.
     */
    func readTokens(_ body: (SourceToken, Substring) -> Void) {
        let utf8 = self.text.utf8
        var index = utf8.startIndex
        var start = 0
        for piece in self.pieces {
            let length = Int(piece.length)
            let end = utf8.index(index, offsetBy: length)
            body(SourceToken(kind: piece.kind.tokenKind, range: start ..< start + length), self.text[index ..< end])
            index = end
            start += length
        }
    }
}

extension PieceKind {
    /** The kind of the token that a piece of the printer is. */
    var tokenKind: SourceToken.Kind {
        switch self {
        case .plain: .plain
        case .keyword: .keyword
        case .operator: .operator
        case .comment: .comment
        case .note: .note
        // The text of a date is a string for a reader.
        case .string, .date: .string
        case .number: .number
        case .constant: .constant
        case .command: .command
        case .parameter: .parameter
        case .type: .type
        case .property: .property
        case .function: .function
        case .variable: .variable
        case .raw: .raw
        case .mark: .mark
        case .hidden: .hidden
        }
    }
}
