import AST

/**
 A part of the source text, and the code that it was made from. A
 program that shows the source beside the listing, or beside the bytes
 of the file, goes from one to the other with these.

 ```
 on f(x)                   handler      source 0 ..< 62     code 0x00 ..< 0x17
     set y to x + 1        statement    source 12 ..< 26    code 0x00 ..< 0x06
     if y > 2 then         statement    source 31 ..< 67    code 0x06 ..< 0x15
         log y             statement    source 53 ..< 58    code 0x0a ..< 0x12
     end if
 end f
 ```

 Three numbers tie the three views:

 ```
 the source     `source`               bytes of `sourceData`
 the listing    `function`, `code`     `DisassemblyFunction.codeOffset`, `DisassemblyInstruction.offset`
 the file       `bytes`                bytes of the script: see `DecompileResult.scriptRange`
 ```

 A block holds its statements, in the source and in the code: its own
 instructions are the ones that no statement inside it has, like the
 test of an `if` and its jumps. A handler holds all of the code of its
 function. A script object that a handler makes is in the text of a
 statement of that handler, and each of its handlers is another
 function.

 A part of the source that is no code has no place: a comment, an
 empty line, a property, a `global` line.
 */
public struct CodePlace: Sendable, Hashable {
    public enum Kind: String, Sendable {
        /** A handler, from its first line to its last, or the statements of a script that are its run handler. */
        case handler
        case statement
    }

    public var kind: Kind
    /** Where the part is in the source text, in bytes of UTF-8: `sourceData[source]`. */
    public var source: Range<Int>
    /** The offset of the first byte of the code of the function in the script: what tells one function from another, but for two functions that share their code. */
    public var function: Int
    /** The instructions, as offsets in the code of the function: from the first one to after the last one. */
    public var code: Range<Int>

    /** The instructions, as bytes of the script. */
    public var bytes: Range<Int> {
        self.function + self.code.lowerBound ..< self.function + self.code.upperBound
    }

    public init(kind: Kind, source: Range<Int>, function: Int, code: Range<Int>) {
        self.kind = kind
        self.source = source
        self.function = function
        self.code = code
    }
}

public extension DecompileResult {
    /**
     The parts of the source text that were made from code, in the
     order of the text. A part comes before the parts that are inside
     it, and two parts are one inside the other or one after the other.

     Empty for a JavaScript for Automation script, which holds no
     code, and for a result that `decompile` did not make, or whose
     `source` was changed.
     */
    var codePlaces: [CodePlace] {
        let size = self.source.utf8.count
        // The printer notes a part after the parts inside it: for the same text, the last one noted is around the others.
        let sorted = self.places.enumerated().filter { $1.end <= size }.sorted { left, right in
            if left.element.start != right.element.start {
                return left.element.start < right.element.start
            }
            if left.element.end != right.element.end {
                return left.element.end > right.element.end
            }
            return left.offset > right.offset
        }
        return sorted.map {
            CodePlace(kind: $1.isHandler ? .handler : .statement, source: $1.start ..< $1.end, function: $1.function, code: $1.code)
        }
    }
}
