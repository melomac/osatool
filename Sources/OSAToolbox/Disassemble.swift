import Bytecode
import ControlFlow
import Decompilation
import Extensions
import FAS
import Foundation
import Model
import Terminology

/** How `disassemble` works. */
public struct DisassembleOptions: Sendable {
    /** When true, a problem the tool could recover from is an error. */
    public var strict: Bool
    /** Upper bounds for what the file can ask for. */
    public var limits: Limits
    /**
     The dictionaries used to name codes in the comments of the listing.
     `nil` means `ScriptingTerminology.builtIn()`, and no names when the
     program was linked without its terminology.
     */
    public var terminology: ScriptingTerminology?

    public init(strict: Bool = false, limits: Limits = Limits(), terminology: ScriptingTerminology? = nil) {
        self.strict = strict
        self.limits = limits
        self.terminology = terminology
    }
}

/**
 Disassembles a compiled script.

 Root functions come first, then the handlers of each nested script
 object. An instruction gets an annotation for each thing the tool knows
 about it: a short description of a literal, the name of a variable, the
 word of a code (see `ListingComments`).

 A function can hold other functions as literals: the one that makes a
 script object defined in a handler (`DefineActor`), and the handlers
 of that object (`DefineProcedure`). Each one is listed after the
 function that holds it, so that no code of the file is left out. Its
 `path` ends with `.literal[n]`. Functions held one inside the other
 are listed down to a depth (`maximumHeldFunctionDepth`): past it, a
 diagnostic says that some are not listed.

 A function whose code is not what a compiler writes gets a diagnostic
 for each such place: see `DisassemblyFunction.findings`. When its
 jumps are not those of a compiler, its listing tells what a run
 reaches.

 - Throws: when the data is not a compiled script, or is a JavaScript
   for Automation (JXA) script, which has no bytecode. In strict mode,
   also on a cut-off instruction.
 */
public func disassemble(_ input: [UInt8], options: DisassembleOptions = DisassembleOptions()) throws -> Disassembly {
    try withLargeStack { try disassembleOnThisThread(input, options: options) }
}

/** Disassembles a compiled script held as `Data`: see `disassemble(_:options:)` for bytes. */
public func disassemble(_ input: Data, options: DisassembleOptions = DisassembleOptions()) throws -> Disassembly {
    try disassemble([UInt8](input), options: options)
}

/** Does the work of `disassemble`, on the stack of the calling thread. */
func disassembleOnThisThread(_ input: [UInt8], options: DisassembleOptions) throws -> Disassembly {
    if isJavaScript(input) {
        throw ScriptError("a JavaScript for Automation (JXA) script holds source text, not bytecode: use 'decompile' to print it")
    }
    let document = try FAS.parse(input, options: ParseOptions(strict: options.strict, limits: options.limits.parseLimits))
    // The graph can have loops, which Swift does not free. The listing holds no value of the graph.
    defer { document.takeApart() }
    let script = try normalize(document)
    var diagnostics = document.diagnostics.map(Diagnostic.init)
    // The end of a file says what the file is for the system: see `appleScriptTrailerProblem`.
    if let problem = appleScriptTrailerProblem(input) {
        if options.strict {
            throw ScriptError(problem)
        }
        diagnostics.insert(Diagnostic(stage: .parse, message: problem), at: 0)
    }
    var out = Disassembly(version: String(decoding: document.version, as: UTF8.self), diagnostics: diagnostics)
    try list(script, into: &out, options: options)
    return out
}

/**
 How deep the functions that other functions hold as literals are
 listed. A script object defined in a handler takes two levels: the
 function that makes it, and each of its handlers. In a file changed by
 hand, a chain of such functions can be as long as the file allows,
 and the path of each one is longer than the one before.
 */
let maximumHeldFunctionDepth = 64

