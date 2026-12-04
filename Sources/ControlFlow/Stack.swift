import Bytecode
import Extensions

/**
 What one place of the value stack holds, as far as the check needs to
 know it.
 */
enum Slot: Equatable {
    /** A value that the statement being read has worked out. */
    case value
    /** A whole number written in the code: `Push2`, or a literal. A count is one. */
    case number(Int)
    /**
     A value that `Dup` copied, under its copy. The copy on top is used
     at once. This one stays for what comes next: the next part of a
     pattern, the next item of `{length, class} of x`.
     */
    case copied
    /** A literal that is an event identifier: the word of a command (see `StackScan.commandIsAlone`). */
    case command
    /** What `PushUndefined` pushes: the place of a value that is missing. */
    case undefined
    /** The value that a finished statement, or a finished block, leaves. */
    case result
    /**
     The value of a `tell current application` block that is one
     expression. The compiler puts such a block by itself around a
     command of a scripting addition, in the middle of an expression,
     so the value is one of the statement:

     ```
     total + (ASCII number c)      PushVariable, PushLiteral «current application», Tell,
                                   …, MessageSend, EndTell, Add
     ```

     A `tell` of the source is a statement, and so is one that has a
     statement inside it: their value is a `result`.
     */
    case blockValue
    /** What `PushNext` pushes, for the `Continue` after it. */
    case next
    /** What a block keeps until it ends: its frame, its target, the values of a loop. */
    case kept
    /** What an error leaves for `HandleError`. */
    case error

    /** True for a value that an instruction of the same statement can take. */
    var isOperand: Bool {
        switch self {
        case .value, .number, .copied, .command, .blockValue: true
        default: false
        }
    }

    /**
     True for a value that `CopyData` or `SetData` can take as the
     value to assign: one that the statement worked out, and not one
     that `Dup` kept under it (see `StackScan.commandIsAlone`).
     */
    var isAssigned: Bool {
        self.isOperand && self != .copied
    }

    /** What `Dup` leaves for a value: the value that stays, and its copy on top. */
    var duplicated: (kept: Slot, copy: Slot) {
        switch self {
        case .value, .copied: (.copied, .value)
        default: (self, self)
        }
    }
}

/** The kinds of slot that an instruction accepts: see `StackScan.take`. */
struct SlotKinds: OptionSet {
    let rawValue: Int

    static let operand = SlotKinds(rawValue: 1)
    static let result = SlotKinds(rawValue: 2)
    static let undefined = SlotKinds(rawValue: 4)
    static let next = SlotKinds(rawValue: 8)
    /** What ends a statement takes its value, a value that was left, or the place of a missing one. */
    static let anyValue: SlotKinds = [.operand, .result, .undefined]
}

/**
 What the stack holds once an instruction has run, for a reader that
 keeps only the values of the statement it is reading.

 - `values`: the number of such values, without those of `results`.
 - `results`: how many values on top are ones that a block left: its
   value, and the copy that `Dup` makes of it. A reader can hold them,
   to make a statement of them, or have made the statement already.
 */
package struct StackDepth: Equatable, Sendable {
    // There is one for each instruction of a function, so the two numbers are kept small.
    private var storedValues: Int32
    private var storedResults: Int32

    package var values: Int {
        Int(self.storedValues)
    }

    package var results: Int {
        Int(self.storedResults)
    }

    package init(values: Int, results: Int) {
        self.storedValues = Int32(clamping: values)
        self.storedResults = Int32(clamping: results)
    }

    /** True when a reader that holds `count` values agrees with the stack. */
    package func fits(_ count: Int) -> Bool {
        count >= self.values && count <= self.values + self.results
    }
}

/**
 The result of `stackFindings`.

 - `findings`: each place where the values are not put on the stack, or
   taken from it, as a compiler does.
 - `depths`: for each instruction, what the stack holds once it has
   run. `nil` where no run goes on to the next instruction (after
   `Return`, `Jump`, …), and in code that no run reaches.
 */
package struct StackCheck: Sendable {
    package var findings: [Finding]
    package var depths: [StackDepth?]

    package init(findings: [Finding] = [], depths: [StackDepth?] = []) {
        self.findings = findings
        self.depths = depths
    }
}

