import AST
import Extensions
import FAS
import Model
import Terminology

extension Value {
    /**
     The keyword that names a property, when the name is stored as a
     code and not as a word of the script author:

     ```
     property size : 3      the name is the code 'ptsz'
     ```
     */
    var propertyKeyword: Keyword? {
        guard
            case .object(.constant) = self,
            let keyword = self.literal as? Keyword,
            keyword.code != nil
        else {
            return nil
        }
        return keyword
    }

    /**
     The code that names a variable, when the value is a stored
     four-character code and not text (see `Variable`):

     ```
     on join(parts, quote)       "parts", and the code 'quot'
     ```
     */
    var variableCode: Code4? {
        guard
            case let .object(.constant(constant)) = self,
            constant.count == 4
        else {
            return nil
        }
        return Code4(rawValue: UInt32(truncatingIfNeeded: constant.value))
    }

    /**
     The name of a variable, as it is compared with the other names of
     a handler: the text of a name stored as text, and for a name
     stored as a code, the key of that code (see `Variable.key`).
     `nil` for a value that is not a name.
     */
    var variableName: Name? {
        if let bytes = self.bytes {
            return Name(bytes: bytes)
        }
        return self.variableCode.map { Name(Variable.key(for: $0)) }
    }

    /**
     The code that names the variable, when its name is stored as a
     code and the variable is printed as `name`, the key of that code.
     A file changed by hand can give one code to two variables: the
     second one is printed under another name (see
     `Decompiler.distinctNames`).
     */
    func printedCode(as name: String) -> Code4? {
        self.variableCode.flatMap { name == Variable.key(for: $0) ? $0 : nil }
    }

    /**
     The name a variable of a function is printed under, before the
     names of the function are compared: the key of its code when the
     name is stored as a code, or `identifier(or:)`.
     */
    func variableIdentifier(or fallback: String) -> Name {
        self.variableCode.map { Name(Variable.key(for: $0)) } ?? self.identifier(or: fallback)
    }

    /** True when the value is an object holding the four-character code `code`. */
    func isConstant(_ code: Code4) -> Bool {
        guard case let .object(.constant(constant)) = self else {
            return false
        }
        return Code4(rawValue: UInt32(truncatingIfNeeded: constant.value)) == code
    }

    /**
     Reads the value as the name of a function.

     - A byte string is a user handler name.
     - An event identifier is an event handler: `run` for `aevt/oapp`, the
       command name when the terminology knows the event, or `event_<hex>`.
     - The special value `Special.run` is the run handler, as
       AppleScript 1.0 stored its name.
     */
    func functionName(_ terms: Registry?) -> (name: Name, event: EventCode?, isRun: Bool) {
        if let bytes = self.bytes {
            return (Name(bytes: bytes), nil, false)
        }
        if self == .special(Special.run) {
            return ("run", "aevtoapp", true)
        }
        if case let .object(.eventIdentifier(event)) = self {
            let code = event.code
            if code == "aevtoapp" {
                return ("run", code, true)
            }
            if let command = terms?.commandAnywhere(code) {
                return (Name(command.name), code, false)
            }
            return (Name("event_" + code.bytes.hex), code, false)
        }
        return ("handler", nil, false)
    }
}

extension Label {
    /**
     Reads a stored label: a byte string is a word of the script author, a
     four-character code is a word of the language or of a command.
     */
    init(stored value: Value) {
        if case let .object(.constant(constant)) = value, constant.count == 4 {
            self = .code(Code4(rawValue: UInt32(truncatingIfNeeded: constant.value)))
        } else if let bytes = value.bytes {
            self = .word(Name(bytes: bytes))
        } else {
            self = .word(value.identifier(or: "label"))
        }
    }
}

