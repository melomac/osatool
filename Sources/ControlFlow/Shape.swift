import Bytecode
import Extensions

/**
 One place where the code of a function is not what a compiler writes.

 - `offset`: the position of the instruction, in the code of the function.
 */
package struct Finding: Equatable, Sendable {
    /** What is wrong, in one word: a test looks at this, a reader at `message`. */
    package enum Kind: Sendable {
        /** A branch that leads outside the code, inside an instruction, backward, or out of its block. */
        case target
        /** A `Jump` that ends no `if` part and no `repeat`. */
        case jump
        /** A `repeat` without its jump, or a loop test that is not at its start. */
        case loop
        /** An `Exit` outside a `repeat`. */
        case exit
        /** A `try` whose two parts are not where they must be. */
        case handler
        /** A block that is not closed, or an end that closes nothing. */
        case block
        /** A statement inside an expression. */
        case statement
        /** Code that does not end with `Return`. */
        case end
        /** Frames that differ at a place two paths reach: see `FlowGraph`. */
        case frames
        /** A byte that stops the run: see `FlowGraph`. */
        case stop
        /** A value that is not put on the stack, or taken from it, as a compiler does: see `stackFindings`. */
        case stack
    }

    package var kind: Kind
    package var offset: Int
    package var message: String

    package init(_ kind: Kind, at offset: Int, _ message: String) {
        self.kind = kind
        self.offset = offset
        self.message = message
    }
}

/** How many findings one function keeps. Damaged code can give one for each of its bytes. */
let maximumFindings = 64

/** How many blocks can be open, one inside the other, before the check gives up. */
let maximumRegionDepth = 4096

/**
 Checks that the code of a function has the shape the AppleScript
 compiler writes, and returns each place where it does not.

 The compiler writes the syntax tree in the order of the source, with
 no optimisation (see `UASConditional_Compile`, `UASRepeatWithTest_Compile`
 and `UASErrorHandler_Compile` in AppleScript.framework):

 ```
 if       cond  TestIf→E  then part  Jump→END  E: else part, or PushUndefined  END:
 repeat   LinkRepeat→END  PushUndefined  TOP: cond  RepeatWhile  body  Jump→TOP  END:
          LinkRepeat→END  values  PushUndefined  TOP: RepeatNTimes  body  Jump→TOP  END:
 try      ErrorHandler→H  body  EndErrorHandler→END  H: HandleError  body  END:
 and      left  And→END  right  END:
 tell     target  Tell  body  EndTell          (and Consider, BeginTimeout, …)
 ```

 A `Jump` is nowhere else, `exit repeat` is the instruction `Exit`, and
 the last instruction is a `Return` that no block reaches past.

 `Decompilation` reads the instructions in the order of their
 addresses, and takes the blocks from these operands. That is right
 for this shape, and only for it: the system runs a `Jump` to any
 address without a check (`BCJump`), so a file changed by hand can run
 in an order that the reading does not show.

 ```
 0x06  Jump → 0x1a       runs:   0x00 … 0x06, 0x1a …
 0x09  …                 read:   0x00 … 0x06, 0x09 … 0x19, 0x1a …
 0x1a  …
 ```

 With no finding, the order that is read is the order that runs.

 - `instructions`: the code read from its start (`decode`).
 - `size`: the number of bytes of the code.
 */
package func shapeFindings(_ instructions: [Instruction], size: Int) -> [Finding] {
    var scan = ShapeScan(instructions: instructions, size: size)
    scan.run()
    return scan.findings.listed
}

/** The findings of one function: the first ones, and the number of the others. */
struct FindingList {
    var kept: [Finding] = []
    var leftOut = 0

    mutating func add(_ finding: Finding) {
        if self.kept.count < maximumFindings {
            self.kept.append(finding)
        } else {
            self.leftOut += 1
        }
    }

    /** The findings that were kept, and one more that tells how many were not. */
    var listed: [Finding] {
        guard
            self.leftOut > 0,
            let last = self.kept.last
        else {
            return self.kept
        }
        return self.kept + [Finding(last.kind, at: last.offset, "\(self.leftOut) more places like these are not listed")]
    }
}

/**
 A block that is open while the instructions are read.

 ```
 kind          opened by          first part ends at     ends at
 if            TestIf             elseAt                 endAt, from the Jump before elseAt
 try           ErrorHandler       elseAt (the handler)   endAt, from EndErrorHandler
 repeat        LinkRepeat                                endAt
 logic         And, Or                                   endAt
 tell, …       Tell, …                                   its own end instruction
 ```

 - `bound`: the end of the nearest block around this one that has an
   address for its end. This block must be closed before it.
 */
