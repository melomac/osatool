import AST
import Bytecode
import ControlFlow
import Extensions
import Model

/** One handler, rebuilt from its function: the checks of its code, then its statements. */
extension Decompiler {
    /**
     Tells whether the code of a function can be read: the first time
     only (see `smallNodes`).

     A file can use one function in many places: the same handler in
     many slots of a table, or one script object that a handler makes
     with each of a thousand instructions. Each place printed the whole
     code: 1.2 KB of code printed a small script object 7,481 times, in
     2.4 MB of source. The code is in the source once, and each other
     place says so: see `printedAbove`.

     The code is known by the place of its bytes in memory: the values
     of a file stay where they are while it is decompiled. Code with
     no byte has no place of its own, and it is always read.
     */
    func takeCode(of function: Function) -> Bool {
        if self.wasRead(function.code) {
            self.reportRepeatedCode(at: function.offset)
            return false
        }
        self.codeRead.insert(LiteralPath.place(of: function.code))
        return true
    }

    /** True for code that `takeCode` gave before. */
    func wasRead(_ code: [UInt8]) -> Bool {
        !code.isEmpty && self.codeRead.contains(LiteralPath.place(of: code))
    }

    /** Says once that code is not printed a second time. */
    func reportRepeatedCode(at offset: Int) {
        if !self.reportedRepeatedCode {
            self.reportedRepeatedCode = true
            self.report(offset, "the script uses the same code in more than one place: it is printed the first time only")
        }
    }

    /**
     The handler of a function whose code is not read again: its first
     line, and a line that says that the code is printed above.
     */
    func printedAbove(_ function: Function) -> Handler {
        let stored = StoredParameters(function)
        let variables = function.variables.enumerated().map { index, value in
            value.variableIdentifier(or: index < stored.nameCount ? "arg_\(index)" : "var_\(index)")
        }
        let (name, event, isRun) = function.name.functionName(self.options.terms)
        let handler = Handler(name: name, eventCode: event, isRunHandler: isRun)
        if case let .object(.eventIdentifier(identifier)) = function.name {
            handler.isRawEvent = identifier.isRawForm
        }
        handler.parameters = stored.parameters(isUserHandler: event == nil, variables: variables.map(\.text)) { self.literal($0, in: function.offset) }
        handler.body = [Comment(text: "the code of this handler is printed above")]
        return handler
    }