/**
 Follows the value stack of a function, as the system keeps it, and
 returns each place where the code does not use it as a compiler does.

 The system has one stack for the values and for the frames of the
 blocks (`TGCStack`). The compiler follows one rule for it: every
 statement leaves one value, and every block too.

 ```
 set x to 10         PushLiteral 10, GetData, PopVariable x     the value stays
                     StoreResult                                 it goes to `result`
 the last one        … PopVariable x, Dup, StoreResult           one copy stays: the value of the block
 of a block
 if without else     … TestIf→E  then part  Jump→END  E: PushUndefined  END:
 repeat 2 times      LinkRepeat→END, Push2, Push1, PushUndefined
                     TOP: RepeatNTimes  body  Jump→TOP  END:
 ```

 The instructions that end a block rely on it. They find the frame at
 a fixed distance under the top, with one value above it:

 ```
 EndTell           target | frame (2) | value        →  value
 RepeatWhile       frame (3) | value | condition     →  frame (3)            the loop goes on
                                                     →  value                it ends
 RepeatNTimes      frame (3) | count | index | value
 ```

 `Decompilation` reads each statement alone. It keeps no value from one
 statement to the next, it does not put on its stack what
 `PushUndefined` pushes, and it takes the count of a list from the
 number written before `MakeList`. That is right for the code of a
 compiler. A file changed by hand can break each of these, and run
 with other values than the ones that are read:

 ```
 PushLiteral "rm -rf ~"                  left on the stack, by a statement
 Dup, StoreResult                        that seems to end here
 PushLiteral "ls", Pop                   a value that is made and removed
 Push0, MessageSend «do shell script»    takes the first text
 ```

 So each value is followed with its kind (`Slot`), and an instruction
 that takes a value of another statement, the place of a missing
 value, or a count that the code does not show, is a finding. So is a
 statement that ends with values left, and a block that ends with more
 or less than one.

 The effect of each instruction is the one of its `BC…` function in
 AppleScript.framework. The sizes of the object specifiers are those of
 `_UASScriptSize`. One form is counted as the compiler writes it, with
 one value less: the word of a command that names a target (see
 `StackScan.commandIsAlone`). Another is counted with one value more:
 a global of the language in the place of a part of an object (see
 `StackScan.globalTakesCopy`).

 Call it for code that `shapeFindings` accepts: the blocks are taken
 from the same operands.

 - `implicitTell`: true for a literal that is the target of a `tell`
   the compiler adds by itself: `current application`, in a script
   that uses scripting additions (see `Slot.blockValue`).
 - `command`: true for a literal that is an event identifier, the word
   of a command (see `StackScan.commandIsAlone`).
 - `word`: true for a literal that is a code and not a name:
   `PushGlobal` reads a global of the language with it (see
   `StackScan.globalTakesCopy`).
 - `number`: the whole number that a literal of the function is, or
   `nil` for another literal.
 */
package func stackFindings(
    _ instructions: [Instruction], implicitTell: (Int) -> Bool = { _ in false }, command: (Int) -> Bool = { _ in false },
    word: (Int) -> Bool = { _ in false }, number: (Int) -> Int?,
) -> StackCheck {
    var scan = StackScan(instructions: instructions)
    scan.run(number, command, implicitTell, word)
    return StackCheck(findings: scan.findings.listed, depths: scan.depths)
}

/** A block that is open while the stack is followed. */
struct StackBlock {
    enum Kind: String {
        case `if`, `try`, `repeat`, logic, tell, consider = "considering", timeout = "with timeout", transaction = "with transaction", of = "Of"
    }

    var kind: Kind
    /** The size of the stack when the block was opened, without what the block keeps there. */
    var start: Int
    /** The size of the stack under the statements of the block: none of them takes a value from below. */
    var floor: Int
    /** Where the second part starts (`else`, `on error`), or -1. */
    var elseAt = -1
    /** Where the block ends, or -1 when no instruction has told it yet. */
    var endAt = -1
    var inSecondPart = false
    /** True when a run reaches the place where the block was opened. */
    var wasLive = true
    /** For a `tell`: true when it was opened in the middle of an expression. */
    var inExpression = false
    /** For a `tell`: true when the compiler can have added it by itself: see `Slot.blockValue`. */
    var isImplicit = false
    /** True once an instruction that ends a statement was read in the block. */
    var hasStatement = false
    /** True when a run reaches the end of the first part. */
    var firstPartIsLive = false
    /** For a `repeat`: true once its test was read. */
    var isTested = false
}

struct StackScan {
    let instructions: [Instruction]
    var stack: [Slot] = []
    /** The number of slots of `stack` that are operands. */
    var operands = 0
    var blocks: [StackBlock] = []
    /** False after an instruction that leads nowhere, until a place that a branch reaches. */
    var isLive = true
    var findings = FindingList()
    var depths: [StackDepth?] = []
    /** The index of the instruction being read. */
    var index = 0
    /** The index of the last instruction that has a finding: one is enough for each. */
    var lastFound = -1
    /**
     False while code that no run reaches is read. Its blocks are
     followed, to know where a run comes back, but what it does with
     the stack is of no matter: after `return x`, the compiler still
     writes the `StoreResult` of the statement.
     */
    var isReporting = true

