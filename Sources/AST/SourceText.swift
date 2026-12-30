import Extensions

/**
 What a piece of a source text is. The printer knows it when it writes
 the piece: no text is read again to find it.

 ```
 plain       spaces and line ends
 keyword     a word of the language: `if`, `tell`, `contains`, `of`
 operator    a sign: & + - = ≠ ( ) { } , :
 comment     a comment of the file: text of its author
 note        a comment that the tool wrote: `-- never reached:`
 string      "text"
 date        the text of a date, which the tool wrote: a string for a reader
 number      12, 1.5E+3
 constant    an enumerator: true, ask, current application
 command     display dialog, make
 parameter   the label of a parameter: with prompt, above, number
 type        a class: window, text, missing value, January
 property    a property: name, length, pi, tab
 function    the name of a handler
 variable    every other name of the author: a variable, a parameter, a
             script object, a property of the script, a label
 raw         «class furl», «event sysoexec», «data …»
 mark        «U+202E», written by the tool in place of a character, and
             0x00ce0003, in place of a code with a control byte
 hidden      a character of the file that is in the text as it is, and
             that a reader does not see as it is: a no-break space
 ```

 A word of a dictionary has the kind of what the dictionary declares
 for its code, wherever it stands: Apple's formatter gives a word its
 style the same way (see `SourceFormatter.kind`).

 A `hidden` piece is one character. Every other piece can be several
 words or signs that follow each other.
 */
package enum PieceKind: UInt8, Sendable, CaseIterable {
    case plain
    case keyword
    case `operator`
    case comment
    case note
    case string
    case date
    case number
    case constant
    case command
    case parameter
    case type
    case property
    case function
    case variable
    case raw
    case mark
    case hidden
}

/**
 A slot of a block of the file: where the file stores one object.

 ```
 0000061a  pointer block, 9 references     block 0x61a
 00000625    [3]: #32                      index 3
 ```

 - `block`: the offset in the file of the first byte of the block,
   which is the byte of its kind.
 - `index`: the slot of the object in the block: 0 for its first
   reference.

 The object is stored after the references of the block, or in another
 place of the file when a slot that is read before names it too.
 */
package struct StoredSlot: Sendable, Hashable {
    package var block: Int
    package var index: Int

    package init(block: Int, index: Int) {
        self.block = block
        self.index = index
    }
}

/**
 A part of a source text, and the code that the part was made from: a
 statement, or a whole handler.

 ```
 on f(x)                   the handler    start 0, end 62     all of the code
     set y to x + 1        a statement    start 12, end 26    0x00 ..< 0x06
 ```

 - `start`, `end`: the part of the text, in bytes of UTF-8. A part
   starts after the margin of its first line, and ends before the line
   feed of its last line.
 - `function`: the offset in the file of the first byte of the code of
   the function.
 - `code`: the instructions, as offsets in the code of the function.

 See `HandlerCode` for what the code of a statement is.

 A declaration that is no code has a place too: a property, a `use`
 line, the two lines of a script object. It has no function and no
 instruction. It has what the file stores for it:

 ```
 property greeting : "Hello"    start 0, end 27    the slot of its name, the slot of its value
 script helper                  start 29, end 42   the block of the script object, and the slot of its name
 ```
 */
package struct SourcePlace: Sendable, Equatable {
    package var start: Int
    package var end: Int
    package var function: Int
    package var code: Range<Int>
    /** True for a whole handler, false for a statement. */
    package var isHandler = false
    /** For a declaration that is no code: the slots of the file that store it. Empty for a statement and for a handler. */
    package var slots: [StoredSlot] = []
    /** For a line of a script object that the file stores whole: the offset in the file of the first byte of its block. `nil` for any other part. */
    package var block: Int?

    /** True for a declaration that is no code. */
    package var isDeclaration: Bool {
        !self.slots.isEmpty || self.block != nil
    }
}

/**
 Source text as the printer writes it: the text, and the kind of each
 piece of it. The pieces follow each other and together they are all of
 the text.

 A text literal in the code of the printer is syntax of the language:
 its words are keywords and its signs are operators.

 ```swift
 "set " + self.expr(node.target) + " to " + self.expr(node.value)
 "if \(condition) then"
 ```

 Text that is not syntax is made with its kind:

 ```swift
 SourceText("display dialog", .command)
 SourceText("«class furl»", .raw)
 ```

 A `String` cannot be added to a `SourceText`: the kind must be given.
 What the printer wants to know of a text it made, it asks to `text`:
 `call.text.hasPrefix("«")`.
 */