/**
 The shape of a handler parameter, as the compiler stores it, and as
 the system reads it when the handler is called
 (`TUASEnvironment::BindHeapArguments`):

 ```
 an identifier            a name                       x
 a vector of class 4,     a list of patterns           {a, b}
 or a chain of pairs
 a chain of bindings      a record of patterns         {x:a, y:b}
 a vector of class 123    a pattern with a type,       x as integer
                          a default value, or both     x : "?"
 any other value          a value that the argument    1
                          must be equal to
 ```

 The positional parameters of a user handler are stored as one list:
 `on mix(a, b)` has the same pattern as `on run {a, b}`.

 Only a name takes a variable of the handler: the names take the first
 variables, in the order they are met. So a value in a pattern must
 not be read as a name. In `on f(1, x)`, `x` is the first variable:
 read as two names, the pattern would give `x` to the first argument,
 and the body would read as using that one.
 */
indirect enum ParameterPattern {
    case name(Value)
    case list([ParameterPattern])
    case record([(label: Value, pattern: ParameterPattern)])
    /** A value that the argument must be equal to. It takes no variable. */
    case literal(Value)
    /**
     A pattern with a type (`as integer`, `as {text, list}`), a default
     value, or both. `null` stands for the one that is missing. The
     pattern is `nil` when it names nothing.
     */
    case typed(ParameterPattern?, type: Value, defaultValue: Value)

    /** The number of names in the pattern. */
    var nameCount: Int {
        switch self {
        case .name:
            1
        case let .list(items):
            items.reduce(0) { $0 + $1.nameCount }
        case let .record(fields):
            fields.reduce(0) { $0 + $1.pattern.nameCount }
        case .literal:
            0
        case let .typed(pattern, _, _):
            pattern?.nameCount ?? 0
        }
    }

    /** The values that the pattern has for names, as they are stored. */
    var storedNames: [Value] {
        switch self {
        case let .name(value):
            [value]
        case let .list(items):
            items.flatMap(\.storedNames)
        case let .record(fields):
            fields.flatMap(\.pattern.storedNames)
        case .literal:
            []
        case let .typed(pattern, _, _):
            pattern?.storedNames ?? []
        }
    }

    /**
     The names that the pattern gives values to, when it is in an
     `on error` line: the system finds each variable by its name. A
     name stored as text is one, and so is a code that a variable of
     the handler has for a name (see `Value.variableName`).

     - `variables`: the variables of the function, as they are stored.
     */
    func errorLineNames(_ variables: [Value]) -> [String] {
        switch self {
        case let .name(value):
            value.bytes.map { [Name(bytes: $0).text] } ?? []
        case let .list(items):
            items.flatMap { $0.errorLineNames(variables) }
        case let .record(fields):
            fields.flatMap { $0.pattern.errorLineNames(variables) }
        case let .literal(value):
            value.variableCode.flatMap { code in variables.contains { $0.variableCode == code } ? [Variable.key(for: code)] : nil } ?? []
        case let .typed(pattern, _, _):
            pattern?.errorLineNames(variables) ?? []
        }
    }

    /**
     Turns the pattern into an expression: a variable, a list, a
     record, a value. Each name of the pattern takes the next name of
     `names`.

     - `literal`: converts a stored value: see `Decompiler.literal`.
     */
    func expr(_ names: inout ParameterNames, _ literal: (Value) -> any Expr) -> any Expr {
        switch self {
        case let .name(value):
            return names.variable(value)
        case let .list(items):
            return List(elements: items.map { $0.expr(&names, literal) })
        case let .record(fields):
            return Record(fields: fields.map { RecordField(label: literal($0.label), value: $0.pattern.expr(&names, literal)) })
        case let .literal(value):
            return names.value(value, literal)
        case let .typed(pattern, type, defaultValue):
            var receiver: any Expr = pattern?.expr(&names, literal) ?? MissingLiteral()
            if !type.isNull {
                receiver = Coerce(value: receiver, type: literal(type))
            }
            if !defaultValue.isNull {
                receiver = DefaultedPattern(pattern: receiver, value: literal(defaultValue))
            }
            return receiver
        }
    }
}

