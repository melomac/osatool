package extension Unicode.Scalar {
    /** True for a letter (general category L). */
    var isLetter: Bool {
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            true
        default:
            false
        }
    }

    /** True for a decimal digit (general category Nd). */
    var isDecimalDigit: Bool {
        properties.generalCategory == .decimalNumber
    }

    /**
     True for a character that is not shown, and that changes how the
     text around it is shown, in a terminal or in an editor:

     ```
     U+0000 – U+001F, U+007F – U+009F     control characters: an escape sequence
                                          can erase a line, or give it a colour
     U+202A – U+202E, U+2066 – U+2069     they turn the direction of the text:
                                          it is read in another order than it is
     U+2028, U+2029                       they start a line
     U+200B, U+2060, U+FEFF               they have no width
     ```

     A script can hold them in a text or in a name. Printed as they
     are, they could make the source read as another one. The marks
     that join letters (U+200C, U+200D) are not in the list: some
     languages, and many emoji, are written with them. They are in
     the list of `drawsNothing`.
     */
    var hidesText: Bool {
        switch self.value {
        case 0x00 ... 0x1f, 0x7f ... 0x9f, 0x202a ... 0x202e, 0x2066 ... 0x2069, 0x2028, 0x2029, 0x200b, 0x2060, 0xfeff:
            true
        default:
            false
        }
    }

    /**
     True for a character that draws nothing, or that draws as a space
     and is not U+0020. It changes nothing of the text around it, but
     a reader does not see it, or takes it for another character:

     ```
     U+00A0, U+2000 – U+200A, U+202F, U+3000   a space that is not U+0020
     U+00AD, U+061C, U+200E, U+200F            format characters: they draw nothing
     U+115F, U+1160, U+3164, U+FFA0            letters that draw nothing: a name
                                               can be made of them
     U+E0000 – U+E007F                         tags: a copy of ASCII that draws nothing
     U+2800                                    the braille pattern that has no dot
     U+E000 – U+F8FF, U+F0000 and above        private use: the font says what is drawn
     U+0378, U+FFFF                            not assigned: this system has no
                                               character for the number
     U+200C, U+200D                            joiners: see `readSource`
     U+FE00 – U+FE0F, U+E0100 – U+E01EF        selectors: see `readSource`
     ```

     The rows are examples. The rule is the category that Unicode gives
     to the character (format, space, private use, not assigned), and
     its property `Default_Ignorable_Code_Point`.

     A text of the file can have such a character with good reason: a
     no-break space in a French text, a wide space in a Japanese one.
     So the printer writes it as it is, and the source still compiles
     to the same text. A program that shows the source to a reader
     draws a mark in its place.
     */
    var drawsNothing: Bool {
        // Most of a source text is printable ASCII.
        if self.value >= 0x20, self.value < 0x7f {
            return false
        }
        if self.value == 0x2800 {
            return true
        }
        switch self.properties.generalCategory {
        case .control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
            return true
        default:
            return self.properties.isDefaultIgnorableCodePoint
        }
    }

    /** The number of the character: `U+` and its value, in four hexadecimal digits or more: `U+001B`. */
    var number: String {
        "U+" + Int(self.value).hex(width: 4).uppercased()
    }

    /** The mark printed in place of a character that is not shown as it is: `«U+001B»`. */
    var mark: String {
        "«" + self.number + "»"
    }

    /** True for a character that a joiner can join to another one: it is not ASCII, and it is shown as it is. */
    var canBeJoined: Bool {
        self.value >= 0x80 && !self.hidesText && !self.drawsNothing
    }

    /**
     True for a character that can be shown as it is: a letter, a mark, a
     number, punctuation, a symbol, or the ASCII space. Other spaces and
     control characters are not printable.
     */
    var isPrintable: Bool {
        if self == " " {
            return true
        }
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark,
             .decimalNumber, .letterNumber, .otherNumber,
             .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return true
        default:
            return false
        }
    }
}

/**
 Tells, for each character of a source text, whether it is hidden: see
 `String.readSource` for the rule. What it says of a joiner and of a
 selector depends on the character before, so it must be given every
 character of the text, in the order of the text.

 ```swift
 var reader = SourceReader()
 reader.hides("a", before: "\u{200d}")           // false
 reader.hides("\u{200d}", before: "b")           // true: it joins nothing
 ```
 */
package struct SourceReader {
    /** True when the character before is one that a joiner can join: it is not ASCII, and it is shown as it is. */
    private var joins = false
    /** True when the character before is a selector that is shown as it is. */
    private var isSelector = false

    package init() {}

    /** Notes that a printable ASCII character was read. It is never hidden, and it is no part of a joined text. */
    package mutating func passASCII() {
        self.joins = false
        self.isSelector = false
    }

    /** True when `scalar` is hidden, where `following` is the character after it (`nil` at the end of the text). */
    package mutating func hides(_ scalar: Unicode.Scalar, before following: Unicode.Scalar?) -> Bool {
        let isHidden: Bool = if scalar == "\n" || scalar == "\t" {
            false
        } else if scalar == "\r" {
            following != "\n"
        } else if scalar.value >= 0x20, scalar.value < 0x7f {
            false
        } else if scalar.properties.isJoinControl {
            !(self.joins && following?.canBeJoined == true)
        } else if scalar.properties.isVariationSelector {
            !self.joins || self.isSelector
        } else {
            scalar.hidesText || scalar.drawsNothing
        }
        self.joins = !isHidden && scalar.value >= 0x80
        self.isSelector = !isHidden && scalar.properties.isVariationSelector
        return isHidden
    }
}

