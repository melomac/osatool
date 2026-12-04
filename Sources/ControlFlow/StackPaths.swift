import Bytecode
import Extensions

/**
 What one place of the stack holds while the paths of a function are
 followed: the values, and what the blocks keep there.
 */
enum PathSlot: Equatable {
    /** A value that an instruction can take. */
    case value
    /** A whole number written in the code: a count is one. */
    case number(Int)
    /** A value that `Dup` copied, under its copy: see `Slot.copied`. */
    case copied
    /** A literal that is an event identifier: the word of a command (see `StackScan.commandIsAlone`). */
    case command
    /** What `PushUndefined` pushes: the place of a value that is missing. */
    case undefined
    /** The value that a finished statement, or a block, leaves. */
    case result
    /** What `PushNext` pushes, for the `Continue` after it. */
    case next
    /** What an error leaves for `HandleError`. */
    case error
    /** A value that a block holds until it ends: the target of a `tell`, the count of a loop. */
    case held
    /** What `Of` keeps under its scope. */
    case scope
    /** The frame of a block, with the place where the run goes on when it is unlinked. */
    case frame(FrameKind, resume: Int?)

    var isOperand: Bool {
        switch self {
        case .value, .number, .copied, .command: true
        default: false
        }
    }

    /** True for what a statement leaves or takes: a value, or the place of one. */
    var isValueLike: Bool {
        switch self {
        case .value, .number, .copied, .command, .undefined, .result: true
        default: false
        }
    }

    /** True for a value that `CopyData` or `SetData` can take as the value to assign: see `Slot.isAssigned`. */
    var isAssigned: Bool {
        self.isOperand && self != .copied
    }

    /** What `Dup` leaves for a value: the value that stays, and its copy on top. */
    var duplicated: (kept: PathSlot, copy: PathSlot) {
        switch self {
        case .value, .copied: (.copied, .value)
        default: (self, self)
        }
    }

    /**
     What a place holds when two paths come to one instruction with
     `self` and with `other` there, or `nil` when the two cannot be the
     same place.

     ```
     2, 3                a value          the two sides of an `and`
     a value, undefined  a result         the two parts of an `if`: no instruction takes it for a value
     a value, held       held             the count of a loop, at its first pass and at the next ones
     ```
     */
    func joined(with other: PathSlot) -> PathSlot? {
        if self == other {
            return self
        }
        if self.isOperand, other.isOperand {
            return .value
        }
        if (self == .held && other.isOperand) || (other == .held && self.isOperand) {
            return .held
        }
        if self.isValueLike, other.isValueLike {
            return .result
        }
        return nil
    }
}

/** One place of a stack, with the places under it. Two paths share what they have in common. */
final class PathNode {
    let slot: PathSlot
    let below: PathNode?
    /** The number of places, this one counted. */
    let depth: Int

    init(_ slot: PathSlot, below: PathNode?) {
        self.slot = slot
        self.below = below
        self.depth = (below?.depth ?? 0) + 1
    }
}

/** How many places a stack can have on one path. Real code has a few tens; a loop of pushes has no end. */
let maximumPathDepth = 4096

/**
 Follows the value stack along every path a run of the code can take,
 and returns each place where it is not used as a compiler does.

 `stackFindings` does this for code that has the shape of compiled
 code, in the order it is read, with the blocks that the shape gives.
 This is for the other code: its jumps are followed like `flowGraph`
 follows them, and the blocks are the frames that the instructions put
 on the stack themselves, as the system keeps them:

 ```
 LinkRepeat            frame                      the frame, with where the loop ends
 Push2, Push1, …       frame | 2 | 1 | undefined
 RepeatNTimes          frame | held | held        the loop goes on
                       result                     it ends: the run goes to the place the frame names
 ```

 What is found is the same as in `stackFindings`: an instruction that
 takes what is not a value, or more than the code put on the stack; a
 count that is not written in the code; a statement that ends with
 values left; a block that ends with more or less than its one value.
 One more thing can be found here: two paths that come to one
 instruction with stacks of different sizes.

 Where two paths meet, a place holds what is true on both (see
 `PathSlot.joined`), and the code after it is read again when that
 changes. A stack is a chain that paths share, so that the work stays
 in proportion to the size of the code; it is stopped after a number of
 steps that only code made for it reaches.

 - `command`: true for a literal that is an event identifier, the word
   of a command (see `StackScan.commandIsAlone`).
 - `word`: true for a literal that is a code and not a name:
   `PushGlobal` reads a global of the language with it (see
   `StackScan.globalTakesCopy`).
 - `number`: the whole number that a literal of the function is, or
   `nil` for another literal.
 */
