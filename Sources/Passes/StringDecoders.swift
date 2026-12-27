import AST
import Extensions

/**
 The allowance of the pass for the text that it copies.

 A few lines can make a very long text, because each line can use the
 text of the line before twice:

 ```
 set a to "aaaaaaaa"
 set b to a & a
 set c to b & b          the text is twice as long at each line
 ```

 So each copy of a known text takes its size from this allowance, in
 bytes of UTF-8: the text of a variable that is put in a chain of `&`,
 and the text whose code points a handler changes. When the allowance
 is used up, the variable or the call stays in the output as it is
 written. Texts that the code writes side by side take nothing: their
 sum is not larger than the file.
 */
final class StringBudget {
    /** The bytes that the pass can still copy: 16 MiB at the start. */
    var remaining = 1 << 24

    /**
     Takes `count` bytes from the allowance.

     - Returns: false when fewer bytes remain. Nothing is taken then.
     */
    func take(_ count: Int) -> Bool {
        guard count <= self.remaining else {
            return false
        }
        self.remaining -= count
        return true
    }
}

/**
 The whole number that an expression gives, when the pass can prove it.

 Only the forms that a handler needs to build text are read: a code
 point, or the number that is added to each code point.

 ```
 104                 a whole number written in the code
 n                   a variable with a known whole number: see `StringBinding`
 -n                  the opposite of such a number
 a + b, a - b        a sum, a difference
 ASCII number "~"    the number of one character of ASCII, when `asciiNumbers` is true
 ```

 Each step must fit in a signed integer of 32 bits, as in AppleScript,
 which gives a real number beyond that range:

 ```
 536870911 + 1       536870912, an integer
 2147483647 + 1      2.147483648E+9, a real number
 ```

 A real number is not read, and a text is not read as a number: the
 system rounds the first and converts the second, and the pass does
 not copy these rules.

 The answers were checked with `osascript`, on small scripts that only
 compute numbers.

 - `facts`: what is known about the variables. With none, only a
   constant expression is read.
 - `asciiNumbers`: true to read the command `ASCII number` too (see
   `CommandCall.asciiNumber`). The caller knows that no handler of
   the file answers the command: see `SharedNames.ownCommands`.
 - Returns: nil for every other expression, and when a step does not fit.
 */
func stringInteger(_ expression: any Expr?, _ facts: [String: StringBinding] = [:], asciiNumbers: Bool = false) -> Int32? {
    switch expression {
    case let number as NumberLiteral where !number.isReal:
        return Int32(exactly: number.integer)
    case let variable as Variable:
        guard case let .integer(value) = facts[variable.name.variableKey] else {
            return nil
        }
        return value
    case let node as Unary where node.op == .negate:
        guard let value = stringInteger(node.value, facts, asciiNumbers: asciiNumbers) else {
            return nil
        }
        return Int32(exactly: -Int64(value))
    case let node as Binary where node.op == .add || node.op == .subtract:
        guard
            let left = stringInteger(node.left, facts, asciiNumbers: asciiNumbers),
            let right = stringInteger(node.right, facts, asciiNumbers: asciiNumbers)
        else {
            return nil
        }
        return Int32(exactly: node.op == .add ? Int64(left) + Int64(right) : Int64(left) - Int64(right))
    case let call as CommandCall where asciiNumbers:
        return call.asciiNumber
    default:
        return nil
    }
}

extension CommandCall {
    /**
     The character that `ASCII character n` gives, when the command is
     sent to the script itself and `n` is a known whole number from 0
     to 127. No other number is read.
     */
    func asciiCharacter(_ facts: [String: StringBinding]) -> String? {
        guard
            self.isScriptCommand("sysontoc"),
            self.arguments.count == 1,
            let argument = self.arguments[0] as? DirectArgument,
            let number = stringInteger(argument.value, facts),
            (0 ... 127).contains(number)
        else {
            return nil
        }
        return String(Unicode.Scalar(UInt8(number)))
    }

