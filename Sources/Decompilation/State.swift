import AST
import Bytecode
import ControlFlow
import Extensions
import FAS
import Model
import Terminology

/**
 How deep one expression can be. A long chain of `&`, as some scripts
 make to hide a text, is as deep as it is long, so the limit is far
 above what was seen; the printer is still fast at that depth.
 */
let maximumExpressionDepth = 50000

/** How many blocks can be open, one inside the other. */
let maximumBlockDepth = 1024

/**
 What an open block is, with the node that receives its statements.

 An `of` scope is not a block of statements: it builds the expression
 `value of container`. `stackBase` is the height of the stack when the
 scope was opened.
 */
enum Scope {
    case root
    case `if`(If)
    case `repeat`(Repeat)
    case `try`(Try)
    case tell(Tell)
    case consider(Considering)
    case timeout(Timeout)
    case transaction(Transaction)
    case of(container: any Expr, stackBase: Int)

    var ifNode: If? {
        if case let .if(node) = self {
            node
        } else {
            nil
        }
    }

    var repeatNode: Repeat? {
        if case let .repeat(node) = self {
            node
        } else {
            nil
        }
    }

    var tryNode: Try? {
        if case let .try(node) = self {
            node
        } else {
            nil
        }
    }

    var tellNode: Tell? {
        if case let .tell(node) = self {
            node
        } else {
            nil
        }
    }

    var considerNode: Considering? {
        if case let .consider(node) = self {
            node
        } else {
            nil
        }
    }

    var timeoutNode: Timeout? {
        if case let .timeout(node) = self {
            node
        } else {
            nil
        }
    }

    var transactionNode: Transaction? {
        if case let .transaction(node) = self {
            node
        } else {
            nil
        }
    }

    var ofScope: (container: any Expr, stackBase: Int)? {
        if case let .of(container, stackBase) = self {
            (container, stackBase)
        } else {
            nil
        }
    }

    /** The statement the block becomes when it is closed. */
    var statement: any Stmt? {
        switch self {
        case .root, .of: nil
        case let .if(node): node
        case let .repeat(node): node
        case let .try(node): node
        case let .tell(node): node
        case let .consider(node): node
        case let .timeout(node): node
        case let .transaction(node): node
        }
    }
}

/**
 A block that is still open while the bytecode is walked.

 - `elseAt`: the offset where the second part starts (`else`, `on error`).
 - `endAt`: the offset where the block ends, or 0 when not known yet.
 - `inElse`: true once statements go to the second part.
 - `stackBase`: see `State.open`.
 */
final class Block {
    let scope: Scope
    var elseAt: Int
    var endAt: Int
    var inElse = false
    /** The size of the stack when the block was opened: what is above belongs to its statements. */
    var stackBase = 0
    /** For a `tell`: true when it is one that the compiler added by itself, which is not printed where it closes. See `State.endTell`. */
    var isHidden = false
    /** True when a `tell` that the compiler added was closed directly inside this block: see `State.commandOfCompilerTell`. */
    var holdsCompilerTell = false
    /**
     For a `tell`: true when the statement worked out nothing before
     the block, but values that no command changes (a number, a text,
     `me`). The block can then run before the statement, with the same
     result: see `State.withTellBlocks`.
     */
    var isFirstValue = false
    /** The offset of the instruction that opened the block. */
    var openedAt = 0
    /** The offset of the last instruction of the first part, once statements go to the second part. */
    var secondAt: Int?

    init(_ scope: Scope, elseAt: Int = 0, endAt: Int = 0) {
        self.scope = scope
        self.elseAt = elseAt
        self.endAt = endAt
    }

    /**
     Where the lists of statements of the block are in the code, in the
     order of `Stmt.bodies`, when the block closes after the instruction
     at `last`: see `CodePlaces`.
     */
    func parts(last: Int) -> [CodePlaces.Part] {
        let second = self.secondAt ?? last
        switch self.scope {
        case .if, .try:
            return [CodePlaces.Part(after: self.openedAt, last: second), CodePlaces.Part(after: second, last: last)]
        default:
            return [CodePlaces.Part(after: self.openedAt, last: last)]
        }
    }
}

/**
 Where the statements of a handler are in its code. The stored source
 of a script says where each of its comments is by an offset in the
 code, and this is what the offset is compared with (see
 `Decompiler.placeComments`).

 ```
 0006  PushVariable y
 0007  Push2
 0008  GreaterThan
 0009  TestIf → 0x16           if y > 2 then        made at 9
 000c  PushVariable y
 000d  Push0
 000e  MessageSend log
 0011  StoreResult                 log y            made at 0x11
 0012  GetResult                                    made at 0x12
 0013  Jump → 0x17             end if               its statements: after 9, up to 0x16
 ```

 A statement is noted with the instruction that made it, which is the
 last one of its code or the one after. A block is noted with the
 instruction that opened it: what comes before in the code is its
 first line, and what comes after is its statements.

 A statement is also noted with the first instruction that was read
 for it: the one after the instruction that made the statement before.
 It is where the code of the statement starts, or a little before:

 ```
 0011  StoreResult                 log y            made at 0x11
 0012  GetResult                   (an empty line)  starts at 0x12
 0013  StoreResult
 0014  PushVariable z          log z                starts at 0x13
 ```
 */
struct CodePlaces {
    /** The instructions of one list of statements: those after `after`, up to `last`. */
    struct Part {
        var after: Int
        var last: Int
    }

    /** For each statement, the offset of the instruction that made it. */
    private(set) var made: [ObjectIdentifier: Int] = [:]
    /** For each statement, the offset of the first instruction that was read for it. */
    private(set) var started: [ObjectIdentifier: Int] = [:]
    /**
     For a statement that is noted before the last instruction of its
     code, the offset of that instruction: see `State.madeOffset`.
     */
    private(set) var last: [ObjectIdentifier: Int] = [:]
    /** For each block, its lists of statements, in the order of `Stmt.bodies`. */
    var parts: [ObjectIdentifier: [Part]] = [:]
    /**
     For a `using terms from` block, the offset where the stored
     source ends it: the statements that start before it are those of
     the block (see `State.endUsingTerms`).
     */
    var ends: [ObjectIdentifier: Int] = [:]
    /**
     The statements that are noted, kept as long as their offsets. A
     statement is noted by its address in memory, and it can be taken
     out of the tree before the handler is printed. If it was freed
     then, a statement made later could get its address, and its
     offsets with it.
     */
    private var noted: [any Stmt] = []

    /**
     Notes the instruction that made a statement, and the first one
     read for it. What is noted first is kept.

     - `last`: the last instruction of the code of the statement, when
       it comes after `offset`.
     */
    mutating func note(_ statement: any Stmt, at offset: Int, last: Int? = nil, from start: Int) {
        let key = ObjectIdentifier(statement)
        if self.made[key] == nil {
            self.made[key] = offset
            if let last, last > offset {
                self.last[key] = last
            }
            if self.started[key] == nil {
                self.noted.append(statement)
            }
        }
        self.noteStart(statement, at: start)
    }

