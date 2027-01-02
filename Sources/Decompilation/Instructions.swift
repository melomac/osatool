import AST
import Bytecode
import ControlFlow
import Extensions
import FAS
import Model
import Terminology

extension State {
    /**
     Applies one instruction to the state.

     Every opcode has one line here. An opcode that needs more than a
     few lines has its own method, below.

     - Throws: `ScriptError` for a byte that has no operation.
     */
    func instruction(_ inst: Instruction) throws {
        switch inst.opcode {
        // Values
        case let .pushLiteral(index): self.push(self.literal(index))
        case let .pushInteger(value): self.push(NumberLiteral(integer: Int64(value)))
        case .pushTrue: self.push(BooleanLiteral(value: true))
        case .pushFalse: self.push(BooleanLiteral(value: false))
        case .pushEmpty: self.push(List())
        case .pushIt: self.push(It())
        case .pushMe: self.push(Me())
        // A marker that is not put on the stack: the instruction after it (`Pop`, `Error`) sees it in `previous`.
        case .pushUndefined: break
        case let .pushVariable(index): self.push(self.local(index))
        case let .popVariable(index): self.setPending(self.local(index))
        case let .pushGlobal(literal): self.pushGlobal(literal)
        case let .popGlobal(literal): self.setPending(self.global(literal))
        case let .pushParentVariable(depth, index): self.push(self.parentVariable(depth, index))
        case let .popParentVariable(depth, index): self.setPending(self.parentVariable(depth, index))
        case .dup: self.duplicate()
        case .gcSwap: self.swap()
        case .pop: self.discard()
        case .makeVector: self.makeList()
        case .makeList: self.makeList(isLinked: true)
        case .makeRecord: self.makeRecord()
        case let .makeObjectAlias(form): self.makeSpecifier(form)
        case let .makeComp(index): try self.makeComparison(index)
        case .clone: self.push(CopyExpr(value: self.read(self.pop())))
        case .objectAliasQuote: self.push(Reference(value: self.pop()))
        case let .defineActor(literal): self.defineScriptObject(literal)
        // Operators
        case let .binary(op): self.binary(BinaryKind(op))
        case .coerce: self.coerce()
        case .negate: self.push(Unary(op: .negate, value: self.pop()))
        case .not: self.push(Unary(op: .not, value: self.pop()))
        case let .and(end): self.logic.append(LogicState(op: .and, left: self.read(self.pop()), end: end))
        case let .or(end): self.logic.append(LogicState(op: .or, left: self.read(self.pop()), end: end))
        // Statements
        case .setData: self.setPending(self.pop(), isData: true)
        case .copyData: self.copyData()
        case .storeResult: self.storeResult()
        case .return: self.returnValue(isLast: inst.offset + inst.length >= self.function.code.count)
        case .error: self.raiseError()
        case .exit: self.emit(ExitRepeat())
        // Calls
        case let .messageSend(literal): self.message(literal, false)
        case let .positionalMessageSend(literal): self.message(literal, true)
        case let .continue(literal): self.continueCall(literal, false)
        case let .positionalContinue(literal): self.continueCall(literal, true)
        // Blocks
        case let .testIf(target) where self.plan?.jumps.contains(inst.offset) == true:
            self.jumpAway(to: target, unless: self.read(self.pop()))
        case let .jump(target) where self.plan?.jumps.contains(inst.offset) == true:
            self.jumpAway(to: target)
        case let .testIf(elseAt): self.open(Block(.if(If(condition: self.read(self.pop()))), elseAt: elseAt))
        case let .jump(target): self.jump(to: target, from: inst.offset)
        case let .linkRepeat(end): self.open(Block(.repeat(Repeat(kind: .forever)), endAt: end))
        case .repeatNTimes: self.repeatTimes()
        case .repeatWhile: self.repeatCondition(.while)
        case .repeatUntil: self.repeatCondition(.until)
        case let .repeatInCollection(variable): try self.repeatInCollection(variable)
        case let .repeatInRange(variable): self.repeatInRange(variable)
        case .tell: self.beginTell()
        case .endTell: self.endTell()
        case let .consider(end): self.beginConsider(end: end)
        case .endConsider: self.end(\.considerNode)
        case .beginTimeout: self.open(Block(.timeout(Timeout(seconds: self.read(self.pop())))))
        case .endTimeout: self.end(\.timeoutNode)
        case let .beginTransaction(end): self.beginTransaction(end: end)
        case .endTransaction: self.endTransaction()
        case let .errorHandler(handler): self.open(Block(.try(Try()), elseAt: handler))
        case let .endErrorHandler(end): self.endErrorHandler(end: end)
        case let .handleError(message, number): self.handleError(message, number)
        case let .of(end): self.beginOf(end: end)
        case .endOf: self.endOf()
        // An empty line that ends a block: see `Blank`.
        case .getResult: self.emptyLastLine()
        // Opcodes that leave no trace in the source. `PushNext` gives a
        // value used at run time by the `Continue` that follows it.
        case .pushNext, .endDefineActor, .matchLiteral:
            break
        case let .defineProcedure(literal), let .defineClosure(literal): try self.defineHandler(literal, inst)
        case let .defineProperty(literal): self.defineProperty(literal)
        case .getData: self.getData()
        case .invalid:
            throw ScriptError("unsupported opcode \(inst.mnemonic) (0x\(inst.byte.hex(width: 2)))")
        }
    }