    /**
     The number that `ASCII number "~"` gives, when the command is
     sent to the script itself and its value is one character of ASCII
     written in the code: the code point of the character.

     No other text is read. The command gives the number of the first
     character of a longer text, 0 for `""`, and the number of the
     character in Mac OS Roman for a character that is not ASCII:

     ```
     ASCII number "~"        126
     ASCII number "AB"       65
     ASCII number ""         0
     ASCII number "é"        142
     ```

     The answers were checked with `osascript`.
     */
    var asciiNumber: Int32? {
        guard
            self.isScriptCommand("sysocton"),
            self.arguments.count == 1,
            let argument = self.arguments[0] as? DirectArgument,
            let text = argument.value as? StringLiteral,
            text.value.unicodeScalars.count == 1,
            let scalar = text.value.unicodeScalars.first,
            scalar.isASCII
        else {
            return nil
        }
        return Int32(scalar.value)
    }
}

/**
 What a handler adds to each code point before it makes the character.

 ```
 character id n                  nothing
 character id (n + 3)            a number written in the handler
 character id (n - shift)        the second parameter of the handler
 ```

 `n` is the variable of the loop, and it is on the left. No other
 arithmetic is read. The number is found one time for a call, not one
 time for each item.
 */
enum StringShift {
    /** A number written in the handler. It is 0 when the handler adds nothing. */
    case fixed(Int64)
    /** The second parameter of the handler. It is subtracted when `subtract` is true. */
    case parameter(subtract: Bool)

    /**
     Reads the expression that the handler makes a character from.

     - `item`: the key of the variable of the loop.
     - `parameter`: the key of the second parameter of the handler,
       when it has one. The handler must then use it.
     - Returns: nil when the expression has another form.
     */
    init?(_ expression: any Expr?, item: String, parameter: String?) {
        if expression.variableKey == item, parameter == nil {
            self = .fixed(0)
            return
        }
        guard
            let op = expression as? Binary,
            op.op == .add || op.op == .subtract,
            op.left.variableKey == item
        else {
            return nil
        }
        let subtract = op.op == .subtract
        if let parameter {
            guard op.right.variableKey == parameter else {
                return nil
            }
            self = .parameter(subtract: subtract)
        } else {
            guard let amount = stringInteger(op.right) else {
                return nil
            }
            self = .fixed(subtract ? -Int64(amount) : Int64(amount))
        }
    }

    /**
     The number to add to each code point, for one call.

     - `arguments`: the arguments of the call. Their count must be the
       count of the parameters of the handler.
     - Returns: nil when the second argument is not a known whole number.
     */
    func offset(_ arguments: [any Expr?], _ facts: [String: StringBinding]) -> Int64? {
        switch self {
        case let .fixed(amount):
            return arguments.count == 1 ? amount : nil
        case let .parameter(subtract):
            guard
                arguments.count == 2,
                let amount = stringInteger(arguments[1], facts)
            else {
                return nil
            }
            return subtract ? -Int64(amount) : Int64(amount)
        }
    }
}

/**
 What a handler does to the number of each character, in the form
 `StringDecoder.asciiCodes`: it adds a number, then it adds another
 one when the result is under a limit, or over one.

 ```
 set m to n - 8              add -8
 if m < 32 then              under 32: add 95
     set m to m + 95
 end if
 ```

 Each number is a constant expression (see `stringInteger`). It can
 name a constant that the handler sets before its loop, and the
 second parameter of the handler:

 ```
 set span to (ASCII number "~") - (ASCII number " ") + 1         95
 ```

 The expressions are kept as they are written. Their numbers are
 found one time for a call, not one time for each character: see
 `numbers`.

 The form is made of two commands, `ASCII number` and `ASCII
 character`. A handler of the file can answer a command in place of
 the system, so a file with a handler for one of the two has no
 handler of this form: see `SharedNames.ownCommands`.
 */
struct StringSteps {
    /** One statement that changes the number of a character. */
    struct Step {
        /**
         The test of the `if` block around the statement: `<`, `>`,
         `≤` or `≥`, with the number on the left. It is nil for a
         statement that always runs.
         */
        var test: BinaryKind?
        /** The limit of the test: its right side. */
        var limit: any Expr?
        /** What is added to the number, or subtracted from it when `subtract` is true. */
        var amount: any Expr?
        /** True for `m - x`, false for `m + x`. */
        var subtract: Bool
    }