package struct SourceText: Sendable, ExpressibleByStringInterpolation {
    package struct Piece: Sendable, Equatable {
        package var kind: PieceKind
        /** The size of the piece, in bytes of UTF-8. */
        package var length: UInt32
    }

    package private(set) var text = ""
    package private(set) var pieces: [Piece] = []
    /**
     The parts of the text that were made from code, in the order they
     were noted: the statements of a block, then the block. So the end
     of a part is never before the end of the part noted before it.
     The declarations that the file stores as data are noted with them
     (`SourcePlace.slots`).
     */
    package private(set) var places: [SourcePlace] = []

    package init() {}

    /** A text of one kind. */
    package init(_ text: String, _ kind: PieceKind) {
        self.append(text, kind)
    }

    /**
     Words and signs of the language: a word is a keyword, a sign is an
     operator, and the spaces between them are plain.

     A word is made of letters, digits, `_` and `'`: `doesn't`, `'s`.
     */
    package init(syntax text: String) {
        self.text = text
        // The size in bytes of the run of one kind that is read.
        var run = 0
        var runKind = PieceKind.plain
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let kind: PieceKind = if value == 0x20 || value == 0x0a {
                .plain
            } else if value < 0x80 {
                // Nearly all of the syntax is ASCII: a letter, a digit, `_` or `'` is part of a word.
                (value | 0x20 >= 0x61 && value | 0x20 <= 0x7a) || (value >= 0x30 && value <= 0x39) || value == 0x5f || value == 0x27 ? .keyword : .operator
            } else if scalar.isLetter || scalar.isDecimalDigit {
                .keyword
            } else {
                .operator
            }
            if kind != runKind, run > 0 {
                self.extend(runKind, run)
                run = 0
            }
            runKind = kind
            run += UTF8.width(scalar)
        }
        if run > 0 {
            self.extend(runKind, run)
        }
    }

    package init(stringLiteral value: String) {
        self.init(syntax: value)
    }

    package init(stringInterpolation: Interpolation) {
        self = stringInterpolation.out
    }

    /** The literal parts of `"if \(condition) then"` are syntax, and the other parts are texts with their kinds. */
    package struct Interpolation: StringInterpolationProtocol {
        var out = SourceText()

        package init(literalCapacity _: Int, interpolationCount _: Int) {}

        package mutating func appendLiteral(_ literal: String) {
            self.out.append(SourceText(syntax: literal))
        }

        package mutating func appendInterpolation(_ value: SourceText) {
            self.out.append(value)
        }
    }

    package var isEmpty: Bool {
        self.text.isEmpty
    }

    /** The size of the text, in bytes of UTF-8. */
    package var size: Int {
        self.text.utf8.count
    }

    /**
     Notes that a part of the text was made from code: the bytes from
     `start` to `end`, or to the end of the text. Nothing is noted for
     a part that is empty.
     */
    package mutating func note(function: Int, code: Range<Int>, isHandler: Bool = false, from start: Int, to end: Int? = nil) {
        let end = Swift.min(end ?? self.size, self.size)
        if start >= 0, start < end {
            self.places.append(SourcePlace(start: start, end: end, function: function, code: code, isHandler: isHandler))
        }
    }

    /**
     Notes that a part of the text is a declaration that the file
     stores in `slots`, or that is the block at `block`: the bytes from
     `start` to `end`, or to the end of the text. Nothing is noted for
     a part that is empty, nor for a declaration with no slot and no
     block.
     */
    package mutating func note(slots: [StoredSlot], block: Int? = nil, from start: Int, to end: Int? = nil) {
        let end = Swift.min(end ?? self.size, self.size)
        if !slots.isEmpty || block != nil, start >= 0, start < end {
            self.places.append(SourcePlace(start: start, end: end, function: 0, code: 0 ..< 0, slots: slots, block: block))
        }
    }

    /** The kind of the last piece, or `nil` for an empty text. */
    package var lastKind: PieceKind? {
        self.pieces.last?.kind
    }

    /** Adds text of one kind. It joins the last piece when that one has the same kind. */
    package mutating func append(_ text: String, _ kind: PieceKind) {
        let length = text.utf8.count
        guard length > 0 else {
            return
        }
        self.text += text
        self.extend(kind, length)
    }

    package mutating func append(_ other: SourceText) {
        if !other.places.isEmpty {
            let before = self.size
            self.places.reserveCapacity(self.places.count + other.places.count)
            for var place in other.places {
                place.start += before
                place.end += before
                self.places.append(place)
            }
        }
        self.text += other.text
        // The pieces of `other` are joined already: only its first one can join the last one here.
        if let first = other.pieces.first {
            self.extend(first.kind, Int(first.length))
            self.pieces.append(contentsOf: other.pieces.dropFirst())
        }
    }

    /** Notes `length` more bytes of one kind at the end. A hidden character is always a piece of its own. */
    private mutating func extend(_ kind: PieceKind, _ length: Int) {
        var length = length
        if kind != .hidden, let last = self.pieces.last, last.kind == kind {
            let room = Int(UInt32.max - last.length)
            let added = Swift.min(room, length)
            self.pieces[self.pieces.count - 1].length += UInt32(added)
            length -= added
        }
        while length > 0 {
            let added = Swift.min(Int(UInt32.max), length)
            self.pieces.append(Piece(kind: kind, length: UInt32(added)))
            length -= added
        }
    }

    /** The left text is taken, not copied: a line made of many parts is written in one place. */
    package static func + (left: consuming SourceText, right: SourceText) -> SourceText {
        left.append(right)
        return left
    }

    package static func += (left: inout SourceText, right: SourceText) {
        left.append(right)
    }

    /** Compares the text alone, not the kinds: `call == "f(x)"`. */
    package static func == (left: SourceText, right: String) -> Bool {
        left.text == right
    }

    /** Removes the last `count` bytes of UTF-8, which must end at the end of a character. */
    package mutating func removeLast(utf8 count: Int) {
        var count = Swift.min(count, self.text.utf8.count)
        let end = self.text.utf8.index(self.text.utf8.endIndex, offsetBy: -count)
        self.text.removeSubrange(end...)
        // The parts that end after the new end are the last ones: see `places`.
        let size = self.size
        var index = self.places.count
        while index > 0, self.places[index - 1].end > size {
            index -= 1
            if self.places[index].start < size {
                self.places[index].end = size
            } else {
                self.places.remove(at: index)
            }
        }
        while count > 0, let last = self.pieces.last {
            if Int(last.length) > count {
                self.pieces[self.pieces.count - 1].length -= UInt32(count)
                count = 0
            } else {
                count -= Int(last.length)
                self.pieces.removeLast()
            }
        }
    }

    /** Removes the last character. */
    package mutating func removeLast() {
        if let last = self.text.last {
            self.removeLast(utf8: last.utf8.count)
        }
    }

    /** The text without its last character. */
    package func dropLast() -> SourceText {
        var out = self
        out.removeLast()
        return out
    }

    /** The text without its first `count` characters. */
    package func dropFirst(_ count: Int) -> SourceText {
        var skipped = self.text.prefix(count).utf8.count
        var out = SourceText()
        out.text = String(self.text.dropFirst(count))
        for var place in self.places where place.end > skipped {
            place.start = Swift.max(place.start - skipped, 0)
            place.end -= skipped
            out.places.append(place)
        }
        for piece in self.pieces {
            let length = Int(piece.length)
            if skipped >= length {
                skipped -= length
            } else {
                out.extend(piece.kind, length - skipped)
                skipped = 0
            }
        }
        return out
    }

    /**
     The same text, with a mark in place of each character that is not
     shown as it is, and each character that draws nothing as a piece
     of its own. It is the last thing done to what the printer writes.

     ```
     hides text      U+001B   a mark, «U+001B»: the text changes
     draws nothing   U+00A0   stays, as a `hidden` piece
     ```

     The printer leaves no character that hides text in what it writes
     (see `String.stringExpression`), so a mark is made here only for
     what is left: a word of a terminology that was learned, for
     example. A line feed stays: it is the end of a line of the tool.

     A character that draws nothing is told from its place in the whole
     text (see `String.readSource`). The text of a date is written by
     the tool, with a narrow no-break space as Apple's tools write it:
     nothing is hidden there.

     A mark is longer than the character: the places after it move with
     the text.
     */
    package func marked() -> SourceText {
        var none: [Int] = []
        return self.marked(moving: &none)
    }

    /**
     The same as `marked()`, for a caller that keeps places of its own:
     `offsets` count bytes of this text, and each one is moved to where
     the same place is in the new text. An offset is never inside a
     character.
     */
    package func marked(moving offsets: inout [Int]) -> SourceText {
        // Most of what the printer writes is printable ASCII in lines: there is nothing to do.
        if self.text.utf8.allSatisfy({ ($0 >= 0x20 && $0 < 0x7f) || $0 == 0x0a }) {
            return self
        }
        var out = SourceText()
        // The piece that is read, and how many of its bytes are left.
        var index = 0
        var left = self.pieces.first.map { Int($0.length) } ?? 0
        // How many bytes of this text were read, and what each mark adds to the text after it.
        var read = 0
        var marks: [(at: Int, added: Int)] = []
        /** Writes the mark of a character that is `width` bytes at the place that is read. */
        func mark(_ scalar: Unicode.Scalar, _ width: Int) {
            let text = scalar.mark
            out.append(text, .mark)
            marks.append((read, (marks.last?.added ?? 0) + text.utf8.count - width))
        }
        /** Moves on by `count` bytes, and gives each kind that the bytes have with its number of bytes. */
        func advance(_ count: Int, _ body: (PieceKind, Int) -> Void) {
            read += count
            var count = count
            while count > 0, index < self.pieces.count {
                let taken = Swift.min(count, left)
                body(self.pieces[index].kind, taken)
                count -= taken
                left -= taken
                if left == 0 {
                    index += 1
                    left = index < self.pieces.count ? Int(self.pieces[index].length) : 0
                }
            }
        }
        self.text.readSource(shown: { run in
            // A tab, and a carriage return in front of a line feed, are not lines of the tool.
            guard run.utf8.contains(where: { $0 == 0x09 || $0 == 0x0d }) else {
                out.text += run
                advance(run.utf8.count) { out.extend($0, $1) }
                return
            }
            for scalar in run.unicodeScalars {
                let width = UTF8.width(scalar)
                if scalar == "\t" || scalar == "\r" {
                    mark(scalar, width)
                    advance(width) { _, _ in }
                } else {
                    out.text.unicodeScalars.append(scalar)
                    advance(width) { out.extend($0, $1) }
                }
            }
        }, hidden: { scalar in
            let width = UTF8.width(scalar)
            let kind = index < self.pieces.count ? self.pieces[index].kind : .plain
            if scalar.hidesText {
                mark(scalar, width)
            } else {
                out.text.unicodeScalars.append(scalar)
                out.extend(kind == .date ? .date : .hidden, width)
            }
            advance(width) { _, _ in }
        })
        /** Where the byte at `offset` of this text is in the new one: after what the marks before it added. */
        func moved(_ offset: Int) -> Int {
            var low = 0
            var high = marks.count
            while low < high {
                let middle = (low + high) / 2
                if marks[middle].at < offset {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low == 0 ? offset : offset + marks[low - 1].added
        }
        out.places = marks.isEmpty ? self.places : self.places.map {
            var place = $0
            place.start = moved(place.start)
            place.end = moved(place.end)
            return place
        }
        if !marks.isEmpty {
            offsets = offsets.map(moved)
        }
        return out
    }
}

package extension SourceText {
    /** Text that is not a word or a sign: spaces, a margin. */
    static func plain(_ text: String) -> SourceText {
        SourceText(text, .plain)
    }

    /** A raw form: `«class furl»`. */
    static func raw(_ text: String) -> SourceText {
        SourceText(text, .raw)
    }

    /**
     A text of the file on one line, of one kind, with a mark in place
     of each character that hides text: see `String.marked`.
     */
    static func marking(_ text: String, _ kind: PieceKind) -> SourceText {
        var out = SourceText()
        var run = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.hidesText {
                out.append(String(run), kind)
                run = String.UnicodeScalarView()
                out.append(scalar.mark, .mark)
            } else {
                run.append(scalar)
            }
        }
        out.append(String(run), kind)
        return out
    }
}

package extension Sequence<SourceText> {
    /** The texts one after the other, with `separator` between two of them. */
    func joined(separator: SourceText = SourceText()) -> SourceText {
        var out = SourceText()
        var isFirst = true
        for text in self {
            if !isFirst {
                out.append(separator)
            }
            out.append(text)
            isFirst = false
        }
        return out
    }
}