    /** Notes where a line starts that is no code: a comment or an empty line of the source, put where its offset says. */
    mutating func noteStart(_ statement: any Stmt, at start: Int) {
        let key = ObjectIdentifier(statement)
        if self.started[key] == nil {
            self.started[key] = start
            if self.made[key] == nil {
                self.noted.append(statement)
            }
        }
    }

    /**
     Notes in `out` the instructions of each statement of `statements`,
     and of those inside them: see `HandlerCode`.

     ```
     a line     from the first instruction read for it to the one that made it,
                which is the last one of its code
     a block    from the first instruction read for it to the last one of its
                last list of statements
     ```

     A statement has the instructions of those inside it in its range,
     also where the code does not have them in that order. A `using
     terms from` block is no code: its range is the one of its
     statements.

     - `end`: for the offset of an instruction, the offset after its
       last byte, or `nil` when no instruction starts there.
     - Returns: the range that holds all of them, or `nil` when none
       has one.
     */
    @discardableResult
    func noteRanges(of statements: [any Stmt], end: (Int) -> Int?, in out: inout [ObjectIdentifier: HandlerCode.Statement]) -> Range<Int>? {
        var whole: Range<Int>?
        for statement in statements {
            let key = ObjectIdentifier(statement)
            var range: Range<Int>?
            if let first = self.started[key], let made = self.made[key] {
                let line = self.last[key] ?? made
                let last = Swift.max(line, self.parts[key]?.map(\.last).max() ?? line)
                // A statement that was made before the first instruction was read has no code.
                if end(first) != nil, let after = end(last), first < after {
                    range = first ..< after
                }
            }
            for body in statement.bodies {
                if let inner = self.noteRanges(of: body, end: end, in: &out) {
                    range = range?.joined(inner) ?? inner
                }
            }
            if let range {
                out[key] = HandlerCode.Statement(node: statement, range: range)
                whole = whole?.joined(range) ?? range
            }
        }
        return whole
    }
}

extension Range<Int> {
    /** The smallest range that holds this one and `other`. */
    func joined(_ other: Range<Int>) -> Range<Int> {
        Swift.min(self.lowerBound, other.lowerBound) ..< Swift.max(self.upperBound, other.upperBound)
    }
}

extension [Instruction] {
    /**
     The offset after the last byte of the instruction that starts at
     `offset`, or `nil` when none does. The instructions are in the
     order of the code.
     */
    func end(ofInstructionAt offset: Int) -> Int? {
        var low = 0
        var high = self.count
        while low < high {
            let middle = (low + high) / 2
            if self[middle].offset < offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < self.count && self[low].offset == offset ? self[low].end : nil
    }
}

/**
 A `using terms from` block whose statements are being read.

 - `block`: the open block that the line is in.
 - `application`: the application whose words are known inside, or
   `nil` for `using terms from scripting additions`.
 - `end`: the offset where the stored source ends the block, or `nil`
   when it does not say: the block then lasts to the end of `block`.
 */
struct OpenUsingTerms {
    let node: UsingTerms
    let block: Block
    let application: ApplicationName?
    var end: Int?
    /** The name of the script library, for `using terms from script "Tools"`. */
    var library: String?
}

/**
 A `tell` block that the compiler added by itself around a command, and
 that the command needs when it is printed: see `State.withTellBlocks`.
 */
struct ToldCommand {
    /**
     The command. It is found by its address in memory, so it is kept
     here: a command that no statement takes would be freed, and the
     next one made could get its address, and this block with it.
     */
    var command: CommandCall
    /** The block, with its target and no statement yet. */
    var node: Tell
    /** See `Block.isFirstValue`. */
    var isFirstValue: Bool
    /** Where the block is in the code: see `CodePlaces`. */
    var parts: [CodePlaces.Part]
    /** The offset of the `EndTell`. */
    var made: Int
    /** The offset of the first instruction of the statement that the block is in. */
    var start: Int
}

/** The left side of an `and` / `or` waiting for its right side. */
struct LogicState {
    var op: BinaryKind
    var left: any Expr?
    var end: Int
}

/**
 The state of one function while its bytecode is walked.

 ```
 stack     expressions built so far, like the runtime value stack
 blocks    open blocks, innermost last; blocks[0] is the handler body
 pending   the target of an assignment waiting for its value
 pattern   the parts of `set {a, b} to …` found so far
 logic     open `and` / `or` operations
 ```
 */
final class State {
    let decompiler: Decompiler
    let function: Function
    let handler: Handler
    var stack: [any Expr] = []
    var blocks: [Block] = [Block(.root)]
    /** The `using terms from` blocks that are open, each with the block it is in: see `terms` and `endUsingTerms`. */
    var openUsingTerms: [OpenUsingTerms] = []
    /**
     True once the handler has a command of a scripting addition that
     the source named by its word, where no block of the code gives
     the word: the source has `using terms from scripting additions`
     around the handler. See `Decompiler.additionsTerms`.
     */
    var wordsOfAdditions = false
    /**
     Where the empty line of the last `GetResult` is: the block that
     was open, and the `using terms from` block that was the innermost
     one there. See `endUsingTermsAfterEmptyLine`.
     */
    var emptyLine: (block: Block, usingTerms: UsingTerms?)?
    /** Where the stored source of the handler has its `using terms from` blocks: see `HandlerSource.usingTerms`. */
    var usingTermsEnds: [(start: Int, end: Int)] = []
    var pending: any Expr?
    /** True when `pending` is a part of an object, the target of `SetData`: see `assigned`. */
    var pendingIsData = false
    /**
     The commands that the compiler told by itself, and whose `tell`
     block is still to print, by command: see `withTellBlocks`.
     */
    var told: [ObjectIdentifier: ToldCommand] = [:]
    /** What was found while a statement was made, for a diagnostic: `Decompiler.read` reports it. */
    var notes: [String] = []
    /**
     The name of a script library that the code pushed and removed at
     once, with the size of the stack then: the command that follows
     is written `name's (command)`. See `keepCodes`.
     */
    var owner: (variable: Variable, library: String, depth: Int)?
    /** The parts of an assignment to a pattern, found so far: see `PatternPart`. */
    var patternParts: [PatternPart] = []
    /** The value the parts come from. */
    var patternBase: any Expr?
    /**
     The object that the last `Pop` removed, when the value under it
     is made from that object: see `sharedContainer`. `nil` when the
     last `Pop` removed any other value.
     */
    var sharedContainerSeen: any Expr?
    var previous: Opcode?
    /** The instruction before `previous`. */
    var beforePrevious: Opcode?
    /** The instruction after the one being read, or `nil` at the end of the code. */
    var following: Opcode?
    var variables: [String]
    var parentScopes: [NameScope]
    var logic: [LogicState] = []
    var underflow = false
    /** How many tables up the farthest name read or set with `PushParentVariable` is. */
    var parentDepth = 0
    /** The names read or set as globals, in the order they are first used. */
    var globalNames: [String] = []
    /**
     The globals of the script objects defined in this code whose
     `global` line is in this code, or further out: see
     `Decompiler.globalLine`.
     */
    var liftedGlobals: [String] = []
    /** The names of `globalNames` and of `localNames`, to find one without reading the whole list. */
    private var knownGlobals: Set<String> = []
    private var knownLocals: Set<String> = []
    /** The names of the variables read or set as locals, in the order they are first used. */
    var localNames: [String] = []
    /**
     The codes read or set as globals that are no globals of the
     language, in the order they are first used. Such a code is a
     global only under a `global` line of this function: see
     `Decompiler.declarations`.
     */
    var wordGlobals: [Code4] = []
    /** The size, the depth and the bytes of text of each expression seen in this function: see `measure`. */
    var sizes: [ObjectIdentifier: (node: any Expr, size: Int, depth: Int, text: Int)] = [:]
    /** The expressions that a statement has printed: see `findRepeats`. */
    var printed: Set<ObjectIdentifier> = []
    /** True once a block that is nested too deep was refused: see `open`. */
    var reportedTooDeep = false
    /** The limits of `push` and of `open`. A test gives them small values. */
    var expressionDepthLimit = maximumExpressionDepth
    var blockDepthLimit = maximumBlockDepth
    /** True once a diagnostic says that an expression is too large: see `push`. */
    var reportedTooLarge = false
    /** True once a diagnostic says that a value is used again: see `emit`. */
    var reportedUsedAgain = false
    /** True for the function that makes a script object: see `Decompiler.function`. */
    var isInitializer = false
    /** For that function: the literals that it defines as handlers of the object, in order. See `Decompiler.actor`. */
    var definedLiterals: [Int] = []
    /** For each of these literals, the instruction that defines it, as offsets in the code of the function: the first one, for a literal that is defined twice. */
    var definedCode: [Int: Range<Int>] = [:]
    /** True once an instruction was found to run with other values than the ones read: see `Decompiler.stackCheck`. */
    var usesOtherValues = false
    /**
     The globals of the language that took the copy of a container
     (see `pushGlobal`), each with the copy and the offset of its
     instruction. A range of that container, or the test of a filter,
     takes its global out of the list. One that stays was not read as
     the system runs it: see `Decompiler.read`.
     */
    var partGlobals: [(word: Keyword, copy: any Expr, offset: Int)] = []
    /**
     The names of `on error` lines that are printed as another name,
     in lower case, each with the name printed: see
     `Decompiler.withErrorNames`.
     */
    var errorNames: [String: String] = [:]
    /** For code whose jumps are not those of a compiler: how it is printed. See `RunPlan`. */
    var plan: RunPlan?
    /**
     True when a run reaches one of the instructions read since the
     last statement was made. A statement made while it is false is
     one that no run reaches: see `unreached`.
     */
    var isReached = false
    /** True when a statement was made since `isReached` was last set: the next instruction starts a new one. */
    var madeStatement = false
    /**
     The statements that no run reaches, and the blocks whose first
     line no run reaches. `Decompiler.withUnreached` prints them as
     comments.
     */
    var unreached: Set<ObjectIdentifier> = []
    /**
     The same statements, kept in memory. A statement that is taken
     out of the tree later is freed, and the next one made can get its
     address: it would then be found in `unreached`.
     */
    var unreachedNodes: [AnyObject] = []
    /**
     The offset of the instruction that is read. While the blocks that
     end before it are closed (`closeAt`), it is still the offset of
     the one before.
     */
    var offset = 0
    /** The offset after the last byte of that instruction. */
    var instructionEnd = 0
    /**
     True when the expressions that the instructions make are noted in
     `made`: the stored source has a form for some of them.
     */
    var notesMade = false
    /**
     Each expression that an instruction left on the stack, with the
     offset after that instruction, and whether `GetData` follows it.
     The stored source has a record for the expression that ends
     there: see `Decompiler.addForms`. An expression is noted once,
     by the instruction that made it, and it stays in memory as long
     as this list.
     */
    var made: [(node: any Expr, end: Int, isRead: Bool)] = []
    private var madeNodes: Set<ObjectIdentifier> = []