    // MARK: - Jumps of code changed by hand

    /**
     A `Jump` or a `TestIf` that ends no block: it is printed as a jump
     (see `RunPlan`).

     What the statement being read has made so far is printed first. It
     ran before the jump, and its values go with the run, not with the
     instructions that follow in the code:

     ```
     PushLiteral "a", Push0, MessageSend log      log "a"
     Jump → 0x19                                  «jump to label 2»
     ```
     */
    func jumpAway(to target: Int, unless test: any Expr? = nil) {
        self.flushPendingExpression()
        self.emit(self.jumpStatement(to: target, unless: test))
    }

    // MARK: - Values

    /**
     Pushes a global.

     A global of the language can stand in the place of a part of an
     object: an end of a range, or a side of the test of a filter. The
     compiler writes no `Pop` for the copy of the container there, and
     the instructions around the global tell the place (see
     `globalStandsForPart`). The global takes the copy, as a part
     does, and it keeps that it did: the raw form of `return` is the
     only one that has this code (see `SourceFormatter.keepsCode`).

     ```
     text 1 thru tab of x                 …, GCSwap, PushGlobal 'tab ', MakeObjectAlias
     text 1 thru «property ret » of x     …, GCSwap, PushGlobal 'ret ', MakeObjectAlias
     text 1 thru return of x              …, GCSwap, Pop, PushGlobal 'ret ', MakeObjectAlias
     ```

     The system does not take the copy: the value stays on its stack.
     So the reading is the one of the system only where the printed
     line compiles to the same instructions. The global is noted in
     `partGlobals` until a range of the same container has it as an
     end (`rangeSpecifier`), or the test of a filter has it as a side
     (`whoseClause`).
     */
    func pushGlobal(_ literal: Int) {
        let value = self.global(literal)
        if
            let word = value as? Keyword, self.function.isCode(literal: literal),
            globalStandsForPart(after: self.previous, before: self.following), !self.stack.isEmpty
        {
            self.partGlobals.append((word, self.pop(), self.offset))
            word.isPart = true
        }
        self.push(value)
    }

    func duplicate() {
        if let top = stack.last {
            self.push(top)
        }
    }

    func swap() {
        if self.stack.count >= 2 {
            self.stack.swapAt(self.stack.count - 1, self.stack.count - 2)
        }
    }

    /**
     Removes the top of the stack. A `Pop` right after `PushUndefined`
     removes that marker, which is not on the stack.

     After a store (`PopVariable`, `SetData`), the value removed is the
     one that was stored. It is one name of a pattern (see
     `takePatternPart`), or the store is a statement that ends here.
     After `CopyData`, it is what that instruction left, which is not
     on the stack: the statement, or the part of a pattern, is made
     already (see `copyData`).

     Inside a handler, `using terms from` leaves its application, pushed
     and removed at once. Most often nothing in the code says where the
     block ends (see `endUsingTerms`, `endUsingTermsAfterEmptyLine`):

     ```
     using terms from application "Finder"       PushLiteral, Pop
     using terms from scripting additions        PushIt, PushLiteral 'osax', MakeObjectAlias every, Pop
     using terms from script "Tools"             PushMe, PushLiteral 'scpt', PushLiteral "Tools",
                                                 MakeObjectAlias index, Pop
     ```
     */
    func discard() {
        // Only the `Pop` of the last branch removes the object of several parts.
        self.sharedContainerSeen = nil
        // After `CopyData`, the value removed is what that instruction left: it is not on the stack.
        if self.previous == .pushUndefined || self.previous == .copyData {
            return
        }
        if self.pending == nil, let top = self.stack.last, let block = self.usingTerms(top) {
            _ = self.pop()
            let end = self.usingTermsEnd(at: self.offset)
            self.openUsingTerms.append(OpenUsingTerms(
                node: block, block: self.blocks[self.blocks.count - 1], application: top.applicationName, end: end, library: top.libraryName,
            ))
            self.places.ends[ObjectIdentifier(block)] = end
            self.emit(block)
            return
        }
        if let target = self.pending, self.takePatternPart(target) {
            // One name of `set {a, b} to …` is set: see `PatternPart`.
            self.pending = nil
        } else if self.pending != nil, !self.stack.isEmpty {
            // The target was set from this value when its instruction ran
            // (`BCPopVariable`). The statement is made now: a value pushed
            // after this `Pop` is not the one the target has.
            self.assignPending(self.assigned(self.pop()))
        } else if !self.stack.isEmpty {
            let top = self.pop()
            // `{name} of x`: `x` is removed once its parts are made (see `sharedContainer`).
            if self.isMade(self.stack.last, from: top) {
                self.sharedContainerSeen = top
            } else if let variable = top as? Variable, let library = self.decompiler.libraryNames[variable.name.text], self.isVariablePush(self.previous) {
                // `tools's (frobnicate 3)`: the name that a `use` line gives to a script library.
                self.owner = (variable, library, self.stack.count)
            }
        }
    }