    /**
     Rebuilds one handler from its function.

     - `isTopLevel`: the function is in the table of the script itself,
       not in a script object. It matters for the run handler: see
       `declarations`.
     - `isInitializer`: the function is the one that makes a script
       object defined in a handler (see `actor`). Only such a function
       defines handlers when it runs: see `State.defineHandler`.
     - Throws: in strict mode, on the first problem.
     */
    func function(_ function: Function, _ parentScopes: [NameScope], isTopLevel: Bool = false, isInitializer: Bool = false) throws -> Handler {
        guard self.takeCode(of: function) else {
            return self.printedAbove(function)
        }
        let decoded = try decode(function.offset, function.code, strict: self.options.strict, limit: self.instructionBudget)
        self.instructionBudget -= decoded.instructions.count
        if decoded.isCut {
            let message = "the script has more than \(maximumInstructions) instructions: the rest of its code is not read"
            if self.options.strict {
                throw ScriptError(message)
            }
            // Once for the handler that is cut, not for each one after it.
            if !self.reportedInstructionLimit {
                self.reportedInstructionLimit = true
                self.report(function.offset, message)
            }
        }
        // A decoding problem met here is reported by this stage.
        for var item in decoded.diagnostics {
            item.stage = .decompile
            self.add(item)
        }
        let shape = try self.checkShape(decoded, of: function)
        let isUnstructured = !shape.isEmpty
        // Such code is printed with the jumps it makes: see `RunPlan`.
        let plan = isUnstructured
            ? runPlan(
                function.code, listed: decoded.instructions, findings: shape,
                command: function.isCommand(literal:), word: function.isCode(literal:), number: function.wholeNumber(ofLiteral:),
            )
            : nil
        // Its stack is followed on the paths a run can take: what is found there is said in the source too.
        _ = try self.report(plan?.stackFindings ?? [], of: function)
        // The stack is followed in the blocks that the shape gives: without the shape, there is nothing to follow.
        var stack = isUnstructured || decoded.isCut ? StackCheck() : self.stackCheck(decoded, of: function)
        var usesOtherValues = try self.report(stack.findings, of: function)
        if usesOtherValues {
            stack.depths = []
        }
        let stored = StoredParameters(function)
        let parameterCount = stored.nameCount
        var variables: [String] = []
        for (index, value) in function.variables.enumerated() {
            let fallback = index < parameterCount ? "arg_\(index)" : "var_\(index)"
            // A name stored as a code has the key of that code: see `Variable`.
            variables.append(value.variableIdentifier(or: fallback).text)
            self.checkName(value, in: function.offset)
        }
        variables = try self.distinctNames(variables, of: function, decoded.instructions, parameterCount: parameterCount)
        let errorNames: [String: String]
        (variables, errorNames) = try self.withErrorNames(variables, of: function, decoded.instructions)
        let (name, event, isRun) = function.name.functionName(self.options.terms)
        for name in [function.name] + stored.labeled.map(\.label) {
            self.checkName(name, in: function.offset)
        }
        let handler = Handler(name: name, eventCode: event, isRunHandler: isRun)
        if case let .object(.eventIdentifier(identifier)) = function.name {
            handler.isRawEvent = identifier.isRawForm
        }
        handler.parameters = stored.parameters(isUserHandler: event == nil, variables: variables) { self.literal($0, in: function.offset) }
        let state = State(decompiler: self, function: function, handler: handler, variables: variables, parentScopes: parentScopes)
        state.isInitializer = isInitializer
        state.errorNames = errorNames
        state.plan = plan
        state.wordsOfAdditions = self.hasWordsOfAdditionsOnly(function)
        self.openStates.append(state)
        defer { self.openStates.removeLast() }
        // What the file keeps of the source of the handler: its comments, its empty lines, and
        // where its `using terms from` blocks end. Not for code that no compiler wrote: its
        // stored source is not the source of that code.
        let kept = self.options.comments && !isInitializer ? self.storedSource(of: function) : HandlerSource()
        if plan == nil, !usesOtherValues {
            state.usingTermsEnds = kept.usingTerms.count <= maximumUsingTermsBlocks ? kept.usingTerms : []
            state.notesMade = !kept.expressionForms.isEmpty || self.options.forcedForms != nil
        }
        if try self.read(decoded.instructions, state, usesOtherValues ? [] : stack.depths) {
            usesOtherValues = true
        }
        // True when every instruction that a run can reach was read.
        var isWhole = !decoded.isCut
        if let plan {
            let hidden = try self.hiddenStatements(plan, like: state)
            handler.body.append(contentsOf: hidden.statements)
            isWhole = isWhole && hidden.isWhole
        }
        // Code that was not read to its end can define more handlers than the ones met.
        if isInitializer, isWhole {
            self.initializerDefinitions[ObjectIdentifier(function.raw)] = state.definedLiterals
        }
        if isInitializer {
            self.initializerDefinitionCode[ObjectIdentifier(function.raw)] = state.definedCode
        }
        // The comments of the file are put among the statements that the code gave. In code that
        // no compiler wrote, the lines that the tool adds must not be taken for those of the file.
        if plan == nil, !usesOtherValues, !state.usesOtherValues {
            self.addComments(kept, to: handler, of: function, &state.places)
            self.addForms(kept.expressionForms + (self.options.forcedForms ?? []).flatMap { form in state.made.map { (form, $0.end) } }, to: state.made)
            if self.options.forcedForms?.contains(.article) == true {
                Self.addTargetArticles(handler.body)
            }
        } else if kept.commentCount > 0 {
            self.report(function.offset, "the file keeps comments for this handler (\(kept.commentCount)): they are not printed, because its code is not what a compiler writes")
        }
        handler.body = self.nestUsingTerms(handler.body, state.places)
        // The block is around the handler of the script that holds all of it: the stored source
        // of a script object defined in a handler has its own blocks, and this one is not there.
        if state.wordsOfAdditions, self.openStates.count > 1 {
            self.openStates[0].wordsOfAdditions = true
        } else {
            handler.usesWordsOfAdditions = state.wordsOfAdditions
        }
        if plan != nil {
            handler.body = self.withUnreached(handler.body, state.unreached).statements
        }
        self.handlerUse[ObjectIdentifier(handler)] = (state.globalNames, variables, state.parentDepth)
        handler.variableCodes = Set(function.variables.indices.compactMap { state.variableCode($0) }).union(state.wordGlobals)
        // Where the code of each statement is. The lines that are added after this are no code.
        if let offset = function.codeOffset {
            var statements = state.hiddenCode
            state.places.noteRanges(of: handler.body, end: decoded.instructions.end(ofInstructionAt:), in: &statements)
            handler.code = HandlerCode(offset: offset, size: function.code.count, statements: statements)
        }
        // The places of the variables say something only in code that a compiler wrote.
        let uses = plan == nil && !usesOtherValues && !state.usesOtherValues && !decoded.isCut ? self.firstUses(of: function, decoded.instructions) : nil
        let usedFirst = uses == nil ? [] : self.usedFirst(of: function, decoded.instructions)
        handler.body.insert(contentsOf: self.declarations(of: handler, state, isTopLevelRun: isTopLevel && isRun, firstUses: uses, usedFirst: usedFirst), at: 0)
        usesOtherValues = usesOtherValues || state.usesOtherValues
        if isUnstructured || usesOtherValues {
            handler.isUnstructured = true
            handler.body.insert(Comment(text: isUnstructured ? unstructuredMark : otherValuesMark), at: 0)
        }
        return handler
    }

