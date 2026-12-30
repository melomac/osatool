import AST
import Bytecode
import ControlFlow
import Extensions

/** The version of the JSON form of a listing. */
public let disassemblySchemaVersion = 1

/** The listing of a compiled script: every function with its instructions. */
public struct Disassembly: Sendable {
    public var schemaVersion: Int
    /** The format version read from the file, for example `1.10`. */
    public var version: String
    public var functions: [DisassemblyFunction]
    public var diagnostics: [Diagnostic]

    public init(schemaVersion: Int = disassemblySchemaVersion, version: String = "", functions: [DisassemblyFunction] = [], diagnostics: [Diagnostic] = []) {
        self.schemaVersion = schemaVersion
        self.version = version
        self.functions = functions
        self.diagnostics = diagnostics
    }
}

public struct DisassemblyFunction: Sendable {
    /** The slot of the function in its table. */
    public var offset: Int
    public var name: String
    public var arguments: String
    /** For a handler of a nested script object: the name of that object. */
    public var owner: String
    /** For a handler of a nested script object: where it was found. */
    public var path: String
    /** The code read from its first byte to its last, one instruction after the other. */
    public var instructions: [DisassemblyInstruction]
    /**
     The places where the code is not what a compiler writes. Empty
     for compiled code. There are two kinds (`DisassemblyFinding.Kind`).

     `order`: a jump that ends no block, a branch into another
     instruction, an end that closes nothing. The system runs such code
     all the same, in an order that `instructions` does not show. So
     each instruction tells whether a run can reach it (`unreachable`),
     and `hiddenInstructions` holds what a run reaches inside them.

     `values`: the code runs in the order of the listing, but it does
     not use the stack as a compiler does. An instruction takes a value
     that another statement left, or a count that is not written in the
     code, or a block ends with more or less than its one value. It is
     looked for only in a function that has no finding of the first
     kind.
     */
    public var findings: [DisassemblyFinding]
    /**
     The instructions a run reaches that `instructions` does not have,
     because they start inside one of its instructions:

     ```
     00000  590004       Jump → 0x5
     00003  61000f       PushLiteralExtended     in `instructions`, never reached
     00005      0f       Return                  in `hiddenInstructions`
     ```
     */
    public var hiddenInstructions: [DisassemblyInstruction]
    /**
     The offset of the first byte of the code in the data that was
     given to `disassemble`. With the offset of an instruction, it is
     the place of the instruction in the file. `nil` for a function
     that `disassemble` did not make, and for one whose code is not
     bytes of the file as they are. Two functions that share their
     code have one offset.
     */
    public var codeOffset: Int?

    public init(
        offset: Int, name: String, arguments: String, owner: String = "", path: String = "",
        instructions: [DisassemblyInstruction] = [], findings: [DisassemblyFinding] = [],
        hiddenInstructions: [DisassemblyInstruction] = [],
    ) {
        self.offset = offset
        self.name = name
        self.arguments = arguments
        self.owner = owner
        self.path = path
        self.instructions = instructions
        self.findings = findings
        self.hiddenInstructions = hiddenInstructions
    }
}

/** One place where the code of a function is not what a compiler writes. */
public struct DisassemblyFinding: Sendable, Equatable {
    /** What the finding is about. The raw value is the text of `kind` in the JSON. */
    public enum Kind: String, Sendable {
        /** The order the instructions run in. */
        case order
        /** The values the instructions take from the stack. */
        case values
    }

    /** Position of the instruction inside the function's code. */
    public var offset: Int
    public var message: String
    public var kind: Kind

    public init(offset: Int, message: String, kind: Kind = .order) {
        self.offset = offset
        self.message = message
        self.kind = kind
    }
}