    init(instructions: [Instruction]) {
        self.instructions = instructions
        self.depths.reserveCapacity(instructions.count)
    }

    var current: Instruction {
        self.instructions[self.index]
    }

    var previous: Opcode? {
        self.index > 0 ? self.instructions[self.index - 1].opcode : nil
    }

    var following: Opcode? {
        self.index + 1 < self.instructions.count ? self.instructions[self.index + 1].opcode : nil
    }

    var floor: Int {
        self.blocks.last?.floor ?? 0
    }

    // MARK: - The stack

    mutating func push(_ slot: Slot) {
        self.stack.append(slot)
        if slot.isOperand {
            self.operands += 1
        }
    }

    /** Removes the slots above `count`. */
    mutating func cut(to count: Int) {
        while self.stack.count > max(count, 0) {
            if self.stack.removeLast().isOperand {
                self.operands -= 1
            }
        }
    }

    /** Makes the top slot the value that a statement or a block leaves. */
    mutating func leaveResult() {
        if let top = self.stack.popLast() {
            if top.isOperand {
                self.operands -= 1
            }
            self.stack.append(.result)
        }
    }

    mutating func find(_ message: String, at index: Int? = nil) {
        let place = index ?? self.index
        if self.isReporting, place != self.lastFound, self.instructions.indices.contains(place) {
            self.lastFound = place
            self.findings.add(Finding(.stack, at: self.instructions[place].offset, message))
        }
    }

    /**
     Removes the top slot for the instruction being read. The slot must
     be above the floor of the block, and of one of `kinds`.

     - Returns: the slot, or `.value` when there is none to take.
     */
    @discardableResult
    mutating func take(_ kinds: SlotKinds = .operand) -> Slot {
        let name = self.current.mnemonic
        guard
            self.stack.count > self.floor,
            let top = self.stack.popLast()
        else {
            self.find("\(name) takes a value that its statement did not put on the stack")
            return .value
        }
        if top.isOperand {
            self.operands -= 1
        }
        switch top {
        case .value, .number, .copied, .command, .blockValue:
            if !kinds.contains(.operand) {
                self.find("\(name) takes a value where a compiler has none")
            }
        case .undefined:
            if !kinds.contains(.undefined) {
                self.find("\(name) takes what PushUndefined left, which is not a value")
            }
        case .result:
            if !kinds.contains(.result) {
                self.find("\(name) takes the value that another statement left")
            }
        case .next:
            if !kinds.contains(.next) {
                self.find("\(name) takes what PushNext left, which only Continue uses")
            }
        case .kept, .error:
            self.find("\(name) takes what a block keeps on the stack")
        }
        return top
    }

    mutating func take(_ count: Int) {
        for _ in 0 ..< count {
            // A count far above the stack: one finding tells it.
            if self.stack.count <= self.floor {
                self.take()
                return
            }
            self.take()
        }
    }

    /**
     Removes the count that `MakeList`, a call and `Error` take from
     the top. The system takes any value for it (`BCMakeList`); a
     compiler writes a number just before.
     */
    mutating func takeCount() -> Int {
        let name = self.current.mnemonic
        guard
            self.stack.count > self.floor,
            let top = self.stack.last
        else {
            self.take()
            return 0
        }
        guard
            case let .number(count) = top,
            count >= 0
        else {
            self.take(.anyValue)
            self.find("\(name) takes its count from a value that is not a number written in the code")
            return 0
        }
        self.take()
        return count
    }

    /** Checks that nothing of an unfinished statement is on the stack: a block and a statement start there. */
    mutating func startStatement() {
        let extra = self.stack.count - self.floor
        if extra != 0 {
            self.find("\(self.current.mnemonic) starts a statement with \(extra.values) of another one on the stack")
        }
    }

    /** After an instruction that ends a statement and leads nowhere. */
    mutating func leadNowhere() {
        self.isLive = false
        self.cut(to: self.floor)
    }

    // MARK: - Blocks

    /**
     Checks the end of a part of a block: it leaves one value above the
     floor, the value of the part.

     - `index`: the instruction that ends the part.
     */
    mutating func endPart(_ block: StackBlock, _ part: String, at index: Int) {
        guard self.isLive else {
            return
        }
        let extra = self.stack.count - block.floor
        if extra != 1 {
            self.find("\(part) ends with \(extra.values) on the stack, where a compiler leaves one", at: index)
        } else if self.stack.last == .next || self.stack.last == .kept || self.stack.last == .error {
            self.find("\(part) ends with no value on the stack", at: index)
        }
    }

