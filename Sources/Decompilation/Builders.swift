import AST
import Bytecode
import Extensions
import FAS
import Model
import Terminology

extension State {
    /**
     Builds a comparison inside a `whose` clause. `index` selects the
     operator, with the same numbering as the opcode bytes 0 to 12:

     ```
     0 to 8   a comparison      9 and      10 or      11 not
     ```

     The byte 68 gives the index 12, which is no operator. No compiled
     script was seen with it, but the system takes two values for it
     like for the others (`_UASScriptSize`), so they are taken here
     too, and it is reported.

     - Throws: for the index 12.
     */
    func makeComparison(_ index: UInt8) throws {
        let kind: BinaryKind
        switch index {
        case 9:
            kind = .and
        case 10:
            kind = .or
        case 11:
            self.push(Unary(op: .not, value: self.pop()))
            return
        default:
            guard let op = Operator(byte: index) else {
                _ = self.pop()
                _ = self.pop()
                self.push(Keyword(fallback: "«unsupported comparison»"))
                throw ScriptError("MakeComp makes a comparison that the tool does not know (0x\((index &+ 56).hex(width: 2)))")
            }
            kind = BinaryKind(op)
        }
        let right = self.pop()
        let left = self.pop()
        self.push(Binary(op: kind, left: left, right: right))
    }

    /**
     Builds an object specifier from the stack. The container is under
     what the form needs:

     ```
     property, every, some, middle     container, object
     index                             container, object, index
     key                               container, object, key, key form
     range                             container, object, from, to
     before, after                     the other object, class
     beginning, end                    container
     whose                             object, test
     ```
     */
    func makeSpecifier(_ form: SpecifierForm) {
        switch form {
        case .property: self.push(self.propertySpecifier())
        case .every: self.push(self.everySpecifier())
        case .some: self.push(self.elementSpecifier(.some))
        case .middle: self.push(self.elementSpecifier(.middle))
        case .index: self.push(self.indexSpecifier())
        case .key: self.push(self.keySpecifier())
        case .range: self.push(self.rangeSpecifier())
        case .before: self.push(self.elementSpecifier(.before))
        case .after: self.push(self.elementSpecifier(.after))
        case .beginning: self.push(Specifier(kind: .beginning, container: self.pop()))
        case .end: self.push(Specifier(kind: .end, container: self.pop()))
        case .whose: self.push(self.whoseClause())
        }
    }

    /**
     `name of x`. A name stored as text is a word of the user: `alpha of x`.

     The property can be the word of a command, where it is the target
     of `copy` or of `set`. The compiler then pushes the event
     identifier of the command, and a container only when the source
     names one. `name` gets `PushIt`; the word of a command gets
     nothing:

     ```
     copy x to name               x, PushIt, PushLiteral 'pnam', MakeObjectAlias, CopyData
     copy x to duplicate          x, PushLiteral «duplicate», MakeObjectAlias, CopyData
     copy x to duplicate of y     x, y, PushLiteral «duplicate», MakeObjectAlias, CopyData
     ```

     So the word has no container when the value under it is the one
     that is assigned (see `commandWordIsAlone`).
     */
    func propertySpecifier() -> Specifier {
        var object = self.pop()
        // No source has the word of a command as a property in another place.
        if let code = (object as? Keyword)?.event, self.following == .copyData || self.following == .setData {
            let word = CommandWord(code: code, name: self.terms?.command(code)?.name ?? "")
            if self.commandWordIsAlone {
                return Specifier(kind: .property, object: word)
            }
            object = word
        }
        let container = self.pop()
        if let text = object as? StringLiteral, text.value.isShortName {
            object = Variable(name: Name(text.value))
        }
        return Specifier(kind: .property, object: object, container: container)
    }

    /**
     True when the word of a command, just taken from the stack, has no
     container there. `CopyData` or `SetData` follows, and takes the
     target and one value. The word is alone when that value is on top:

     ```
     copy x to duplicate              x                     the only value of the statement
     set {duplicate, y} to x          x | item 1 of x       a part of the value that `Dup` kept
     copy x to duplicate of y         x | y                 `y` is the container
     ```

     `stackFindings` has the same rule for the system's stack.
     */
    var commandWordIsAlone: Bool {
        let count = self.stack.count - self.blocks[self.blocks.count - 1].stackBase
        if count == 1 {
            return true
        }
        guard
            count > 1,
            let part = self.stack[self.stack.count - 1] as? Specifier,
            let whole = part.container
        else {
            return false
        }
        return whole === self.stack[self.stack.count - 2]
    }

