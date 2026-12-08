/**
 What the pieces of a line of the tree of the template are: each piece
 has the kind of a token of a source text. So one table of colours
 draws the source, the listing and the tree.

 The template writes the name and the value of a line as text, and
 tells nothing else of them. Its values are of a few forms, which are
 read here:

 ```
 the name of a line
 [4] name                 `[` and `]` are operators, 4 is a number, name is a property
 Kind, Size, Root         a property
 Error, Note              a note, with the value

 the value of a line
 value block #22: …       the kind of an object, in front of its number: a keyword
 #22, 14, 0x8000, 1.10    a number
 class 177 (Unicode text) the name of a class, after its number: a type
 14 (value block)         another name after its number: a keyword
 "Hello"                  a string
 'aevt'                   a code of four characters: raw
 user identifier #-27: x  x, the name that the author gave: a variable
 class, tag, references   plain, as every other word
 ```

 Some lines show characters of the file with no quotes around them
 (`textLabels`): all of their value is a string.

 ```
 Magic              Fasd
 Bytes as UTF-16    Hello
 ```

 An entry with no value shows bytes. The text of the tree writes the
 first ones, as a comment (`TemplateTree.listing`).

 The command line prints the tree in these kinds, and the app draws
 it in them. `TemplateSyntax` is public on the branch `app` only: this
 branch is not pushed to the public repository.
 */
public enum TemplateSyntax {
    /** A part of a text that is of one kind. The parts of a text, one after the other, are the text. */
    public struct Piece: Equatable, Sendable {
        public var text: String
        public var kind: SourceToken.Kind

        public init(text: String, kind: SourceToken.Kind) {
            self.text = text
            self.kind = kind
        }
    }

    /** The pieces of the name of a line. */
    public static func label(_ label: String) -> [Piece] {
        if self.isNote(label) {
            return [Piece(text: label, kind: .note)]
        }
        // The slot of an object: `[4]`, `[4] name`.
        if label.hasPrefix("["), let close = label.firstIndex(of: "]") {
            let number = label[label.index(after: label.startIndex) ..< close]
            if !number.isEmpty, number.allSatisfy(\.isASCIIDigit) {
                var pieces = [Piece(text: "[", kind: .operator), Piece(text: String(number), kind: .number), Piece(text: "]", kind: .operator)]
                let name = label[label.index(after: close)...].drop { $0 == " " }
                if !name.isEmpty {
                    pieces.append(Piece(text: " ", kind: .plain))
                    pieces.append(Piece(text: String(name), kind: .property))
                }
                // A name that is not written this way is drawn as it is.
                return pieces.map(\.text).joined() == label ? pieces : [Piece(text: label, kind: .property)]
            }
        }
        return [Piece(text: label, kind: .property)]
    }

    /** True for a line that the library or the template wrote of itself, and that shows nothing of the file. */
    private static func isNote(_ label: String) -> Bool {
        label == "Error" || label == "Note"
    }

    /** The lines whose value is characters of the file, as the template of the library names them. */
    private static let textLabels: Set = ["Magic", "Component", "Shell line", "Bytes as UTF-16", "Text as characters", "Source text"]

    /** The pieces of the value of a line. `label`: the name of the line, which tells what some values are. */
    public static func value(_ value: String, label: String) -> [Piece] {
        if self.isNote(label) {
            return [Piece(text: value, kind: .note)]
        }
        // What the template writes for no character at all is no text of the file.
        if self.textLabels.contains(label), value != "(empty)" {
            return [Piece(text: value, kind: .string)]
        }
        // The magic of the trailer is written in hexadecimal with nothing in front: `fadedead`.
        if label == "Trailer magic", !value.isEmpty, value.allSatisfy(\.isHexDigit) {
            return [Piece(text: value, kind: .number)]
        }
        var reader = Reader(text: Array(value), namesClass: label == "Class")
        reader.read()
        return reader.pieces
    }

    /** Reads a value from its first character to its last: see the type. */
    private struct Reader {
        let text: [Character]
        /** True when a name after a number is the name of a class, also with no word `class` in front. */
        let namesClass: Bool
        var pieces: [Piece] = []
        private var index = 0
        /** True right after a number, and after one space that follows it: a name in brackets is then the name of the number. */
        private var isAfterNumber = false
        /** The last word that was read as plain text. */
        private var lastWord = ""

        init(text: [Character], namesClass: Bool) {
            self.text = text
            self.namesClass = namesClass
        }

        private mutating func add(_ range: Range<Int>, _ kind: SourceToken.Kind) {
            guard !range.isEmpty else {
                return
            }
            let text = String(self.text[range])
            // Two pieces of one kind that follow each other are one piece.
            if let last = self.pieces.indices.last, self.pieces[last].kind == kind {
                self.pieces[last].text += text
            } else {
                self.pieces.append(Piece(text: text, kind: kind))
            }
            self.index = range.upperBound
        }