    /** True for an instruction that pushes a variable and does nothing else. */
    func isVariablePush(_ opcode: Opcode?) -> Bool {
        switch opcode {
        case .pushVariable?, .pushGlobal?, .pushParentVariable?: true
        default: false
        }
    }

    /**
     Returns the `using terms from` block that the value on top of the
     stack opens when `Pop` removes it now, or `nil` (see `discard`).
     The statements of the block are put in it later: see
     `Decompiler.nestUsingTerms`.
     */
    func usingTerms(_ top: any Expr) -> UsingTerms? {
        if case .pushLiteral = self.previous, top.applicationName != nil {
            return UsingTerms(application: top)
        }
        if self.previous == .makeObjectAlias(form: .every), let node = top as? Specifier, node.container is It,
           (node.object as? Keyword)?.code == .four("osax")
        {
            return UsingTerms()
        }
        if self.previous == .makeObjectAlias(form: .index), top is Specifier, top.libraryName != nil {
            return UsingTerms(application: top)
        }
        return nil
    }

    /**
     Pops a count, then that many values, and returns them in push
     order.

     The count is a value of the code, and damaged code can hold any
     number there. A negative count is treated as zero. A count larger
     than the stack is an underflow: only what the stack has is taken,
     so that a count of a billion does not ask for a billion places.
     */
    func popCounted() -> [any Expr?] {
        let count = max(popNumber(), 0)
        if count > self.stack.count {
            self.underflow = true
        }
        return self.popMany(count)
    }

    /**
     Makes a list from a count and that many values. The instruction
     says which kind the source has:

     ```
     {a, b}      PushVariable a, PushVariable b, Push2, MakeVector
     [a, b]      PushVariable a, PushVariable b, Push2, MakeList
     ```
     */
    func makeList(isLinked: Bool = false) {
        let elements = self.popCounted().map { $0.map(self.read) }
        if isLinked {
            self.push(List(elements: elements, isLinked: true))
        } else {
            self.push(self.sharedContainer(elements) ?? List(elements: elements))
        }
    }

    /**
     Reads `{name, size} of x` back from its list.

     The compiler makes `{name of x, size of x}` from it, with `x`
     worked out once and used for each item (`Dup`). So each item is
     made from the very same object, which two references written one
     by one never are. When all the items are made, the compiler
     removes `x` (`Pop`), and the count of the list follows.

     An item can be a part of `x`, a part of such a part, and `x`
     itself (see `isMade`):

     ```
     {it, length} of x              {x, length of x}
     {length, name of word 1} of x  {length of x, name of word 1 of x}
     ```

     The items stay as they are, with the object in them: the printer
     does not name it there (see `SourceFormatter.partsOfObject`).

     - Returns: `nil` when the list is not of this kind.
     */
    func sharedContainer(_ elements: [any Expr?]) -> any Expr? {
        guard let container = self.sharedObject(of: elements) else {
            return nil
        }
        return Specifier(kind: .property, object: List(elements: elements), container: container)
    }

    /**
     Returns the object that all these values are made from, when the
     compiler removed it just before the count of the list or of the
     record that has them (`Pop`, then the count). Returns `nil` for
     any other values.
     */
    func sharedObject(of values: [any Expr?]) -> any Expr? {
        guard
            self.beforePrevious == .pop, !values.isEmpty, let container = self.sharedContainerSeen,
            values.allSatisfy({ self.isMade($0, from: container) })
        else {
            return nil
        }
        return container
    }

    /**
     True for a value that the compiler made from a copy of an object:
     the object itself, a part of it, a part of such a part, a filter
     of one, or a call that gets one. It must be the same object, not
     one that is written the same way.

     ```
     {it, name of word 1, word 1 whose length > 2, count} of x
     ```

     A list or a record of such values in the list is already a part
     of the object here: see `sharedContainer`.
     */
    func isMade(_ value: any Expr?, from container: any Expr) -> Bool {
        switch value {
        case let value? where value === container:
            true
        case let value as Specifier:
            self.isMade(value.container, from: container)
        case let value as Whose:
            self.isMade(value.object, from: container)
        case let value as CommandCall:
            // `{count, length} of x`: the object is what the command gets.
            self.isGiven((value.arguments.first as? DirectArgument)?.value, container)
        case let value as HandlerCall:
            self.isGiven(value.target, container)
        case let value as LabeledCall:
            self.isGiven(value.direct, container)
        default:
            false
        }
    }

    /**
     True for the value that a call gets, when it is made from a copy
     of an object (see `isMade`). A call keeps no value for the target
     of a `tell` block (see `commandCall`), so a call with no value is
     made from such a target: `{count, length} of it`.
     */
    func isGiven(_ value: any Expr?, _ container: any Expr) -> Bool {
        value == nil ? container is It : self.isMade(value, from: container)
    }