package func stackPathFindings(
    _ code: [UInt8], command: (Int) -> Bool = { _ in false }, word: (Int) -> Bool = { _ in false }, number: (Int) -> Int?,
) -> [Finding] {
    var scan = PathScan(code: code)
    scan.run(number, command, word)
    return scan.findings.listed
}

struct PathScan {
    let code: [UInt8]
    var seen: [Bool]
    /** The stack with which the instruction at each address runs: what is true on every path found so far. */
    var stacks: [PathNode?]
    var findings = FindingList()
    /** The addresses that have a finding: one is enough for each. */
    var reported: Set<Int> = []
    /** The instruction being read, and the stack it has changed so far. */
    var current: Instruction
    var top: PathNode?
    /** False once the instruction met something it cannot go on from: its path stops there. */
    var goesOn = true
    /**
     How many more places of a stack can be looked at, one by one. Most
     instructions look at the top. The ones that look under it, and two
     paths that meet with stacks they do not share, cost one for each
     place: code made for it could ask for the whole depth at each
     instruction.
     */
    var work: Int

    init(code: [UInt8]) {
        self.code = code
        self.seen = [Bool](repeating: false, count: code.count)
        self.stacks = [PathNode?](repeating: nil, count: code.count)
        self.current = Instruction(offset: 0, byte: 0, opcode: .invalid)
        self.work = 64 * code.count + (1 << 20)
    }

    /**
     Notes a finding. One about the instruction being read (no
     `offset`) also ends its path: the stack is not known after it, and
     following it would find the same thing again at each place.
     */
    mutating func find(_ message: String, at offset: Int? = nil) {
        let place = offset ?? self.current.offset
        if offset == nil {
            self.goesOn = false
        }
        if self.reported.insert(place).inserted {
            self.findings.add(Finding(.stack, at: place, message))
        }
    }

    // MARK: - The stack

    mutating func push(_ slot: PathSlot) {
        if let top = self.top, top.depth >= maximumPathDepth {
            self.find("more than \(maximumPathDepth) values are on the stack on one path: it is not followed further")
            return
        }
        self.top = PathNode(slot, below: self.top)
    }

    /**
     Removes the top place for the instruction being read. It must
     hold one of `kinds`. What a block keeps is not removed.

     - Returns: what the place held, or `.value` when nothing was taken.
     */
    @discardableResult
    mutating func take(_ kinds: SlotKinds = .operand) -> PathSlot {
        let name = self.current.mnemonic
        guard let node = self.top else {
            self.find("\(name) takes a value that the code did not put on the stack")
            return .value
        }
        switch node.slot {
        case .value, .number, .copied, .command:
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
        case .error, .held, .scope, .frame:
            self.find("\(name) takes a value that the code did not put on the stack, under what a block keeps there")
            return .value
        }
        self.top = node.below
        return node.slot
    }

    mutating func take(_ count: Int) {
        for _ in 0 ..< count {
            let before = self.top
            self.take()
            // Nothing was taken: a count far above the stack is told once.
            if self.top === before {
                return
            }
        }
    }

    mutating func takeCount() -> Int {
        guard
            case let .number(count)? = self.top?.slot,
            count >= 0
        else {
            if self.top?.slot.isValueLike == true {
                self.take(.anyValue)
                self.find("\(self.current.mnemonic) takes its count from a value that is not a number written in the code")
            } else {
                self.take()
            }
            return 0
        }
        self.take()
        return count
    }