    /** A step with its numbers, for one call. */
    struct Numbers {
        /** The test of the step: see `Step.test`. */
        var test: BinaryKind?
        /** The limit of the test. It is 0, and not used, for a step with no test. */
        var limit: Int64
        /** What the step adds to the number. It is under 0 for a step that subtracts. */
        var amount: Int64
    }

    /** The key of the second parameter of the handler, when it has one. */
    var parameter: String?
    /** The constants that the handler sets before its loop, in the order of the code: the key of each name, and its value. */
    var constants: [(key: String, value: any Expr?)]
    /** The steps, in the order of the code: 16 at most, so that the work for one character has a limit. */
    var steps: [Step]

    /**
     Reads the body of a handler of this form:

     ```
     on unshift(source)
         set out to ""
         set span to 95                               constants: zero or more
         repeat with i from 1 to length of source
             set c to character i of source
             try                                      the block is optional
                 set n to ASCII number c
                 set m to n - 8                       steps: zero or more
                 if m < 32 then
                     set m to m + span
                 end if
                 set out to out & (ASCII character m)
             on error
                 set out to out & c                   or nothing
             end try
         end repeat
         return out
     end unshift
     ```

     A step sets a variable from the one that holds the number, or
     sets that variable again. An `if` block has one statement and no
     `else`. Every name that the handler sets is a local, and no name
     is used for two things.

     - `body`: the statements of the handler, without the comments.
     - `parameters`: the keys of the parameters of the handler: one or two.
     - `members`: the keys of the names of the script: see `StringDecoder.init`.
     - `ambiguous`: the keys that are those of two names of the file: see `SharedNames.ambiguousKeys`.
     - Returns: nil when the body has another form.
     */
    init?(_ body: [any Stmt], parameters: [String], members: Set<String>, ambiguous: Set<String>) {
        let input = parameters[0]
        guard
            body.count >= 3,
            let start = body[0] as? SetStmt,
            let out = start.target.variableKey,
            (start.value as? StringLiteral)?.value.isEmpty == true,
            let loop = body[body.count - 2] as? Repeat,
            loop.kind == .range,
            !loop.variable.isEmpty,
            loop.variableCode == nil,
            stringInteger(loop.from) == 1,
            loop.by == nil || stringInteger(loop.by) == 1,
            loop.to.isProperty("length", of: input),
            (body.last as? Return)?.value.variableKey == out
        else {
            return nil
        }
        let index = loop.variable.variableKey
        var constants: [(key: String, value: any Expr?)] = []
        for statement in body[1 ..< body.count - 2] {
            guard
                let line = statement as? SetStmt,
                let key = line.target.variableKey
            else {
                return nil
            }
            constants.append((key, line.value))
        }

        var lines = loop.body.codeForDecoder
        guard
            let first = lines.first as? SetStmt,
            let character = first.target.variableKey,
            first.value.isCharacter(at: index, of: input)
        else {
            return nil
        }
        lines.removeFirst()
        // The names that have one use each: a constant has another name, and a step sets no one of them.
        let single = parameters + [out, index, character]
        let fixed = single + constants.map(\.key)
        guard
            Set(single).count == single.count,
            Set(single).isDisjoint(with: constants.map(\.key)),
            members.isDisjoint(with: fixed.dropFirst(parameters.count)),
            ambiguous.isDisjoint(with: fixed)
        else {
            return nil
        }
        // With a character of ASCII and a result from 0 to 127, no statement of the
        // form fails: a `try` block around them catches nothing. See `decoded`.
        if lines.count == 1, let block = lines[0] as? Try {
            let caught = block.errorBody.codeForDecoder
            guard
                block.names.isEmpty,
                caught.isEmpty || (caught.onlyAssignment?.appended(to: out)).variableKey == character
            else {
                return nil
            }
            lines = block.body.codeForDecoder
        }
        guard
            lines.count >= 2,
            let read = lines.first as? SetStmt,
            var number = read.target.variableKey,
            (read.value as? CommandCall)?.isASCIICommand("sysocton", of: character) == true,
            let last = lines.last as? SetStmt,
            let made = last.appended(to: out) as? CommandCall
        else {
            return nil
        }
        var steps: [Step] = []
        var names = [number]
        for line in lines.dropFirst().dropLast() {
            var test: BinaryKind?
            var limit: any Expr?
            var change = line as? SetStmt
            if let block = line as? If {
                guard
                    block.else.codeForDecoder.isEmpty,
                    let condition = block.condition as? Binary,
                    [.less, .greater, .lessEqual, .greaterEqual].contains(condition.op),
                    condition.left.variableKey == number,
                    let only = block.then.codeForDecoder.onlyAssignment,
                    only.target.variableKey == number
                else {
                    return nil
                }
                (test, limit, change) = (condition.op, condition.right, only)
            }
            guard
                let change,
                let target = change.target.variableKey,
                let sum = change.value as? Binary,
                sum.op == .add || sum.op == .subtract,
                sum.left.variableKey == number
            else {
                return nil
            }
            steps.append(Step(test: test, limit: limit, amount: sum.right, subtract: sum.op == .subtract))
            number = target
            names.append(target)
        }
        guard
            steps.count <= 16,
            made.isASCIICommand("sysontoc", of: number),
            Set(names).isDisjoint(with: fixed),
            members.isDisjoint(with: names),
            ambiguous.isDisjoint(with: names)
        else {
            return nil
        }
        self.parameter = parameters.count == 2 ? parameters[1] : nil
        self.constants = constants
        self.steps = steps
        // The numbers must be constant expressions. A second parameter is a number that only a call gives.
        guard self.numbers(parameter: 0) != nil else {
            return nil
        }
    }