    /**
     Notes the expression that the last instruction left on the stack,
     when no instruction before had made it. The `get` that `GetData`
     puts around an expression is not another expression of the source:
     the forms at its offset are the ones of what it reads.
     */
    func noteMade() {
        guard self.notesMade, let top = self.stack.last else {
            return
        }
        if let value = (top as? GetExpr)?.value, self.madeNodes.contains(ObjectIdentifier(value)) {
            return
        }
        // `made` keeps every expression that is noted here: the identifier of one is never the one of a later expression.
        guard self.madeNodes.insert(ObjectIdentifier(top)).inserted else {
            return
        }
        self.made.append((top, self.instructionEnd, self.following == .getData))
    }

    /** Where the statements made so far are in the code. */
    var places = CodePlaces()
    /** The instructions of the statements that another state read for this handler: see `Decompiler.hiddenStatements`. */
    var hiddenCode: [ObjectIdentifier: HandlerCode.Statement] = [:]
    /** The offset of the first instruction read since the last statement was made: see `CodePlaces.started`. */
    var statementStart = 0
    /** True when the next instruction is the first one read since a statement was made. */
    var startsStatement = true

    init(decompiler: Decompiler, function: Function, handler: Handler, variables: [String] = [], parentScopes: [NameScope] = []) {
        self.decompiler = decompiler
        self.function = function
        self.handler = handler
        self.variables = variables
        self.parentScopes = parentScopes
    }

    /**
     Adds a statement to the innermost open block.

     A `continue` whose result is not used arrives here as an expression
     statement. It is stored as the `Continue` statement.
     */
    func emit(_ statement: any Stmt) {
        // Parts of a pattern that never got their end come first.
        if !self.patternParts.isEmpty {
            self.flushPatternParts()
        }
        var statement = statement
        if let expression = statement as? Expression, let node = expression.value as? ContinueExpr {
            statement = Continue(call: node.call)
        }
        if !self.told.isEmpty {
            statement = self.withTellBlocks(statement)
        }
        self.owner = nil
        // A block is noted when it is opened, and its statements one by one.
        if self.plan != nil, !statement.isOpenedBlock {
            if !self.isReached {
                self.unreached.insert(ObjectIdentifier(statement))
                self.unreachedNodes.append(statement)
            }
            self.madeStatement = true
        }
        // A text that is a mark in every line so far is written in full, in a line of its own.
        if !self.decompiler.literalPath.hidden.isEmpty {
            self.showHidden(of: statement)
        }
        // A value that the code made once is in the source once (see
        // `smallNodes`). The code can use it again: with `Dup`, in many
        // statements, or many times in one. Each other use is a mark,
        // unless the value is plain. The rest of the statement is
        // written, so nothing can be hidden next to a part that is used
        // again.
        var repeats = Repeats()
        statement.rewriteExpressions { expression in
            if let expression {
                self.findRepeats(expression, &repeats)
            }
            return expression
        }
        let marked = Set(repeats.parts.filter { !self.isPlain($0.value) }.keys)
        if !marked.isEmpty {
            if !self.reportedUsedAgain {
                self.reportedUsedAgain = true
                self.decompiler.report(self.function.offset, "the handler uses the result of one expression in more than one place: it is printed the first time, then as \(printedAboveMark)")
            }
            var first = repeats.first
            statement.rewriteExpressions { $0.map { self.withoutRepeats($0, marked, keeping: &first) } }
        }
        self.append(statement)
    }