    /** The instruction after the one being read, or `nil` at the end of the code. */
    var following: Opcode? {
        let next = self.current.end
        return self.code.indices.contains(next) ? decodeInstruction(self.code, at: next).opcode : nil
    }

    /**
     True when the instruction after the one being read is a global of
     the language. After `Dup` or `GCSwap`, such a global takes the
     copy that is on top: see `StackScan.globalTakesCopy`. Here the
     instruction before is not known, so the copy is taken one
     instruction early.
     */
    func globalTakesCopy(_ word: (Int) -> Bool) -> Bool {
        let next = self.current.end
        guard self.code.indices.contains(next) else {
            return false
        }
        let global = decodeInstruction(self.code, at: next)
        guard case let .pushGlobal(index) = global.opcode, word(index) else {
            return false
        }
        let after = self.code.indices.contains(global.end) ? decodeInstruction(self.code, at: global.end).opcode : nil
        return globalStandsForPart(after: self.current.opcode, before: after)
    }

    /**
     True when `MakeObjectAlias` gets the word of a command as its
     property, and no container for it: see `StackScan.commandIsAlone`.
     Here the start of the statement is what is under its values: a
     frame, what a block holds, or nothing.
     */
    var commandIsAlone: Bool {
        guard
            self.following == .copyData || self.following == .setData,
            self.top?.slot == .command,
            let value = self.top?.below,
            value.slot.isAssigned
        else {
            return false
        }
        return value.below?.slot.isAssigned != true
    }

    /** The number of values, and of places of values, above what the newest block keeps. */
    var loose: Int {
        var count = 0
        var node = self.top
        while let current = node, current.slot.isValueLike {
            count += 1
            node = current.below
        }
        return count
    }

    /** Counts `places` looked at: see `work`. */
    mutating func spend(_ places: Int) {
        self.work -= places
    }

    // MARK: - Blocks

    /**
     Puts the frame of a block on the stack, above the `count` values
     that were pushed for it, which it holds until it ends.
     */
    mutating func link(_ kind: FrameKind, holding count: Int, _ kinds: SlotKinds = .operand, resume: Int? = nil) {
        for _ in 0 ..< count {
            self.take(kinds)
        }
        for _ in 0 ..< count {
            self.push(.held)
        }
        self.push(.frame(kind, resume: resume))
    }

    /**
     `EndTell` and the like. The system finds the frame at a fixed
     distance under the top, with one value above it; the frame and
     what the block held go, and the value stays.

     - Returns: false when the stack is not that. The system then reads
       what is not a frame, and nothing is followed from there.
     */
    mutating func unlink(_ kind: FrameKind, holding count: Int) -> Bool {
        let name = self.current.mnemonic
        let loose = self.loose
        self.spend(2 * loose)
        var node = self.top
        for _ in 0 ..< loose {
            node = node?.below
        }
        guard case .frame(kind, _)? = node?.slot else {
            // `flowGraph` tells of an end that is not the one of the newest block.
            return false
        }
        guard
            loose == 1,
            let value = self.top?.slot
        else {
            self.find("\(name) ends a block with \(loose.values) on the stack, where a compiler leaves one")
            return false
        }
        var under = node?.below
        for _ in 0 ..< count {
            guard under?.slot == .held else {
                self.find("\(name) ends a block that does not hold what it was given")
                return false
            }
            under = under?.below
        }
        self.top = under
        self.push(value)
        return true
    }

    /** The newest `repeat` frame, with what is under it: where `Exit` leads. */
    mutating func nearestRepeat() -> (resume: Int?, below: PathNode?)? {
        var node = self.top
        while let current = node {
            self.spend(1)
            if case let .frame(.repeat, resume) = current.slot {
                return (resume, current.below)
            }
            node = current.below
        }
        return nil
    }

