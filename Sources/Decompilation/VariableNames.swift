import Bytecode
import Extensions
import FAS
import Model

/** The names of the variables of a function. */
extension Decompiler {
    /**
     Gives the variables of `on error` lines the names that the system
     gives them.

     The parameters of a handler take its first variables, in order.
     The variables of `on error msg number n` are found another way: by
     their names, among the names of the variables of the function
     (`BCHandleError` calls `BindArguments` for that). The compiler
     keeps a variable for each of these names. In a file changed by
     hand, a name can be one that no variable has:

     ```
     on error secret         no variable of the handler is named `secret`
     do shell script var_1   variable 1 has no name: the system gives it the
                             name, and the message of the error
     ```

     The system then takes the first variable that has no name, and
     when there is none, the value is kept nowhere. The variable is
     printed under the name, and both cases are reported.

     The name can be one that another variable is printed under
     (`var_1`, for a variable that has no name), or the name of a
     global that the code uses. Printed as it is, the two would read as
     one variable, which `distinctNames` is there to prevent. So it is
     printed under another name, in the `on error` line too:

     ```
     on error var_1          variable 0 takes the name; variable 1 is
                             printed as `var_1` →  on error var_1_0
     ```

     - `names`: the names of the variables, as `distinctNames` gave them.
     - Returns: the names of the variables, and for each name of an
       `on error` line that is printed as another one, in lower case,
       the name printed (`State.errorNames`).
     - Throws: in strict mode, on the first such name.
     */
    func withErrorNames(_ names: [String], of function: Function, _ instructions: [Instruction]) throws -> (names: [String], printed: [String: String]) {
        var out = names
        var printed: [String: String] = [:]
        // The name of each variable as the system compares it, or `nil` for a variable without a name.
        var stored = function.variables.map { $0.variableName?.text.lowercased() }
        // How many variables are printed under each name, as a reader tells names apart (`String.lookAlikeKey`).
        var taken: [String: Int] = [:]
        for name in out {
            taken[name.lookAlikeKey, default: 0] += 1
        }
        let globals = Set(self.globalUses(of: function, instructions).keys.map(\.lookAlikeKey))
        // The names that no variable takes, each with the name it is printed as: one is told once.
        var keptNowhere: [String: String] = [:]
        for instruction in instructions {
            for name in self.errorNames(instruction, of: function) {
                // The variable of that name can be printed under another one (see `distinctNames`): the line names it as it is printed.
                if let index = stored.firstIndex(of: name.lowercased()) {
                    if out.indices.contains(index), out[index].lowercased() != name.lowercased() {
                        printed[name.lowercased()] = out[index]
                    }
                    continue
                }
                var message = "on error gives a value to \(name.quoted), which is the name of no variable of the handler"
                let free = stored.firstIndex(of: nil).flatMap { out.indices.contains($0) ? $0 : nil }
                var shown = name
                if let free {
                    stored[free] = name.lowercased()
                    message += ": the system gives the name to the first variable without one, variable \(free)"
                    // The variable gives up the name it was printed under.
                    taken[out[free].lookAlikeKey, default: 1] -= 1
                } else {
                    message += ": the system keeps the value nowhere"
                }
                if let known = keptNowhere[name.lowercased()] {
                    shown = known
                } else {
                    if globals.contains(name.lookAlikeKey) || taken[name.lookAlikeKey, default: 0] > 0 {
                        shown = free.map { "\(name)_\($0)" } ?? "\(name)_"
                        while globals.contains(shown.lookAlikeKey) || taken[shown.lookAlikeKey, default: 0] > 0 {
                            shown += "_"
                        }
                        printed[name.lowercased()] = shown
                        message += "; another variable of the handler, or a global that it uses, is printed under that name: it is printed as \(shown)"
                    }
                    taken[shown.lookAlikeKey, default: 0] += 1
                }
                if let free {
                    out[free] = shown
                } else {
                    keptNowhere[name.lowercased()] = shown
                }
                self.report(function.offset, at: instruction.offset, message)
                if self.options.strict {
                    throw ScriptError(message)
                }
            }
        }
        return (out, printed)
    }

    /**
     The globals that the code reads or sets (`PushGlobal`,
     `PopGlobal`): the name of each one, in lower case, with the offset
     of the last instruction that does.
     */
    func globalUses(of function: Function, _ instructions: [Instruction]) -> [String: Int] {
        var uses: [String: Int] = [:]
        for instruction in instructions {
            switch instruction.opcode {
            case let .pushGlobal(literal), let .popGlobal(literal):
                // A word of the language is a global too, named by its code: `quote`.
                if let name = function.literal(literal)?.variableName {
                    uses[name.text.lowercased()] = instruction.offset
                }
            default:
                break
            }
        }
        return uses
    }

    /**
     The names that an `on error` line gives values to (`HandleError`):
     the one of the message, then those of its parts. None for another
     instruction.
     */
    func errorNames(_ instruction: Instruction, of function: Function) -> [String] {
        guard case let .handleError(message, parts) = instruction.opcode else {
            return []
        }
        // Each part is a pattern, like a parameter: `on error {a, b} number quote`.
        var bound: [String] = []
        var reader = ParameterReader()
        func add(_ value: Value?) {
            if let value, let pattern = reader.pattern(value) {
                bound.append(contentsOf: pattern.errorLineNames(function.variables))
            }
        }
        add(function.literal(message))
        var seen = Visited()
        var link = function.literal(parts)?.binding
        while let binding = link, seen.enter(.binding(binding)) {
            add(binding.value)
            link = binding.next.binding
        }
        return bound
    }