/** The kind and value of one instruction operand. */
public struct DisassemblyOperand: Sendable, Equatable {
    /**
     What the value of an operand is. The raw value is the text of
     `kind` in the JSON, and the label of the operand in the text
     listing: `literal-index=4`.
     */
    public enum Kind: String, Sendable, CaseIterable {
        /** A number that the instruction holds as it is: the word of `Tell`. */
        case signedWord = "signed-word"
        /** The index of a literal of the function. */
        case literalIndex = "literal-index"
        /** The index of a variable: of the function, or of a scope around it when a `parentDepth` is in front. */
        case variableIndex = "variable-index"
        /** How many scopes up a variable is: 1 is the nearest. The operand after it is the index of the variable there. */
        case parentDepth = "parent-depth"
        /** Where a jump leads, as an offset in the code of the function. The text listing writes it in hexadecimal. */
        case branchTarget = "branch-target"
    }

    public var kind: Kind
    public var value: Int

    public init(kind: Kind, value: Int) {
        self.kind = kind
        self.value = value
    }
}

extension DisassemblyOperand.Kind {
    /** The kind that the decoder gives to an operand. */
    init(_ kind: OperandKind) {
        self = switch kind {
        case .signedWord: .signedWord
        case .literalIndex: .literalIndex
        case .variableIndex: .variableIndex
        case .parentDepth: .parentDepth
        case .branchTarget: .branchTarget
        }
    }
}

public struct DisassemblyInstruction: Sendable {
    /** Position of the opcode byte inside the function's code. */
    public var offset: Int
    public var opcode: UInt8
    public var mnemonic: String
    /** The instruction bytes as hexadecimal text. */
    public var rawHex: String
    /** How many bytes the instruction is: its opcode and what follows it. The next instruction is at `offset + byteCount`. */
    public var byteCount: Int {
        self.rawHex.utf8.count / 2
    }

    public var operands: [DisassemblyOperand]
    /**
     What the tool knows about the instruction, as short texts: the
     meaning of the opcode byte when the mnemonic does not tell it, then
     a description of each literal and the name of each variable the
     instruction refers to.
     */
    public var annotations: [String]
    /**
     The same annotations with the kind of each part, when `disassemble`
     made the instruction: see `ListingComments`. One that is not the
     text of its annotation is not used.
     */
    var annotationTexts: [SourceText] = []
    /**
     True when no run of the function reaches the instruction. It is
     worked out only for a function that has findings: in compiled
     code, what follows a `return` is never reached either, and that
     is in the source.
     */
    public var unreachable: Bool

    public init(
        offset: Int, opcode: UInt8, mnemonic: String, rawHex: String, operands: [DisassemblyOperand] = [],
        annotations: [String] = [], unreachable: Bool = false,
    ) {
        self.offset = offset
        self.opcode = opcode
        self.mnemonic = mnemonic
        self.rawHex = rawHex
        self.operands = operands
        self.annotations = annotations
        self.unreachable = unreachable
    }
}

public extension Disassembly {
    /**
     Returns the listing as text. One line per instruction:

     ```
     FAS 1.10

     function[2] "run" arguments=nil
       00000  e0           PushLiteral             literal-index=0     ; "hello"
       00001  59000a       Jump                    branch-target=0xd
     ```

     Columns: offset, raw bytes, mnemonic, operands, then annotations
     after `;`. The annotations start on one column: see
     `DisassemblyInstruction.annotationColumn`.

     A function whose code is not what a compiler writes starts with
     its findings. Its instructions that no run reaches are marked, and
     those a run reaches inside other instructions come last:

     ```
     function[2] "run" arguments=nil
       ; not the code of a compiler: a run may not follow the order of the listing
       ; 00000: Jump leads to 0x5, inside another instruction
       00000  590004       Jump                    branch-target=0x5
       00003  61000f       PushLiteralExtended     literal-index=15    ; never reached
       ; reached inside the instructions above:
       00005  0f           Return
     ```
     */
    func text() -> String {
        self.listing().text
    }