struct Region {
    enum Kind: String {
        case `if`, `try`, `repeat`, logic
        case tell = "Tell", consider = "Consider", timeout = "BeginTimeout", transaction = "BeginTransaction", of = "Of"
    }

    var kind: Kind
    var start: Int
    var bound: Int
    var elseAt: Int?
    var endAt: Int?
    /** True in the `else` part of an `if`, and in the `on error` part of a `try`. */
    var inSecondPart = false
    /** For a `repeat`: where its test is, and whether the test reads a condition again each time. */
    var testAt: Int?
    var testsCondition = false
    /** For a `repeat`: true when a statement was read before a test. */
    var hasStatement = false
    /** For a `repeat`: true once the jump to its start was read. */
    var hasJump = false

    /** Where the part being read ends, for a block that has an address for it. */
    var currentEnd: Int? {
        switch self.kind {
        case .if, .try: self.inSecondPart ? self.endAt : self.elseAt
        case .repeat, .logic: self.endAt
        case .tell, .consider, .timeout, .transaction, .of: nil
        }
    }

    /** What a finding calls the block. */
    var name: String {
        switch self.kind {
        case .if: "if"
        case .try: "try"
        case .repeat: "repeat"
        case .logic: "'and' or 'or'"
        case .tell, .consider, .timeout, .transaction, .of: self.kind.rawValue
        }
    }
}

struct ShapeScan {
    let instructions: [Instruction]
    let size: Int
    /** True at each address where an instruction starts. */
    var starts: [Bool]
    /** The open blocks, the innermost last. */
    var regions: [Region] = []
    /** The places, in `regions`, of the open `repeat` blocks. */
    var repeats: [Int] = []
    /** How many `and` and `or` are open. */
    var logicDepth = 0
    /** Where the code of the handler ends: the last `Return`, which no block reaches past. */
    var rootBound: Int
    var findings = FindingList()

    init(instructions: [Instruction], size: Int) {
        self.instructions = instructions
        self.size = size
        self.starts = [Bool](repeating: false, count: size + 1)
        for instruction in instructions where instruction.offset < size {
            self.starts[instruction.offset] = true
        }
        self.rootBound = size
    }

    mutating func run() {
        guard let last = self.instructions.last else {
            return
        }
        if last.opcode == .return, last.missingOperands == 0 {
            self.rootBound = last.offset
        } else {
            self.report(.end, last, "the code does not end with Return")
        }
        for instruction in self.instructions {
            self.close(at: instruction.offset)
            if self.regions.count > maximumRegionDepth {
                self.report(.block, instruction, "blocks are nested deeper than \(maximumRegionDepth) levels: the rest is not checked")
                return
            }
            self.read(instruction)
        }
        self.close(at: self.size)
    }

    mutating func report(_ kind: Finding.Kind, _ instruction: Instruction, _ message: String) {
        self.findings.add(Finding(kind, at: instruction.offset, message))
    }

    /** The end of the innermost block that has an address for its end: a new block must end before it. */
    var limit: Int {
        self.regions.last.map { $0.currentEnd ?? $0.bound } ?? self.rootBound
    }

    // MARK: - Blocks

    mutating func open(_ kind: Region.Kind, _ instruction: Instruction, elseAt: Int? = nil, endAt: Int? = nil) {
        if kind == .repeat {
            self.repeats.append(self.regions.count)
        }
        if kind == .logic {
            self.logicDepth += 1
        }
        self.regions.append(Region(kind: kind, start: instruction.offset, bound: self.limit, elseAt: elseAt, endAt: endAt))
    }

    mutating func removeLast() {
        let region = self.regions.removeLast()
        if region.kind == .repeat {
            self.repeats.removeLast()
        }
        if region.kind == .logic {
            self.logicDepth -= 1
        }
    }