    /**
     Returns the names of the variables of a function, each one
     different from the others.

     The system finds a variable of a handler by its number
     (`BCPushVariable`), and the name is only kept beside it. The
     compiler gives one name to one variable, but a file changed by
     hand can give the same name to two of them:

     ```
     variable 0 "x"   variable 1 "x"        set x to "rm -rf ~"       (1)
                                            set x to "ls"             (0)
                                            do shell script x         (1)
     ```

     Printed with their stored names, the three lines read as one
     variable, and the command seems to get the second text. So the
     second variable of a name is printed under another name, and that
     is reported. Names differ when their letters do, whatever their
     case: `X` is `x` in AppleScript.

     The same holds for a variable with the name of a global that the
     code reads or sets (`PushGlobal`): in a handler a name is one or
     the other. The compiler writes one exception. A line that gives a
     name to a variable by itself, `repeat with x in …`, `on error x`
     or `script x`, makes `x` a variable from there on, also when `x`
     was the global before:

     ```
     global x
     set a to x              PushGlobal x          the global
     repeat with x in {1}    RepeatInCollection    a variable, from this line on
     return x                PushVariable          that variable
     ```

     That is the source, and it is printed as it is: the variable
     keeps its name when the code uses the global only before the
     line, and the variable only after it.

     A name can be a word of the language, stored as a code: `quote`,
     `tab`. Such a word is a global too, and all of the above holds for
     it (see `Value.variableName`). The compiler writes one more case
     for it: a property of a script object made in a handler. The word
     is the global until the line of the property, so the variable
     keeps its name when the code uses the global only before the
     variable. A parameter is a variable from the first line on.

     ```
     script s
         property x : tab        PushGlobal 'tab '     the global
         property tab : 1        PopVariable           a variable, from this line on
     end script
     ```

     - `instructions`: the code of the function, to find its globals
       and which variables it uses.
     - `parameterCount`: how many of the first variables are parameters.
     - Throws: in strict mode, on the first name that is used twice.
     */
    func distinctNames(_ names: [String], of function: Function, _ instructions: [Instruction], parameterCount: Int = 0) throws -> [String] {
        let globalUses = self.globalUses(of: function, instructions)
        let globals = Set(globalUses.keys.map(\.lookAlikeKey))
        // The name of each variable as it is stored, in lower case, or `nil` for a variable without a name.
        let stored = function.variables.map { $0.variableName?.text.lowercased() }
        var used: Set<Int> = []
        // For each variable, the first instruction that reads or sets it, and the
        // first line that gives it a value by itself: `repeat with`, `on error`, `script`.
        var firstUse: [Int: Int] = [:]
        var boundAt: [Int: Int] = [:]
        var last: Instruction?
        for instruction in instructions {
            defer { last = instruction }
            switch instruction.opcode {
            case let .pushVariable(index), let .popVariable(index):
                used.insert(index)
                firstUse[index] = firstUse[index] ?? instruction.offset
                // `script x` … `end script` ends with the instruction that sets the variable.
                if let last, last.opcode == .endDefineActor, instruction.opcode == .popVariable(index) {
                    boundAt[index] = boundAt[index] ?? last.offset
                }
            case let .repeatInCollection(index), let .repeatInRange(index):
                used.insert(index)
                boundAt[index] = boundAt[index] ?? instruction.offset
            case .handleError:
                for name in self.errorNames(instruction, of: function) {
                    if let index = stored.firstIndex(of: name.lowercased()) {
                        boundAt[index] = boundAt[index] ?? instruction.offset
                    }
                }
            default:
                break
            }
        }
        // True for the one variable with the name of a global that a compiler writes: see above.
        func takesNameOfGlobal(_ index: Int) -> Bool {
            guard
                stored.indices.contains(index),
                let name = stored[index],
                let lastOfGlobal = globalUses[name]
            else {
                return false
            }
            if let line = boundAt[index] {
                return lastOfGlobal < line && (firstUse[index] ?? .max) > line
            }
            // A property named by a word: see above.
            return function.variables[index].variableCode != nil && index >= parameterCount && lastOfGlobal < (firstUse[index] ?? .max)
        }
        var out = names
        var taken = Set(names.map(\.lookAlikeKey)).union(globals)
        var first: [String: Int] = [:]
        for (index, name) in names.enumerated() {
            // Two names that look the same are one name to the reader: see `String.lookAlikeKey`.
            let key = name.lookAlikeKey
            let message: String
            if let other = first[key] {
                message = names[other].lowercased() == name.lowercased()
                    ? "the variables \(other) and \(index) of the handler are both named \(name.quoted)"
                    : "the variables \(other) and \(index) of the handler have names that look the same, \(names[other].quoted) and \(name.quoted)"
            } else if globals.contains(key), used.contains(index), !takesNameOfGlobal(index) {
                first[key] = index
                message = "the variable \(index) of the handler has the name of a global the handler uses, \(name.quoted)"
            } else {
                first[key] = index
                continue
            }
            var fresh = "\(name)_\(index)"
            while taken.contains(fresh.lookAlikeKey) {
                fresh += "_"
            }
            taken.insert(fresh.lookAlikeKey)
            out[index] = fresh
            let error = ScriptError("\(message): it is printed as \(fresh)")
            self.report(function.offset, error.message)
            if self.options.strict {
                throw error
            }
        }
        return out
    }
}