    /**
     Returns the listing as JSON, indented with two spaces and ending with
     a line feed.

     Keys come in a fixed order, and a field that is empty and optional
     (`owner`, `path`, `operands`, `annotations`, `diagnostics`, a zero
     `offset` or `function` of a diagnostic) is left out. So are
     `findings`, `hidden_instructions` and a false `unreachable`: the
     listing of compiled code has none of them.
     */
    func json() -> String {
        // The listing escapes `<`, `>` and `&`, as schema version 1 does.
        JSONValue.object([("schema_version", .number(self.schemaVersion))] + self.jsonFields).text(escapesHTML: true)
    }
}

package extension Disassembly {
    /**
     Returns the listings of several scripts as one JSON document: what
     `osatool disassemble --all --json` writes.

     ```json
     {
       "schema_version": 1,
       "scripts": [
         {
           "name": "Contents/Resources/Scripts/main.scpt",
           "fas_version": "1.10",
           "functions": []
         }
       ]
     }
     ```

     A script has its name, then the fields that `json()` writes for
     one listing, in the same order. The version of the schema is
     written one time, for the document.

     - `scripts`: each listing with the name of its script: see
       `ScriptContainer`.
     */
    static func json(of scripts: [(name: String, listing: Disassembly)]) -> String {
        JSONValue.object([
            ("schema_version", .number(disassemblySchemaVersion)),
            ("scripts", .array(scripts.map { .object([("name", .string($0.name))] + $0.listing.jsonFields) })),
        ]).text(escapesHTML: true)
    }
}

extension Disassembly {
    /** The fields of the listing in JSON, after the version of the schema: see `json()`. */
    var jsonFields: [(String, JSONValue)] {
        var root: [(String, JSONValue)] = [
            ("fas_version", .string(version)),
            ("functions", .array(functions.map { function in
                var fields: [(String, JSONValue)] = [
                    ("offset", .number(function.offset)),
                    ("name", .string(function.name)),
                    ("arguments", .string(function.arguments)),
                ]
                if !function.owner.isEmpty {
                    fields.append(("owner", .string(function.owner)))
                }
                if !function.path.isEmpty {
                    fields.append(("path", .string(function.path)))
                }
                if !function.findings.isEmpty {
                    fields.append(("findings", .array(function.findings.map {
                        .object([("offset", .number($0.offset)), ("kind", .string($0.kind.rawValue)), ("message", .string($0.message))])
                    })))
                }
                fields.append(("instructions", .array(function.instructions.map(\.json))))
                if !function.hiddenInstructions.isEmpty {
                    fields.append(("hidden_instructions", .array(function.hiddenInstructions.map(\.json))))
                }
                return .object(fields)
            })),
        ]
        if !self.diagnostics.isEmpty {
            // Schema version 1 has a severity, which is always 1 (a
            // warning). It writes -1 for a position that is not known,
            // and leaves out a position that is 0.
            root.append(("diagnostics", .array(self.diagnostics.map { item in
                var fields: [(String, JSONValue)] = [
                    ("severity", .number(1)),
                    ("stage", .string(item.stage.rawValue)),
                ]
                let offset = item.offset ?? -1
                if offset != 0 {
                    fields.append(("offset", .number(offset)))
                }
                let function = item.function ?? -1
                if function != 0 {
                    fields.append(("function", .number(function)))
                }
                if let opcode = item.opcode {
                    fields.append(("opcode", .number(Int(opcode))))
                }
                fields.append(("message", .string(item.message)))
                return .object(fields)
            })))
        }
        return root
    }
}

extension Disassembly {
    /**
     The text listing, with the kind of each part of it. The code that
     writes a line knows what each part is: no text is read again to
     find it.

     The kinds are those of a source text, so that one table of colours
     draws the source and the listing:

     ```
     comment     the offset and the bytes of an instruction
     keyword     the mnemonic
     number      the value of an operand
     function    the name of a function
     note        what the tool tells of the code: a finding, `never reached`
     mark        «U+001B», written in place of a character
     hidden      a character that draws nothing, in a text of the file
     plain       all the rest
     ```

     An annotation has the kinds that `ListingComments` gave to its
     parts: a text of the script is a string, the name of a handler
     that is called is a function, the word of an event is a command.
     */
    func listing() -> SourceText {
        var writer = ListingWriter()
        self.write(to: &writer)
        // No character of the file, or of a terminology that was learned, reaches a terminal as it is.
        return writer.out.marked()
    }