    /**
     `every item of x`. The compiler stores `properties of x` as every
     `prop` of x; like osadecompile, the tool prints the word. Inside a
     `tell` block the word is a property of the application, and the
     printer writes the class with its code there
     (`SourceFormatter.everyProperty`).
     */
    func everySpecifier() -> Specifier {
        let object = self.pop()
        let container = self.pop()
        if let keyword = object as? Keyword, keyword.code == .four("prop") {
            return Specifier(kind: .property, object: Keyword(code: keyword.code, fallback: "properties"), container: container)
        }
        return Specifier(kind: .every, object: object, container: container)
    }

    /**
     A form made of a class and one other object: `some item of x`,
     `middle item of x`, `window after window 1`.
     */
    func elementSpecifier(_ kind: SpecifierKind) -> Specifier {
        let object = self.pop()
        let container = self.pop()
        return Specifier(kind: kind, object: object, container: container)
    }

    /** `item 3 of x`. The compiler reads the index by itself: see `read`. */
    func indexSpecifier() -> Specifier {
        let index = self.read(self.pop())
        let object = self.pop()
        let container = self.pop()
        return Specifier(kind: .index, object: object, container: container, from: index)
    }

    /**
     `window id 7 of x`, `item named "a" of x`. The key form is a
     constant of the enumeration 'kfrm': 'ID  ' for `id`, 'name' for
     `named`, 'indx' for `index`.
     */
    func keySpecifier() -> Specifier {
        let keyForm = self.pop()
        let key = self.pop()
        let object = self.pop()
        let container = self.pop()
        return Specifier(kind: .key, object: object, container: container, from: key, keyName: Self.keyName(of: keyForm))
    }

    /** The word of a key form: `id`, `named` or `index`. */
    static func keyName(of keyForm: any Expr?) -> String {
        let keyword = keyForm as? Keyword
        let form: Code4? = switch keyword?.code {
        case let .four(code)?: code
        case let .eight(code)? where code.first == "kfrm": code.second
        default: nil
        }
        return switch form {
        case "indx": "index"
        case "name": "named"
        default: "id"
        }
    }

    /**
     `items 2 thru 4 of x`. The compiler keeps the container twice while
     it works out the ends, and each end takes or removes its copy
     (see `SourceFormatter.rangeEnd`). So no copy is left here. The
     value under the range can be the same object, when the range is
     itself the first end of another range:

     ```
     text from words 1 thru 2 to 9 of x     x, 'ctxt', x | x, 'cwor', 1, 2
     ```
     */
    func rangeSpecifier() -> Specifier {
        let to = self.pop()
        let from = self.pop()
        let object = self.pop()
        let container = self.pop()
        // A global that took a copy of this container is an end of its range: see `pushGlobal`.
        self.partGlobals.removeAll { ($0.word === from || $0.word === to) && $0.copy === container }
        return Specifier(kind: .range, object: object, container: container, from: from, to: to)
    }

    /**
     `object whose test`. A global that took a copy of the tested
     object is a side of a comparison of the test: see `pushGlobal`.
     */
    func whoseClause() -> Whose {
        let predicate = self.pop()
        let target = self.pop()
        self.usePartGlobals(in: predicate)
        return Whose(object: target, predicate: predicate)
    }

    /**
     Takes out of `partGlobals` the globals that are a side of a
     comparison of this test, when the copy that they took is the
     tested object: the literal of class 19 (see `It.isTested`).

     A side can be a list, and the compiler writes each item of that
     list as a part of the tested object too:

     ```
     every item of x whose name is in {tab, linefeed}
     ```
     */
    func usePartGlobals(in test: any Expr) {
        if let unary = test as? Unary, unary.op == .not, let value = unary.value {
            self.usePartGlobals(in: value)
            return
        }
        guard let binary = test as? Binary else {
            return
        }
        for side in [binary.left, binary.right].compactMap(\.self) {
            if binary.op == .and || binary.op == .or {
                self.usePartGlobals(in: side)
            } else {
                self.usePartGlobals(side: side)
            }
        }
    }