    /**
     Notes that the value on top of the stack is read (`GetData`).

     For a reference, this is what `get` does in the source, so the
     reference becomes `get reference`. The compiler also reads a
     reference by itself in some places; there `read` takes the `get`
     away again.
     */
    func getData() {
        guard let top = self.stack.last else {
            return
        }
        var isReference = top is Specifier || top is Whose || top is GetExpr || (top as? Binary)?.op == .of
        // A variable named by a word that names a property, like `quote`, is
        // read the same way, and it keeps that it was read: see `SourceFormatter.variable`.
        if let variable = top as? Variable, variable.code != nil {
            variable.isRead = true
            isReference = true
        }
        // A global of the language is read like a property too: `tab`, `pi`.
        if let global = top as? Keyword, global.isGlobal {
            global.isRead = true
            isReference = true
        }
        if isReference {
            self.stack[self.stack.count - 1] = GetExpr(value: top)
        }
    }

    /**
     Returns a value as it is where the compiler reads a reference by
     itself: one `get` around it is not from the source.

     These places were found with the compiler, by writing `item 1 of x`
     and `(get item 1 of x)` in each one and comparing the code:

     ```
     read by the compiler            not read: `get` is from the source
     an item of a list, a record     an operand of + & = < contains, of `as`
     an operand of `and`, `or`       an argument of a handler or a command
     an index: item (…) of x         a container: item 1 of (…)
     if, repeat … times, while       repeat with i in (…)
     return, a whole statement       tell (…), error (…)
     set x to …, copy … to x         (there `get` reads a second time)
     ```
     */
    func read(_ value: any Expr) -> any Expr {
        (value as? GetExpr)?.value ?? value
    }

    /**
     Returns a value as the pending target takes it. `set` reads the
     value by itself when the target is a variable, and not when it is
     a part of an object: there a `get` is from the source.

     ```
     set y to name of s                   PushVariable s, …, GetData, PopVariable y
     set value of x to name of s          no GetData
     set value of x to (get name of s)    GetData
     ```
     */
    func assigned(_ value: any Expr) -> any Expr {
        self.pendingIsData ? value : self.read(value)
    }

    /** Notes the target that the next value is for. `isData`: the target is a part of an object (`SetData`). */
    func setPending(_ target: any Expr, isData: Bool = false) {
        self.pending = target
        self.pendingIsData = isData
    }

    /** Builds a record from labels and values pushed in turn. */
    func makeRecord() {
        let values = self.popCounted()
        let record = Record()
        var index = 0
        while index + 1 < values.count {
            record.fields.append(RecordField(label: values[index], value: values[index + 1].map(self.read)))
            index += 2
        }
        // `{a:name, b:it} of x`: as for a list, see `sharedContainer`.
        if let container = self.sharedObject(of: record.fields.map(\.value)) {
            self.push(Specifier(kind: .property, object: record, container: container))
        } else {
            self.push(record)
        }
    }

    /**
     Rebuilds a script object defined inside a handler. Its name is the
     pending assignment target, or the name pushed for it.
     */
    func defineScriptObject(_ literal: Int) {
        let raw = function.literal(literal)?.vector
        // The place of the script in the source is its stored source, which has its comments.
        var source = Value.null
        if case let .pushLiteral(index) = self.previous, case let .statement(record)? = self.function.literal(index) {
            source = .statement(record)
        }
        var name: Name?
        if let variable = pending as? Variable {
            name = variable.name
            self.pending = nil
        } else {
            // The place of the script in the source is on top, and its name
            // under it (`BCDefineActor` takes the two). The compiler writes
            // `PushUndefined` for one that is missing, which is not on the
            // stack.
            if self.previous != .pushUndefined, !self.stack.isEmpty {
                _ = self.pop()
            }
            if self.beforePrevious != .pushUndefined, !self.stack.isEmpty {
                let nameExpr = self.pop()
                if let text = nameExpr as? StringLiteral {
                    // Damaged code can give any text there: see `Name`.
                    name = Name(text.value)
                } else if let variable = nameExpr as? Variable {
                    name = variable.name
                }
            }
        }
        if let raw {
            let codes = self.variables.indices.map { self.variableCode($0) }
            self.push(self.decompiler.actor(raw, name, [NameScope(self.variables, codes: codes)] + self.parentScopes, in: self, source: source))
        } else {
            self.push(ScriptObject(name: name ?? ""))
        }
    }