    /**
     The numbers of the steps, for one call.

     - `arguments`: the arguments of the call. Their count must be the
       count of the parameters of the handler.
     - Returns: nil when the second argument is not a known whole
       number, and when a number does not fit: see `stringInteger`.
     */
    func numbers(_ arguments: [any Expr?], _ facts: [String: StringBinding]) -> [Numbers]? {
        guard self.parameter != nil else {
            return arguments.count == 1 ? self.numbers(parameter: 0) : nil
        }
        guard
            arguments.count == 2,
            let value = stringInteger(arguments[1], facts)
        else {
            return nil
        }
        return self.numbers(parameter: value)
    }

    /** The numbers of the steps, when the second parameter of the handler has the value `parameter`. */
    private func numbers(parameter value: Int32) -> [Numbers]? {
        // The names of the handler only: a constant is not read from a variable of the caller.
        var known: [String: StringBinding] = [:]
        if let parameter = self.parameter {
            known[parameter] = .integer(value)
        }
        for constant in self.constants {
            guard let number = stringInteger(constant.value, known, asciiNumbers: true) else {
                return nil
            }
            known[constant.key] = .integer(number)
        }
        var numbers: [Numbers] = []
        for step in self.steps {
            guard
                let amount = stringInteger(step.amount, known, asciiNumbers: true),
                let limit = step.test == nil ? 0 : stringInteger(step.limit, known, asciiNumbers: true)
            else {
                return nil
            }
            numbers.append(Numbers(test: step.test, limit: Int64(limit), amount: step.subtract ? -Int64(amount) : Int64(amount)))
        }
        return numbers
    }

    /**
     The character that the handler makes from one character.

     - Returns: nil when the character is not ASCII, when a step does
       not fit in a signed integer of 32 bits, and when the result is
       not from 0 to 127. The handler does not stop there, but the
       pass does not copy what it does: see `StringEnvironment.decoded`.
     */
    static func character(_ scalar: Unicode.Scalar, _ numbers: [Numbers]) -> Unicode.Scalar? {
        guard scalar.isASCII else {
            return nil
        }
        var number = Int64(scalar.value)
        for step in numbers {
            let runs = switch step.test {
            case .less: number < step.limit
            case .greater: number > step.limit
            case .lessEqual: number <= step.limit
            case .greaterEqual: number >= step.limit
            default: true
            }
            if runs {
                number += step.amount
            }
            guard Int32(exactly: number) != nil else {
                return nil
            }
        }
        return (0 ... 127).contains(number) ? Unicode.Scalar(UInt8(number)) : nil
    }
}