/**
 Gives the names of the parameters of a handler, in order.

 The parameters are the first variables of the function, in the order
 of the header. The names come from the list of variables, so that the
 header and the body of the handler use the same names.

 A name can be stored as a code: `on join(parts, quote)`. Its variable
 is then printed with the word of the code (see `Variable`), unless the
 list gives it another name: a file changed by hand can give one code
 to two variables (see `Decompiler.distinctNames`).

 An `on error` line has patterns too, but the system finds its
 variables by their names, wherever they are in the list (`errorLine`).
 There a code is a name when a variable of the handler has it for a
 name, and a value when none has.
 */
struct ParameterNames {
    var variables: [String]
    var index = 0
    /**
     Set for the patterns of an `on error` line: the variables of the
     function as they are stored, and the name each name of the line is
     printed as (see `Decompiler.withErrorNames`).
     */
    var errorLine: (stored: [Value], printed: (String) -> String)?

    mutating func next() -> String {
        defer { index += 1 }
        return self.index < self.variables.count ? self.variables[self.index] : "arg_\(self.index)"
    }

    /** Returns the variable that a name of a pattern is. */
    mutating func variable(_ value: Value) -> Variable {
        if let errorLine {
            let name = value.variableName ?? ""
            return Self.variable(printedAs: errorLine.printed(name.text), named: value)
        }
        return Self.variable(printedAs: self.next(), named: value)
    }

    /**
     Returns what a value of a pattern is. A constant is told from the
     same word used as a name: see `Keyword.isInPattern`.
     */
    func value(_ value: Value, _ literal: (Value) -> any Expr) -> any Expr {
        if let errorLine, let code = value.variableCode, errorLine.stored.contains(where: { $0.variableCode == code }) {
            return Self.variable(printedAs: errorLine.printed(Variable.key(for: code)), named: value)
        }
        let expression = literal(value)
        (expression as? Keyword)?.isInPattern = true
        return expression
    }

    /**
     The variable printed as `name`. It is one named by a code when its
     stored name is a code and `name` is still the key of that code.
     */
    static func variable(printedAs name: String, named value: Value) -> Variable {
        value.printedCode(as: name).map { Variable(code: $0) } ?? Variable(name: Name(name))
    }
}

/**
 Reads stored parameter patterns.

 A damaged or hostile file can share one vector many times, or put a
 vector inside itself. Two limits make sure the work ends: `budget` is
 the number of values that can still be read, and `maxDepth` is how
 deep a pattern can be inside another one. A value over a limit is
 read as a plain name.
 */
struct ParameterReader {
    var budget = 4096
    static let maxDepth = 32
    /**
     The names of the variables of the function, as they are stored,
     and how many of them the names read so far have taken.

     A word of a dictionary can be the name of a parameter:
     `on localized(key)`. It is stored as a code, like a class or a
     constant that the pattern compares the argument with:
     `on f(missing value, x)`. The compiler keeps a variable for the
     first kind only, and stores the code as its name. So a code is a
     name when the next variable has it for a name, and a value when
     it does not.
     */
    var variables: [Value] = []
    var nameIndex = 0