    /** Does it for one side of a comparison: a global, or a list or a record that has globals. */
    func usePartGlobals(side: any Expr) {
        if let list = side as? List {
            for case let item? in list.elements {
                self.usePartGlobals(side: item)
            }
        } else if let record = side as? Record {
            for case let value? in record.fields.map(\.value) {
                self.usePartGlobals(side: value)
            }
        } else {
            self.partGlobals.removeAll { $0.word === side && ($0.copy as? It)?.isTested == true }
        }
    }

    /**
     Builds a call from a message send.

     The stack holds, from the bottom: the target, the arguments, and
     the argument count on top. Literal `index` names what is called.
     There are three kinds of call:

     ```
     name(a, b)                       positional: a user handler
     polish of x to y given flag:f    labeled: a user handler, named by a byte string
     display dialog "x" buttons b     a command, named by its event code
     ```

     - `positional`: the instruction says the call is of the first kind.
     */
    func message(_ index: Int, _ positional: Bool) {
        let count = self.popNumber()
        let values: [any Expr?] = self.popMany(count)
        let target = self.pop()
        let stored = self.function.literal(index)
        // A byte string is the name of a handler of the user. It is read as a name, which is short
        // (see `Name`), and not as a value: a long value that is read again becomes
        // a mark, and a mark is not a name.
        let name: any Expr
        if let bytes = stored?.bytes {
            self.decompiler.checkName(stored, in: self.function.offset)
            name = StringLiteral(value: Name(bytes: bytes).text)
        } else {
            name = self.literal(index)
        }
        if positional {
            self.push(self.positionalCall(name, target, values))
        } else if let call = self.labeledCall(stored, name, target, values) {
            self.push(call)
        } else {
            self.push(self.commandCall(stored, name, target, values))
        }
    }

    /** `name(a, b)`, or `target's name(a, b)` when the target is not `it`. */
    func positionalCall(_ name: any Expr, _ target: any Expr, _ values: [any Expr?]) -> HandlerCall {
        // The name of a call is not a stored name: it is a value of the code, and damaged code
        // can give any text there.
        let name = (name as? StringLiteral).map { Name($0.value) } ?? "handler"
        return HandlerCall(name: name, target: target is It ? nil : target, arguments: values)
    }

    /**
     A call to a user handler with labeled parameters. The target is
     the direct parameter (`it` when there is none), and the values are
     pairs of a label and a value.

     A byte string is the name of a user handler, never an event code,
     also when it is eight letters long (`describe`). Without arguments
     and without a direct parameter, the call is `name()`.

     - Returns: `nil` when the call is not of this kind.
     */
    func labeledCall(_ stored: Value?, _ name: any Expr, _ target: any Expr, _ values: [any Expr?]) -> any Expr? {
        guard
            stored?.bytes != nil,
            let text = name as? StringLiteral
        else {
            return nil
        }
        if values.isEmpty, target is It {
            return HandlerCall(name: Name(text.value), arguments: [])
        }
        return values.labeledArguments.map { LabeledCall(name: Name(text.value), direct: target is It ? nil : target, arguments: $0) }
    }

    /**
     A call to a command. The target is the direct argument, unless it
     is `it`. The name comes from the dictionary of the application
     that is told, by the event code.

     The target is never a label: the compiler pushes it first, also
     when it is a class alone, and the labels come after it.

     ```
     make login item at end       PushLiteral 'logi', PushLiteral 'insh', PushIt, MakeObjectAlias end,
                                  Push2, MessageSend «make»
     ```

     Without an event code, the stored name is kept as it is. One name
     is known: `path`, with the keyword `to` before its argument, is
     `path to`.
     */
    func commandCall(_ stored: Value?, _ nameExpr: any Expr, _ target: any Expr, _ values: [any Expr?]) -> CommandCall {
        let isUserHandler = stored?.bytes != nil
        let found = isUserHandler ? nil : stored?.eventCode ?? self.eventCode(of: nameExpr)
        var rawName = ""
        if found == nil {
            if let bytes = stored?.bytes, !bytes.isEmpty {
                self.decompiler.checkName(stored, in: self.function.offset)
                rawName = Name(bytes: bytes).text
            }
            if rawName.isEmpty {
                self.decompiler.report(
                    self.function.offset,
                    "cannot recover event code from \(stored.typeName) (literal \(nameExpr.nodeName))",
                )
            }
        }
        let code = found ?? EventCode()
        var command = self.terms?.command(code)
        var keepsCode = false
        // A command of a scripting addition, in a script that does not load them: see `Decompiler.additionsTerms`.
        if
            let additions = self.decompiler.additionsTerms, let event = stored?.eventIdentifier,
            additions.scriptCommand(code) != nil, self.decompiler.scriptTerms?.scriptCommand(code) == nil
        {
            if event.isRawForm {
                keepsCode = true
            } else if command == nil {
                // Its word proves a block that the code does not show.
                self.wordsOfAdditions = true
                command = self.terms?.command(code)
                // Not in a `tell` block for an application: there the source has the code.
                keepsCode = command == nil
            }
        }
        let isPathTo = rawName == "path"
        let name = isPathTo && values.hasKeyword("to  ") ? "path to" : command?.name ?? rawName
        let direct: [any Argument] = target is It ? [] : [DirectArgument(value: target)]
        let call = CommandCall(code: code, name: name, arguments: direct + (command ?? Command()).arguments(values, toIsDirect: isPathTo))
        call.keepsCode = keepsCode
        call.bindsTightly = stored?.eventIdentifier?.bindsTightly == true || tightBindingCommands.contains(code)
        self.keepCodes(of: call)
        return call
    }