/**
 A handler of the script that only builds a text from its arguments.
 The pass replaces a call to such a handler by the text, when the
 arguments are known: see `StringEnvironment.decoded`. It reads the
 handler, and never runs it.

 A handler is read only when its whole body is one of these five
 forms. With one more statement, with another destination, or with a
 name that is not a local, it is a handler like any other, and its
 calls stay as they are written. A `local` line at the start is not
 counted as a statement: see `init`.

 ```
 on fromCodes(codes)                                 ids
     return string id codes
 end fromCodes

 on joinParts(parts)                                 fragments
     set out to ""
     repeat with part in parts
         set out to out & part
     end repeat
     return out
 end joinParts

 on fromShifted(codes, shift)                        characters
     set out to ""
     repeat with n in codes
         set out to out & character id (n - shift)
     end repeat
     return out
 end fromShifted

 on shiftedText(source, shift)                       shiftedText
     set codes to id of source
     repeat with n in codes
         set contents of n to n + shift
     end repeat
     return string id codes
 end shiftedText

 on unshift(source)                                  asciiCodes
     set out to ""
     repeat with i from 1 to length of source
         set c to character i of source
         set n to (ASCII number c) - 8
         if n < 32 then set n to n + 95
         set out to out & (ASCII character n)
     end repeat
     return out
 end unshift
 ```

 The last form is written here in a short way: see `StringSteps` for
 the statements that it has.
 */
enum StringDecoder {
    /** The handler returns `character id` or `string id` of its parameter. */
    case ids
    /** The handler starts with `""` and appends each text of a list. */
    case fragments
    /** The handler starts with `""` and appends a character for each number of a list. */
    case characters(StringShift)
    /** The handler takes `id of` a text, changes each number of that list, and returns `string id` of the list. */
    case shiftedText(StringShift)
    /**
     The handler takes the ASCII number of each character of a text,
     changes it in steps, and appends the ASCII character of the result.
     */
    case asciiCodes(StringSteps)

    /**
     Finds the handlers of the script that build text.

     A call is replaced by its text only when it is sure which handler
     the call runs. So a handler is read only when its name is the
     name of nothing else in the file, in any letter case:

     - one handler of the script has this name;
     - no property, no script object and no `use` line of the script
       has it, and it is not a shared name: see `SharedNames.names`;
     - no code uses it as a variable: see `SharedNames.variables`;
     - no script object of the file declares it: see
       `SharedNames.objectNames`;
     - the file stores no second name with these letters: see
       `SharedNames.ambiguousKeys`.

     A script object inherits the handlers of the script. In such a
     handler, `me` is the script object, and a call goes to the
     handler of the object first:

     ```
     on caller()
         return my letters({"a", "b"})       "other" for `child's caller()`
     end caller

     on letters(parts)
         …
     end letters

     script child
         on letters(parts)
             return "other"
         end letters
     end script
     ```

     A property of the object that holds a handler does the same. The
     answers were checked with `osascript`, on small scripts that only
     build text.

     - Returns: the handlers, by the key of their name in a call: see
       `handlerKey`.
     */
    static func find(in script: Script, names: SharedNames) -> [String: Self] {
        // The names of the script that a handler cannot use as a local.
        var members = names.names
        members.formUnion(script.properties.map(\.name.variableKey))
        members.formUnion(script.objects.map(\.name.variableKey))
        members.formUnion(script.uses.map(\.alias.variableKey))
        let taken = members.union(names.variables).union(names.objectNames).union(names.ambiguousKeys)
        members.formUnion(script.handlers.map(\.name.variableKey))
        var count: [String: Int] = [:]
        for handler in script.handlers {
            count[handler.name.variableKey, default: 0] += 1
        }
        var decoders: [String: Self] = [:]
        for handler in script.handlers {
            let key = handler.name.variableKey
            if count[key] == 1, !taken.contains(key) {
                decoders[handler.name.handlerKey] = Self(
                    handler,
                    members: members,
                    ambiguous: names.ambiguousKeys,
                    ownCommands: names.ownCommands,
                )
            }
        }
        return decoders
    }