    /**
     True when the function has a command of a scripting addition that
     the source named by its word, in a script that does not load them,
     and no `using terms from scripting additions` block of its own:
     the block is around the handler (see `additionsTerms`). All of
     the handler is then read with these words.

     With a block of its own, the commands are read where they are:
     see `State.commandCall`.
     */
    func hasWordsOfAdditionsOnly(_ function: Function) -> Bool {
        guard let additions = self.additionsTerms, let script = self.scriptTerms else {
            return false
        }
        var hasWord = false
        for literal in function.literals {
            if literal.isConstant("osax") {
                return false
            }
            if let event = literal.eventIdentifier, !event.isRawForm, let code = literal.eventCode {
                hasWord = hasWord || (additions.scriptCommand(code) != nil && script.scriptCommand(code) == nil)
            }
        }
        return hasWord
    }

    /**
     Reads instructions into a state, one after the other, then closes
     the blocks that are still open and makes the last statement.

     - `depths`: for each instruction, what the system holds once it
       has run (see `stackCheck`), or nothing to compare.
     - Returns: true when the values held after an instruction are not
       those of `depths`. It is reported once.
     - Throws: in strict mode, on the first problem.
     */
    func read(_ instructions: [Instruction], _ state: State, _ depths: [StackDepth?] = []) throws -> Bool {
        let function = state.function
        var differs = false
        for (index, inst) in instructions.enumerated() {
            state.closeAt(inst.offset)
            state.closeLogic(inst.offset)
            state.endUsingTerms(at: inst.offset)
            if let plan = state.plan {
                state.mark(inst.offset)
                state.noteReach(plan.reaches(inst.offset))
            }
            if state.startsStatement {
                state.statementStart = inst.offset
                state.startsStatement = false
            }
            state.offset = inst.offset
            state.instructionEnd = inst.end
            state.following = index + 1 < instructions.count ? instructions[index + 1].opcode : nil
            do {
                try state.instruction(inst)
            } catch {
                self.report(function.offset, at: inst.offset, error.message)
                if self.options.strict {
                    throw error
                }
            }
            state.noteMade()
            // The values held here are compared with those the system holds: see `stackCheck`.
            if !differs, depths.indices.contains(index), let depth = depths[index], !depth.fits(state.stack.count) {
                differs = true
                let message = "\(inst.mnemonic) leaves \(state.stack.count) values to read where the system has \(depth.values): \(otherValuesNote)"
                self.report(function.offset, at: inst.offset, message)
                if self.options.strict {
                    throw ScriptError(message)
                }
            }
            try self.report(notesOf: state, at: inst.offset)
            if state.underflow {
                let error = ScriptError("expression stack underflow")
                self.report(function.offset, at: inst.offset, error.message)
                state.underflow = false
                if self.options.strict {
                    throw error
                }
            }
            state.beforePrevious = state.previous
            state.previous = inst.opcode
        }
        state.closeAt(1 << 30)
        while state.blocks.count > 1 {
            state.closeTop()
        }
        if state.pending != nil, !state.stack.isEmpty {
            state.assignPending(state.assigned(state.pop()))
        }
        state.flushPatternParts()
        // A command that no statement took keeps the target of its `tell` block: see `State.withTellBlocks`.
        if !state.told.isEmpty {
            state.told = [:]
            state.notes.append("a `tell` block that the compiler added has a command that no statement uses: the block is not printed")
        }
        try self.report(notesOf: state, at: instructions.last?.offset ?? 0)
        // A global that took the copy of a container, and that no range of that container and
        // no filter has: the system keeps the copy, and it goes on with other values.
        if let left = state.partGlobals.first {
            let message = "PushGlobal reads a global in the place of a part of an object, and no range or filter has it: \(otherValuesNote)"
            self.report(function.offset, at: left.offset, message)
            if self.options.strict {
                throw ScriptError(message)
            }
            differs = true
        }
        return differs
    }