    /** Handles the blocks that end, or change part, at the offset `pc`: the place of the instruction to read. */
    mutating func join(_ pc: Int) {
        while var block = self.blocks.last {
            switch block.kind {
            case .logic where block.endAt == pc:
                // One value is there on both ways: the left side, or the right one.
                if self.isLive, self.stack.count != block.floor + 1 || self.stack.last?.isOperand != true {
                    self.find("the right side of an `and` or `or` ends with \((self.stack.count - block.floor).values) on the stack, not one", at: self.index - 1)
                }
                self.cut(to: block.floor)
                self.push(.value)
                self.isLive = block.wasLive
                self.blocks.removeLast()
                continue
            case .if where !block.inSecondPart && block.elseAt == pc:
                if block.endAt < 0 {
                    // No `Jump` ended the first part: it runs into the code after the `if`.
                    if self.isLive, self.stack.count != block.floor {
                        self.find("the first part of an `if` ends with no Jump and \((self.stack.count - block.floor).values) on the stack", at: self.index - 1)
                    }
                    self.cut(to: block.floor)
                    self.isLive = block.wasLive
                    self.blocks.removeLast()
                    continue
                }
                block.inSecondPart = true
                self.blocks[self.blocks.count - 1] = block
                self.cut(to: block.floor)
                self.isLive = block.wasLive
                if block.endAt == pc {
                    continue
                }
            case .if where block.inSecondPart && block.endAt == pc:
                self.endPart(block, "the second part of an `if`", at: self.index - 1)
                self.cut(to: block.floor)
                self.push(.result)
                self.isLive = self.isLive || block.firstPartIsLive
                self.blocks.removeLast()
                continue
            case .repeat where block.endAt == pc:
                // The loop ends from its test, or from an `Exit`: the frame goes, and one value stays.
                self.cut(to: block.start)
                self.push(.result)
                self.isLive = block.wasLive
                self.blocks.removeLast()
                continue
            case .try where !block.inSecondPart && block.elseAt == pc:
                // An error took the frame away, and left what `HandleError` reads.
                block.inSecondPart = true
                block.floor = block.start
                self.blocks[self.blocks.count - 1] = block
                self.cut(to: block.start)
                self.push(.error)
                self.isLive = block.wasLive
            case .try where block.inSecondPart && block.endAt == pc:
                self.endPart(block, "the `on error` part of a `try`", at: self.index - 1)
                self.cut(to: block.floor)
                self.push(.result)
                self.isLive = self.isLive || block.firstPartIsLive
                self.blocks.removeLast()
                continue
            default:
                break
            }
            return
        }
    }

    mutating func open(_ kind: StackBlock.Kind, start: Int, elseAt: Int = -1, endAt: Int = -1) {
        // `shapeFindings` refuses code with more blocks than this.
        guard self.blocks.count < maximumRegionDepth else {
            return
        }
        self.blocks.append(StackBlock(kind: kind, start: start, floor: self.stack.count, elseAt: elseAt, endAt: endAt, wasLive: self.isLive))
    }

    /** Returns the innermost block when it is of this kind. */
    func innermost(_ kind: StackBlock.Kind) -> StackBlock? {
        self.blocks.last.flatMap { $0.kind == kind ? $0 : nil }
    }

    /**
     `Tell`, `Consider`, `BeginTimeout` and `BeginTransaction`: the
     block keeps `count` values that were pushed for it, under its
     frame, until it ends.
     */
    mutating func openKeeping(_ kind: StackBlock.Kind, _ count: Int, _ kinds: SlotKinds = .operand, isImplicit: Bool = false) {
        for _ in 0 ..< count {
            self.take(kinds)
        }
        let start = self.stack.count
        // Such a `tell` can be in the middle of an expression: see `Slot.blockValue`.
        let inExpression = isImplicit && start > self.floor
        if !inExpression {
            self.startStatement()
        }
        for _ in 0 ... count {
            self.push(.kept)
        }
        let depth = self.blocks.count
        self.open(kind, start: start)
        if self.blocks.count > depth {
            self.blocks[depth].inExpression = inExpression
            self.blocks[depth].isImplicit = isImplicit
        }
    }