    /**
     `DefineProcedure` and `DefineClosure` give a handler to the script
     object the code runs in. The handler is a literal of the function,
     and it is defined under its own name (`BCDefineHandler`).

     The compiler writes them in one place: the function that makes a
     script object defined in a handler, for each handler of that
     object. `Decompiler.actor` prints those.

     The system runs them anywhere. In a file changed by hand, any
     handler can so define another one when it runs, or replace one:

     ```
     on helper()                 the handler of the table, which is printed
         return "ls"
     end helper
     DefineProcedure 3           in the run handler: literal 3 is another `helper`
     do shell script helper()    runs the one of the literal
     ```

     So the handler of the literal is rebuilt and printed after this
     one, a line marks the place where it is defined, and the whole is
     reported.

     - Throws: the report, once the work is done.
     */
    func defineHandler(_ literal: Int, _ inst: Instruction) throws {
        if self.isInitializer {
            self.definedLiterals.append(literal)
            if self.definedCode[literal] == nil {
                self.definedCode[literal] = inst.offset ..< inst.offset + inst.length
            }
            // The compiler defines the handlers of a script object one after the other, in no block.
            guard self.blocks.count > 1 else {
                return
            }
            let name = self.function.literal(literal)?.vector.flatMap { Function(offset: literal, vector: $0) }?.name.functionName(self.decompiler.options.terms).name ?? ""
            self.emit(Comment(text: "the handler \(name) of the script object is defined here"))
            throw ScriptError("\(inst.mnemonic) defines the handler \(name.text.quoted) of a script object inside a block: a compiler defines it in every case")
        }
        let decompiler = self.decompiler
        guard
            let raw = self.function.literal(literal)?.vector,
            let procedure = Function(offset: literal, vector: raw)
        else {
            throw ScriptError("\(inst.mnemonic) defines a handler from literal \(literal), which is not one")
        }
        let name = procedure.name.functionName(decompiler.options.terms).name
        let error = ScriptError("\(inst.mnemonic) defines the handler \(name.text.quoted) when this code runs: a compiler writes this only for a script object")
        self.emit(Comment(text: "the handler \(name) is defined here, when this code runs: it is printed after this handler"))
        // A handler that is defined in two places is printed once.
        guard decompiler.rebuiltAtRunTime.insert(ObjectIdentifier(raw)).inserted else {
            throw error
        }
        guard
            decompiler.runTimeDefinitionDepth < maximumScriptObjectDepth,
            decompiler.rebuiltAtRunTime.count <= maximumScriptObjectsInHandlers
        else {
            throw ScriptError("\(error.message); too many handlers are defined this way, and this one is not printed")
        }
        decompiler.runTimeDefinitionDepth += 1
        defer { decompiler.runTimeDefinitionDepth -= 1 }
        let defined = try decompiler.function(procedure, self.parentScopes)
        let owner = self.handler.isRunHandler ? "the run handler" : "the handler \(self.handler.name)"
        defined.body.insert(Comment(text: "defined when \(owner) runs, at 0x\(inst.offset.hex): it takes the place of a handler of the same name"), at: 0)
        decompiler.handlersDefinedAtRunTime.append(defined)
        throw error
    }

    /**
     `property parent : x` of a script object defined inside a handler.
     The value is on the stack, and the literal is the code `pare`. The
     other properties are variables of the object: see
     `Decompiler.actor`.
     */
    func defineProperty(_ literal: Int) {
        guard !self.stack.isEmpty else {
            return
        }
        let value = self.read(self.pop())
        // Damaged code can name any value here, and a long one: it is converted like any value, in full once.
        var name = self.decompiler.literal(self.function.literal(literal), in: self.function.offset)
        if let keyword = name as? Keyword, keyword.code == .four("pare") {
            name = Keyword(code: .four("pare"), fallback: "parent")
        }
        self.emit(SetStmt(target: name, value: value))
    }

    // MARK: - Operators

    func binary(_ kind: BinaryKind) {
        let right = self.pop()
        let left = self.pop()
        self.push(Binary(op: kind, left: left, right: right))
    }

    func coerce() {
        let right = self.pop()
        let left = self.pop()
        self.push(Coerce(value: left, type: right))
    }

    // MARK: - Statements

    /**
     `copy x to y`, for a target that is not a variable.

     In a pattern, a part whose name is a reference has its own
     `CopyData`, and `Pop` then removes what that instruction left:

     ```
     copy x to {name of y, z}
       x, Dup, item 1, y, 'pnam', MakeObjectAlias, CopyData, Pop     one part, kept (see `takePatternPart`)
       Dup, item 2, GetData, Clone, PopVariable z, Pop
     ```
     */
    func copyData() {
        let target = self.pop()
        if self.following == .pop, self.pending == nil, self.takePatternPart(target, isCopied: true) {
            return
        }
        let source = self.pop()
        self.emit(Copy(source: source, target: target))
    }

    /**
     `GetResult`: the empty line, or the comment, that ends a block (see
     `Blank`). The block that is open is noted, with the `using terms
     from` block that is the innermost one in it: the next instruction
     says whether the line ends that one (`endUsingTermsAfterEmptyLine`).
     */
    func emptyLastLine() {
        let current = self.blocks[self.blocks.count - 1]
        self.emptyLine = (current, self.openUsingTerms.last { $0.block === current }?.node)
        self.emit(Blank())
    }