    /**
     Reads a handler, and gives the form that it has.

     The handler can start with a `local` line: the tool prints one
     where a variable of the handler has the name of a property or of
     a global of the script, and where the source had one that the
     table of the variables shows. The line only makes its names
     locals:

     ```
     property x : "kept"

     on shift(t)
         local x
         set x to id of t            the property keeps its value
         …
     ```

     A `global` line is not read: the handler then writes a variable
     that other code can reach. The answers were checked with
     `osascript`, on small scripts that only build text.

     - `members`: the keys of the names of the script. The result and
       the variable of the loop must not be among them, or a `local`
       line must name them: the handler writes locals only.
     - `ambiguous`: the keys that are those of two names of the file
       (see `SharedNames.ambiguousKeys`). A handler that has one of
       them for a parameter, for the result or for the variable of the
       loop is not read: the name in its code can be the other one.
     - `ownCommands`: the commands that a handler of the file answers
       (see `SharedNames.ownCommands`). The form `asciiCodes` is not
       read when one of its two commands is among them.
     - Returns: nil when the handler has none of the forms.
     */
    init?(_ handler: Handler, members: Set<String>, ambiguous: Set<String> = [], ownCommands: Set<EventCode> = []) {
        guard
            !handler.isUnstructured,
            !handler.isRunHandler,
            handler.eventCode == nil,
            (1 ... 2).contains(handler.parameters.count),
            handler.parameters.allSatisfy({ $0.label == nil && $0.pattern == nil && !$0.name.isEmpty })
        else {
            return nil
        }
        let parameters = handler.parameters.map(\.name.variableKey)
        guard ambiguous.isDisjoint(with: parameters) else {
            return nil
        }
        let input = parameters[0]
        let delta = parameters.count == 2 ? parameters[1] : nil
        var body = handler.body.codeForDecoder
        // A `local` line at the start is no statement of the form. Its names are locals of the
        // handler, also when the script has a property or a global with such a name.
        var declared: Set<String> = []
        while let line = body.first as? Declaration, !line.global {
            declared.formUnion(line.names.map(\.variableKey))
            body.removeFirst()
        }
        let members = members.subtracting(declared)
        guard let output = body.last as? Return else {
            return nil
        }
        if body.count == 1, delta == nil, output.value.idArgument.variableKey == input {
            self = .ids
            return
        }
        if ownCommands.isDisjoint(with: ["sysocton", "sysontoc"]),
           let steps = StringSteps(body, parameters: parameters, members: members, ambiguous: ambiguous)
        {
            self = .asciiCodes(steps)
            return
        }

        guard
            body.count == 3,
            let start = body[0] as? SetStmt,
            let local = start.target.variableKey,
            let loop = body[1] as? Repeat,
            loop.kind == .in,
            !loop.variable.isEmpty,
            let change = loop.body.codeForDecoder.onlyAssignment
        else {
            return nil
        }
        let item = loop.variable.variableKey
        // The parameters, the result and the variable of the loop are all different names.
        guard
            Set(parameters + [local, item]).count == parameters.count + 2,
            !members.contains(local),
            !members.contains(item),
            ambiguous.isDisjoint(with: [local, item])
        else {
            return nil
        }

        if (start.value as? StringLiteral)?.value.isEmpty == true,
           loop.collection.variableKey == input, change.target.variableKey == local,
           let append = change.value as? Binary, append.op == .concatenate,
           append.left.variableKey == local, output.value.variableKey == local
        {
            // The loop appends to the result: an item, or a character made from an item.
            if delta == nil, append.right.variableKey == item {
                self = .fragments
            } else if let argument = append.right.idArgument,
                      let shift = StringShift(argument, item: item, parameter: delta)
            {
                self = .characters(shift)
            } else {
                return nil
            }
        } else if start.value.isProperty("id", of: input), loop.collection.variableKey == local,
                  change.target.isProperty("contents", of: item),
                  let shift = StringShift(change.value, item: item, parameter: delta),
                  output.value.idArgument.variableKey == local
        {
            // The loop changes each number of the list that `id of` gave.
            self = .shiftedText(shift)
        } else {
            return nil
        }
    }
}

private extension [any Stmt] {
    /** The statements, without the comments and the empty lines. */
    var codeForDecoder: [any Stmt] {
        self.filter { !($0 is SourceComment || $0 is Blank) }
    }

    /** The assignment, when the statements are one `set` and nothing else. */
    var onlyAssignment: SetStmt? {
        self.count == 1 ? self[0] as? SetStmt : nil
    }
}

private extension SetStmt {
    /**
     What the statement appends, when it is `set out to out & x`: the
     expression `x`. It is nil for every other statement.

     - `variable`: the key of the name `out`.
     */
    func appended(to variable: String) -> any Expr? {
        guard
            self.target.variableKey == variable,
            let chain = self.value as? Binary,
            chain.op == .concatenate,
            chain.left.variableKey == variable
        else {
            return nil
        }
        return chain.right
    }
}