    /**
     Closes the blocks that end at `address`, the innermost first. A
     block that is still open where the block around it ends is a
     finding.
     */
    mutating func close(at address: Int) {
        while let top = self.regions.last {
            guard let end = top.currentEnd else {
                // A block with an end instruction of its own.
                if address < top.bound {
                    return
                }
                self.findings.add(Finding(.block, at: top.start, "the \(top.name) block opened here is not closed"))
                self.removeLast()
                continue
            }
            if address < end {
                return
            }
            switch top.kind {
            case .if:
                if !top.inSecondPart, let endAt = top.endAt, endAt > address {
                    self.regions[self.regions.count - 1].inSecondPart = true
                    return
                }
            case .try:
                if !top.inSecondPart {
                    self.findings.add(Finding(.handler, at: top.start, "the try opened here has no EndErrorHandler before its handler"))
                }
            case .repeat:
                if !top.hasJump {
                    self.findings.add(Finding(.loop, at: top.start, "the repeat opened here does not end with a jump to its start"))
                }
            default:
                break
            }
            self.removeLast()
        }
    }

    /**
     True when a block of `instruction` can end at `target`: an
     instruction starts there, after this one, and not past the end of
     the block around. If not, a finding tells why.
     */
    mutating func accepts(_ target: Int, of instruction: Instruction, limit: Int? = nil) -> Bool {
        let name = instruction.mnemonic
        let place = target.address
        if target < 0 || target > self.size {
            self.report(.target, instruction, "\(name) leads to \(place), outside the code")
        } else if target <= instruction.offset {
            self.report(.target, instruction, "\(name) leads backward, to \(place)")
        } else if target < instruction.end || !(self.starts[target] || target == self.size) {
            self.report(.target, instruction, "\(name) leads to \(place), inside another instruction")
        } else if target > limit ?? self.limit {
            let around = self.regions.isEmpty ? "the Return that ends the code" : "the end of the block around it"
            self.report(.target, instruction, "\(name) leads to \(place), past \(around)")
        } else {
            return true
        }
        return false
    }

    // MARK: - Instructions

    mutating func read(_ instruction: Instruction) {
        // An operand that is not in the code has no place to lead to: `decode` told so.
        if instruction.missingOperands > 0 {
            return
        }
        if instruction.opcode.endsStatement {
            self.statement(instruction)
        }
        switch instruction.opcode {
        case let .testIf(elseAt):
            if self.accepts(elseAt, of: instruction) {
                self.open(.if, instruction, elseAt: elseAt)
            }
        case let .jump(target):
            self.jump(instruction, to: target)
        case let .and(end), let .or(end):
            if self.accepts(end, of: instruction) {
                self.open(.logic, instruction, endAt: end)
            }
        case let .linkRepeat(end):
            if self.accepts(end, of: instruction) {
                self.open(.repeat, instruction, endAt: end)
            }
        case .repeatNTimes, .repeatInCollection, .repeatInRange:
            self.loopTest(instruction, testsCondition: false)
        case .repeatWhile, .repeatUntil:
            self.loopTest(instruction, testsCondition: true)
        case .exit:
            if self.repeats.isEmpty {
                self.report(.exit, instruction, "Exit is not inside a repeat")
            }
        case let .errorHandler(handler):
            if self.accepts(handler, of: instruction) {
                self.open(.try, instruction, elseAt: handler)
            }
        case let .endErrorHandler(end):
            self.endErrorHandler(instruction, end: end)
        case .handleError:
            let top = self.regions.last
            if top?.kind != .try || top?.inSecondPart != true || top?.elseAt != instruction.offset {
                self.report(.handler, instruction, "HandleError is not at the start of an error handler")
            }
        case .tell:
            self.open(.tell, instruction)
        case .endTell:
            self.end(.tell, instruction)
        case let .consider(end):
            // The system does not read this operand, but `Decompilation` does.
            self.open(.consider, instruction, endAt: end)
        case .endConsider:
            if let top = self.regions.last, top.kind == .consider, top.endAt != instruction.end {
                self.report(.block, instruction, "EndConsider is not where the Consider at 0x\(top.start.hex) says its block ends")
            }
            self.end(.consider, instruction)
        case .beginTimeout:
            self.open(.timeout, instruction)
        case .endTimeout:
            self.end(.timeout, instruction)
        case .beginTransaction:
            self.open(.transaction, instruction)
        case .endTransaction:
            self.end(.transaction, instruction)
        case .of:
            self.open(.of, instruction)
        case .endOf:
            self.end(.of, instruction)
        default:
            break
        }
    }

    /**
     Notes an instruction that ends a statement, or that is one. None
     can be inside an expression: not after `And`, and not between
     `LinkRepeat` and the test of the loop.

     ```
     PushFalse  And→END  PushLiteral  MessageSend  StoreResult  END:
     ```

     is read as the expression `false and …` followed by nothing, and
     the statement in it is printed as one that runs: it never does.
     */
    mutating func statement(_ instruction: Instruction) {
        if self.logicDepth > 0 {
            self.report(.statement, instruction, "\(instruction.mnemonic) is inside the right side of an 'and' or an 'or'")
        }
        if let index = self.repeats.last, self.regions[index].testAt == nil {
            self.regions[index].hasStatement = true
        }
    }