    /**
     Ends a `using terms from` block at the empty line that ends it.

     Nothing in the code closes such a block. But when its last line is
     an empty line or a comment, the compiler writes `GetResult` for
     that line, as for any block, and then `StoreResult` for the block,
     because a statement follows it:

     ```
     using terms from scripting additions      PushIt, PushLiteral 'osax', MakeObjectAlias, Pop
         log 1                                 Push1, Push0, MessageSend log, StoreResult
                                               GetResult
     end using terms from                      StoreResult
     log 2                                     Push2, Push0, MessageSend log
     ```

     `GetResult` then `StoreResult`, in one list of statements, is in no
     other place: an empty line among statements has no code, and every
     other block is closed between the two, by an instruction or by the
     end of its code. The compiler was asked. So the innermost `using
     terms from` block of that list ends there, at the offset of the
     `StoreResult`, as the stored source of the script would say
     (`endUsingTerms`).

     When the block is the last statement of the list, no `StoreResult`
     follows, and the empty line can as well be the one of the block
     around it: the two sources compile to the same code.
     */
    func endUsingTermsAfterEmptyLine() {
        let current = self.blocks[self.blocks.count - 1]
        guard
            let line = self.emptyLine,
            line.block === current,
            let node = line.usingTerms,
            self.stack.count <= current.stackBase,
            self.pending == nil,
            let index = self.openUsingTerms.lastIndex(where: { $0.node === node })
        else {
            return
        }
        self.openUsingTerms.remove(at: index)
        self.places.ends[ObjectIdentifier(node)] = self.offset
    }

    /**
     Ends a statement: the value on the stack is assigned to the pending
     target, or becomes a statement of its own.
     */
    func storeResult() {
        if self.previous == .getResult {
            self.endUsingTermsAfterEmptyLine()
        }
        if self.stack.isEmpty {
            return
        }
        let value = self.pop()
        // The compiler sometimes pushes the value twice.
        if let top = stack.last, top === value {
            _ = self.pop()
        }
        if let assignment = self.pending == nil ? self.patternAssignment(of: value) : nil {
            self.emit(assignment)
            return
        }
        if self.pending != nil || self.read(value) is ScriptObject {
            self.assignPending(self.assigned(value))
        } else {
            self.emit(Expression(value: self.read(value)))
        }
    }

    /**
     - `isLast`: the instruction is the last one of the function. The
       compiler ends every function with a `Return`: that one is not a
       `return` of the source.
     */
    func returnValue(isLast: Bool) {
        // `set {a, b} to f()` as the last statement: the value of the
        // parts is still on the stack, and it is the value of the pattern.
        if self.emitPatternAssignment() {
            return
        }
        if self.pending != nil, !self.stack.isEmpty {
            self.assignPending(self.assigned(self.pop()))
        } else if !self.stack.isEmpty {
            let value = self.read(self.pop())
            if !isLast {
                self.emit(Return(value: value, explicit: true))
            } else {
                self.emit(Expression(value: value))
            }
        } else if !isLast {
            // A valueless return before the function epilogue is explicit.
            // The final valueless Return is compiler-generated and omitted.
            self.emit(Return(explicit: true))
        }
    }

    /**
     Builds an `error` statement. The stack holds `me`, then a label
     and a value for each part, their count, and the message:

     ```
     error "text" number 42      me | 'errn' 42 | 2 | "text"
     error number -128           me | 'errn' -128 | 2 | (no message)
     ```

     Without a message the compiler writes `PushUndefined`, which is
     not on the stack.
     */
    func raiseError() {
        var message: any Expr?
        if self.previous != .pushUndefined {
            message = self.pop()
        }
        let count = self.popNumber()
        let values = self.popMany(count)
        if !self.stack.isEmpty {
            _ = self.pop()
        }
        var args: [any Argument] = message.map { [DirectArgument(value: $0)] } ?? []
        args.append(contentsOf: (self.decompiler.options.terms?.command(EventCode()) ?? Command()).arguments(values))
        self.emit(ErrorStmt(arguments: args))
    }

    // MARK: - Blocks

    /** A forward jump inside an `if` block gives the end of the block: an `else` follows. */
    func jump(to target: Int, from offset: Int) {
        guard self.blocks.count > 1 else {
            return
        }
        let block = self.blocks[self.blocks.count - 1]
        if block.scope.ifNode != nil, target > offset {
            self.flushPendingExpression()
            block.endAt = target
        }
    }

    func repeatTimes() {
        if let (_, node) = self.current(\.repeatNode) {
            node.kind = .times
            _ = self.pop()
            node.times = self.read(self.pop())
        }
    }

    func repeatCondition(_ kind: RepeatKind) {
        if let (_, node) = self.current(\.repeatNode) {
            node.kind = kind
            node.condition = self.read(self.pop())
        }
    }

    /**
     `repeat with x in list`. The stack holds the list, the number of
     its items and the index of the first one:

     ```
     list, Dup, «class» item, 2, MessageSend count      the list, then `count` of it
     Push1, PushUndefined, RepeatInCollection
     ```

     The system goes from the index to the number it finds there
     (`BCRepeatInCollection`), and the statement that is printed says
     neither. So the number must be `count` of that same list: with
     another one, the loop does not go through the list that is read.
     `stackFindings` checks the index.

     - Throws: when the number is another value.
     */
    func repeatInCollection(_ variable: Int) throws {
        if let (_, node) = self.current(\.repeatNode) {
            node.kind = .in
            node.variable = Name(self.variable(variable))
            node.variableCode = self.variableCode(variable)
            _ = self.pop()
            let count = self.pop()
            let collection = self.pop()
            node.collection = collection
            if !self.isItemCount(count, of: collection) {
                self.usesOtherValues = true
                throw ScriptError("RepeatInCollection takes a number of passes that is not the count of its list: \(otherValuesNote)")
            }
        }
    }