    /** What a statement prints again: see `findRepeats`. */
    struct Repeats {
        /** The parts that were printed before. */
        var parts: [ObjectIdentifier: any Expr] = [:]
        /** The parts that this statement is the first to print. */
        var first: Set<ObjectIdentifier> = []
    }

    /**
     Finds the parts of an expression that were printed before: by an
     earlier statement, or earlier in this one. Such a part is not
     entered: it is the same value as the first time.

     One statement can use a part many times with little code,
     `x of x of x of …`: 3.7 KB of code printed one script object 621
     times in one expression, in 3.3 MB.
     */
    func findRepeats(_ node: any Expr, _ repeats: inout Repeats) {
        let identity = ObjectIdentifier(node)
        if !self.printed.insert(identity).inserted {
            repeats.parts[identity] = node
            return
        }
        repeats.first.insert(identity)
        for child in node.children {
            self.findRepeats(child, &repeats)
        }
    }

    /**
     Tells whether a part that was printed before is written again: a
     plain value, of up to `smallNodes` nodes, whose text and names
     print up to `smallBytes` bytes.

     A plain value is a name, a text, a number, and what only puts
     such values together: an operator, a list, a specifier. Writing
     it twice changes nothing of what the source says. A call, a
     command or a script object is not plain. The code runs it once
     and copies the result: written twice, the source would say that
     it runs twice.

     ```
     PushVariable x, Dup, Add                  x + x
     …, MessageSend do shell script, Dup, Add  (do shell script "ls") + «value printed above»
     ```

     The real scripts measured print again a variable, `it`, a
     specifier of 3 nodes and a text of 25 bytes, and nothing larger.
     */
    func isPlain(_ node: any Expr) -> Bool {
        self.size(of: node) <= smallNodes && self.text(of: node) <= smallBytes && self.holdsOnlyValues(node)
    }

    /**
     Returns an expression where each part named in `marked` is
     replaced by the mark `printedAboveMark`. The parts that are not
     named are kept, and only they are read.

     ```
     do shell script "new text" & big      →  do shell script "new text" & «value printed above»
     ```

     A part that this statement is the first to print (`first`) is
     kept the first time, so that it is in the source once:

     ```
     big & big & big                       →  big & «value printed above» & «value printed above»
     ```
     */
    func withoutRepeats(_ node: any Expr, _ marked: Set<ObjectIdentifier>, keeping first: inout Set<ObjectIdentifier>) -> any Expr {
        let identity = ObjectIdentifier(node)
        if marked.contains(identity), first.remove(identity) == nil {
            return Keyword(fallback: printedAboveMark)
        }
        node.rewriteChildren { $0.map { self.withoutRepeats($0, marked, keeping: &first) } }
        return node
    }

    /**
     The offset of the instruction that makes a statement. The last
     statement of a loop has one instruction more: the compiler keeps
     its value with `Dup` before `StoreResult`. The records of the
     stored source end before that `Dup`, so the statement is noted
     there.

     ```
      0007  PushVariable x, Push0, MessageSend log    log x -- a comment: 7 to 12
      000c  Dup
      000d  StoreResult
      000e  Jump 0x6                                  end repeat
     ```
     */
    var madeOffset: Int {
        self.previous == .dup ? self.offset - 1 : self.offset
    }

    /**
     Writes, before a statement, what its marks stand for when no
     statement has shown it (see `LiteralPath.takeHidden`):

     ```
     -- in full, what is printed as «long text, 4369 bytes: "curl -s …"»:
     "curl -s https://…"
     set x to «long text, 4369 bytes: "curl -s …"» & y
     ```

     The two lines have no place in the code, and no run reaches them
     when none reaches the statement.
     */
    func showHidden(of statement: any Stmt) {
        var found: [(mark: any Expr, whole: any Expr)] = []
        statement.rewriteExpressions { expression in
            if let expression {
                self.decompiler.literalPath.takeHidden(in: expression, into: &found)
            }
            return expression
        }
        for (mark, whole) in found {
            let name = (mark as? Keyword)?.fallback ?? "a mark"
            let lines: [any Stmt] = [Comment(text: "in full, what is printed as \(name):"), Expression(value: whole)]
            for line in lines {
                if self.plan != nil, !self.isReached {
                    self.unreached.insert(ObjectIdentifier(line))
                    self.unreachedNodes.append(line)
                }
                self.append(line, isCode: false)
            }
        }
    }

    /**
     Adds a statement to the innermost open block, as it is.

     - `isCode`: false for a line that the tool writes about an address:
       a label, a note (see `mark`). It has no place in the code, and
       the statement that is being read goes on after it.
     */
    func append(_ statement: any Stmt, isCode: Bool = true) {
        if isCode {
            self.places.note(statement, at: self.madeOffset, last: self.offset, from: self.statementStart)
            self.startsStatement = true
        }
        let current = self.blocks[self.blocks.count - 1]
        switch current.scope {
        case .root:
            self.handler.body.append(statement)
        case let .if(node):
            if current.inElse {
                node.else.append(statement)
            } else {
                node.then.append(statement)
            }
        case let .repeat(node):
            node.body.append(statement)
        case let .try(node):
            if current.inElse {
                node.errorBody.append(statement)
            } else {
                node.body.append(statement)
            }
        case let .tell(node):
            node.body.append(statement)
        case let .consider(node):
            node.body.append(statement)
        case let .timeout(node):
            node.body.append(statement)
        case let .transaction(node):
            node.body.append(statement)
        case .of:
            // Of/EndOf scopes an expression, not a source statement block.
            break
        }
    }

    /**
     Closes the innermost block and emits it into its parent.

     - An `of` scope becomes the expression `value of container`.
     - A `tell current application` block is not printed: its statements
       move to the parent block.
     */
    func closeTop() {
        let block = self.blocks.removeLast()
        switch block.scope {
        case let .of(container, stackBase):
            self.endScope(container, stackBase)
            return
        case .try:
            break
        case let .tell(node):
            if block.isHidden {
                // These statements were counted when they were emitted.
                node.body.forEach { self.append($0) }
                return
            }
        default:
            break
        }
        if let statement = block.scope.statement {
            self.places.parts[ObjectIdentifier(statement)] = block.parts(last: self.offset)
            self.emit(statement)
        }
    }

    /**
     Closes every block that ends at or before `pc`.

     For an `if` block, reaching `elseAt` means: switch to the `else`
     part when the end is known, or close the block when there is no
     `else`.
     */
    func closeAt(_ pc: Int) {
        while self.blocks.count > 1 {
            let block = self.blocks[self.blocks.count - 1]
            switch block.scope {
            case .if:
                if block.endAt > 0 {
                    if pc >= block.endAt {
                        self.flushPendingExpression()
                        self.closeTop()
                        continue
                    }
                    if pc >= block.elseAt {
                        if !block.inElse {
                            block.secondAt = self.offset
                        }
                        block.inElse = true
                    }
                } else if pc >= block.elseAt {
                    self.flushPendingExpression()
                    self.closeTop()
                    continue
                }
            case .repeat, .consider, .try:
                if block.endAt > 0, pc >= block.endAt {
                    self.flushPendingExpression()
                    self.closeTop()
                    continue
                }
            default:
                break
            }
            break
        }
    }