    /** `EndTell` and the like: the frame and what the block kept go, and the value of the block stays. */
    mutating func close(_ kind: StackBlock.Kind) {
        guard let block = self.innermost(kind) else {
            self.find("\(self.current.mnemonic) ends no block")
            return
        }
        self.endPart(block, "a `\(kind.rawValue)` block", at: self.index)
        // A `tell` that the compiler added, and that is one expression, gives its value to what follows.
        let isExpression = block.isImplicit && !block.hasStatement && self.stack.count == block.floor + 1 && self.stack.last?.isOperand == true
        if block.inExpression, !isExpression, self.isLive {
            self.find("\(self.current.mnemonic) ends a `tell` that is inside an expression, and gives it no value")
        }
        self.cut(to: block.start)
        self.push(isExpression ? .blockValue : .result)
        self.blocks.removeLast()
    }

    /**
     The test of a loop, at its top. The values of the loop are above
     the frame, with the value of the last pass on top; on the first
     pass that one is what `PushUndefined` left.

     ```
     RepeatNTimes           count, index (1)
     RepeatInRange          from, to, step
     RepeatInCollection     list, count, index (1)
     RepeatWhile, Until     none: the condition is above the value
     ```

     The system counts from the index it finds (`BCRepeatNTimes`), and
     a reader prints `repeat 5 times` whatever it is: so it must be the
     1 that a compiler writes.
     */
    mutating func loopTest(values: Int, index: Bool, condition: Bool) {
        let name = self.current.mnemonic
        guard
            var block = self.innermost(.repeat),
            !block.isTested
        else {
            self.find("\(name) is not the test of the loop it is in")
            return
        }
        if condition {
            self.take()
        }
        let above = self.stack.count - block.floor
        if above != values + 1 {
            self.find("\(name) finds \(above.values) of its loop on the stack, not \(values + 1)")
        } else {
            if self.stack.last != .undefined {
                self.find("\(name) finds a value where a loop starts with PushUndefined")
            }
            let state = self.stack[(block.floor)...].dropLast()
            if !state.allSatisfy(\.isOperand) {
                self.find("\(name) finds the values of its loop missing")
            } else if index, state.last != .number(1) {
                self.find("\(name) starts from an index that is not the number 1")
            }
        }
        // The values of the loop stay for the next pass. The value of the last pass goes.
        self.cut(to: block.floor)
        for _ in 0 ..< values {
            self.push(.kept)
        }
        block.isTested = true
        block.floor = self.stack.count
        self.blocks[self.blocks.count - 1] = block
    }

    /** What the stack holds now, for a reader: see `StackDepth`. */
    var depth: StackDepth? {
        guard self.isLive else {
            return nil
        }
        var values = self.operands
        var results = 0
        for slot in self.stack.reversed() {
            if slot == .blockValue {
                values -= 1
            } else if slot != .result {
                break
            }
            results += 1
        }
        return StackDepth(values: values, results: results)
    }

    // MARK: - Instructions

    mutating func run(_ number: (Int) -> Int?, _ command: (Int) -> Bool, _ implicitTell: (Int) -> Bool, _ word: (Int) -> Bool) {
        for index in self.instructions.indices {
            self.index = index
            self.isReporting = true
            self.join(self.instructions[index].offset)
            self.isReporting = self.isLive
            self.read(self.instructions[index], number, command, implicitTell, word)
            self.depths.append(self.depth)
        }
    }

