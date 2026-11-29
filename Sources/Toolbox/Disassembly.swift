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
       00000  e0           PushLiteral              literal-index=0  ; "hello"
       00001  59000a       Jump                     branch-target=0xd
     ```

     Columns: offset, raw bytes, mnemonic, operands, then annotations
     after `;`.

     A function whose code is not what a compiler writes starts with
     its findings. Its instructions that no run reaches are marked, and
     those a run reaches inside other instructions come last:

     ```
     function[2] "run" arguments=nil
       ; not the code of a compiler: a run may not follow the order of the listing
       ; 00000: Jump leads to 0x5, inside another instruction
       00000  590004       Jump                     branch-target=0x5
       00003  61000f       PushLiteralExtended      literal-index=15  ; never reached
       ; reached inside the instructions above:
       00005  0f           Return
     ```
     */
    func text() -> String {
        var out = "FAS \(version)\n"
        for function in self.functions {
            out += "\nfunction[\(function.offset)] \(function.name) arguments=\(function.arguments)"
            if !function.owner.isEmpty {
                out += " owner=\(function.owner)"
            }
            if !function.path.isEmpty {
                out += " path=\(function.path)"
            }
            out += "\n"
            if let first = function.findings.first {
                let what = switch first.kind {
                case .order: "a run may not follow the order of the listing"
                case .values: "an instruction may not take the values that seem to be its own"
                }
                out += "  ; not the code of a compiler: \(what)\n"
                for finding in function.findings {
                    out += "  ; \(finding.offset.hex(width: 5)): \(finding.message)\n"
                }
            }
            function.instructions.forEach { out += $0.line }
            if !function.hiddenInstructions.isEmpty {
                out += "  ; reached inside the instructions above:\n"
                function.hiddenInstructions.forEach { out += $0.line }
            }
        }
        // No character of the file, or of a terminology that was learned, reaches a terminal as it is.
        return out.markedLines()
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
        var root: [(String, JSONValue)] = [
            ("schema_version", .number(schemaVersion)),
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
        // The listing escapes `<`, `>` and `&`, as schema version 1 does.
        return JSONValue.object(root).text(escapesHTML: true)
    }
}

extension DisassemblyInstruction {
    /** The line of the instruction in the text listing. */
    var line: String {
        var out = "  \(self.offset.hex(width: 5))  \(self.rawHex.padded(to: 12)) \(self.mnemonic.padded(to: 24))"
        for (index, operand) in self.operands.enumerated() {
            if index > 0 {
                out += ", "
            }
            out += "\(operand.kind)=\(operand.text)"
        }
        let notes = self.annotations + (self.unreachable ? ["never reached"] : [])
        if !notes.isEmpty {
            out += "  ; "
            out += notes.joined(separator: ", ")
        }
        return out + "\n"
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
