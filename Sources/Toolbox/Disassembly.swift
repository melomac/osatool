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
    /** `signed-word`, `literal-index`, `variable-index`, `parent-depth` or `branch-target`. */
    public var kind: String
    public var value: Int

    public init(kind: String, value: Int) {
        self.kind = kind
        self.value = value
    }
}

public struct DisassemblyInstruction: Sendable {
    /** Position of the opcode byte inside the function's code. */
    public var offset: Int
    public var opcode: UInt8
    public var mnemonic: String
    /** The instruction bytes as hexadecimal text. */
    public var rawHex: String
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
        var out = SourceText("FAS \(version)\n", .plain)
        /** A line that the tool wrote about the code: a comment of the listing. */
        func note(_ text: String) {
            out.append("  ", .plain)
            out.append(text, .note)
            out.append("\n", .plain)
        }
        for function in self.functions {
            out.append("\nfunction[\(function.offset)] ", .plain)
            out.append(function.name, .function)
            out.append(" arguments=\(function.arguments)", .plain)
            if !function.owner.isEmpty {
                out.append(" owner=\(function.owner)", .plain)
            }
            if !function.path.isEmpty {
                out.append(" path=\(function.path)", .plain)
            }
            out.append("\n", .plain)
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
            function.instructions.forEach { $0.write(to: &out) }
            if !function.hiddenInstructions.isEmpty {
                note("; reached inside the instructions above:")
                function.hiddenInstructions.forEach { $0.write(to: &out) }
            }
        }
        // No character of the file, or of a terminology that was learned, reaches a terminal as it is.
        return out.marked()
    }

    /**
     Reads the text listing part by part, from its start to its end,
     and gives the text of each part with its kind. The range of a
     token counts bytes of UTF-8 in `text()`.

     It is for a program that draws the listing: the command line
     prints it in colours, and the app draws it beside the source. It
     is public on the branch `app` only.
     */
    public func readTokens(_ body: (SourceToken, Substring) -> Void) {
        let listing = self.listing()
        let utf8 = listing.text.utf8
        var index = utf8.startIndex
        var start = 0
        for piece in listing.pieces {
            let length = Int(piece.length)
            let end = utf8.index(index, offsetBy: length)
            body(SourceToken(kind: piece.kind.tokenKind, range: start ..< start + length), listing.text[index ..< end])
            index = end
            start += length
        }
    }
}

private extension SourceText {
    /** Adds a text of one kind, then spaces until the two are `width` characters long. */
    mutating func append(_ text: String, _ kind: PieceKind, paddedTo width: Int) {
        self.append(text, kind)
        let count = text.unicodeScalars.count
        if count < width {
            self.append(String(repeating: " ", count: width - count), .plain)
        }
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

    /** Writes the line of the instruction in the text listing. */
    func write(to out: inout SourceText) {
        out.append("  ", .plain)
        out.append(self.offset.hex(width: 5), .comment)
        out.append("  ", .plain)
        out.append(self.rawHex, .comment, paddedTo: 12)
        out.append(" ", .plain)
        out.append(self.mnemonic, .keyword, paddedTo: 24)
        // The size of the operands, in characters.
        var width = 0
        for (index, operand) in self.operands.enumerated() {
            let label = "\(index > 0 ? ", " : "")\(operand.kind)="
            let value = operand.text
            out.append(label, .plain)
            out.append(value, .number)
            width += label.unicodeScalars.count + value.unicodeScalars.count
        }
        if !self.annotations.isEmpty || self.unreachable {
            let step = Self.annotationStep
            let column = Swift.max(Self.annotationColumn, (width + 2 + step - 1) / step * step)
            out.append(String(repeating: " ", count: column - width) + "; ", .plain)
            for (index, annotation) in self.annotations.enumerated() {
                if index > 0 {
                    out.append(", ", .plain)
                }
                // An annotation that `disassemble` did not make, or that was changed, has no kinds.
                if self.annotationTexts.indices.contains(index), self.annotationTexts[index] == annotation {
                    out.append(self.annotationTexts[index])
                } else {
                    out.append(annotation, .plain)
                }
            }
            if self.unreachable {
                out.append(self.annotations.isEmpty ? "" : ", ", .plain)
                out.append("never reached", .note)
            }
        }
        out.append("\n", .plain)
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
                .object([("kind", .string($0.kind)), ("value", .number($0.value))])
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
        if self.kind == OperandKind.branchTarget.rawValue {
            // A branch of damaged code can lead before the code: `-0x1b86`.
            return self.value.address
        }
        return String(self.value)
    }
}
