import Terminology

/**
 The lexer of the compiler keeps the longest word that it knows
 (`TASLexer::NextToken`). It does so in every place, so a word that the
 printer writes after another word can be read with that word, as one
 longer word:

 ```
 return key of x               `return key` is an enumerator of the language
 set y to nearest              `to nearest` is an enumerator of Standard Additions
 set y to recipient 1 of x     `to recipient` is a class of Mail
 if not arranged then          `not arranged` is an enumerator of Finder
 ```

 The compiler refuses such a line, or it compiles it to other code. The
 printer cannot know it when it writes the second word: the word before
 is written by another part of the printer. So each statement is read
 again once it is printed, as the lexer reads it. A word that is read
 with the word before it is then printed another way, in a second
 print of the statement:

 ```
 return «class kMsg» of x                the code of a term
 set y to |nearest|                      bars around a name of the user
 set y to «class rcpt» 1 of x
 if not |arranged| then
 ```

 Both forms compile to the same code as the word in every place, so
 the second print changes every such word of the statement.

 A line that is no statement is read the same way: the first line of
 a handler, of a script object and of a property, and a `global` line.

 ```
 on |styles|()                 `on styles` is a property of the language
 script |code|                 `script code` is one too
 ```

 The word of a command has no other form: a call to it is put in
 parentheses (see `startsWithAvoidedWord`).

 ```
 return (key code 36)          `return key` is an enumerator of the language,
                               `key code` a command of System Events
 ```
 */
extension SourceFormatter {
    /**
     Prints with `print`. When the compiler would read a word of the
     text with the word before it, prints again with a printer that
     writes this word another way (see `avoided`).

     A block is read again with the statements inside it. They were
     read when they were printed, so only the lines of the block
     itself can have something new.
     */
    func readable(_ print: (SourceFormatter) -> SourceText) -> SourceText {
        let text = print(self)
        let found = self.wordsReadLonger(in: text)
        return found.isEmpty ? text : print(self.avoiding(found))
    }

    /** A copy of the printer that writes these words another way too: see `readable`. */
    func avoiding(_ words: Set<String>) -> SourceFormatter {
        var copy = self
        copy.avoided.formUnion(words)
        return copy
    }

    /** True for a word that this printer writes another way: see `readable`. */
    func isAvoided(_ word: String) -> Bool {
        guard !self.avoided.isEmpty, let first = word.split(separator: " ").first else {
            return false
        }
        return self.avoided.contains(first.lowercased())
    }

    /**
     The words of `text` that the compiler reads with the word before
     them, each one in lower case. For a term of several words, it is
     the first word.

     Only a word that the printer can write another way is looked at:
     the name of a variable or of a handler, and a term of a
     dictionary. The word of a command is one: its call can be in
     parentheses. A word that `avoided` has is not returned again.
     */
    func wordsReadLonger(in text: SourceText) -> Set<String> {
        guard let terms = self.terms else {
            return []
        }
        var found: Set<String> = []
        var bytes = Array(text.text.utf8)
        bytes.withUnsafeMutableBufferPointer { bytes in
            var offset = 0
            for piece in text.pieces {
                let start = offset
                offset += Int(piece.length)
                switch piece.kind {
                case .variable, .function, .type, .property, .constant, .command:
                    break
                default:
                    continue
                }
                // One space, and a word in front of it.
                guard start >= 2, bytes[start - 1] == 0x20, bytes[start - 2].isWordByte, bytes[start].isWordByte else {
                    continue
                }
                let after = Self.words(in: bytes, from: start, limit: 8)
                guard let first = after.first, !self.avoided.contains(first), !found.contains(first) else {
                    continue
                }
                let before = Self.words(in: bytes, endingAt: start - 1, limit: 3)
                for count in 1 ... max(before.count, 1) where count <= before.count {
                    if terms.readsLonger(Array(before.suffix(count)) + after, than: count) {
                        found.insert(first)
                        break
                    }
                }
            }
        }
        return found
    }

    /**
     The words that follow each other from `start`, with one space
     between two of them, in lower case. The last one is cut where the
     run of words ends: at a sign, at two spaces, at the end of a line.
     */
    private static func words(in bytes: UnsafeMutableBufferPointer<UInt8>, from start: Int, limit: Int) -> [String] {
        var words: [String] = []
        var index = start
        while words.count < limit, index < bytes.count, bytes[index].isWordByte {
            var end = index
            while end < bytes.count, bytes[end].isWordByte {
                end += 1
            }
            words.append(String(decoding: bytes[index ..< end], as: UTF8.self).lowercased())
            guard end + 1 < bytes.count, bytes[end] == 0x20 else {
                break
            }
            index = end + 1
        }
        return words
    }

    /** The words that end at `end`, with one space between two of them, in lower case and in the order of the line. */
    private static func words(in bytes: UnsafeMutableBufferPointer<UInt8>, endingAt end: Int, limit: Int) -> [String] {
        var words: [String] = []
        var index = end
        while words.count < limit, index > 0, bytes[index - 1].isWordByte {
            var start = index
            while start > 0, bytes[start - 1].isWordByte {
                start -= 1
            }
            words.insert(String(decoding: bytes[start ..< index], as: UTF8.self).lowercased(), at: 0)
            guard start >= 2, bytes[start - 1] == 0x20 else {
                break
            }
            index = start - 1
        }
        return words
    }
}

private extension UInt8 {
    /** True for a byte of a plain word: an ASCII letter, a digit or `_`. */
    var isWordByte: Bool {
        (self | 0x20 >= 0x61 && self | 0x20 <= 0x7a) || (self >= 0x30 && self <= 0x39) || self == 0x5f
    }
}