        private func isWord(_ character: Character) -> Bool {
            character.isLetter || character.isNumber || character == "_"
        }

        /** A character of the name that the template gives to a number: words, and no number. */
        private func isOfName(_ character: Character) -> Bool {
            character.isLetter || character == " " || character == ":" || character == "-"
        }

        /** Where a number that starts at a place ends: `12`, `-12`, `1.10`, `0x1f`, and the number of an object, `#-12`. `nil` when no number starts there. */
        private func numberEnd(at start: Int) -> Int? {
            var end = start
            func digits(_ isDigit: (Character) -> Bool) -> Bool {
                let first = end
                while end < self.text.count, isDigit(self.text[end]) {
                    end += 1
                }
                return end > first
            }
            if self.text[end] == "#" {
                end += 1
            }
            if end < self.text.count, self.text[end] == "-" {
                end += 1
            }
            if end + 1 < self.text.count, self.text[end] == "0", self.text[end + 1] == "x" {
                end += 2
                return digits(\.isHexDigit) ? end : nil
            }
            guard digits(\.isASCIIDigit) else {
                return nil
            }
            if end + 1 < self.text.count, self.text[end] == ".", self.text[end + 1].isASCIIDigit {
                end += 1
                _ = digits(\.isASCIIDigit)
            }
            return end
        }

        /** Where the words that start at a place end: words of letters with one space between two of them. */
        private func wordsEnd(at start: Int) -> Int {
            var end = start
            while true {
                while end < self.text.count, self.text[end].isLetter {
                    end += 1
                }
                guard end + 1 < self.text.count, self.text[end] == " ", self.text[end + 1].isLetter else {
                    return end
                }
                end += 1
            }
        }

        mutating func read() {
            while self.index < self.text.count {
                let start = self.index
                let character = self.text[start]
                if character == " " {
                    // A space keeps what was read in front of it.
                    self.add(start ..< start + 1, .plain)
                    continue
                }
                let wasAfterNumber = self.isAfterNumber
                self.isAfterNumber = false
                if character == "\"" {
                    // A text can hold quotes: it goes on to the last quote of the value, or to its end.
                    let last = self.text.lastIndex(of: "\"") ?? start
                    self.add(start ..< (last > start ? last + 1 : self.text.count), .string)
                } else if character == "'", start + 5 < self.text.count, self.text[start + 5] == "'" {
                    self.add(start ..< start + 6, .raw)
                } else if character == "#" || character == "-" || character.isASCIIDigit, let end = self.numberEnd(at: start) {
                    self.add(start ..< end, .number)
                    self.isAfterNumber = true
                } else if character == "(", wasAfterNumber, let close = self.text[start...].firstIndex(of: ")"), close > start + 1, self.text[start + 1 ..< close].allSatisfy(self.isOfName) {
                    // The name of the number in front: `14 (value block)`, `class 177 (Unicode text)`, `class 22 (reference: every)`.
                    self.add(start ..< start + 1, .plain)
                    self.add(start + 1 ..< close, self.namesClass || self.lastWord == "class" ? .type : .keyword)
                    self.add(close ..< close + 1, .plain)
                } else if character.isLetter {
                    self.readWords(at: start)
                } else {
                    self.add(start ..< start + 1, .plain)
                }
            }
        }

        private mutating func readWords(at start: Int) {
            let end = self.wordsEnd(at: start)
            // The kind of an object is in front of its number: `value block #22`.
            if end + 2 < self.text.count, self.text[end] == " ", self.text[end + 1] == "#", self.numberEnd(at: end + 1) != nil {
                let kind = String(self.text[start ..< end])
                self.add(start ..< end, .keyword)
                // The name of a variable or of a handler is all that follows its object: it can hold any character.
                if start == 0, kind == "user identifier", let number = self.numberEnd(at: end + 1), number + 2 < self.text.count, self.text[number] == ":", self.text[number + 1] == " " {
                    self.add(end ..< end + 1, .plain)
                    self.add(end + 1 ..< number, .number)
                    self.add(number ..< number + 2, .plain)
                    self.add(number + 2 ..< self.text.count, .variable)
                }
                return
            }
            // One word: the digits and the `_` of a name are a part of it.
            var wordEnd = start
            while wordEnd < self.text.count, self.isWord(self.text[wordEnd]) {
                wordEnd += 1
            }
            self.lastWord = String(self.text[start ..< wordEnd])
            self.add(start ..< wordEnd, .plain)
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        self.isASCII && self.isNumber
    }
}