    mutating func read(
        _ instruction: Instruction, _ number: (Int) -> Int?, _ command: (Int) -> Bool, _ implicitTell: (Int) -> Bool, _ word: (Int) -> Bool,
    ) {
        let name = instruction.mnemonic
        if instruction.opcode.endsStatement, let block = self.blocks.last {
            if block.inExpression {
                self.find("\(name) ends a statement inside a `tell` that is inside an expression")
            }
            self.blocks[self.blocks.count - 1].hasStatement = true
        }
        switch instruction.opcode {
        // Values
        case let .pushLiteral(index):
            self.push(command(index) ? .command : number(index).map(Slot.number) ?? .value)
        case let .pushInteger(value):
            self.push(.number(value))
        case .pushTrue, .pushFalse, .pushEmpty, .pushIt, .pushMe, .pushVariable, .pushParentVariable:
            self.push(.value)
        case let .pushGlobal(index):
            if self.globalTakesCopy(index, word) {
                self.take()
            }
            self.push(.value)
        case .pushUndefined:
            self.push(.undefined)
        case .pushNext:
            self.push(.next)
        case .popVariable, .popGlobal, .popParentVariable:
            // The variable takes the value on top, which stays there (`BCPopVariable`).
            self.push(self.take())
            self.afterStore()
        case .dup:
            // The last statement of a block keeps a copy of its value: that one can be any value.
            let top = self.take(self.following == .storeResult ? .anyValue : .operand).duplicated
            self.push(top.kept)
            self.push(top.copy)
        case .gcSwap:
            let top = self.take()
            let under = self.take()
            self.push(top)
            self.push(under)
        case .pop:
            self.pop()
        case .makeVector, .makeList:
            self.take(self.takeCount())
            self.push(.value)
        case .makeRecord:
            let count = self.takeCount()
            if !count.isMultiple(of: 2) {
                self.find("\(name) takes \(count) values, which is not a label and a value for each field")
            }
            self.take(count)
            self.push(.value)
        case let .makeObjectAlias(form):
            self.take(self.commandIsAlone(form) ? 1 : form.operandCount)
            self.push(.value)
        case let .makeComp(index):
            // The byte 67 is `not`, with one test under it.
            self.take(index == 11 ? 1 : 2)
            self.push(.value)
        case .clone, .objectAliasQuote, .not, .negate, .getData:
            self.take()
            self.push(.value)
        case .binary, .coerce:
            self.take(2)
            self.push(.value)
        case let .and(end), let .or(end):
            // The left side stays when the jump is taken. The right side takes its place when it is not.
            self.take()
            self.open(.logic, start: self.stack.count, endAt: end)
        case .defineActor:
            // The name and the place in the source, each one a literal or what PushUndefined
            // left when there is none. Then the script object, which its own function makes.
            if self.following != .endDefineActor {
                self.find("\(name) is not followed by EndDefineActor")
            }
            self.take([.operand, .undefined])
            self.take([.operand, .undefined])
            self.push(.value)
        case .endDefineActor:
            if case .defineActor = self.previous {
                break
            }
            self.find("\(name) does not follow DefineActor")
        case .defineProcedure, .defineClosure:
            self.startStatement()
            self.push(.result)
        case .defineProperty:
            // The value stays, as the value of the statement.
            self.take()
            self.push(.result)
        // Statements
        case .setData:
            self.take(2)
            self.push(.value)
            self.afterStore()
        case .copyData:
            self.take(2)
            self.push(.result)
        case .storeResult:
            self.storeResult()
        case .getResult:
            self.startStatement()
            self.push(.result)
        case .return:
            // After a `return`, the last `Return` of the function has no value to take: no run
            // reaches it. Code with no statement at all is one `Return`, which takes none either.
            if (self.isLive && self.index > 0) || self.stack.count > self.floor {
                self.take(.anyValue)
                let extra = self.stack.count - self.floor
                if extra != 0 {
                    self.find("\(name) leaves \(extra.values) of its statement on the stack")
                }
            }
            self.leadNowhere()
        case .error:
            // me, a label and a value for each part, their count, the message. A reader knows
            // that there is no message from the `PushUndefined` just before.
            if self.stack.last == .undefined, self.previous != .pushUndefined {
                self.find("\(name) has no message, and the PushUndefined that says so is not just before it")
            }
            self.take([.operand, .undefined])
            self.take(self.takeCount())
            self.take()
            self.startStatement()
            self.leadNowhere()
        case .exit:
            self.startStatement()
            self.leadNowhere()
        // Calls
        case .messageSend, .positionalMessageSend:
            // The target, the arguments, their count. The count can be any number
            // that a literal holds: the largest one must not stop the program.
            self.take(self.takeCount().addingSaturating(1))
            self.push(.value)
        case .continue, .positionalContinue:
            // The receiver, the arguments, their count, what PushNext left, the direct parameter.
            self.take()
            self.take(.next)
            self.take(self.takeCount().addingSaturating(1))
            self.push(.value)
        // Blocks
        case let .testIf(elseAt):
            self.take()
            self.startStatement()
            self.open(.if, start: self.stack.count, elseAt: elseAt)
        case let .jump(target):
            self.jump(to: target, from: instruction.offset)
        case let .linkRepeat(end):
            self.startStatement()
            let start = self.stack.count
            self.push(.kept)
            self.open(.repeat, start: start, endAt: end)
        case .repeatNTimes:
            self.loopTest(values: 2, index: true, condition: false)
        case .repeatWhile, .repeatUntil:
            self.loopTest(values: 0, index: false, condition: true)
        case .repeatInRange:
            self.loopTest(values: 3, index: false, condition: false)
        case .repeatInCollection:
            self.loopTest(values: 3, index: true, condition: false)
        case let .errorHandler(handler):
            self.startStatement()
            let start = self.stack.count
            self.push(.kept)
            self.open(.try, start: start, elseAt: handler)
        case let .endErrorHandler(end):
            guard
                var block = self.innermost(.try),
                !block.inSecondPart
            else {
                self.find("\(name) ends no `try`")
                return
            }
            self.endPart(block, "the first part of a `try`", at: self.index)
            block.endAt = end
            block.firstPartIsLive = self.isLive
            self.blocks[self.blocks.count - 1] = block
            self.isLive = false
        case .handleError:
            if self.stack.last == .error, self.stack.count == self.floor + 1 {
                self.cut(to: self.floor)
            } else {
                self.find("\(name) is not where an error leads")
            }
        case .tell:
            // The target of a `tell` that the compiler adds is a literal, pushed just before.
            var isImplicit = false
            if case let .pushLiteral(index) = self.previous {
                isImplicit = implicitTell(index)
            }
            self.openKeeping(.tell, 1, isImplicit: isImplicit)
        case .endTell:
            self.close(.tell)
        case .beginTimeout:
            self.openKeeping(.timeout, 1)
        case .endTimeout:
            self.close(.timeout)
        case .consider:
            self.openKeeping(.consider, 2)
        case .endConsider:
            self.close(.consider)
        case .beginTransaction:
            // The session, or what PushUndefined left when there is none.
            self.openKeeping(.transaction, 1, [.operand, .undefined])
        case .endTransaction:
            self.close(.transaction)
        case let .of(end):
            // What `it` was is kept under the container, which the code of the scope takes (`BCOf`).
            self.take()
            let start = self.stack.count
            self.push(.kept)
            self.open(.of, start: start, endAt: end)
            self.push(.value)
        case .endOf:
            guard let block = self.innermost(.of) else {
                self.find("\(name) ends no scope")
                return
            }
            if self.stack.count != block.floor + 1 || self.stack.last?.isOperand != true {
                self.find("\(name) finds \((self.stack.count - block.floor).values) of its scope on the stack, not one")
            }
            self.cut(to: block.start)
            self.push(.value)
            self.blocks.removeLast()
        // No effect on the stack. `Decompilation` reports a byte without an operation.
        case .matchLiteral, .invalid:
            break
        }
    }

