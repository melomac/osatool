import Bytecode
@testable import ControlFlow
import Extensions
import Testing

/**
 One line of a small assembly text for the tests.

 ```
 .op(.push1)                  one byte
 .to(.jump, "end")            a byte and the distance to a label
 .words(.handleError, 0, 1)   a byte and plain operand words
 .label("end")                names the address of the next line
 .bytes(0x00, 0x0c)           bytes as they are
 ```
 */
enum Line {
    case op(Op)
    case to(Op, String)
    case words(Op, [Int])
    case label(String)
    case bytes([UInt8])
}

/** The opcode bytes the tests use, by name. */
enum Op: UInt8 {
    case and = 9, or = 10, messageSend = 12, makeList = 13, makeRecord = 14
    case `return` = 15, `continue` = 16, tell = 18, consider = 19, errorHandler = 20, error = 21, exit = 22
    case linkRepeat = 23, repeatNTimes = 24, repeatWhile = 25, repeatInCollection = 27, repeatInRange = 28
    case testIf = 29, add = 30, pushMe = 41, pushIt = 42
    case specifierProperty = 44, specifierIndex = 47, specifierRange = 50
    case getData = 69, setData = 70, copyData = 71, defineActor = 75, defineProcedure = 76
    case storeResult = 79, getResult = 80, clone = 81, of = 82, endDefineActor = 83, endOf = 84
    case endTell = 85, endConsider = 86, endErrorHandler = 87, handleError = 88
    case jump = 89, pop = 90, dup = 91, gcSwap = 92
    case pushNext = 100, pushTrue = 101, pushUndefined = 104, push0 = 106, push1 = 107, push2 = 108, push3 = 109
    case beginTimeout = 110, endTimeout = 111, beginTransaction = 112, endTransaction = 113
    case none = 119
    case pushVariable = 160, popVariable = 176, pushLiteral = 224
    /** Literal 8, which `stack` takes for the word of a command. */
    case pushCommand = 232
    /** Literal 9, which `stack` takes for the number 4. */
    case pushFour = 233
}

/** Bytecode made from lines, with the address of each label. */
struct Program {
    var code: [UInt8] = []
    var labels: [String: Int] = [:]

    /** The address of a label. */
    subscript(label: String) -> Int {
        self.labels[label] ?? -1
    }
}

/**
 Assembles lines into bytecode. A branch operand is the distance from
 the operand word to the label, as the compiler writes it.
 */
func assemble(_ lines: [Line]) -> Program {
    var program = Program()
    var position = 0
    for line in lines {
        switch line {
        case .op: position += 1
        case .to: position += 3
        case let .words(_, words): position += 1 + 2 * words.count
        case let .label(name): program.labels[name] = position
        case let .bytes(bytes): position += bytes.count
        }
    }
    func word(_ value: Int) {
        let bits = UInt16(bitPattern: Int16(truncatingIfNeeded: value))
        program.code.append(UInt8(bits >> 8))
        program.code.append(UInt8(bits & 0xff))
    }
    for line in lines {
        switch line {
        case let .op(op):
            program.code.append(op.rawValue)
        case let .to(op, name):
            #expect(program.labels[name] != nil, "no label \(name)")
            program.code.append(op.rawValue)
            word(program[name] - program.code.count)
        case let .words(op, words):
            program.code.append(op.rawValue)
            words.forEach(word)
        case .label:
            break
        case let .bytes(bytes):
            program.code.append(contentsOf: bytes)
        }
    }
    return program
}

/** The findings of the shape check for some code. */
func findings(_ code: [UInt8]) throws -> [Finding] {
    try shapeFindings(decode(2, code, strict: false).instructions, size: code.count)
}

func findings(_ lines: [Line]) throws -> [Finding] {
    try findings(assemble(lines).code)
}

/** What a run of some code can reach. */
func graph(_ code: [UInt8]) throws -> FlowGraph {
    try flowGraph(code, listed: decode(2, code, strict: false).instructions)
}

func graph(_ lines: [Line]) throws -> FlowGraph {
    try graph(assemble(lines).code)
}

/**
 What the stack check finds in some code. Literal 9 is the number 4, and
 no other literal is a number. Literal 0 is `current application`.
 Literal 8 is the word of a command.
 */
func stack(_ lines: [Line]) throws -> StackCheck {
    let instructions = try decode(2, assemble(lines).code, strict: false).instructions
    // The `Tell` that the compiler adds comes just after its target.
    let implicitTell = { index in index > 0 && instructions[index - 1].opcode == .pushLiteral(0) }
    return stackFindings(instructions, implicitTell: implicitTell, command: { $0 == 8 }, number: { $0 == 9 ? 4 : nil })
}

/** `set x to 1`: a statement of four bytes. */
let statement: [Line] = [.op(.push1), .bytes([69]), .op(.popVariable), .op(.storeResult)]