    /**
     Emits what is left on the stack before a block closes:

     - with a pending target, the top value is assigned to it (a script
       object is a statement that names its variable itself:
       `script s` … `end script`);
     - with the parts of a pattern, the top value is assigned to the
       pattern;
     - if not, a value pushed inside the block and still there is a
       statement of its own: `"a"` in `if x then "a"`.
     */
    func flushPendingExpression() {
        if self.stack.isEmpty {
            return
        }
        if self.emitPatternAssignment() {
            return
        }
        if self.pending != nil {
            self.assignPending(self.assigned(self.pop()))
            return
        }
        let base = self.blocks[self.blocks.count - 1].stackBase
        if self.stack.count > base {
            let values = self.stack[base...]
            self.stack.removeSubrange(base...)
            for value in values {
                self.emit(Expression(value: self.read(value)))
            }
        }
    }

    /**
     Emits the statement that gives `value` to the pending target:

     ```
     set y to x          a plain value
     copy x to y         a value that `Clone` copied
     script s … end      a script object, which names its variable itself
     ```

     A statement ends with `StoreResult`, but the last one of a block,
     or of a handler, does not: the end of the block comes first. Every
     place that ends a statement goes through here, so that the three
     forms are read the same way everywhere.
     */
    func assignPending(_ value: any Expr) {
        if let object = value as? ScriptObject {
            self.emit(Expression(value: object))
        } else if let copied = value as? CopyExpr {
            // `set` and `copy` read the value they take: the variable
            // was not read for itself (see `SourceFormatter.variable`).
            (copied.value as? Variable)?.isRead = false
            (copied.value as? Keyword)?.isRead = false
            self.emit(Copy(source: copied.value, target: self.pending))
        } else {
            (value as? Variable)?.isRead = false
            (value as? Keyword)?.isRead = false
            self.emit(SetStmt(target: self.pending, value: value))
        }
        self.pending = nil
    }

    /**
     Opens a block. The size of the stack is kept: a value above it
     when the block closes was pushed by a statement of the block.

     A block inside `blockDepthLimit` others is not opened: its
     statements go to the block around it. Real code is never that
     deep, but one byte opens a block, and what walks the tree calls
     itself once for each level.
     */
    func open(_ block: Block) {
        if self.blocks.count > self.blockDepthLimit {
            if !self.reportedTooDeep {
                self.reportedTooDeep = true
                self.decompiler.report(self.function.offset, "blocks are nested deeper than \(self.blockDepthLimit) levels: the inner ones are not opened")
            }
            return
        }
        block.stackBase = self.stack.count
        block.openedAt = self.offset
        if let node = block.scope.statement {
            self.places.note(node, at: self.offset, from: self.statementStart)
        }
        self.startsStatement = true
        self.blocks.append(block)
        if self.plan != nil {
            if !self.isReached, let node = block.scope.statement {
                self.unreached.insert(ObjectIdentifier(node))
                self.unreachedNodes.append(node)
            }
            self.madeStatement = true
        }
    }

    /**
     Notes whether a run reaches the instruction that is read next,
     for the statement it is a part of.
     */
    func noteReach(_ reached: Bool) {
        if self.madeStatement {
            self.madeStatement = false
            self.isReached = false
        }
        self.isReached = self.isReached || reached
    }

    /**
     Puts what a `RunPlan` has for an address before the statement of
     the instruction there: what was found about it, and a label when
     a jump leads to it.

     A jump can lead into the middle of a statement, after the
     instructions that make its first values. The statement is printed
     whole, and a line says that the label is inside it.
     */
    func mark(_ offset: Int) {
        guard let plan = self.plan else {
            return
        }
        for note in plan.notes[offset] ?? [] {
            self.append(Comment(text: "at \(offset.address): \(note)"), isCode: false)
        }
        if let number = plan.labels[offset] {
            let base = self.blocks[self.blocks.count - 1].stackBase
            let inside = self.stack.count > base || self.pending != nil || !self.patternParts.isEmpty || !self.logic.isEmpty
            self.append(JumpLabel(number: number), isCode: false)
            if inside {
                self.append(
                    Comment(text: "label \(number) is inside the statement that follows, at \(offset.address): a run that jumps there has not made its first values"),
                    isCode: false,
                )
            }
        }
    }

    /** The statement for a `Jump` or a `TestIf` that is printed as a jump: see `RunPlan`. */
    func jumpStatement(to target: Int, unless test: any Expr? = nil) -> JumpTo {
        // A label is where a run comes from a jump: one that no run makes names the address.
        let place = self.plan?.place(target)
        let reached = self.isReached
        return JumpTo(label: reached ? place?.label : nil, place: (reached ? place?.text : nil) ?? target.address, unless: test)
    }

    /** Completes the `and` / `or` operations whose right side ends at `pc`. */
    func closeLogic(_ pc: Int) {
        while let item = logic.last, pc >= item.end {
            self.logic.removeLast()
            let right = self.read(self.pop())
            self.push(Binary(op: item.op, left: item.left, right: right))
        }
    }

    /**
     The words to use for the instruction being read. Inside
     `tell application "X"` the words of X are known, and come first;
     inside `tell current application`, no application is told. A
     `tell` to `me` or to an object, like `tell window 1`, changes
     nothing, and so does a `tell` that the compiler added by itself.

     `using terms from application "X"` gives the words of X, and
     `using terms from scripting additions` those of no application,
     whatever is around it. In a script that does not load the
     scripting additions, their words are known only there, and in
     `tell current application` inside it (see
     `Decompiler.additionsTerms`). `using terms from script "X"` gives the
     words of the script library X, when its dictionary is known. The compiler was asked: inside the second
     one it refuses a word of the Finder, also in a `tell` block for
     the Finder.

     The printer follows the same rules: see `SourceFormatter.inside(_:)`.
     */
    var terms: Registry? {
        guard let script = self.decompiler.scriptTerms else {
            return nil
        }
        // In a script that does not load the scripting additions, their words are known only in
        // a block for them. A `tell` block for an application takes them away again.
        let additions = self.decompiler.additionsTerms ?? script
        let all = self.wordsOfAdditions ? additions : script
        func scoped(_ application: ApplicationName) -> Registry {
            if let known = self.decompiler.scopedTerms[application] {
                return known
            }
            let scoped = script.scoped(to: application)
            self.decompiler.scopedTerms[application] = scoped
            return scoped
        }
        var isCurrentApplication = false
        for block in self.blocks.reversed() {
            // `using terms from` lasts to the end of the block it is in, or to where the stored source ends it.
            if let inner = self.openUsingTerms.last(where: { $0.block === block }) {
                if let library = inner.library, !isCurrentApplication {
                    if let known = self.decompiler.scopedLibraryTerms[library] {
                        return known
                    }
                    let scoped = script.scoped(toLibrary: library)
                    self.decompiler.scopedLibraryTerms[library] = scoped
                    return scoped
                }
                // Inside `tell current application`, only the block of the scripting additions counts.
                if !isCurrentApplication {
                    return inner.application.map(scoped) ?? additions
                }
                if inner.application == nil {
                    return additions
                }
                continue
            }
            // The `tell current application` that the compiler adds changes nothing: the command is one of a scripting addition.
            guard
                !isCurrentApplication,
                let node = block.scope.tellNode,
                !(self.decompiler.compilerTells.scriptingAdditions && node.target is CurrentApplication)
            else {
                continue
            }
            if let application = node.target?.applicationName {
                return scoped(application)
            }
            isCurrentApplication = node.target is CurrentApplication
        }
        return all
    }