/** Lists the functions of a script into `out`: see `disassemble`. */
func list(_ script: CompiledScript, into out: inout Disassembly, options: DisassembleOptions) throws {
    let comments = ListingComments(registry: options.terminology?.registry ?? (try? Registry.default()))
    // The functions that are listed: one that two places hold is listed once.
    var listedFunctions: Set<ObjectIdentifier> = []
    // True once a diagnostic says that functions are held too deep to be listed.
    var reportedDepth = false
    // The `tell` blocks that the compiler adds follow the `use` lines, as for `decompile`.
    let tells = compilerTells(of: script)

    func appendFunction(_ function: Function, _ owner: String, _ path: String, _ scopes: [[Value]], depth: Int = 0) throws {
        guard listedFunctions.insert(ObjectIdentifier(function.raw)).inserted else {
            return
        }
        let decoded = try decode(function.offset, function.code, strict: options.strict)
        var listed = DisassemblyFunction(
            offset: function.offset, name: function.name.summary, arguments: function.arguments.summary,
            owner: owner, path: path,
        )
        listed.codeOffset = function.codeOffset
        out.diagnostics.append(contentsOf: decoded.diagnostics.map(Diagnostic.init))
        /** `index`: where the instruction is in the code as it is listed. `nil` for one that is inside another one. */
        func line(_ inst: Instruction, at index: Int? = nil, unreachable: Bool = false) -> DisassemblyInstruction {
            // The instruction that follows takes what this one pushes.
            let next = index.flatMap { $0 + 1 < decoded.instructions.count ? decoded.instructions[$0 + 1] : nil }
            let texts = comments.comments(for: inst, before: next, in: function, scopes: scopes)
            var made = DisassemblyInstruction(
                offset: inst.offset, opcode: inst.byte, mnemonic: inst.mnemonic, rawHex: inst.raw.hex,
                operands: inst.operands.map { DisassemblyOperand(kind: DisassemblyOperand.Kind($0.kind), value: $0.value) },
                annotations: texts.map(\.text),
                unreachable: unreachable,
            )
            made.annotationTexts = texts
            return made
        }
        let findings = shapeFindings(decoded.instructions, size: function.code.count)
        if findings.isEmpty {
            listed.instructions = decoded.instructions.enumerated().map { line($1, at: $0) }
            // The order of the listing is the order of a run. The stack is followed in that order.
            let stack = stackFindings(
                decoded.instructions,
                implicitTell: { tells.adds(tellAt: $0, of: decoded.instructions, in: function) },
                command: function.isCommand(literal:),
                word: function.isCode(literal:),
                number: function.wholeNumber(ofLiteral:),
            )
            for finding in stack.findings {
                listed.findings.append(DisassemblyFinding(offset: finding.offset, message: finding.message, kind: .values))
                out.diagnostics.append(Diagnostic(stage: .decode, function: function.offset, offset: finding.offset, message: finding.message))
            }
        } else {
            // The order of the listing is not the order of a run: tell what a run reaches.
            let graph = flowGraph(function.code, listed: decoded.instructions)
            listed.findings = findings.map { DisassemblyFinding(offset: $0.offset, message: $0.message) }
            listed.instructions = decoded.instructions.enumerated().map { line($1, at: $0, unreachable: !graph.reaches($1.offset)) }
            listed.hiddenInstructions = graph.hidden.map { line($0) }
            for finding in findings {
                out.diagnostics.append(Diagnostic(stage: .decode, function: function.offset, offset: finding.offset, message: finding.message))
            }
            // The stack is followed on the paths a run can take.
            let onPaths = stackPathFindings(
                function.code, command: function.isCommand(literal:), word: function.isCode(literal:), number: function.wholeNumber(ofLiteral:),
            )
            for finding in onPaths {
                listed.findings.append(DisassemblyFinding(offset: finding.offset, message: finding.message, kind: .values))
                out.diagnostics.append(Diagnostic(stage: .decode, function: function.offset, offset: finding.offset, message: finding.message))
            }
        }
        out.functions.append(listed)
        // The functions that this one holds as literals.
        let holder = path.isEmpty ? "function[\(function.offset)]" : path
        for (index, literal) in function.literals.enumerated() where literal.isTypedFunctionVector {
            guard let vector = literal.vector, let inner = Function(offset: index, vector: vector) else {
                continue
            }
            guard depth < maximumHeldFunctionDepth else {
                // Told once: the functions that are left out can be as many as the file has.
                if !reportedDepth, !listedFunctions.contains(ObjectIdentifier(vector)) {
                    reportedDepth = true
                    let message = "functions are held as literals more than \(maximumHeldFunctionDepth) deep: the ones inside \(holder) are not listed"
                    out.diagnostics.append(Diagnostic(stage: .decode, function: function.offset, message: message))
                }
                continue
            }
            try appendFunction(inner, owner, "\(holder).literal[\(index)]", [function.variables] + scopes, depth: depth + 1)
        }
    }

    /** Lists the handlers of a script object, then those of the script objects inside it. */
    func appendScriptObject(_ object: ScriptTable, _ outer: [[Value]]) throws {
        let owner = object.name?.summary ?? object.path
        let scopes = [object.names] + outer
        for function in object.functions {
            try appendFunction(function, owner, "\(object.path)[\(function.offset)]", scopes)
        }
        for inner in object.scriptObjects {
            try appendScriptObject(inner, scopes)
        }
    }

    let rootScope = [script.table.names]
    for function in script.table.functions {
        try appendFunction(function, "", "", rootScope)
    }
    for object in script.table.scriptObjects {
        try appendScriptObject(object, rootScope)
    }
}
