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
 function.

 A script object that a handler makes is in the text of a statement of
 that handler. The system makes the object with a function of its own,
 the initializer, which gives each property its value and defines each
 handler. So the same text has more than one place:

 ```
 on make_counter(start)             handler      make_counter
     script counter                 handler      the initializer: all of its code
                                    statement    make_counter: DefineActor
         property n : start         statement    the initializer: PushParentVariable, PopVariable
         on bump()                  statement    the initializer: DefineProcedure
                                    handler      bump
             set n to n + 1         statement    bump
         end bump
     end script
     return counter                 statement    make_counter
 end make_counter
 ```

 Two places of the same text are one around the other: the first one
 in the list is around. The initializer is around the statement that
 makes the object, and the instruction that defines a handler is
 around that handler. So a line of the source is of the place that
 was its own before these were told, and an instruction of the
 initializer that is of no property leads to all of the object.

 A part of the source that is no code has no place: a comment, an
 empty line, a `global` line. A property and a `use` line are no code
 either: the file stores them as data, and `DeclarationPlace` tells
 where.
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
        let sorted = self.places.enumerated().filter { $1.end <= size && !$1.isDeclaration }.sorted { left, right in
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

/**
 A line of the source text that is no code, and where the file stores
 what the line declares: a property, a `use` line, a line of a script
 object.

 ```
 use framework "Foundation"     source 0 ..< 26     its item of the list of imports
 property greeting : "Hello"    source 28 ..< 55    its name, in the names of the table
                                                    its value, in the table
 ```

 The file is a tree of blocks, and a block names its objects by
 references, one for each slot. A place tells the slots of the line:

 ```
 0000061a  pointer block, 9 references     the table: `block` 0x61a
 00000625    [3]: #32                      the value of `greeting`: `index` 3
 ```

 The object of a slot is stored after the references of its block, or
 in another place of the file when a slot that is read before names it
 too: a script that keeps its source text has the text `"Hello"` there
 first. A program that has the tree of the file finds the object with
 the block and the slot (`templateTree`).

 ```
 a property                       the slot of its name, the slot of its value
 `property parent`                and the slot of the parent in the block of its script
 a `use` line                     the slot of its item in the list of imports
 `use AppleScript`                the slots of the list itself: it has no item
 `use tools : script "Tools"`     its item, and the two slots of the property `tools`
 ```

 A script object that the file stores whole is no code either. Its
 two lines have one place each, with the same block: the object, with
 all that is inside it.

 ```
 script helper                    `block`: the block of the object
                                  `slots`: its name, in the names of the table around it
     property total : 0           a place of its own
 end script                       the same block, the same slot
 ```

 A script object that a handler makes is code, and so are its
 properties: they have no place here (see `CodePlace`).
 */
public struct DeclarationPlace: Sendable, Hashable {
    /** A slot of a block of the file. */
    public struct Slot: Sendable, Hashable {
        /** The offset in the script of the first byte of the block: the byte of its kind. */
        public var block: Int
        /** The slot of the object in the block: 0 for its first reference. */
        public var index: Int

        public init(block: Int, index: Int) {
            self.block = block
            self.index = index
        }
    }

    /** Where the line is in the source text, in bytes of UTF-8: `sourceData[source]`. It has no margin, and no comment at its end. */
    public var source: Range<Int>
    /** The slots that store the line, in bytes of the script: see `DecompileResult.scriptRange`. */
    public var slots: [Slot]
    /** For a line of a script object: the offset in the script of the first byte of the block of the object, which is the byte of its kind. `nil` for another line. */
    public var block: Int?

    public init(source: Range<Int>, slots: [Slot], block: Int? = nil) {
        self.source = source
        self.slots = slots
        self.block = block
    }
}

public extension DecompileResult {
    /**
     The lines of the source text that the file stores as data, in the
     order of the text: the properties, the `use` lines, and the two
     lines of each script object that no handler makes.

     Empty for a JavaScript for Automation script, and for a result
     that `decompile` did not make, or whose `source` was changed.
     */
    var declarationPlaces: [DeclarationPlace] {
        let size = self.source.utf8.count
        return self.places.filter { $0.end <= size && $0.isDeclaration }.sorted { $0.start < $1.start }.map { place in
            DeclarationPlace(source: place.start ..< place.end, slots: place.slots.map { DeclarationPlace.Slot(block: $0.block, index: $0.index) }, block: place.block)
        }
    }
}