    /**
     The test of a loop. Above the frame are the values of the loop,
     then the value of the last pass, or what `PushUndefined` left
     before the first one.

     - Returns: the stack when the loop ends, and where the run goes
       on, or `nil` when the stack is not the one of a loop.
     */
    mutating func loopTest(values: Int, index: Bool, condition: Bool) -> (stack: PathNode?, resume: Int?)? {
        let name = self.current.mnemonic
        if condition {
            self.take()
        }
        // The frame is at a fixed distance under the top: the value of the last pass, the values of the loop.
        var node = self.top?.below
        var kept: [PathSlot] = []
        for _ in 0 ..< values {
            kept.append(node?.slot ?? .scope)
            node = node?.below
        }
        guard
            let last = self.top,
            case let .frame(.repeat, resume)? = node?.slot
        else {
            // `flowGraph` tells of a test that runs with no loop started. With more
            // values than those of the loop, the frame is not where the system looks for it.
            if self.loose > values + 1 {
                self.find("\(name) finds \(self.loose.values) on the stack, more than its loop has")
            }
            return nil
        }
        guard last.slot == .undefined || last.slot == .result else {
            self.find("\(name) finds no value of the last pass, and no PushUndefined, on the stack")
            return nil
        }
        guard kept.allSatisfy({ $0.isOperand || $0 == .held }) else {
            self.find("\(name) finds the values of its loop missing")
            return nil
        }
        // The index is the value pushed last. It is the 1 that a compiler writes, until the loop holds it.
        if index, let first = kept.first, first != .held, first != .number(1) {
            self.find("\(name) starts from an index that is not the number 1")
        }
        let frame = node
        self.top = frame
        for _ in 0 ..< values {
            self.push(.held)
        }
        return (PathNode(.result, below: frame?.below), resume)
    }

    // MARK: - Paths

    /**
     What two paths have in common at one instruction: `known` is the
     stack found so far, `other` the one of a new path.

     - Returns: the stack to read the instruction again with, or `nil`
       when nothing changed, or when the two cannot be told as one.
     */
    mutating func join(_ known: PathNode?, _ other: PathNode?, at offset: Int) -> PathNode?? {
        if known === other {
            return nil
        }
        let depths = (known?.depth ?? 0, other?.depth ?? 0)
        guard depths.0 == depths.1 else {
            // With other blocks open, `flowGraph` tells it.
            self.spend(depths.0 + depths.1)
            if self.frameCount(known) == self.frameCount(other) {
                self.find("two paths reach this instruction with \(depths.0.values) on the stack, and with \(depths.1)", at: offset)
            }
            return nil
        }
        var joined: [PathSlot] = []
        var changed = false
        var left = known
        var right = other
        while let a = left, let b = right, a !== b {
            self.spend(1)
            guard let slot = a.slot.joined(with: b.slot) else {
                if !a.slot.isFrame, !b.slot.isFrame {
                    self.find("two paths reach this instruction with other things on the stack", at: offset)
                }
                return nil
            }
            changed = changed || slot != a.slot
            joined.append(slot)
            left = a.below
            right = b.below
        }
        guard changed else {
            return nil
        }
        var top = left
        for slot in joined.reversed() {
            top = PathNode(slot, below: top)
        }
        return .some(top)
    }

    func frameCount(_ stack: PathNode?) -> Int {
        var count = 0
        var node = stack
        while let current = node {
            if current.slot.isFrame {
                count += 1
            }
            node = current.below
        }
        return count
    }