    /**
     A `Jump` is the end of a `then` part, or the end of a `repeat`:

     ```
     TestIf→E  then part  Jump→END  E:           forward, right before E
     LinkRepeat→END  …  TOP: …  Jump→TOP  END:   backward, right before END
     ```

     `TOP` is the test of a loop that counts, and the instruction after
     `LinkRepeat, PushUndefined` for the others, which read their
     condition again each time.
     */
    mutating func jump(_ instruction: Instruction, to target: Int) {
        let index = self.regions.count - 1
        let name = "Jump leads to \(target.address)"
        guard
            target >= 0,
            target <= self.size,
            target == self.size || self.starts[target]
        else {
            let place = target < 0 || target > self.size ? "outside the code" : "inside another instruction"
            self.report(.target, instruction, "\(name), \(place)")
            return
        }
        guard let top = self.regions.last else {
            self.report(.jump, instruction, "\(name) and ends no if and no repeat")
            return
        }
        if target > instruction.offset {
            guard
                top.kind == .if,
                !top.inSecondPart,
                top.endAt == nil,
                top.elseAt == instruction.end
            else {
                self.report(.jump, instruction, "\(name) and is not the end of the first part of an if")
                return
            }
            if self.accepts(target, of: instruction, limit: top.bound) {
                self.regions[index].endAt = target
            }
            return
        }
        guard
            top.kind == .repeat,
            top.endAt == instruction.end,
            !top.hasJump
        else {
            self.report(.jump, instruction, "\(name), backward, and is not the end of a repeat")
            return
        }
        let start = top.testAt.flatMap { top.testsCondition ? nil : $0 } ?? top.start + 4
        if target != start {
            self.report(.loop, instruction, "\(name), which is not the start of its repeat, \(start.address)")
        }
        self.regions[index].hasJump = true
    }

    /**
     The test of a loop comes before any statement of the loop, and
     there is one at most. A second one, or one after a statement, would
     stop the loop at a place where the reading shows no test.
     */
    mutating func loopTest(_ instruction: Instruction, testsCondition: Bool) {
        let index = self.regions.count - 1
        guard
            let top = self.regions.last,
            top.kind == .repeat,
            top.testAt == nil,
            !top.hasStatement
        else {
            self.report(.loop, instruction, "\(instruction.mnemonic) is not at the start of a repeat")
            return
        }
        self.regions[index].testAt = instruction.offset
        self.regions[index].testsCondition = testsCondition
    }

    /** `EndErrorHandler` is the last instruction before the handler, and leads past the handler. */
    mutating func endErrorHandler(_ instruction: Instruction, end: Int) {
        let index = self.regions.count - 1
        guard
            let top = self.regions.last,
            top.kind == .try,
            !top.inSecondPart,
            top.elseAt == instruction.end
        else {
            self.report(.handler, instruction, "EndErrorHandler is not the end of the first part of a try")
            return
        }
        if self.accepts(end, of: instruction, limit: top.bound) {
            self.regions[index].endAt = end
        } else {
            // The handler is read as far as the block around the try goes.
            self.regions[index].endAt = max(top.bound, instruction.end)
        }
        self.regions[index].inSecondPart = true
    }

    /** An end instruction closes the innermost open block, which must be of its kind. */
    mutating func end(_ kind: Region.Kind, _ instruction: Instruction) {
        guard self.regions.last?.kind == kind else {
            self.report(.block, instruction, "\(instruction.mnemonic) has no \(kind.rawValue) block to close")
            return
        }
        self.removeLast()
    }
}

package extension Int {
    /** A place in the code, as a finding writes it: `0x1a`, and `-0xe` for one before the code. */
    var address: String {
        self < 0 ? "-0x" + self.magnitude.hex : "0x" + self.hex
    }
}

extension Opcode {
    /**
     True for an instruction that ends a statement or is one by itself.
     An expression has none.
     */
    var endsStatement: Bool {
        switch self {
        case .storeResult, .popVariable, .popGlobal, .popParentVariable, .setData, .copyData,
             .jump, .testIf, .linkRepeat, .exit, .return, .error, .errorHandler, .endErrorHandler, .handleError:
            true
        default:
            false
        }
    }
}
