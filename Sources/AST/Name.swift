import Extensions

/**
 How many bytes the name of a variable, of a handler or of a label has
 at most. The system keeps such a name as a string with one byte for
 its length (`UASInternUserIdentifier`). The compiler refuses a longer
 word with the error -2742, "Way too long, dude."
 (`TASFlexTokenizer::CurrentTokenString`). The system refuses a file
 that has a longer one (`FasLoadUserIdentifier`, error -1702), and so
 does the parser. See `Name`.

 The name of a file is another thing. It is a text, with up to 255
 characters of UTF-16, and this limit is not for it.
 */
package let maximumNameBytes = 255

/**
 The name of a variable, of a handler, of a property or of a label, as
 the source has it.

 A name has `maximumNameBytes` at most, and no code can make a longer
 one: every node holds its name as a `Name`, and the printer writes a
 name from a `Name` only (`SourceFormatter.name`).

 A file changed by hand can have a text where a name is expected, and
 a text can be long: the system defines a handler under what its name
 slot holds, whatever that is (`BCDefineProcedure`). Each instruction
 that uses the name would print all of it: a name of 4 KB in a file of
 14 KB printed 124 MB. So a longer text becomes a short form, which
 says its size and shows its start:

 ```
 «long name d712b75b, 4369 bytes: "exercisecontrols…"»
 ```

 The number is a sum of all the bytes (FNV-1a), with the letters A to
 Z counted as a to z. So two long names with the same start are still
 two names, and one name in two letter cases is still one. The short
 form is a name too: it has `maximumNameBytes` at most.
 */
package struct Name: Hashable, Sendable, CustomStringConvertible, ExpressibleByStringInterpolation {
    /** The name, or the short form of a text that is longer than a name can be. */
    package let text: String

    /**
     The name that stored bytes hold: all of them count. A byte that
     is not UTF-8 is shown as the replacement character.
     */
    package init(bytes: [UInt8]) {
        self.text = bytes.count > maximumNameBytes ? Self.short(bytes) : String(decoding: bytes, as: UTF8.self)
    }

    /**
     The name that a text is.

     The text can be the name of stored bytes, read before
     (`init(bytes:)`). There a replacement character is three bytes
     for one byte of the file that is not UTF-8. So it counts as one
     byte here, and the name of 255 stored bytes stays whole.
     */
    package init(_ text: String) {
        var count = text.utf8.count
        if count > maximumNameBytes {
            count -= 2 * text.unicodeScalars.count { $0 == "\u{fffd}" }
        }
        self.text = count > maximumNameBytes ? Self.short(Array(text.utf8)) : text
    }

    package init(stringLiteral value: String) {
        self.init(value)
    }

    package var description: String {
        self.text
    }

    package var isEmpty: Bool {
        self.text.isEmpty
    }

    /** The short form of a text that is longer than a name can be: see `Name`. */
    private static func short(_ bytes: [UInt8]) -> String {
        var sum: UInt32 = 2_166_136_261
        for byte in bytes {
            let letter = byte >= 0x41 && byte <= 0x5a ? byte | 0x20 : byte
            sum = (sum ^ UInt32(letter)) &* 16_777_619
        }
        let head = "«long name \(Int(sum).hex(width: 8)), \(bytes.count) bytes: \""
        let tail = "…\"»"
        // The first 64 characters, and fewer when the short form would be longer than a name.
        // A character is 4 bytes at most.
        var start = String.UnicodeScalarView()
        var room = maximumNameBytes - head.utf8.count - tail.utf8.count
        for scalar in String(decoding: bytes.prefix(256), as: UTF8.self).unicodeScalars.prefix(64) {
            room -= UTF8.width(scalar)
            if room < 0 {
                break
            }
            start.append(scalar)
        }
        return head + String(start) + tail
    }
}