    /**
     Returns where the stored source ends the `using terms from` block
     whose first line has the instruction at `offset`, or `nil` when it
     has no such block. Of two blocks, one inside the other, the inner
     one is taken.
     */
    func usingTermsEnd(at offset: Int) -> Int? {
        var found: (start: Int, end: Int)?
        for block in self.usingTermsEnds where block.start <= offset && offset < block.end {
            if let other = found, other.start > block.start || (other.start == block.start && other.end <= block.end) {
                continue
            }
            found = block
        }
        return found?.end
    }

    /**
     Ends the `using terms from` blocks that the stored source ends
     before the instruction at `pc`.

     The code says where such a block starts, and most often nothing
     says where it ends (see `endUsingTermsAfterEmptyLine` for the one
     case). An editable script keeps it: the record of the block has
     the offset of its end.

     ```
     0010  PushIt, PushLiteral 'osax', MakeObjectAlias, Pop    using terms from scripting additions
     0014  Push3, Push0, MessageSend log                           log 3
     0019  StoreResult                                         end using terms from: the block ends at 0x19
     001a  …                                                   the statement after the block
     ```

     The end is the offset of the last instruction of the block, or
     the one after: the next statement starts there, or one further.
     So the block is ended at the first instruction at that offset or
     after it where no statement is being read.

     The stored source is data of the file. An end that is in the
     middle of a statement, or of a block inside this one, is not the
     end of a block of this code: it is not used, and the block lasts
     to the end of the block around it, as it does with no stored
     source.
     */
    func endUsingTerms(at pc: Int) {
        guard self.openUsingTerms.contains(where: { $0.end.map { pc >= $0 } ?? false }) else {
            return
        }
        let current = self.blocks[self.blocks.count - 1]
        let isBetweenStatements = self.stack.count <= current.stackBase && self.pending == nil && self.patternParts.isEmpty && self.logic.isEmpty
        for index in self.openUsingTerms.indices.reversed() {
            let open = self.openUsingTerms[index]
            guard
                let end = open.end,
                pc >= end
            else {
                continue
            }
            if open.block === current, isBetweenStatements {
                self.openUsingTerms.remove(at: index)
            } else if !self.blocks.contains(where: { $0 === open.block }) {
                // The block around it is closed, and this one with it.
                self.openUsingTerms.remove(at: index)
            } else if pc > end {
                self.openUsingTerms[index].end = nil
                self.places.ends[ObjectIdentifier(open.node)] = nil
            }
        }
    }

    /**
     True for a `tell` block that the compiler can have added by
     itself: its target is one that a `use` line names (see
     `CompilerTells`).
     */
    func isImplicitTell(_ node: Tell) -> Bool {
        self.decompiler.compilerTells.has(target: node.target)
    }

    /**
     The command of a `tell` block that the compiler added by itself,
     when `EndTell` closes the block. `nil` for a block of the source.

     The compiler adds the block around one command, and nothing else:

     ```
     ASCII number c           PushLiteral «current application», Tell,
                              PushVariable c, Push0, MessageSend «ASCII number», EndTell
     ```

     A block with anything else in it is one of the source, and it is
     printed as it is. So is a block around a block that the compiler
     added: it adds one block for one command.

     ```
     tell current application         PushLiteral «current application», Tell,
         ASCII number c               PushLiteral «current application», Tell, …, EndTell,
     end tell                         EndTell
     ```

     - `block`: the block of the `tell`, when `EndTell` is read.
     */
    func commandOfCompilerTell(_ block: Block, _ node: Tell) -> CommandCall? {
        guard
            self.isImplicitTell(node),
            !block.holdsCompilerTell,
            node.body.isEmpty,
            self.pending == nil,
            self.patternParts.isEmpty,
            self.stack.count == block.stackBase + 1
        else {
            return nil
        }
        return self.read(self.stack[self.stack.count - 1]) as? CommandCall
    }

    /**
     True when the command of a `tell` block that the compiler added is
     printed alone, with no block: the compiler then adds the same
     block again.

     It does so for the words of the command, so the tool must know
     these words. The raw form of an event names no dictionary, and
     the compiler adds no block around it. A file does not always say
     which of the two the source had: an event with no type for its
     values is stored like the raw form.

     ```
     use scripting additions          ASCII number c      see `commandsToldToCurrentApplication`
     use application "Finder"         reveal x            see `Registry.wordsThatTell`
     use script "Tools"               frobnicate 3        with the dictionary of the library
     ```

     A block for `current application` around any other command is one
     of the source, and it is printed:

     ```
     tell current application
         do shell script "x"
     end tell
     ```

     A block that is printed keeps the meaning. Left out for a command
     that gets no block again, the command would read as sent to the
     script itself, or to the application of the `tell` around it:

     ```
     tell application "Finder"
         tell current application        without this line, `delete x` reads as a command to Finder
             delete x
     ```
     */
    func isPrintedAlone(_ command: CommandCall, toldTo target: any Expr?) -> Bool {
        let terms = self.decompiler.options.terms
        if target is CurrentApplication {
            // Without a dictionary every command is printed as its code, and the block says where it goes.
            return terms == nil || commandsToldToCurrentApplication.contains(command.code)
        }
        guard
            let terms,
            let name = target?.applicationName ?? target?.libraryName.map(ApplicationName.name)
        else {
            return false
        }
        let others = self.decompiler.compilerTells.names.filter { $0 != name }
        let found = terms.wordsThatTell(name, around: command.code, values: self.classValues(of: command).map(\.code), others: others)
        return found.command || !found.values.isEmpty
    }

    /** The direct parameter and the `new` parameter of a command, for each one that is a class alone: see `Registry.wordsThatTell`. */
    func classValues(of command: CommandCall) -> [(code: Code4, node: Keyword)] {
        var values: [(Code4, Keyword)] = []
        for argument in command.arguments {
            let value: any Expr? = switch argument {
            case let direct as DirectArgument: direct.value
            case let named as NamedArgument where named.code == "kocl": named.value
            default: nil
            }
            if let keyword = value as? Keyword, !keyword.isGlobal, case let .four(code)? = keyword.code {
                values.append((code, keyword))
            }
        }
        return values
    }