private extension CommandCall {
    /**
     True for `ASCII number c` or `ASCII character n`, sent to the
     script itself, with a variable as its one value.

     - `code`: the event of the command.
     - `variable`: the key of the name of the variable.
     */
    func isASCIICommand(_ code: EventCode, of variable: String) -> Bool {
        guard
            self.isScriptCommand(code),
            self.arguments.count == 1,
            let argument = self.arguments[0] as? DirectArgument
        else {
            return false
        }
        return argument.value.variableKey == variable
    }
}

private extension any Expr? {
    /** The key of the name, when the expression is a variable: see `String.variableKey`. */
    var variableKey: String? {
        (self as? Variable)?.name.variableKey
    }

    /** True for `id of x` or `contents of x`: the property with this name, of the variable with this key. */
    func isProperty(_ name: String, of variable: String) -> Bool {
        guard
            let node = self as? Specifier,
            node.kind == .property
        else {
            return false
        }
        return node.object.isKeyword(named: name) && node.container.variableKey == variable
    }

    /** True for `character i of x`: the two variables with these keys. */
    func isCharacter(at index: String, of variable: String) -> Bool {
        guard
            let node = self as? Specifier,
            node.kind == .index,
            node.to == nil
        else {
            return false
        }
        return node.object.isKeyword(named: "character") && node.from.variableKey == index && node.container.variableKey == variable
    }

    /** What follows `id` in `character id x` and in `string id x`. It is nil for every other expression. */
    var idArgument: any Expr? {
        guard
            let node = self as? Specifier,
            TextIDs.all.makesText(node)
        else {
            return nil
        }
        return node.from
    }
}