    /** True when `count` is `count` of the items of `collection`, as the compiler writes it for a loop. */
    func isItemCount(_ count: any Expr, of collection: any Expr) -> Bool {
        guard
            let command = count as? CommandCall,
            command.code == "corecnte",
            command.target == nil,
            command.arguments.count == 2,
            let direct = command.arguments[0] as? DirectArgument,
            direct.value === collection,
            let each = command.arguments[1] as? NamedArgument,
            each.code == "kocl",
            (each.value as? Keyword)?.code == .four("cobj")
        else {
            return false
        }
        return true
    }

    func repeatInRange(_ variable: Int) {
        if let (_, node) = self.current(\.repeatNode) {
            node.kind = .range
            node.variable = Name(self.variable(variable))
            node.variableCode = self.variableCode(variable)
            node.by = self.read(self.pop())
            node.to = self.read(self.pop())
            node.from = self.read(self.pop())
        }
    }

    /** Closes the innermost open block of one kind, and the blocks inside it. */
    func end<Node>(_ node: (Scope) -> Node?) {
        if let (block, _) = self.current(node) {
            self.flushPendingExpression()
            self.closeThrough(block)
        }
    }

    /**
     Opens a `tell` block. What the statement worked out before it is
     looked at now: see `Block.isFirstValue`.
     */
    func beginTell() {
        let block = Block(.tell(Tell(target: self.pop())))
        let base = min(self.blocks[self.blocks.count - 1].stackBase, self.stack.count)
        block.isFirstValue = self.pending == nil && self.patternParts.isEmpty && self.logic.isEmpty && self.stack[base...].allSatisfy { value in
            switch value {
            case is StringLiteral, is NumberLiteral, is BooleanLiteral, is MissingLiteral, is Me: true
            case let node as Keyword: !node.isGlobal
            default: false
            }
        }
        self.open(block)
    }

    /**
     Closes a `tell` block. One that the compiler added by itself is
     not a statement: its command stays on the stack, and the
     expression around it uses it.

     The command is printed alone where the compiler then adds the
     same block again (see `isPrintedAlone`). Where it does not, the
     command gets the block back when its statement is made, which is
     where the tool knows what the statement does with the value (see
     `withTellBlocks`).
     */
    func endTell() {
        if let (block, node) = self.current(\.tellNode) {
            if self.blocks.last === block, let command = self.commandOfCompilerTell(block, node) {
                block.isHidden = true
                if self.blocks.count > 1 {
                    self.blocks[self.blocks.count - 2].holdsCompilerTell = true
                }
                if !self.isPrintedAlone(command, toldTo: node.target) {
                    self.told[ObjectIdentifier(command)] = ToldCommand(
                        command: command, node: node, isFirstValue: block.isFirstValue, parts: block.parts(last: self.offset),
                        made: self.offset, start: self.statementStart,
                    )
                }
            } else {
                self.flushPendingExpression()
            }
            self.closeThrough(block)
        }
    }

    /**
     Opens a `considering` or `ignoring` block. The compiler pushes two
     lists of attributes: the considered ones, then the ignored ones.
     */
    func beginConsider(end: Int) {
        let terms = self.decompiler.options.terms
        let ignored = self.pop().considerationNames(terms)
        var considered = self.pop().considerationNames(terms)
        if considered.isEmpty, ignored.isEmpty {
            considered = ["case"]
        }
        self.open(Block(.consider(Considering(options: considered, ignored: ignored)), endAt: end))
    }

    /**
     Opens a `with transaction` block. The compiler pushes the session
     before it, or `PushUndefined`, which is not on the stack, when the
     source names none.
     */
    func beginTransaction(end: Int) {
        let session = self.previous == .pushUndefined || self.stack.isEmpty ? nil : self.read(self.pop())
        self.open(Block(.transaction(Transaction(session: session)), endAt: end))
    }

    func endTransaction() {
        if let (block, _) = self.current(\.transactionNode) {
            self.flushPendingExpression()
            self.closeThrough(block)
        }
    }

    /** The end of the `try` part: what follows is the `on error` part. */
    func endErrorHandler(end: Int) {
        if let (block, _) = self.current(\.tryNode) {
            self.flushExpression()
            if !block.inElse {
                block.secondAt = self.offset
            }
            block.inElse = true
            block.endAt = end
        }
    }

