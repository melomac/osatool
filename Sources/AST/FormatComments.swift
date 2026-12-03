import Extensions

package extension SourceComment {
    /**
     The comment as it is printed, without a margin.

     The text is text of the file, and a file can be made by hand. So
     the comment is printed in a form that stays a comment whatever the
     text is:

     ```
     -- text        one line: a line end in the text is printed as a mark, «U+000A»
     # text         the same
     (* text *)     as many lines as the text has, when the compiler reads
                    the whole of it as one comment (see `isOneBlockComment`)
     -- text        a block comment that the compiler would end sooner or later
                    than its last mark, on one line
     ```

     A tab is printed as four spaces, like the margins of the tool. Any
     other character that is not shown as it is gets a mark (see
     `String.marked`).
     */
    var printed: SourceText {
        switch self.kind {
        case .dashes:
            return .marking("--" + self.oneLine, .comment)
        case .hash:
            return .marking("#" + self.oneLine, .comment)
        case .block:
            let lines = self.lines
            let whole = "(*" + lines.map { $0.marked() }.joined(separator: "\n") + "*)"
            guard whole.isOneBlockComment else {
                return .marking("--" + self.oneLine, .comment)
            }
            // Each line is a text of the file, and the line ends between them are those of the tool.
            return SourceText("(*", .comment) + lines.map { .marking($0, .comment) }.joined(separator: SourceText("\n", .comment)) + SourceText("*)", .comment)
        }
    }

    /**
     True when the comment is printed as the compiler stores one: a
     line comment with no line end in it, or a block comment that ends
     at its last mark. A comment that is not was written by another
     tool, or changed by hand.
     */
    var isAsCompiled: Bool {
        switch self.kind {
        case .dashes, .hash:
            !self.text.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
        case .block:
            ("(*" + self.lines.map { $0.marked() }.joined(separator: "\n") + "*)").isOneBlockComment
        }
    }

    /** The text on one line, before its marks: see `printed`. */
    private var oneLine: String {
        self.text.replacing("\t", with: "    ")
    }

    /** The lines of the text, before their marks. A line ends with a line feed, a carriage return, or the two together. */
    private var lines: [String] {
        var lines: [String] = []
        var line = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        for scalar in self.text.unicodeScalars {
            if scalar == "\n", previous == "\r" {
                // The second half of one line end.
            } else if scalar == "\n" || scalar == "\r" {
                lines.append(String(line))
                line = String.UnicodeScalarView()
            } else {
                line.append(scalar)
            }
            previous = scalar
        }
        lines.append(String(line))
        return lines.map { $0.replacing("\t", with: "    ") }
    }
}

package extension String {
    /**
     True when the compiler reads the text as one block comment, from
     its first `(*` to its last `*)`, with nothing after it.

     Inside a block comment the compiler still reads four things, and
     each one can hide a `*)`. They were found by asking the compiler:

     ```
     (* a (* b *) c *)        a comment inside the comment
     (* "*)" *)               a text between quotes, with \" and \\ in it
     (* |*)| *)               a name between bars, with \| and \\ in it
     (* -- *)                 two dashes, up to the end of the line:
     *)                       the comment ends on this line
     ```

     Nothing else does: not `#`, not `«`, not an apostrophe. A text that
     ends the comment before its last mark would leave the rest as
     code, and one that does not end it would turn the lines after it
     into a comment.
     */
    var isOneBlockComment: Bool {
        enum Mode {
            case text, string, bars, dashes
        }
        let scalars = Array(self.unicodeScalars)
        guard
            scalars.count >= 4,
            scalars[0] == "(",
            scalars[1] == "*"
        else {
            return false
        }
        var depth = 1
        var mode = Mode.text
        var index = 2
        while index < scalars.count {
            let scalar = scalars[index]
            let next = index + 1 < scalars.count ? scalars[index + 1] : nil
            switch mode {
            case .text:
                if scalar == "(", next == "*" {
                    depth += 1
                    index += 1
                } else if scalar == "*", next == ")" {
                    depth -= 1
                    index += 1
                    if depth == 0 {
                        return index + 1 == scalars.count
                    }
                } else if scalar == "-", next == "-" {
                    mode = .dashes
                    index += 1
                } else if scalar == "\"" {
                    mode = .string
                } else if scalar == "|" {
                    mode = .bars
                }
            case .string:
                if scalar == "\\" {
                    index += 1
                } else if scalar == "\"" {
                    mode = .text
                }
            case .bars:
                if scalar == "\\" {
                    index += 1
                } else if scalar == "|" {
                    mode = .text
                }
            case .dashes:
                if scalar == "\n" || scalar == "\r" {
                    mode = .text
                }
            }
            index += 1
        }
        return false
    }
}

extension SourceFormatter {
    /**
     Takes the comment of the first line of a block from its
     statements: `if x then -- …`.

     - Returns: the comment as it is added to the first line, with the
       space before it, and the other statements. Without such a
       comment, an empty text and all the statements.
     */
    func headerComment(_ body: [any Stmt]) -> (text: SourceText, rest: [any Stmt]) {
        guard
            let first = body.first as? SourceComment,
            first.place == .header
        else {
            return (SourceText(), body)
        }
        return (" " + first.printed, Array(body.dropFirst()))
    }

    /** A comment as it is added to the end of a line, with the space before it. Nothing gives an empty text. */
    func endComment(_ comment: SourceComment?) -> SourceText {
        comment.map { " " + $0.printed } ?? SourceText()
    }

    /**
     The lines of the source around a declaration, as they are printed:
     each comment with its margin, and an empty text for an empty line.

     The printer puts one empty line between two blocks by itself. So
     the empty lines that come first are left out, and several that
     follow each other are one.
     */
    func sourceLines(_ lines: [SourceLine], _ indent: Int) -> [SourceText] {
        let prefix = self.margin(indent)
        var out: [SourceText] = []
        for line in lines {
            if let comment = line.comment {
                out.append(prefix + comment.printed)
            } else if let last = out.last, !last.isEmpty {
                out.append(SourceText())
            }
        }
        return out
    }

    /** The same, without the empty lines that come last: for the lines that end a script or a script object. */
    func lastSourceLines(_ lines: [SourceLine], _ indent: Int) -> [SourceText] {
        var out = self.sourceLines(lines, indent)
        while out.last?.isEmpty == true {
            out.removeLast()
        }
        return out
    }
}