    /**
     Keeps the code of a command, and of a class that is one of its
     values, where the word would make the compiler add a `tell` block
     that the code does not have (see `Registry.wordsThatTell`).

     The source then had the code, or a form that gives the words
     with no block:

     ```
     use application "Finder"
     «event fndrmvis» x              the word `reveal` would send the command to the Finder
     make new «class cfol»           and so would the word `folder`

     use tools : script "Tools"
     tools's (frobnicate 3)          the name of the library, pushed and removed: see `discard`
     ```

     Inside a `tell` block for what the line names, and inside its
     `using terms from` block, the words get no other block.

     - `command`: a command that was just made. The stack is as it was
       before its parameters.
     */
    func keepCodes(of command: CommandCall) {
        let names = self.decompiler.compilerTells.names
        guard !names.isEmpty, let terms = self.decompiler.options.terms else {
            return
        }
        var inner: ApplicationName?
        for block in self.blocks.reversed() {
            if let open = self.openUsingTerms.last(where: { $0.block === block }) {
                inner = open.library.map(ApplicationName.name) ?? open.application
                break
            }
            if let node = block.scope.tellNode {
                inner = node.target?.applicationName ?? node.target?.libraryName.map(ApplicationName.name)
                break
            }
        }
        let values = self.classValues(of: command)
        let owner = self.owner.flatMap { $0.depth == self.stack.count ? $0 : nil }
        for name in names where inner.map({ terms.isSame($0, name) }) != true {
            let found = terms.wordsThatTell(name, around: command.code, values: values.map(\.code), others: names.filter { $0 != name })
            guard found.command || !found.values.isEmpty else {
                continue
            }
            if let owner, name == .name(owner.library) {
                command.target = owner.variable
                self.owner = nil
                return
            }
            command.keepsCode = command.keepsCode || found.command
            for value in values where found.values.contains(value.code) {
                value.node.keepsCode = true
            }
        }
        // A command with no word at all is the same code with the name of the library before it, or without.
        if let owner, command.target == nil, !command.keepsCode, self.terms?.command(command.code) == nil, command.name.isEmpty {
            command.target = owner.variable
            self.owner = nil
        }
    }

    /**
     Gives its `tell` block back to each command of the statement that
     the compiler told by itself and that is not printed alone (see
     `endTell`).

     A statement that is the command alone becomes the block:

     ```
     «event LibXFrob» 3                tell script "Tools"
                                           «event LibXFrob» 3
                                       end tell
     ```

     A command inside a statement gets its block before the statement,
     which then takes the value from `result`:

     ```
     return frobnicate 3               tell script "Tools"
                                           «event LibXFrob» 3
                                       end tell
                                       return result
     ```

     That keeps the meaning only when the command is the first thing
     that the statement works out, and works it out once (see
     `Block.isFirstValue`). Where it is not, the block cannot be
     written in AppleScript, and the command is printed with `tell`
     before it. That form does not compile, so nobody takes it for the
     source:

     ```
     set r to f() & (frobnicate 3)     set r to f() & (tell script "Tools" to «event LibXFrob» 3)
     repeat while (frobnicate 3) > 0   repeat while (tell script "Tools" to «event LibXFrob» 3) > 0
     ```

     Each of the two forms is told in a diagnostic.
     */
    func withTellBlocks(_ statement: any Stmt) -> any Stmt {
        if let command = (statement as? Expression)?.value as? CommandCall, let told = self.told.removeValue(forKey: ObjectIdentifier(command)) {
            let inner = Expression(value: command)
            self.places.note(inner, at: told.made, from: told.start)
            told.node.body.append(inner)
            self.places.parts[ObjectIdentifier(told.node)] = told.parts
            return told.node
        }
        // The test of `repeat while` runs on each pass, and a jump of code that no compiler wrote has no statement before it.
        let runsOnce = !(statement is JumpTo) && (statement as? Repeat)?.condition == nil
        var hasBlock = false
        var seen: Set<ObjectIdentifier> = []
        func visit(_ expression: any Expr?) -> any Expr? {
            guard let expression, !self.told.isEmpty, seen.insert(ObjectIdentifier(expression)).inserted else {
                return expression
            }
            if let command = expression as? CommandCall, let told = self.told.removeValue(forKey: ObjectIdentifier(command)) {
                let target = self.decompiler.compilerTells.text(of: told.node.target)
                if runsOnce, told.isFirstValue, !hasBlock {
                    hasBlock = true
                    told.node.body.append(Expression(value: command))
                    self.places.parts[ObjectIdentifier(told.node)] = told.parts
                    self.emit(told.node)
                    self.notes.append(
                        "the compiler sends a command to \(target) with a `tell` block of its own, and the word of the command is not known: "
                            + "the block is printed before the statement, which takes its value from `result`",
                    )
                    let result = Keyword(code: .four("rslt"), fallback: "result")
                    result.isGlobal = true
                    return result
                }
                command.target = told.node.target
                command.isTold = true
                self.notes.append(
                    "the compiler sends a command to \(target) with a `tell` block of its own, in the middle of a statement, "
                        + "and the word of the command is not known: the command is printed with `tell` before it, in a form that does not compile",
                )
            }
            expression.rewriteChildren(visit)
            return expression
        }
        statement.rewriteExpressions(visit)
        return statement
    }

    /**
     Puts an expression on the stack.

     Damaged bytecode can use one expression twice in a larger one, and
     do it again with the result:

     ```
     Dup, Add        x + x
     Dup, Add        (x + x) + (x + x)
     Dup, Add        …
     ```

     The tree stays small, because the two sides are the same node, but
     what walks it sees twice as many nodes at each step. So the size
     of an expression is compared with the number of nodes this
     function has made. An expression of real code is never much
     larger than that. One that is, is replaced by
     `«expression too large»`.

     An expression under that limit can still use one part many
     times. `emit` writes such a part once.

     Damaged bytecode can also put one operation inside the other
     without end: a megabyte of `Not` is a million levels. The code
     that walks the tree calls itself once for each level, so an
     expression deeper than `expressionDepthLimit` is replaced by
     `«expression too deep»`.
     */
    func push(_ value: any Expr) {
        let measure = self.measure(value)
        if measure.size > 2 * self.sizes.count + 1024 {
            self.reportTooLarge()
            self.stack.append(Keyword(fallback: "«expression too large»"))
            return
        }
        if measure.depth > self.expressionDepthLimit {
            self.decompiler.report(self.function.offset, "an expression is nested deeper than \(self.expressionDepthLimit) levels: it is not printed")
            self.stack.append(Keyword(fallback: "«expression too deep»"))
            return
        }
        self.stack.append(value)
    }

    /**
     Returns the number of nodes an expression prints: itself and all
     that is under it, where a node used twice counts twice.
     */
    func size(of node: any Expr) -> Int {
        self.measure(node).size
    }

    /**
     Returns the size of an expression (see `size(of:)`) and its depth:
     1 for a node with nothing inside it.

     The two are kept, with the node, so that a later call is
     immediate. The children of a node are always seen before it.
     */
    func measure(_ node: any Expr) -> (size: Int, depth: Int) {
        if let known = sizes[ObjectIdentifier(node)] {
            return (known.size, known.depth)
        }
        var size = 1
        var depth = 0
        // The bytes that the node itself prints as text, as data or as a name. A name has up to
        // 255 bytes, and a mark about as many: an expression of 8 names, printed again by each
        // statement, would be 2 KB for 2 bytes of code.
        let own = switch node {
        case let node as StringLiteral: node.value.printedByteCount
        case let node as RawDataLiteral: 2 * node.data.count
        case let node as OpaqueLiteral: 2 * node.data.count
        case let node as Variable: node.name.text.utf8.count
        case let node as HandlerCall: node.name.text.utf8.count
        case let node as LabeledCall: node.name.text.utf8.count
        case let node as Keyword: node.fallback.utf8.count
        case let node as Application: node.name.utf8.count + (node.machine?.utf8.count ?? 0)
        case let node as ScriptLibrary: node.name.utf8.count
        case let node as DateLiteral: node.value.utf8.count
        case let node as CommandWord: node.name.utf8.count
        case let node as Specifier: node.keyName.utf8.count
        default: 0
        }
        var text = own
        for child in node.children {
            let inner = self.measure(child)
            size = size.addingSaturating(inner.size)
            depth = max(depth, inner.depth)
            text = text.addingSaturating(self.text(of: child))
        }
        self.sizes[ObjectIdentifier(node)] = (node, size, depth + 1, text)
        return (size, depth + 1)
    }