    /** Writes the text listing, before its characters are marked. */
    private func write(to writer: inout ListingWriter) {
        writer.begin(nil)
        writer.out.append("FAS \(self.version)\n", .plain)
        /** A line that the tool wrote about the code: a comment of the listing. */
        func note(_ text: String) {
            writer.begin(nil)
            writer.out.append("  ", .plain)
            writer.out.append(text, .note)
            writer.out.append("\n", .plain)
        }
        for (index, function) in self.functions.enumerated() {
            writer.begin(nil)
            writer.out.append("\n", .plain)
            writer.begin(ListingPart(kind: .other, function: index))
            writer.out.append("function[\(function.offset)] ", .plain)
            writer.begin(ListingPart(kind: .name, function: index))
            writer.out.append(function.name, .function)
            writer.begin(ListingPart(kind: .other, function: index))
            writer.out.append(" arguments=\(function.arguments)", .plain)
            if !function.owner.isEmpty {
                writer.out.append(" owner=\(function.owner)", .plain)
            }
            if !function.path.isEmpty {
                writer.out.append(" path=\(function.path)", .plain)
            }
            writer.out.append("\n", .plain)
            if let first = function.findings.first {
                let what = switch first.kind {
                case .order: "a run may not follow the order of the listing"
                case .values: "an instruction may not take the values that seem to be its own"
                }
                note("; not the code of a compiler: \(what)")
                for finding in function.findings {
                    note("; \(finding.offset.hex(width: 5)): \(finding.message)")
                }
            }
            for (number, instruction) in function.instructions.enumerated() {
                instruction.write(to: &writer, function: index, instruction: number)
            }
            if !function.hiddenInstructions.isEmpty {
                note("; reached inside the instructions above:")
                for (number, instruction) in function.hiddenInstructions.enumerated() {
                    instruction.write(to: &writer, function: index, instruction: number, isHidden: true)
                }
            }
        }
    }
}

public extension Disassembly {
    /**
     Reads the text listing part by part, from its start to its end,
     and gives the text of each part with its kind. The range of a
     token counts bytes of UTF-8 in `text()`.

     It is for a program that draws the listing: the command line
     prints it in colours. It is public for Script Decompiler app,
     which draws it beside the source.
     */
    func readTokens(_ body: (SourceToken, Substring) -> Void) {
        self.listing().readTokens(body)
    }

    /**
     Reads the text listing as `readTokens` does, and tells what each
     token is of: a function, one of its instructions, a part of the
     line of that instruction (`ListingPart`). `nil` for text that is
     of no function.

     A token is of one part. So a piece of the listing that
     `readTokens` gives as one token comes here as several, when it is
     of several parts: the line feed of a line and the spaces that
     start the next one are such a piece. The tokens are all of
     `text()`, in its order, and their ranges count its bytes.

     It is public for Script Decompiler app, which ties each
     instruction of the listing to the source and to the bytes of the
     file.
     */
    func readParts(_ body: (SourceToken, Substring, ListingPart?) -> Void) {
        var writer = ListingWriter(keepsParts: true)
        self.write(to: &writer)
        var starts = writer.starts.map(\.at)
        let parts = writer.starts.map(\.part)
        let listing = writer.out.marked(moving: &starts)
        // The part that is read: the last one that starts at the place that is read, or in front of it.
        var part = 0
        listing.readTokens { token, text in
            let utf8 = text.utf8
            var index = utf8.startIndex
            var start = token.range.lowerBound
            let end = token.range.upperBound
            while start < end {
                while part + 1 < starts.count, starts[part + 1] <= start {
                    part += 1
                }
                let next = part + 1 < starts.count ? Swift.min(starts[part + 1], end) : end
                let cut = utf8.index(index, offsetBy: next - start)
                body(SourceToken(kind: token.kind, range: start ..< next), text[index ..< cut], parts.isEmpty ? nil : parts[part])
                index = cut
                start = next
            }
        }
    }
}