    /**
     Reads the `on error` line. The first literal is the name of the
     variable for the message. The second one is a chain with one link
     for each other part, in the order of the source:

     ```
     on error msg number n from f       'errn' → "n",  'erob' → "f"
     on error number -128               'errn' → -128
     ```

     Each part is a pattern, like a parameter of a handler: a name, a
     word stored as a code, a value, or a list or a record of them
     (see `ParameterNames`).

     ```
     on error quote number {a, b}
     ```
     */
    func handleError(_ message: Int, _ parts: Int) {
        guard let (_, node) = self.current(\.tryNode) else {
            return
        }
        // A name is printed as the variable that takes it is: see `Decompiler.withErrorNames`.
        func printed(_ name: String) -> String {
            self.errorNames[name.lowercased()] ?? name
        }
        node.errorName = Name(printed(self.literalName(message)))
        if node.errorName.isEmpty, let value = self.function.literal(message) {
            node.errorPattern = self.errorReceiver(value)
        }
        var seen = Visited()
        var link = self.function.literal(parts)?.binding
        while let binding = link, seen.enter(.binding(binding)) {
            // A link without a known code is the number: the first part there was.
            let code = binding.key.object?.constant.map { Code4(rawValue: UInt32(truncatingIfNeeded: $0.value)) }
            if let label = code.flatMap({ ErrorLabel(code: $0) }) ?? (node.parameters.isEmpty ? .number : nil) {
                if let name = binding.value.bytes {
                    self.decompiler.checkName(binding.value, in: self.function.offset)
                    node.parameters.append(ErrorParameter(label, Variable(name: Name(printed(Name(bytes: name).text)))))
                } else if let receiver = self.errorReceiver(binding.value) {
                    node.parameters.append(ErrorParameter(label, receiver))
                }
            }
            link = binding.next.binding
        }
    }

    /**
     Returns what receives one part of an error in an `on error` line,
     or `nil` when the line has nothing for that part.
     */
    func errorReceiver(_ value: Value) -> any Expr? {
        var reader = ParameterReader()
        guard let pattern = reader.pattern(value) else {
            return nil
        }
        for name in pattern.storedNames {
            self.decompiler.checkName(name, in: self.function.offset)
        }
        var names = ParameterNames(variables: self.variables)
        // A name is printed as the variable that takes it is: see `Decompiler.withErrorNames`.
        names.errorLine = (self.function.variables, { self.errorNames[$0.lowercased()] ?? $0 })
        return pattern.expr(&names) { self.decompiler.literal($0, in: self.function.offset) }
    }

    /**
     Opens an `of` scope. The system makes the value on top the target
     of what follows, as `tell` does, and leaves it on the stack for
     the code of the scope (`BCOf`):

     ```
     container                     the stack before
     Of                            what the target was | container
     …                             what the target was | value
     EndOf                         value
     ```

     So the container stays on the stack here too, and the code of the
     scope takes it as the system gives it: see `endScope`.

     No script that a compiler of today writes has these instructions:
     they are read for the scripts of older ones.
     */
    func beginOf(end: Int) {
        if self.stack.isEmpty {
            // Nothing to scope: the place of the container is kept, and the lack of it reported.
            let missing = self.pop()
            self.push(missing)
        }
        let container = self.stack[self.stack.count - 1]
        self.blocks.append(Block(.of(container: container, stackBase: self.stack.count - 1), endAt: end))
    }

    /** Closes an `of` scope: see `endScope`. */
    func endOf() {
        guard let (block, scope) = self.current(\.ofScope) else {
            return
        }
        while self.blocks.count > 1, self.blocks[self.blocks.count - 1] !== block {
            self.closeTop()
        }
        if self.blocks.count > 1 {
            self.blocks.removeLast()
        }
        self.endScope(scope.container, scope.stackBase)
    }

    /**
     Leaves the value of an `of` scope on the stack, in the place of
     its container.

     The code of the scope does one of two things with the container.
     When it builds its value from it, that value is the whole
     expression. When it only removes it, the container was there to be
     the target, and the expression is `value of container`:

     ```
     x, Of, PushLiteral «name», MakeObjectAlias, EndOf        name of x
     x, Of, Pop, PushIt, Push0, MessageSend «count», EndOf    (count it) of x
     ```

     - `stackBase`: the place of the container on the stack.
     */
    func endScope(_ container: any Expr, _ stackBase: Int) {
        var value: any Expr = MissingLiteral()
        if self.stack.count > stackBase {
            value = self.pop()
            // A container that the code of the scope left there goes with the scope.
            if self.stack.count > stackBase {
                self.stack.removeSubrange(stackBase...)
            }
        }
        self.push(value.holds(container) ? value : Binary(op: .of, left: value, right: container))
    }
}

extension Expr {
    /**
     True when `node` is this expression or a part of it: the very
     same node, not one that prints alike. Only so many parts are
     looked at; past that, the answer is no.
     */
    func holds(_ node: any Expr) -> Bool {
        var waiting: [any Expr] = [self]
        var seen: Set<ObjectIdentifier> = []
        while let current = waiting.popLast(), seen.count < 65536 {
            if current === node {
                return true
            }
            if seen.insert(ObjectIdentifier(current)).inserted {
                waiting.append(contentsOf: current.children)
            }
        }
        return false
    }
}