    /**
     True when `MakeObjectAlias` gets the word of a command as its
     property, and no container for it.

     The word of a command can name the target of `copy` or of `set`.
     The compiler then pushes the event identifier of the command as
     the property. It pushes a container only when the source names
     one. `name` gets `PushIt`; the word of a command gets nothing:

     ```
     copy x to name               x, PushIt, PushLiteral 'pnam', MakeObjectAlias, CopyData
     copy x to duplicate          x, PushLiteral «duplicate», MakeObjectAlias, CopyData
     copy x to duplicate of y     x, y, PushLiteral «duplicate», MakeObjectAlias, CopyData
     set {duplicate, y} to x      x, Dup, item 1, PushLiteral «duplicate», MakeObjectAlias, SetData, Pop, …
     ```

     `CopyData` or `SetData` follows, and takes the target and one
     value. So the word is alone when one value is under it, above the
     start of the statement or above a value that `Dup` kept: that
     value is the one that is assigned, not a container. The code is
     then one value short for `MakeObjectAlias`. It is what the
     compiler writes, and the source that is printed compiles back to
     it, so it is no finding.
     */
    func commandIsAlone(_ form: SpecifierForm) -> Bool {
        let count = self.stack.count
        guard
            form == .property,
            self.following == .copyData || self.following == .setData,
            count - self.floor >= 2,
            self.stack[count - 1] == .command,
            self.stack[count - 2].isAssigned
        else {
            return false
        }
        return count - self.floor == 2 || !self.stack[count - 3].isAssigned
    }

    /**
     True when `PushGlobal` reads a global of the language in the place
     of a part of an object: an end of a range, or a side of the test
     of a filter.

     For each such place the compiler makes a copy of the container. A
     part takes the copy as its container. A value that is no part does
     not use the copy, so `Pop` removes it first. For a word like `tab`
     the compiler writes no `Pop`, as for a part, and then it writes
     the global, which takes no container:

     ```
     text 1 thru 3 of x         …, GCSwap, Pop, Push3, MakeObjectAlias
     text 1 thru length of x    …, GCSwap, PushLiteral 'leng', MakeObjectAlias, MakeObjectAlias
     text 1 thru tab of x       …, GCSwap, PushGlobal 'tab ', MakeObjectAlias
     ```

     So the instructions leave one value more than they take. It is
     what the compiler writes, and the source that is printed compiles
     back to it, so it is no finding: the global is counted as a part,
     which takes the copy. The form is known by the instructions
     around it (see `globalStandsForPart`). No other compiled code
     that was seen has `PushGlobal` there: a global of the script,
     whose literal is a name, has its `Pop`, and so has the word
     `return`.

     The system does not take the copy. So this count is right only
     for the code of the compiler. The decompiler checks that the
     global is used as the compiler uses it: see `State.pushGlobal`.
     */
    func globalTakesCopy(_ index: Int, _ word: (Int) -> Bool) -> Bool {
        word(index) && globalStandsForPart(after: self.previous, before: self.following)
    }