    /**
     Returns the statements of the instructions that a run reaches
     inside other instructions (`RunPlan.hiddenRuns`). A jump into the
     bytes of an instruction makes the system read other instructions
     from there, which the reading from the start does not have:

     ```
     0000d  1d000a    TestIf → 0x18         as it is read from the start
     0000e    00      Equal                 as a run reads it, from a jump to 0xe
     0000f    0a….    Or → …
     ```

     Each group is read alone, under the label that the jump names,
     and ends with a jump to the place where it goes on in the code
     that is read from the start.

     A `DefineProcedure` among them defines a handler like any other
     one: it is added to `State.definedLiterals` of the function.

     - `state`: the state of the function, for its names.
     - Returns: the statements, and false for `isWhole` when some of
       these instructions were not read.
     */
    func hiddenStatements(_ plan: RunPlan, like state: State) throws -> (statements: [any Stmt], isWhole: Bool) {
        var out: [any Stmt] = []
        var isWhole = true
        for run in plan.hiddenRuns {
            // These instructions count like the others: see `maximumInstructions`.
            guard self.instructionBudget >= run.count else {
                out.append(Comment(text: "more instructions are reached that way: they are not printed"))
                isWhole = false
                break
            }
            self.instructionBudget -= run.count
            let part = Handler(name: state.handler.name, eventCode: state.handler.eventCode, isRunHandler: state.handler.isRunHandler)
            let inner = State(decompiler: self, function: state.function, handler: part, variables: state.variables, parentScopes: state.parentScopes)
            inner.isInitializer = state.isInitializer
            inner.errorNames = state.errorNames
            inner.plan = plan
            _ = try self.read(run, inner)
            inner.places.noteRanges(of: part.body, end: run.end(ofInstructionAt:), in: &state.hiddenCode)
            state.definedLiterals.append(contentsOf: inner.definedLiterals)
            state.definedCode.merge(inner.definedCode) { first, _ in first }
            out.append(contentsOf: part.body)
            if let next = plan.continuation(of: run) {
                let place = plan.place(next)
                out.append(JumpTo(label: place.label, place: place.text))
            }
        }
        return (out.isEmpty ? [] : [Comment(text: hiddenMark)] + out, isWhole)
    }