    /**
     Reads an event code from the literal as an expression, when the
     stored value has none: an 8-letter text, a constant of 8 bytes, or
     raw data that starts with 8 bytes.
     */
    func eventCode(of name: any Expr) -> EventCode? {
        switch name {
        case let value as StringLiteral where value.value.utf8.count == 8:
            EventCode(bytes: Array(value.value.utf8))
        case let value as Keyword:
            if case let .eight(found)? = value.code {
                found
            } else {
                nil
            }
        case let value as RawDataLiteral where value.data.count >= 8:
            EventCode(bytes: value.data)
        default:
            nil
        }
    }

    /**
     Builds a `continue`, which passes a message on to the parent handler.

     The compiler pushes the receiver first (`me`), and a value used only
     at run time (`PushNext`, which pushes nothing here). The two forms
     differ in where the count is:

     ```
     PositionalContinue   me, arguments…, count, (next), it
     Continue             me, label, value, …, count, (next), direct parameter
     ```

     For `Continue`, the count is the number of labels and values, and
     the direct parameter is `it` when there is none. The stack is put
     in the shape `message` expects (direct parameter, labels and
     values, count), and the call it builds is wrapped.

     The result is an expression, because a `continue` can be used for
     its value. When nothing uses it, `emit` turns it into a statement.
     */
    func continueCall(_ index: Int, _ positional: Bool) {
        if positional {
            if !self.stack.isEmpty, self.stack[self.stack.count - 1] is It {
                _ = self.pop()
            }
        } else {
            let direct = self.pop()
            let count = self.popNumber()
            let values = self.popMany(count)
            _ = self.pop() // the receiver, `me`
            self.push(direct)
            for value in values {
                self.push(value)
            }
            self.push(NumberLiteral(integer: Int64(values.count)))
        }
        self.message(index, positional)
        let call = self.pop()
        if let handlerCall = call as? HandlerCall, handlerCall.target is Me {
            handlerCall.target = nil
        }
        self.push(ContinueExpr(call: call))
    }
}

extension BinaryKind {
    /** The operator of the syntax tree for an operator of the bytecode. */
    init(_ op: Operator) {
        self = switch op {
        case .equal: .equal
        case .notEqual: .notEqual
        case .greaterThan: .greater
        case .greaterThanOrEqual: .greaterEqual
        case .lessThan: .less
        case .lessThanOrEqual: .lessEqual
        case .startsWith: .startsWith
        case .endsWith: .endsWith
        case .contains: .contains
        case .add: .add
        case .subtract: .subtract
        case .multiply: .multiply
        case .divide: .divide
        case .quotient: .quotient
        case .remainder: .remainder
        case .power: .power
        case .concatenate: .concatenate
        }
    }
}