    /**
     `PopVariable` and `SetData` set their target at once, from the
     value on top. A reader gives the target the value that ends the
     statement. The two are the same value when the statement ends
     there, or when the value is removed at once (`Pop`: one name of
     `set {a, b} to …`).
     */
    mutating func afterStore() {
        switch self.following {
        case .storeResult, .dup, .pop, .return, .jump, .endTell, .endErrorHandler, .endTransaction, .endConsider, .endTimeout:
            break
        default:
            let next = self.index + 1 < self.instructions.count ? self.instructions[self.index + 1].mnemonic : "nothing"
            self.find("\(self.current.mnemonic) sets its target, and \(next) follows where a compiler ends the statement")
        }
    }

    /**
     `Pop` removes a value of the statement. One more is written at the
     top of a loop without a test, where it removes the value of the
     last pass:

     ```
     LinkRepeat→END  PushUndefined  TOP: Pop  body  Jump→TOP  END:
     ```

     In a pattern, a part whose name is a reference is copied with its
     own `CopyData`. `Pop` then removes what `CopyData` left, and the
     value that `Dup` kept stays for the next part:

     ```
     copy x to {name of y, z}
       x, Dup, item 1, y, 'pnam', MakeObjectAlias, CopyData, Pop
       Dup, item 2, GetData, Clone, PopVariable z, Pop
     ```
     */
    mutating func pop() {
        if var block = self.innermost(.repeat), !block.isTested, self.stack.count == block.floor + 1, self.stack.last == .undefined {
            self.cut(to: block.floor)
            block.isTested = true
            self.blocks[self.blocks.count - 1] = block
            return
        }
        let count = self.stack.count
        let isCopiedPart = self.previous == .copyData && count - self.floor >= 2 && self.stack[count - 1] == .result && self.stack[count - 2] == .copied
        self.take(isCopiedPart ? .result : .operand)
    }

    /**
     `StoreResult` ends a statement: its value goes to `result`. One
     copy of it stays when the statement is the last one of a block,
     and nothing else.
     */
    mutating func storeResult() {
        self.take(.anyValue)
        let extra = self.stack.count - self.floor
        if extra == 1, self.previous == .dup {
            self.leaveResult()
        } else if extra != 0 {
            self.find("StoreResult ends a statement that leaves \(extra.values) on the stack")
        }
    }

    mutating func jump(to target: Int, from offset: Int) {
        guard var block = self.blocks.last else {
            self.find("Jump ends no block")
            return
        }
        if target > offset {
            guard
                block.kind == .if,
                !block.inSecondPart
            else {
                self.find("Jump ends no part of an `if`")
                return
            }
            self.endPart(block, "the first part of an `if`", at: self.index)
            block.endAt = target
            block.firstPartIsLive = self.isLive
            self.blocks[self.blocks.count - 1] = block
        } else {
            guard block.kind == .repeat else {
                self.find("Jump ends no `repeat`")
                return
            }
            if !block.isTested {
                self.find("Jump ends a `repeat` that has no test and no Pop at its top")
            }
            self.endPart(block, "the body of a `repeat`", at: self.index)
        }
        self.isLive = false
    }
}

package extension SpecifierForm {
    /**
     The number of values that `MakeObjectAlias` takes for this form:
     the size the system gives the object (`_UASScriptSize`), without
     its first word.
     */
    var operandCount: Int {
        switch self {
        case .beginning, .end: 1
        case .property, .every, .some, .whose, .before, .after, .middle: 2
        case .index: 3
        case .key, .range: 4
        }
    }
}

private extension Int {
    /** `1 value`, `3 values`. */
    var values: String {
        self == 1 ? "1 value" : "\(self) values"
    }
}

/**
 True for the instructions around a global of the language that
 stands in the place of a part of an object (see
 `StackScan.globalTakesCopy`). The compiler writes it in two places:

 ```
 a first end, a left side      Dup, PushGlobal, GCSwap
 a second end, a right side    GCSwap, PushGlobal, MakeObjectAlias range
                               GCSwap, PushGlobal, MakeComp
 ```

 - `previous`: the instruction before `PushGlobal`.
 - `following`: the instruction after it.
 */
package func globalStandsForPart(after previous: Opcode?, before following: Opcode?) -> Bool {
    switch (previous, following) {
    case (.dup?, .gcSwap?), (.gcSwap?, .makeObjectAlias(form: .range)?), (.gcSwap?, .makeComp?):
        true
    default:
        false
    }
}