    /**
     Gathers the statements that no run reaches into `Unreached`
     blocks, which are printed as comments.

     A block is one of them when no run reaches its first line, nor
     any statement inside it. If not, it is printed, and what is not
     reached inside it is gathered there.

     - `unreached`: see `State.unreached`.
     - Returns: the statements, and true when no run reaches any of them.
     */
    func withUnreached(_ statements: [any Stmt], _ unreached: Set<ObjectIdentifier>, depth: Int = 0) -> (statements: [any Stmt], noneRuns: Bool) {
        // `using terms from` blocks can be many, one inside the other: past a depth, nothing is gathered.
        guard depth < 2 * maximumBlockDepth else {
            return (statements, false)
        }
        var out: [any Stmt] = []
        var group: [any Stmt] = []
        var noneRuns = true
        for statement in statements {
            var isUnreached = unreached.contains(ObjectIdentifier(statement))
            let bodies = statement.bodies
            if !bodies.isEmpty {
                let inner = bodies.map { self.withUnreached($0, unreached, depth: depth + 1) }
                isUnreached = isUnreached && inner.allSatisfy(\.noneRuns)
                if !isUnreached {
                    statement.setBodies(inner.map(\.statements))
                }
            }
            if isUnreached {
                group.append(statement)
                continue
            }
            if !group.isEmpty {
                out.append(Unreached(body: group))
                group = []
            }
            // A block that a jump enters past its first line.
            if statement.isOpenedBlock, unreached.contains(ObjectIdentifier(statement)) {
                out.append(Comment(text: "no run reaches the first line of the block that follows: a jump leads inside it"))
            }
            out.append(statement)
            // A comment says nothing of a run.
            if !(statement is Comment) {
                noneRuns = false
            }
        }
        if !group.isEmpty {
            out.append(Unreached(body: group))
        }
        return (out, noneRuns)
    }

    /**
     Reports what the state noted while it made a statement.

     - Throws: in strict mode, the first note.
     */
    func report(notesOf state: State, at offset: Int) throws {
        let notes = state.notes
        state.notes = []
        for note in notes {
            self.report(state.function.offset, at: offset, note)
            if self.options.strict {
                throw ScriptError(note)
            }
        }
    }

    /**
     Follows the value stack of a function as the system keeps it (see
     `stackFindings`).

     The statements are rebuilt with a stack of expressions that holds
     the values of one statement at a time. That is right for the code
     of a compiler, which keeps no value from one statement to the
     next. A file changed by hand can, and then a command runs with
     another value than the one printed beside it. Each such place is
     a finding.

     The check also gives, for each instruction, how many values of
     the statement the system has once it has run. `function` compares
     that with what `State.stack` holds: where the two differ, this
     tool read the instruction in another way than the system runs it,
     and that is reported too.
     */
    func stackCheck(_ decoded: DecodedFunction, of function: Function) -> StackCheck {
        // The same `tell` blocks as `State.isImplicitTell`.
        let implicitTell = { index in self.compilerTells.adds(tellAt: index, of: decoded.instructions, in: function) }
        return stackFindings(
            decoded.instructions, implicitTell: implicitTell,
            command: function.isCommand(literal:), word: function.isCode(literal:), number: function.wholeNumber(ofLiteral:),
        )
    }

    /**
     Reports the findings of `stackCheck`. The handler is still printed,
     with a first line that says what it is worth (`otherValuesMark`).

     - Returns: true when there is a finding.
     - Throws: in strict mode, the first finding.
     */
    func report(_ findings: [Finding], of function: Function) throws -> Bool {
        for finding in findings {
            let message = "\(finding.message): \(otherValuesNote)"
            self.report(function.offset, at: finding.offset, message)
            if self.options.strict {
                throw ScriptError(message)
            }
        }
        return !findings.isEmpty
    }