/**
 What a token of the text listing is of: a function, one of its
 instructions, a part of the line of that instruction.

 ```
 function[2] "run" arguments=nil                       function 0
             └ name

   00000  e0     PushLiteral   literal-index=0   ; "hello"      function 0, instruction 0
   │      │      │                           │     └ annotation
   │      │      └ mnemonic                  └ operand 0
   │      └ bytes
   └ offset
 ```

 A program that shows the listing beside the source and the bytes of
 the file goes from a token to its instruction with these, and from
 the instruction to the file (`DisassemblyFunction.codeOffset`,
 `DisassemblyInstruction.offset`). It counts no line and no token.

 A line is of one function, or of one instruction, from its first
 character to its line feed. What the tool writes about a function is
 of no part: the lines of its findings, and
 `; reached inside the instructions above:`. Neither are the first
 line of the listing and its empty lines.
 */
public struct ListingPart: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /** The name of the function, on its line. */
        case name
        /** The offset of the instruction, at the start of its line. */
        case offset
        /** The bytes of the instruction. */
        case bytes
        case mnemonic
        /** The value of an operand: its index in `DisassemblyInstruction.operands`. */
        case operand(Int)
        /** What follows the `;` of the line: the annotations, and `never reached`. */
        case annotation
        /** The rest of the line: its spaces, the label of an operand, the `;`, the line feed. */
        case other
    }

    public var kind: Kind
    /** The function of the line: its index in `Disassembly.functions`. */
    public var function: Int
    /** The instruction of the line: its index in `instructions`, or in `hiddenInstructions` when `isHidden` is true. `nil` on the line of the function. */
    public var instruction: Int?
    /** True for an instruction of `DisassemblyFunction.hiddenInstructions`. */
    public var isHidden: Bool

    public init(kind: Kind, function: Int, instruction: Int? = nil, isHidden: Bool = false) {
        self.kind = kind
        self.function = function
        self.instruction = instruction
        self.isHidden = isHidden
    }
}

/**
 The text listing while it is written, and where each of its parts
 starts, for a reader that asks what its tokens are of (`readParts`).
 */
struct ListingWriter {
    var out = SourceText()
    /** False when no reader asks for the parts: none is kept. */
    var keepsParts = false
    /** Where each part starts in `out`, in bytes of UTF-8 and in the order of the text. The text from there to the next start is of `part`: of no function when it is `nil`. */
    private(set) var starts: [(at: Int, part: ListingPart?)] = []

    /** What is written from here on is of `part`. */
    mutating func begin(_ part: ListingPart?) {
        guard self.keepsParts else {
            return
        }
        let size = self.out.size
        // Nothing was written of the part that started here.
        if let last = self.starts.last, last.at == size {
            self.starts.removeLast()
        }
        if let last = self.starts.last, last.part == part {
            return
        }
        self.starts.append((size, part))
    }
}

extension DisassemblyInstruction {
    /**
     Where the `;` of the annotations is, counted in characters from
     the start of the operands. The annotations of a listing start on
     one column, like the other parts of a line:

     ```
     PushLiteral             literal-index=0     ; "hello"
     PushVariable            variable-index=12   ; "plistContent"
     MakeObjectAlias                             ; index
     ```
     */
    static let annotationColumn = 20

    /**
     Operands that are too long for that column move the `;` to the
     next column that this number divides, with two spaces or more in
     front of it. So long lines that follow each other are aligned too:

     ```
     PushParentVariable      parent-depth=1, variable-index=0    ; "current_prefix"
     PushParentVariable      parent-depth=1, variable-index=12   ; "saved"
     ```
     */
    static let annotationStep = 4