extension Expr {
    /**
     The option names of a `considering` block (`case`, `white space`, …),
     when the expression is the keyword, or the list of keywords, that
     the compiler pushes for the block.
     */
    func considerationNames(_ terms: Registry?) -> [String] {
        if let list = self as? List {
            return list.elements.flatMap { $0?.considerationNames(terms) ?? [] }
        }
        guard let keyword = self as? Keyword else {
            return []
        }
        if !keyword.fallback.isEmpty {
            return [keyword.fallback]
        }
        // An option is one four-character code, or the second half of an
        // eight-character one.
        let option: Code4? = switch keyword.code {
        case let .four(code)?: code
        case let .eight(code)?: code.second
        default: nil
        }
        if let option, let name = terms?.languageEnumeration(option) ?? terms?.term(option) ?? terms?.enumeration(option) {
            return [name]
        }
        let bytes = option?.bytes ?? keyword.code?.bytes ?? []
        return bytes.isEmpty ? [] : [String(decoding: bytes, as: UTF8.self)]
    }
}

extension [any Expr?] {
    /**
     The values as the arguments of a call to a user handler with
     labeled parameters. The compiler pushes each one as a label and a
     value:

     ```
     "flag"  true        given flag:true     a word of the script author
     'to  '  5           to 5                a preposition, by its code
     ```

     `nil` when the values are not pairs of that form.
     */
    var labeledArguments: [LabeledArgument]? {
        guard self.count.isMultiple(of: 2) else {
            return nil
        }
        var arguments: [LabeledArgument] = []
        for index in stride(from: 0, to: self.count, by: 2) {
            switch self[index] {
            case let label as StringLiteral:
                arguments.append(LabeledArgument(label: .word(Name(label.value)), value: self[index + 1]))
            case let label as Keyword:
                guard case let .four(code)? = label.code else {
                    return nil
                }
                arguments.append(LabeledArgument(label: .code(code), value: self[index + 1]))
            default:
                return nil
            }
        }
        return arguments
    }

    /** True when one of the values is the keyword with this code. */
    func hasKeyword(_ code: Code4) -> Bool {
        self.contains { ($0 as? Keyword)?.code == .four(code) }
    }
}

extension Value {
    /**
     The event code (event class and event ID) inside the value: an
     event identifier, an 8-byte string, or the first one found in a
     vector. `nil` when there is none.
     */
    var eventCode: EventCode? {
        var seen = Visited()
        func find(_ value: Value) -> EventCode? {
            switch value {
            case let .object(content):
                if case let .eventIdentifier(event) = content {
                    return event.code
                }
                return find(content)
            case let .bytes(data):
                return data.count == 8 ? EventCode(bytes: data) : nil
            case let .vector(vector):
                // A vector that holds itself is searched once.
                guard seen.enter(vector) else {
                    return nil
                }
                for child in vector.children.dropFirst(vector.hasType ? 1 : 0) {
                    if let code = find(child) {
                        return code
                    }
                }
                return nil
            default:
                return nil
            }
        }
        return find(self)
    }
}

extension Command {
    /**
     Groups the raw arguments of a call to the command into direct,
     named and flag arguments.

     The compiler pushes a named argument as two values: a four-byte
     keyword (the label) and the value.

     ```
     keyword value   → named argument, or with/without flag for a boolean
     'to  ' value    → direct argument (commands such as "path to")
     value           → direct argument
     ```

     A command that no dictionary has is `Command()`: every label is
     then a named argument without a word.

     - `toIsDirect`: the value after `to` is the direct argument, also
       when the dictionary does not say that the command has one.
     */
    func arguments(_ values: [any Expr?], toIsDirect: Bool = false) -> [any Argument] {
        var output: [any Argument] = []
        var index = 0
        while index < values.count {
            defer { index += 1 }
            guard
                let keyword = values[index] as? Keyword,
                case let .four(code)? = keyword.code,
                index + 1 < values.count
            else {
                output.append(DirectArgument(value: values[index]))
                continue
            }
            let value = values[index + 1]
            index += 1
            let parameter = self.parameters[code]
            // The compiler uses the internal keyword "to  " to delimit the
            // direct argument of commands such as Standard Additions' “path to”.
            // `random number from 1 to 10` has a parameter named `to`: it is not this one.
            if code == "to  ", parameter == nil, self.hasDirectParameter || toIsDirect {
                output.append(DirectArgument(value: value))
            } else if let boolean = value as? BooleanLiteral, let parameter, parameter.type == "boolean" {
                output.append(FlagArgument(code: code, name: parameter.name, enabled: boolean.value))
            } else {
                output.append(NamedArgument(code: code, name: parameter?.name ?? "", value: value))
            }
        }
        return output
    }
}
