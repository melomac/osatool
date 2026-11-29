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
     languages, and many emoji, are written with them.
     */
    var hidesText: Bool {
        switch self.value {
        case 0x00 ... 0x1f, 0x7f ... 0x9f, 0x202a ... 0x202e, 0x2066 ... 0x2069, 0x2028, 0x2029, 0x200b, 0x2060, 0xfeff:
            true
        default:
            false
        }
    }

    /** The mark printed in place of a character that `hidesText`: `«U+001B»`. */
    var mark: String {
        "«U+" + Int(self.value).hex(width: 4).uppercased() + "»"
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
     The same for the source text of a program, which the tool did not
     make: its line feeds stay, and so do its tabs and a carriage
     return that comes before a line feed. Those change nothing of
     what a terminal shows of the lines around them.
     */
    func markedSource() -> String {
        var out = String.UnicodeScalarView()
        var changed = false
        var previous: Unicode.Scalar?
        // A carriage return is kept or not when the character after it is known.
        func end(_ next: Unicode.Scalar?) {
            if previous == "\r" {
                if next == "\n" {
                    out.append("\r")
                } else {
                    out.append(contentsOf: ("\r" as Unicode.Scalar).mark.unicodeScalars)
                    changed = true
                }
            }
        }
        for scalar in self.unicodeScalars {
            end(scalar)
            if scalar == "\r" {
                // Written by `end`.
            } else if scalar.hidesText, scalar != "\n", scalar != "\t" {
                out.append(contentsOf: scalar.mark.unicodeScalars)
                changed = true
            } else {
                out.append(scalar)
            }
            previous = scalar
        }
        end(nil)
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