extension StringEnvironment {
    /**
     The text that code points make, when the text is proven:

     ```
     character id 65                "A"
     string id {104, 105}           "hi"
     Unicode text id {104, 105}     "hi"
     ```

     `input` is what follows `id`: one number, or a list of numbers.
     The caller knows that the script is the object that is asked: see
     `TextIDs.makesText`. The text is proven when each number is a
     known whole number (see `stringInteger`) that is a Unicode code
     point. So these forms give `nil`:

     ```
     string id {}                an empty list stops osascript with a crash
     character id 65.5           a real number is rounded
     string id {104, "105"}      a text is made a number first
     character id 55296          half of a pair: an error
     string id [104, 105]        a linked list: error -1728
     ```

     - `offset`: the number that a handler adds to each code point:
       see `StringShift`.
     */
    func textOfIDs(_ input: any Expr?, offset: Int64 = 0) -> String? {
        let list = input as? List
        guard list?.isLinked != true else {
            return nil
        }
        let numbers = list?.elements ?? [input]
        guard !numbers.isEmpty else {
            return nil
        }
        var scalars = String.UnicodeScalarView()
        for number in numbers {
            guard
                let integer = stringInteger(number, self.facts),
                let value = UInt32(exactly: Int64(integer) + offset),
                let scalar = Unicode.Scalar(value)
            else {
                return nil
            }
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /**
     The text that a call to a handler of the script gives, when the
     handler builds text and the arguments are known: see
     `StringDecoder`.

     The call must reach the handler that the pass read. So the script
     is its target: `my f(…)`, or `f(…)` where `it` is the script. And
     its name is the name of the handler letter for letter: see
     `handlerKey`.

     - `list`: the list of the first argument, when that argument is a
       variable with a known list: see `freshLists`.
     - Returns: nil when the call stays as it is written.
     */
    func decoded(_ call: HandlerCall, list: List?) -> String? {
        guard
            self.place.known != .none,
            call.target is Me || (call.target == nil && self.place.known == .all),
            let decoder = self.place.decoders[call.name.handlerKey],
            let first = call.arguments.first
        else {
            return nil
        }
        let input: any Expr? = list ?? first
        switch decoder {
        case .ids:
            guard call.arguments.count == 1 else {
                return nil
            }
            return self.textOfIDs(input)
        case .fragments:
            guard
                call.arguments.count == 1,
                let list = input as? List,
                !list.isLinked
            else {
                return nil
            }
            var result = ""
            for part in list.elements {
                guard let text = part as? StringLiteral else {
                    return nil
                }
                result += text.value
            }
            return result
        case let .characters(shift):
            guard
                let list = input as? List,
                !list.isLinked,
                let offset = shift.offset(call.arguments, self.facts)
            else {
                return nil
            }
            // With no item the loop does not run, and the handler returns its `""`.
            return list.elements.isEmpty ? "" : self.textOfIDs(list, offset: offset)
        case let .shiftedText(shift):
            guard
                let offset = shift.offset(call.arguments, self.facts),
                let text = self.fact(of: input),
                text.constant,
                self.place.budget.take(text.value.utf8.count)
            else {
                return nil
            }
            var result = String.UnicodeScalarView()
            for scalar in text.value.unicodeScalars {
                guard
                    let value = UInt32(exactly: Int64(scalar.value) + offset),
                    let shifted = Unicode.Scalar(value)
                else {
                    return nil
                }
                result.append(shifted)
            }
            // `id of` a text of one character is a number, not a list: the loop of the handler fails.
            return result.count > 1 ? String(result) : nil
        case let .asciiCodes(steps):
            guard
                let numbers = steps.numbers(call.arguments, self.facts),
                let text = self.fact(of: input),
                text.constant,
                self.place.budget.take(text.value.utf8.count)
            else {
                return nil
            }
            // With characters of ASCII only, a character of the text is one code point,
            // and `ASCII number` gives that code point. With another character, and with
            // a result that is not from 0 to 127, the call stays as it is written.
            var result = String.UnicodeScalarView()
            for scalar in text.value.unicodeScalars {
                guard let made = StringSteps.character(scalar, numbers) else {
                    return nil
                }
                result.append(made)
            }
            return String(result)
        }
    }

    /**
     The text that a variable holds after a loop that only appends to
     it, when the text before the loop and the list of the loop are
     known:

     ```
     set out to ""
     repeat with n in {104, 105}
         set out to out & character id n         out is "hi" after the loop
     end repeat

     repeat with part in {"a", "b"}
         set out to out & part                   out is "hiab" after the loop
     end repeat
     ```

     The loop has one statement. It appends each item, which must be
     a text written in the code, or a character made from each item,
     which must be a whole number: `character id n`, also with a
     number added to `n` (see `StringShift`). The list is written in
     the first line of the loop, or it is in a variable that no other
     name can reach yet (see `freshLists`). With no item, the loop
     does not run.

     The variable of the loop is a reference to an item of the list.
     `&` and `character id` read the item itself: the answers were
     checked with `osascript`. An item of another type is not read: a
     number that `&` makes a text of, a real number or a text after
     `id`.

     - Returns: the key of the variable, and its text after the loop.
       It is nil for every other loop.
     */
    func appended(by loop: Repeat, _ scope: StringScope) -> (key: String, text: String)? {
        guard
            scope.trackLocals,
            loop.kind == .in,
            !loop.variable.isEmpty,
            loop.variableCode == nil,
            let change = loop.body.codeForDecoder.onlyAssignment,
            let key = change.target.variableKey,
            let piece = change.appended(to: key),
            case let .text(start) = self.facts[key],
            start.constant
        else {
            return nil
        }
        let item = loop.variable.variableKey
        // A variable that the pass does not follow has no known text: see `assign`.
        guard
            item != key,
            let list = loop.collection as? List ?? self.freshList(loop.collection),
            !list.isLinked
        else {
            return nil
        }
        var text = start.value
        if (piece as? Variable)?.name.variableKey == item {
            for element in list.elements {
                guard let part = element as? StringLiteral else {
                    return nil
                }
                text += part.value
            }
        } else if let node = piece as? Specifier, self.place.known.makesText(node),
                  case let .fixed(offset) = StringShift(node.from, item: item, parameter: nil)
        {
            // With no item the loop does not run.
            if !list.elements.isEmpty {
                guard let made = self.textOfIDs(list, offset: offset) else {
                    return nil
                }
                text += made
            }
        } else {
            return nil
        }
        // The text before the loop is copied one more time.
        return self.place.budget.take(start.value.utf8.count) ? (key, text) : nil
    }
}