    /**
     Checks that the code of a function has the shape a compiler writes
     (see `shapeFindings`), and reports each place where it does not.

     The statements are rebuilt by reading the instructions in the order
     of their addresses. That is the order they run in only for this
     shape. For another one the handler is still printed, because its
     statements are worth reading, but with a diagnostic for each place
     and a first line that says so (`unstructuredMark`). Its jumps that
     end no block are printed as jumps, and what no run reaches as
     comments: see `RunPlan`.

     Code that was cut is not checked: its end is missing, and that was
     reported.

     - Returns: the places where the code does not have the shape.
     - Throws: in strict mode, the first finding.
     */
    func checkShape(_ decoded: DecodedFunction, of function: Function) throws -> [Finding] {
        if decoded.isCut {
            return []
        }
        let findings = shapeFindings(decoded.instructions, size: function.code.count)
        for finding in findings {
            let message = "\(finding.message): \(unstructuredNote)"
            self.report(function.offset, at: finding.offset, message)
            if self.options.strict {
                throw ScriptError(message)
            }
        }
        return findings
    }

    /** The handlers that the last functions defined when they run, to print after them. */
    func takeHandlersDefinedAtRunTime() -> [Member] {
        defer { self.handlersDefinedAtRunTime = [] }
        return self.handlersDefinedAtRunTime.map(Member.handler)
    }

    /**
     Puts in each `using terms from` block the statements that follow
     it. The compiled script says where a block starts, not where it
     ends (see `State.discard`), and the block only tells the compiler
     which words to read.

     An editable script keeps where the block ends
     (`State.endUsingTerms`): the block is given the statements that
     start before that offset. Without it, the block is given all that
     is left of the block around it:

     ```
     using terms from application "Finder"      using terms from application "Finder"
     set a to 1                                     set a to 1
     set b to 2                                     set b to 2
                                                end using terms from
     ```

     A comment of the source that ends the last line of the block
     follows the block as `placeComments` left it: it stays after it.

     - `places`: where the statements start in the code, and where the
       blocks end.
     */
    func nestUsingTerms(_ statements: [any Stmt], _ places: CodePlaces = CodePlaces()) -> [any Stmt] {
        // From the last statement to the first: `after` is what follows, last first.
        var after: [any Stmt] = []
        for statement in statements.reversed() {
            switch statement {
            case let node as If:
                node.then = self.nestUsingTerms(node.then, places)
                node.else = self.nestUsingTerms(node.else, places)
            case let node as Repeat:
                node.body = self.nestUsingTerms(node.body, places)
            case let node as Try:
                node.body = self.nestUsingTerms(node.body, places)
                node.errorBody = self.nestUsingTerms(node.errorBody, places)
            case let node as Tell:
                node.body = self.nestUsingTerms(node.body, places)
            case let node as Considering:
                node.body = self.nestUsingTerms(node.body, places)
            case let node as Timeout:
                node.body = self.nestUsingTerms(node.body, places)
            case let node as Transaction:
                node.body = self.nestUsingTerms(node.body, places)
            default:
                break
            }
            if let block = statement as? UsingTerms {
                var body = Array(after.reversed())
                // What follows the block, in order.
                var following: [any Stmt] = []
                if let comment = body.first as? SourceComment, comment.place == .endOfLine {
                    body.removeFirst()
                    following = [comment]
                }
                if let end = places.ends[ObjectIdentifier(block)] {
                    // A line with no place in the code goes with the statement before it.
                    let inside = body.prefix { places.started[ObjectIdentifier($0)].map { $0 < end } ?? true }.count
                    following += body[inside...]
                    body.removeSubrange(inside...)
                }
                block.body = body
                after = following.reversed() + [block]
            } else {
                after.append(statement)
            }
        }
        return after.reversed()
    }
}