    /**
     Writes the line of the instruction in the text listing.

     - `function`, `instruction`, `isHidden`: where the instruction is
       in the listing, for the parts of the line: see `ListingPart`.
     */
    func write(to writer: inout ListingWriter, function: Int, instruction: Int, isHidden: Bool = false) {
        /** What is written from here on is this part of the line. */
        func begin(_ kind: ListingPart.Kind) {
            if writer.keepsParts {
                writer.begin(ListingPart(kind: kind, function: function, instruction: instruction, isHidden: isHidden))
            }
        }
        /** Adds a text of one kind as a part of the line, then spaces until the two are `width` characters long. */
        func append(_ text: String, _ kind: PieceKind, as part: ListingPart.Kind, paddedTo width: Int = 0) {
            begin(part)
            writer.out.append(text, kind)
            begin(.other)
            let count = text.unicodeScalars.count
            if count < width {
                writer.out.append(String(repeating: " ", count: width - count), .plain)
            }
        }
        begin(.other)
        writer.out.append("  ", .plain)
        append(self.offset.hex(width: 5), .comment, as: .offset)
        writer.out.append("  ", .plain)
        append(self.rawHex, .comment, as: .bytes, paddedTo: 12)
        writer.out.append(" ", .plain)
        append(self.mnemonic, .keyword, as: .mnemonic, paddedTo: 24)
        // The size of the operands, in characters.
        var width = 0
        for (index, operand) in self.operands.enumerated() {
            let label = "\(index > 0 ? ", " : "")\(operand.kind.rawValue)="
            let value = operand.text
            writer.out.append(label, .plain)
            append(value, .number, as: .operand(index))
            width += label.unicodeScalars.count + value.unicodeScalars.count
        }
        if !self.annotations.isEmpty || self.unreachable {
            let step = Self.annotationStep
            let column = Swift.max(Self.annotationColumn, (width + 2 + step - 1) / step * step)
            writer.out.append(String(repeating: " ", count: column - width) + "; ", .plain)
            begin(.annotation)
            for (index, annotation) in self.annotations.enumerated() {
                if index > 0 {
                    writer.out.append(", ", .plain)
                }
                // An annotation that `disassemble` did not make, or that was changed, has no kinds.
                if self.annotationTexts.indices.contains(index), self.annotationTexts[index] == annotation {
                    writer.out.append(self.annotationTexts[index])
                } else {
                    writer.out.append(annotation, .plain)
                }
            }
            if self.unreachable {
                writer.out.append(self.annotations.isEmpty ? "" : ", ", .plain)
                writer.out.append("never reached", .note)
            }
            begin(.other)
        }
        writer.out.append("\n", .plain)
    }

    /** The instruction in the JSON listing. */
    var json: JSONValue {
        var fields: [(String, JSONValue)] = [
            ("offset", .number(self.offset)),
            ("opcode", .number(Int(self.opcode))),
            ("mnemonic", .string(self.mnemonic)),
            ("raw_hex", .string(self.rawHex)),
        ]
        if !self.operands.isEmpty {
            fields.append(("operands", .array(self.operands.map {
                .object([("kind", .string($0.kind.rawValue)), ("value", .number($0.value))])
            })))
        }
        if !self.annotations.isEmpty {
            fields.append(("annotations", .array(self.annotations.map { .string($0) })))
        }
        if self.unreachable {
            fields.append(("unreachable", .boolean(true)))
        }
        return .object(fields)
    }
}

extension DisassemblyOperand {
    /** The value as the listing prints it: a branch target in hexadecimal, any other value in decimal. */
    var text: String {
        if self.kind == .branchTarget {
            // A branch of damaged code can lead before the code: `-0x1b86`.
            return self.value.address
        }
        return String(self.value)
    }
}
