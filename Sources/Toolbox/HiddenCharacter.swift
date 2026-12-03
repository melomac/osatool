import Extensions

/**
 One character of a source text that a reader does not see as it is.

 There are two kinds:

 ```
 changesDisplay   it changes how the text around it is shown
                  U+001B   escape: a sequence can erase a line
                  U+202E   right-to-left override: the line is drawn backwards
                  U+200B   zero width space: two words look like one

 drawsNothing     it draws nothing, or draws as a space that is not U+0020
                  U+00A0   no-break space
                  U+3164   Hangul filler: a letter, so a name can be made of it
                  U+E0041  a tag: a copy of `A` that draws nothing
 ```

 The source of an AppleScript never has a character of the first kind:
 `decompile` writes it in another form, `(character id 27)` in a text
 and `«U+001B»` in a name. It can have one of the second kind, because
 a text of the file can have it with good reason: a no-break space in
 a French text. The source then still compiles to the same text.

 The source of a JavaScript for Automation script is the text that the
 file stores. It can have both kinds.

 The tokens of a source text have each hidden character as a token of
 its own: see `SourceToken.Kind.hidden`. In the source of an
 AppleScript, read the tokens: the tool writes a narrow no-break space
 (U+202F) in the text of a date, as Apple's tools write it, and that
 one is no hidden token. The functions here read the text alone, and
 give it.

 A joiner (U+200C, U+200D) and a variation selector (U+FE0F) are of the
 second kind, but not where a text is written with them: between two
 emoji, or between two letters that are not ASCII, a joiner is shown as
 it is. Between two ASCII letters it is hidden.

 ```swift
 let result = try decompile(script)

 HiddenCharacter.count(in: result.source)          // how many there are
 HiddenCharacter.marked(result.source)             // «U+00A0» in place of each one

 // To draw the text: a run of text, then a hidden character, and so on.
 HiddenCharacter.read(result.source, shown: { run in
     view.append(run)
 }, hidden: { character in
     view.append(character.number, toolTip: character.name)      // U+00A0, NO-BREAK SPACE
 })
 ```
 */
public struct HiddenCharacter: Sendable, Hashable {
    /** What a hidden character does to the text that a reader sees. */
    public enum Effect: String, Sendable, CaseIterable {
        /** It changes how the text around it is shown. */
        case changesDisplay
        /** It draws nothing, or draws as a space that is not U+0020. */
        case drawsNothing
    }

    public var scalar: Unicode.Scalar

    public init(_ scalar: Unicode.Scalar) {
        self.scalar = scalar
    }

    public var effect: Effect {
        self.scalar.hidesText ? .changesDisplay : .drawsNothing
    }

    /** `U+` and the value of the character, in four hexadecimal digits or more: `U+202E`. */
    public var number: String {
        self.scalar.number
    }

    /** The number between `«` and `»`, as the tool prints it in place of the character: `«U+202E»`. */
    public var mark: String {
        self.scalar.mark
    }

    /**
     The name that Unicode gives to the character: `RIGHT-TO-LEFT
     OVERRIDE`. A control character has the name `ESCAPE`, `BACKSPACE`.
     `nil` for a character that has none: one of private use, or a
     number that has no character.
     */
    public var name: String? {
        self.scalar.unicodeName
    }

    /**
     Reads a source text from its start to its end. It gives each run
     of characters that are shown as they are, and each hidden
     character between two runs.

     A line feed, a tab, and a carriage return in front of a line feed
     are part of the lines of the text: they are in the runs.

     The memory that it uses does not grow with the number of hidden
     characters.
     */
    public static func read(_ source: String, shown: (Substring) -> Void, hidden: (HiddenCharacter) -> Void) {
        source.readSource(shown: shown, hidden: { hidden(HiddenCharacter($0)) })
    }

    /** How many characters of a source text are hidden. */
    public static func count(in source: String) -> Int {
        var count = 0
        source.readSource(shown: { _ in }, hidden: { _ in count += 1 })
        return count
    }

    /**
     A source text with a mark in place of each hidden character:
     `«U+202E»`. It is the form to print in a terminal. It is not the
     source any more: a mark does not compile to the character.
     */
    public static func marked(_ source: String) -> String {
        source.markedSource()
    }
}