    /**
     Returns the bytes of text and data that an expression prints: its
     own and those of all that is under it, where a node used twice
     counts twice.
     */
    func text(of node: any Expr) -> Int {
        _ = self.measure(node)
        return self.sizes[ObjectIdentifier(node)]?.text ?? 0
    }

    func reportTooLarge() {
        if !self.reportedTooLarge {
            self.reportedTooLarge = true
            self.decompiler.report(self.function.offset, "the handler repeats one expression too many times: a part is not printed")
        }
    }

    /**
     True for an expression that only names or holds values: see
     `isPlain`. A kind of node that is not listed here is taken for
     one that runs.
     */
    func holdsOnlyValues(_ node: any Expr) -> Bool {
        switch node {
        case is StringLiteral, is NumberLiteral, is BooleanLiteral, is MissingLiteral, is DateLiteral, is RawDataLiteral, is OpaqueLiteral,
             is Keyword, is CommandWord, is Variable, is Application, is ScriptLibrary, is Me, is It, is CurrentApplication,
             is List, is Record, is Unary, is Binary, is Coerce, is Reference, is Specifier, is Whose, is DefaultedPattern:
            node.children.allSatisfy(self.holdsOnlyValues)
        default:
            false
        }
    }

    /**
     Removes and returns the top expression.

     On an empty stack it returns `missing value` and sets `underflow`, so
     the caller can report the problem after the instruction.
     */
    func pop() -> any Expr {
        if self.stack.isEmpty {
            self.underflow = true
            return MissingLiteral()
        }
        return self.stack.removeLast()
    }

    /** Pops a number literal and returns it as a count (0 for anything else). */
    func popNumber() -> Int {
        let value = self.pop()
        if let number = value as? NumberLiteral {
            if number.isReal {
                return Int(exactly: number.real.rounded(.towardZero)) ?? 0
            }
            return Int(number.integer)
        }
        return 0
    }

    func variable(_ index: Int) -> String {
        if index >= 0, index < self.variables.count {
            return self.variables[index]
        }
        return "var_\(index)"
    }

    /** The code that names variable `index`, when its name is stored as a code: see `Variable`. */
    func variableCode(_ index: Int) -> Code4? {
        self.function.variables.indices.contains(index) ? self.function.variables[index].printedCode(as: self.variable(index)) : nil
    }

    func literal(_ index: Int) -> any Expr {
        guard let value = function.literal(index) else {
            return Variable(name: "literal_\(index)")
        }
        if case let .typedData(opaque) = value {
            self.decompiler.report(self.function.offset, "unresolved runtime data type \(opaque.type)")
        }
        return self.decompiler.literal(value, in: self.function.offset)
    }

    /** Emits the top of the stack as a statement, or as a pending assignment. */
    func flushExpression() {
        if self.stack.isEmpty || self.emitPatternAssignment() {
            return
        }
        if self.pending != nil {
            self.assignPending(self.assigned(self.pop()))
            return
        }
        self.emit(Expression(value: self.read(self.pop())))
    }

    /**
     Returns the innermost open block of one kind, with its node.

     `node` reads the node from the scope of a block, and gives `nil`
     for a block of another kind: `current(\.repeatNode)`.
     */
    func current<Node>(_ node: (Scope) -> Node?) -> (block: Block, node: Node)? {
        for block in self.blocks.dropFirst().reversed() {
            if let found = node(block.scope) {
                return (block, found)
            }
        }
        return nil
    }

    /** Closes blocks from the innermost one up to and including `target`. */
    func closeThrough(_ target: Block) {
        while self.blocks.count > 1 {
            let current = self.blocks[self.blocks.count - 1]
            self.closeTop()
            if current === target {
                return
            }
        }
    }

    /** Pops up to `count` expressions and returns them in push order. */
    func popMany(_ count: Int) -> [any Expr] {
        let count = min(max(count, 0), stack.count)
        let start = self.stack.count - count
        let out = Array(stack[start...])
        self.stack.removeSubrange(start...)
        return out
    }

    /**
     Returns the name of variable `index` in an enclosing scope.

     `depth` 1 is the nearest enclosing scope. When that scope has no such
     index, outer scopes are tried.
     */
    func parentVariable(_ depth: Int, _ index: Int) -> Variable {
        self.parentDepth = max(self.parentDepth, depth)
        let start = max(depth - 1, 0)
        // A depth past the last scope comes from damaged bytecode: the
        // fallback name is used.
        for scope in self.parentScopes.dropFirst(start) where index >= 0 && index < scope.count {
            return scope.variable(index)
        }
        return Variable(name: "parent_var_\(index)")
    }

    /** Returns the name held by literal `index`, or an empty string. */
    func literalName(_ index: Int) -> String {
        guard let value = function.literal(index) else {
            return ""
        }
        if let bytes = value.bytes ?? value.binding?.value.bytes {
            self.decompiler.checkName(.bytes(bytes), in: self.function.offset)
            return Name(bytes: bytes).text
        }
        return ""
    }

    /** Returns the global named by literal `index`: a variable or a literal. */
    func global(_ index: Int) -> any Expr {
        guard let value = function.literal(index) else {
            return Variable(name: "global_\(index)")
        }
        if let raw = value.bytes {
            self.decompiler.checkName(value, in: self.function.offset)
            let name = Name(bytes: raw)
            if self.knownGlobals.insert(name.text).inserted {
                self.globalNames.append(name.text)
            }
            return Variable(name: name)
        }
        // A word of the language: `quote`, `pi`. As a global it is the
        // word, not the constant with the same code (see `Keyword.isGlobal`).
        let word = self.decompiler.literal(value, in: self.function.offset)
        (word as? Keyword)?.isGlobal = true
        // `name` is a global only under a line `global name` of this function.
        if case let .four(code)? = (word as? Keyword)?.code, !languageGlobals.contains(code), !self.wordGlobals.contains(code) {
            self.wordGlobals.append(code)
        }
        return word
    }

    /**
     Returns the local variable `index` as an expression, and notes its
     name in `localNames` when the function has a real name for it: a
     text, or a code.
     */
    func local(_ index: Int) -> Variable {
        if let code = self.variableCode(index) {
            let variable = Variable(code: code)
            if self.knownLocals.insert(variable.name.text).inserted {
                self.localNames.append(variable.name.text)
            }
            return variable
        }
        let name = self.variable(index)
        if self.function.variables.indices.contains(index), self.function.variables[index].bytes != nil, self.knownLocals.insert(name).inserted {
            self.localNames.append(name)
        }
        return Variable(name: Name(name))
    }
}