package extension String {
    /**
     The text on one line, with a mark in place of each character that
     is not shown as it is (`Unicode.Scalar.hidesText`): a line feed in
     the name of a handler is `«U+000A»`. It is for a text of the file
     that is printed where no escape can be written: a name, a comment.
     */
    func marked() -> String {
        self.marked(keepingLineFeeds: false)
    }

    /**
     The same for a text of several lines, like a whole source text:
     its line feeds stay. It is the last thing done to what the tool
     prints, so that no character of a file, or of a terminology that
     was learned, reaches a terminal as it is.
     */
    func markedLines() -> String {
        self.marked(keepingLineFeeds: true)
    }

    /**
     Reads a source text from its start to its end. It gives each run
     of characters that are shown as they are, and each character
     between two runs that is not: one that `hidesText`, or one that
     `drawsNothing`.

     Three characters of the first kind are part of the lines of a
     source text, and are shown as they are: a line feed, a tab, and a
     carriage return in front of a line feed (the end of a line of a
     file made on Windows). They change nothing of what a terminal
     shows of the lines around them.

     Two characters of the second kind are shown as they are where a
     text is written with them, and only there:

     ```
     a joiner     U+200C, U+200D    between two characters that are not
                                    ASCII and are shown as they are

     a selector   U+FE0F, …         after such a character, when that one
                                    is not a selector
     ```

     ```
     👨 U+200D 👩      one emoji               shown as it is
     ❤ U+FE0F          a red heart             shown as it is
     cu U+200D rl      reads as `curl`         a mark
     a U+FE0F          nothing to select       a mark
     ❤ U+FE0F U+FE01   one selector too many   a mark for the second one
     ```

     A keycap emoji is a digit, a selector and U+20E3: its selector
     comes after an ASCII character, and is a mark. The flag of a
     region that is not a country is written with tags, which are
     marks.
     */
    func readSource(shown: (Substring) -> Void, hidden: (Unicode.Scalar) -> Void) {
        let scalars = self.unicodeScalars
        var runStart = scalars.startIndex
        var index = scalars.startIndex
        var reader = SourceReader()
        while index != scalars.endIndex {
            let scalar = scalars[index]
            let next = scalars.index(after: index)
            // Most of a source text is printable ASCII.
            if scalar.value >= 0x20, scalar.value < 0x7f {
                reader.passASCII()
                index = next
                continue
            }
            if reader.hides(scalar, before: next == scalars.endIndex ? nil : scalars[next]) {
                if runStart != index {
                    shown(Substring(scalars[runStart ..< index]))
                }
                hidden(scalar)
                runStart = next
            }
            index = next
        }
        if runStart != scalars.endIndex {
            shown(Substring(scalars[runStart...]))
        }
    }

    /**
     The source text of a program, which the tool did not make, with a
     mark in place of each character that is not shown as it is: see
     `readSource`. Its line feeds stay, and so do its tabs and a
     carriage return that comes before a line feed.
     */
    func markedSource() -> String {
        var out = String.UnicodeScalarView()
        var changed = false
        self.readSource(shown: { out.append(contentsOf: $0.unicodeScalars) }, hidden: { scalar in
            out.append(contentsOf: scalar.mark.unicodeScalars)
            changed = true
        })
        return changed ? String(out) : self
    }

    private func marked(keepingLineFeeds: Bool) -> String {
        func isHidden(_ scalar: Unicode.Scalar) -> Bool {
            scalar.hidesText && !(keepingLineFeeds && scalar == "\n")
        }
        guard self.unicodeScalars.contains(where: isHidden) else {
            return self
        }
        var out = ""
        for scalar in self.unicodeScalars {
            if isHidden(scalar) {
                out += scalar.mark
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /**
     The name as it is compared with other names to tell whether two
     of them look the same: in lower case, with the letters of other
     alphabets that are drawn like a Latin letter replaced by that
     letter.

     ```
     "Total"            total
     "tоtal"            total       the second letter is the Cyrillic о
     ```

     It is not a full list of such letters: it has the Cyrillic and
     Greek ones that most fonts draw like a Latin one, and the wide
     forms of the Latin letters.
     */
    var lookAlikeKey: String {
        var out = String.UnicodeScalarView()
        for scalar in self.lowercased().unicodeScalars {
            if let latin = lookAlikes[scalar] {
                out.append(latin)
            } else if (0xff41 ... 0xff5a).contains(scalar.value), let latin = Unicode.Scalar(scalar.value - 0xff41 + 0x61) {
                // The wide forms: ａ to ｚ.
                out.append(latin)
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }
}

/** Lower-case letters of the Cyrillic and Greek alphabets that are drawn like a Latin letter. */
private let lookAlikes: [Unicode.Scalar: Unicode.Scalar] = [
    // Cyrillic
    "\u{430}": "a", "\u{435}": "e", "\u{43e}": "o", "\u{440}": "p", "\u{441}": "c", "\u{443}": "y", "\u{445}": "x",
    "\u{455}": "s", "\u{456}": "i", "\u{458}": "j", "\u{4bb}": "h", "\u{501}": "d", "\u{51b}": "q", "\u{51d}": "w",
    // Greek
    "\u{3b1}": "a", "\u{3bf}": "o", "\u{3bd}": "v", "\u{3c1}": "p", "\u{3b9}": "i", "\u{3ba}": "k", "\u{3c5}": "u",
]