    /**
     Reads one pattern.

     - Returns: `nil` when there is no parameter: nothing, the stored
       nil, or an empty list cell.
     */
    mutating func pattern(_ value: Value, depth: Int = 0) -> ParameterPattern? {
        self.budget -= 1
        if self.budget < 0 || depth > Self.maxDepth {
            self.nameIndex += 1
            return .name(value)
        }
        switch value {
        case .null:
            return nil
        case let .pair(pair) where pair.empty:
            return nil
        case let .binding(binding) where binding.empty:
            return nil
        case let .vector(vector) where vector.hasType && vector.type == 123 && vector.children.count > 3:
            // The pattern, its type, its default value.
            return .typed(self.pattern(vector.children[1], depth: depth + 1), type: vector.children[2], defaultValue: vector.children[3])
        case let .vector(vector):
            guard
                vector.children.count > 2,
                let nested = vector.children[2].vector
            else {
                // A text, or another value in a vector.
                return .literal(value)
            }
            return .list(nested.children.dropFirst(nested.hasType ? 1 : 0).map { self.pattern($0, depth: depth + 1) ?? .literal($0) })
        case .pair:
            // A list stored as a chain: the system reads its items like those of a vector.
            var items: [ParameterPattern] = []
            var seen = Visited()
            var current = value.pair
            while let cell = current, !cell.empty, self.budget > 0, seen.enter(cell) {
                items.append(self.pattern(cell.head, depth: depth + 1) ?? .literal(cell.head))
                current = cell.tail.pair
            }
            return .list(items)
        case .binding:
            return .record(self.fields(value, depth: depth + 1))
        case .bytes:
            self.nameIndex += 1
            return .name(value)
        case .object(.constant) where self.variables.indices.contains(self.nameIndex) && self.variables[self.nameIndex] == value:
            // A word of a dictionary used as the name of the parameter.
            self.nameIndex += 1
            return .name(value)
        default:
            return .literal(value)
        }
    }

    /**
     Reads a chain of bindings: the fields of a record pattern, or the
     labeled parameters of a handler. Each binding gives a label and
     the pattern that receives the value.
     */
    mutating func fields(_ value: Value, depth: Int = 0) -> [(label: Value, pattern: ParameterPattern)] {
        var fields: [(label: Value, pattern: ParameterPattern)] = []
        var seen = Visited()
        var current = value.binding
        while let cell = current, !cell.empty, self.budget > 0, seen.enter(cell) {
            fields.append((cell.key, self.pattern(cell.value, depth: depth) ?? .literal(cell.value)))
            current = cell.next.binding
        }
        return fields
    }
}

/**
 The parameters of a function, as stored: the direct parameter and the
 labeled ones (see `Function`).
 */
struct StoredParameters {
    var direct: ParameterPattern?
    var labeled: [(label: Value, pattern: ParameterPattern)]

    init(_ function: Function) {
        var reader = ParameterReader()
        reader.variables = function.variables
        self.direct = reader.pattern(function.arguments)
        self.labeled = reader.fields(function.labels)
    }

    /** The number of variables of the function that are parameters. */
    var nameCount: Int {
        (self.direct?.nameCount ?? 0) + self.labeled.reduce(0) { $0 + $1.pattern.nameCount }
    }

    /**
     Returns the parameters of the handler header.

     - `isUserHandler`: the handler has a name, not an event code. Its
       list pattern, when no parameter has a label, is the list of the
       positional parameters: `on mix(a, b)`. In every other case the
       pattern is one direct parameter: `on run {a, b}`.
     - `variables`: the names of the variables of the function.
     - `literal`: converts a stored value: see `Decompiler.literal`.
     */
    func parameters(isUserHandler: Bool, variables: [String], literal: (Value) -> any Expr = { $0.literal }) -> [Parameter] {
        var names = ParameterNames(variables: variables)
        var parameters: [Parameter] = []
        if isUserHandler, self.labeled.isEmpty, case let .list(items)? = direct {
            parameters = items.map { Parameter(receiver: $0.expr(&names, literal)) }
        } else if let direct {
            parameters.append(Parameter(receiver: direct.expr(&names, literal)))
        }
        for item in self.labeled {
            parameters.append(Parameter(receiver: item.pattern.expr(&names, literal), label: Label(stored: item.label)))
        }
        return parameters
    }
}

extension Parameter {
    /**
     Creates a parameter from what receives it: a variable with a name
     of the script author, or anything else, which is kept as a pattern.
     */
    init(receiver: any Expr, label: Label? = nil) {
        if let variable = receiver as? Variable, variable.code == nil {
            self.init(name: variable.name, label: label)
        } else {
            self.init(pattern: receiver, label: label)
        }
    }
}