    mutating func run(_ number: (Int) -> Int?, _ command: (Int) -> Bool, _ word: (Int) -> Bool) {
        // The places still to read, each with the stack of the path that leads to it.
        var waiting: [(offset: Int, stack: PathNode?)] = self.code.isEmpty ? [] : [(0, nil)]
        // A place is read again when a path changes what is known of its stack: this has an end, which
        // is far for code made to be slow. Real code needs about one step for each instruction.
        var steps = 16 * self.code.count + 1024
        while let (offset, stack) = waiting.popLast() {
            if self.seen[offset] {
                guard case let .some(joined) = self.join(self.stacks[offset], stack, at: offset) else {
                    continue
                }
                self.stacks[offset] = joined
            } else {
                self.seen[offset] = true
                self.stacks[offset] = stack
            }
            steps -= 1
            if steps < 0 || self.work < 0 {
                self.find("the stack is followed for too long: the rest of the code is not checked", at: offset)
                return
            }
            let instruction = decodeInstruction(self.code, at: offset)
            if instruction.missingOperands > 0 {
                continue
            }
            self.current = instruction
            self.top = self.stacks[offset]
            self.goesOn = true
            for (target, stack) in self.read(instruction, number, command, word) where self.goesOn && self.code.indices.contains(target) {
                waiting.append((target, stack))
            }
        }
    }

