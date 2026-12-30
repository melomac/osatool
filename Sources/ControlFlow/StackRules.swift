import Bytecode
import Extensions

/**
 What a place of the value stack can hold, for the rules that the two
 checks of the stack share: see `ValueStack`. `Slot` and `PathSlot`
 both have these.
 */
protocol ValuePlace {
    static var value: Self { get }
    static var command: Self { get }
    static var undefined: Self { get }
    static var result: Self { get }
    static var next: Self { get }
    static func number(_ value: Int) -> Self
}

extension Slot: ValuePlace {}
extension PathSlot: ValuePlace {}

/**
 The value stack of a check, as the rules of `readPlain` use it.

 The stack is checked two times: in the order the code is read
 (`StackScan`), and on every path a run can take (`PathScan`). Each
 check keeps the stack and the blocks in its own way. But most
 instructions do not look at the blocks: they take values and put one
 back, the same way wherever they are. Their rules are written one
 time, here, for both checks.

 - `take(_ kinds:)`: removes the top place, which must hold one of
   `kinds`, and returns what it held.
 - `take(_ count:)`: removes that many values.
 - `takeCount()`: removes the count that a compiler writes just before
   the instruction, and returns it.
 - `find(_:at:)`: notes a finding about the instruction being read,
   with `nil`.
 */
protocol ValueStack {
    associatedtype Place: ValuePlace

    mutating func push(_ place: Place)
    @discardableResult
    mutating func take(_ kinds: SlotKinds) -> Place
    mutating func take(_ count: Int)
    mutating func takeCount() -> Int
    mutating func find(_ message: String, at place: Int?)
}

extension StackScan: ValueStack {}
extension PathScan: ValueStack {}

extension ValueStack {
    /**
     Reads an instruction that does the same to the value stack
     wherever it is in the code:

     ```
     PushLiteral, Push1, PushTrue, PushIt, PushVariable, …    one value more
     PushUndefined, PushNext                                  the place of a missing value; what `Continue` takes
     MakeList, MakeVector, MakeRecord                         a count, and that many values       →  one value
     Negate, Not, Clone, GetData, ObjectAliasQuote            one value                           →  one value
     Add, Concatenate, Coerce, …                              two values                          →  one value
     MakeComp                                                 the two sides of a test, one for `not`  →  one value
     MessageSend, PositionalMessageSend                       a count, the arguments, the target  →  one value
     Continue, PositionalContinue                             the same, and what PushNext left    →  one value
     DefineProperty                                           one value                           →  the value of the statement
     CopyData                                                 two values                          →  the value of the statement
     ```

     Each check reads any other instruction itself: one that starts or
     ends a block or a statement, and one whose rule looks at the
     instructions around it.

     - `number`: the whole number that a literal of the function is,
       or `nil` for another literal.
     - `command`: true for a literal that is an event identifier, the
       word of a command.
     */
    mutating func readPlain(_ instruction: Instruction, _ number: (Int) -> Int?, _ command: (Int) -> Bool) {
        switch instruction.opcode {
        case let .pushLiteral(index):
            self.push(command(index) ? .command : number(index).map(Place.number) ?? .value)
        case let .pushInteger(value):
            self.push(.number(value))
        case .pushTrue, .pushFalse, .pushEmpty, .pushIt, .pushMe, .pushVariable, .pushParentVariable:
            self.push(.value)
        case .pushUndefined:
            self.push(.undefined)
        case .pushNext:
            self.push(.next)
        case .makeVector, .makeList:
            self.take(self.takeCount())
            self.push(.value)
        case .makeRecord:
            let count = self.takeCount()
            if !count.isMultiple(of: 2) {
                self.find("\(instruction.mnemonic) takes \(count) values, which is not a label and a value for each field", at: nil)
            }
            self.take(count)
            self.push(.value)
        case let .makeComp(index):
            // The byte 67 is `not`, with one test under it.
            self.take(index == 11 ? 1 : 2)
            self.push(.value)
        case .clone, .objectAliasQuote, .not, .negate, .getData:
            self.take(.operand)
            self.push(.value)
        case .binary, .coerce:
            self.take(2)
            self.push(.value)
        case .defineProperty:
            // The value stays, as the value of the statement.
            self.take(.operand)
            self.push(.result)
        case .copyData:
            self.take(2)
            self.push(.result)
        case .messageSend, .positionalMessageSend:
            // The target, the arguments, their count. The count can be any number
            // that a literal holds: the largest one must not stop the program.
            self.take(self.takeCount().addingSaturating(1))
            self.push(.value)
        case .continue, .positionalContinue:
            // The receiver, the arguments, their count, what PushNext left, the direct parameter.
            self.take(.operand)
            self.take(.next)
            self.take(self.takeCount().addingSaturating(1))
            self.push(.value)
        default:
            // An instruction that each check reads itself.
            break
        }
    }
}