    /**
     Applies one instruction to the stack in `top`, and returns where
     it leads, each place with the stack on arrival. The effect of each
     one is that of its `BC…` function in AppleScript.framework.
     */
    mutating func read(
        _ instruction: Instruction, _ number: (Int) -> Int?, _ command: (Int) -> Bool, _ word: (Int) -> Bool,
    ) -> [(Int, PathNode?)] {
        let name = instruction.mnemonic
        let next = instruction.end
        switch instruction.opcode {
        // Values
        case let .pushLiteral(index):
            self.push(command(index) ? .command : number(index).map(PathSlot.number) ?? .value)
        case let .pushInteger(value):
            self.push(.number(value))
        case .pushTrue, .pushFalse, .pushEmpty, .pushIt, .pushMe, .pushVariable, .pushGlobal, .pushParentVariable:
            self.push(.value)
        case .pushUndefined:
            self.push(.undefined)
        case .pushNext:
            self.push(.next)
        case .popVariable, .popGlobal, .popParentVariable:
            // The variable takes the value on top, which stays there.
            let slot = self.take()
            self.push(slot)
        case .dup:
            // The last statement of a block keeps a copy of its value: that one can be any value.
            let slot = self.take(self.following == .storeResult ? .anyValue : .operand).duplicated
            self.push(slot.kept)
            // A global of the language takes the copy, which is then not counted.
            if !self.globalTakesCopy(word) {
                self.push(slot.copy)
            }
        case .gcSwap:
            let above = self.take()
            let under = self.take()
            self.push(above)
            if !self.globalTakesCopy(word) {
                self.push(under)
            }
        case .pop:
            // A value of the statement, or the value of the last pass at the top of a loop without a test.
            self.take(.anyValue)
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
            self.take(form == .property && self.commandIsAlone ? 1 : form.operandCount)
            self.push(.value)
        case let .makeComp(index):
            self.take(index == 11 ? 1 : 2)
            self.push(.value)
        case .clone, .objectAliasQuote, .not, .negate, .getData:
            self.take()
            self.push(.value)
        case .binary, .coerce:
            self.take(2)
            self.push(.value)
        case let .and(target), let .or(target):
            // The left side stays on the way of the jump, and goes on the other one.
            self.take()
            let without = self.top
            self.push(.value)
            return [(target, self.top), (next, without)]
        case .defineActor:
            self.take([.operand, .undefined])
            self.take([.operand, .undefined])
            self.push(.value)
        case .defineProcedure, .defineClosure:
            self.push(.result)
        case .defineProperty:
            self.take()
            self.push(.result)
        // Statements
        case .setData:
            self.take(2)
            self.push(.value)
        case .copyData:
            self.take(2)
            self.push(.result)
        case .storeResult:
            // The value goes to `result`. One copy of it can stay: the value of the block.
            self.take(.anyValue)
            let left = self.loose
            self.spend(left)
            if left == 1, let node = self.top {
                self.top = PathNode(.result, below: node.below)
            } else if left > 1 {
                self.find("StoreResult ends a statement that leaves \(left.values) on the stack")
            }
        case .getResult:
            self.push(.result)
        case .return:
            // Code with no statement at all is one `Return`, which takes no value.
            if instruction.offset > 0 || self.top != nil {
                self.take(.anyValue)
                let left = self.loose
                self.spend(left)
                if left > 0 {
                    self.find("\(name) leaves \(left.values) of its statement on the stack")
                }
            }
            return []
        case .error:
            // me, a label and a value for each part, their count, the message.
            self.take([.operand, .undefined])
            self.take(self.takeCount())
            self.take()
            return []
        case .exit:
            // The frames up to the nearest loop go, with all that is above them.
            guard let loop = self.nearestRepeat(), let resume = loop.resume else {
                return []
            }
            return [(resume, PathNode(.result, below: loop.below))]
        // Calls
        case .messageSend, .positionalMessageSend:
            self.take(self.takeCount().addingSaturating(1))
            self.push(.value)
        case .continue, .positionalContinue:
            self.take()
            self.take(.next)
            self.take(self.takeCount().addingSaturating(1))
            self.push(.value)
        // Blocks
        case let .testIf(target):
            self.take()
            return [(target, self.top), (next, self.top)]
        case let .jump(target):
            return [(target, self.top)]
        case let .linkRepeat(end):
            self.link(.repeat, holding: 0, resume: end)
        case .repeatNTimes, .repeatWhile, .repeatUntil, .repeatInRange, .repeatInCollection:
            let ended: (stack: PathNode?, resume: Int?)? = switch instruction.opcode {
            case .repeatNTimes: self.loopTest(values: 2, index: true, condition: false)
            case .repeatInRange: self.loopTest(values: 3, index: false, condition: false)
            case .repeatInCollection: self.loopTest(values: 3, index: true, condition: false)
            default: self.loopTest(values: 0, index: false, condition: true)
            }
            // With another stack than the one of a loop, the system reads what is not a frame: nothing is followed.
            guard let ended, let resume = ended.resume else {
                return []
            }
            return [(next, self.top), (resume, ended.stack)]
        case let .errorHandler(handler):
            // An error in the block takes the frame away, and leaves what `HandleError` reads.
            let onError = PathNode(.error, below: self.top)
            self.link(.try, holding: 0, resume: handler)
            return [(next, self.top), (handler, onError)]
        case let .endErrorHandler(end):
            return self.unlink(.try, holding: 0) ? [(end, self.top)] : []
        case .handleError:
            if self.top?.slot == .error {
                self.top = self.top?.below
            } else {
                self.find("\(name) is not where an error leads")
            }
        case .tell:
            self.link(.tell, holding: 1)
        case .endTell:
            guard self.unlink(.tell, holding: 1) else {
                return []
            }
        case .beginTimeout:
            self.link(.timeout, holding: 1)
        case .endTimeout:
            guard self.unlink(.timeout, holding: 1) else {
                return []
            }
        case .consider:
            self.link(.considerations, holding: 2)
        case .endConsider:
            guard self.unlink(.considerations, holding: 2) else {
                return []
            }
        case .beginTransaction:
            self.link(.transaction, holding: 1, [.operand, .undefined])
        case .endTransaction:
            guard self.unlink(.transaction, holding: 1) else {
                return []
            }
        case .of:
            // What `it` was is kept under the container, which the code of the scope takes.
            self.take()
            self.push(.scope)
            self.push(.value)
        case .endOf:
            let before = self.top
            self.take()
            if self.top?.slot == .scope {
                self.top = self.top?.below
                self.push(.value)
            } else {
                self.top = before
                self.find("\(name) finds \(self.loose.values) of its scope on the stack, not one")
            }
        case .invalid where (119 ... 127).contains(instruction.byte):
            // The system has no operation for these bytes: the run stops.
            return []
        // No effect on the stack.
        case .endDefineActor, .matchLiteral, .invalid:
            break
        }
        return [(next, self.top)]
    }
}

private extension PathSlot {
    var isFrame: Bool {
        if case .frame = self {
            return true
        }
        return false
    }
}

private extension Int {
    /** `1 value`, `3 values`. */
    var values: String {
        self == 1 ? "1 value" : "\(self) values"
    }
}
