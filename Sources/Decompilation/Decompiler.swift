import AST
import Bytecode
import ControlFlow
import Extensions
import FAS
import Model
import Terminology

/** How `run` rebuilds the syntax tree. */
package struct RebuildOptions {
    /** When true, the first problem stops the work with an error. */
    package var strict: Bool
    /** The words of the language and of the applications. Without them, codes are printed raw. */
    package var terms: Registry?
    /**
     When true, the comments and the empty lines that the file keeps are
     put in the syntax tree, a `using terms from` block ends where the
     file says, and a statement has the form that the file says: see
     `SourceTag`, `SourceForm`.
     */
    package var comments: Bool
    /**
     For the tests: these forms are given to every expression of the
     code that can take them, as a stored source made by hand could
     say. The printed text must still compile to the same code: see
     `ExpressionForm`.
     */
    package var forcedForms: [ExpressionForm]?

    package init(strict: Bool = false, terms: Registry? = nil, comments: Bool = true) {
        self.strict = strict
        self.terms = terms
        self.comments = comments
    }
}

/** What `run` gives: the syntax tree, and the problems met on the way. */
package struct RebuiltScript {
    package var script: Script
    package var diagnostics: [Diagnostic]
    /** How many comments of the file are in the syntax tree. */
    package var commentCount = 0
}

/**
 Rebuilds the syntax tree of a script.

 The entries of the script table are read in order, which is the order
 of the source:

 - a plain value becomes a `use` line or a property;
 - a script object becomes a `script … end script`;
 - a function becomes a handler.

 A handler is rebuilt by running its bytecode on a symbolic stack: every
 instruction pushes or pops expressions instead of values, and
 instructions that end a statement emit a statement node.

 - Throws: in strict mode, the first problem of a function of the
   script table.
 */
package func run(_ script: CompiledScript, options: RebuildOptions) throws -> RebuiltScript {
    let decompiler = Decompiler(script: script, options: options)
    let output = decompiler.output
    output.barredNames = script.document.barredNames
    let table = script.table
    // The `use` lines are read first: they change how a handler is read.
    for entry in table.entries where entry.kind.isValue && entry.name?.isConstant("pimr") == true {
        decompiler.extractUses(entry)
    }
    decompiler.compilerTells = CompilerTells(output.uses)
    decompiler.scriptTerms = options.terms?.using(output.uses.compactMap(\.dictionaryName), scriptingAdditions: output.uses.loadScriptingAdditions)
    if !output.uses.loadScriptingAdditions {
        decompiler.additionsTerms = options.terms?.using(output.uses.compactMap(\.dictionaryName))
    }
    let rootScope = NameScope(table.names.enumerated().map { $0.element.identifier(or: "parent_var_\($0.offset)") })
    // A parent that no entry defines: a script loaded when the source was compiled.
    for object in table.parentObjects {
        output.members.append(.object(decompiler.scriptObject(object, [rootScope])))
    }
    let comments = decompiler.declarationComments(of: table)
    for entry in table.entries {
        switch entry.kind {
        case .value:
            decompiler.rootValue(entry, comments)
            // A handler that the value of a property holds: see `printHeldHandlers`.
            output.members.append(contentsOf: decompiler.takeHandlersDefinedAtRunTime())
        case let .scriptObjects(tables):
            for object in tables {
                let node = decompiler.scriptObject(object, [rootScope])
                // The name of an entry that holds a list of objects is the name of no one of them.
                if tables.count == 1, let slot = decompiler.nameSlot(of: entry, in: table) {
                    node.stored = [slot]
                }
                decompiler.give(comments.take(SourceTag.scriptObject, DeclarationName(object.name)), to: node, in: object.entryOffset)
                output.members.append(.object(node))
            }
        case let .function(function):
            do {
                let note = decompiler.takeNote(of: function, from: comments)
                let handler = try decompiler.function(function, [rootScope], isTopLevel: true)
                decompiler.give(note, to: handler, in: function.offset)
                decompiler.nameAfterEntry(handler, entry, function)
                // The statements at the top level of a script are its run handler: it is printed
                // that way, but when the source of the script is kept and writes `on run`.
                if decompiler.canBeStatements(handler, at: entry, of: table), note == nil {
                    decompiler.makeStatements(handler, comments)
                }
                output.members.append(.handler(handler))
                output.members.append(contentsOf: decompiler.takeHandlersDefinedAtRunTime())
            } catch {
                if options.strict {
                    throw error
                }
                decompiler.report(function.offset, error.message)
            }
        }
    }
    if let line = decompiler.globalsLine(for: output.members, of: table, names: rootScope.names, reaching: []) {
        output.members.insert(line, at: output.members.firstIndex { $0.use == nil } ?? output.members.count)
    }
    decompiler.giveUseComments(comments, to: &output.members)
    output.comments.inside = decompiler.rest(of: comments)
    decompiler.keep(output.comments, in: 0)
    output.keepsLayout = decompiler.keepsLayout(output.members)
    return RebuiltScript(script: output, diagnostics: decompiler.allDiagnostics, commentCount: decompiler.commentCount)
}

extension Function {
    /**
     True for a function that the compiler stored with the class 17: a
     function inside it uses a name of its scope, or of a scope further
     out. The name is one of its variables, or a global whose `global`
     line is there. See `Decompiler.globalLine`.
     */
    var holdsGlobalLinesOfInnerFunctions: Bool {
        self.raw.hasType && self.raw.type == 17
    }
}

extension Vector {
    /** True for what the list of imports holds for the line `use scripting additions`. */
    var isScriptingAdditionsImport: Bool {
        self.type == 22 && self.children.count > 2 && self.children[2].isConstant("osax")
    }
}

/**
 The names of one table around a function, in the order of the table:
 its properties, its handlers and its script objects. A handler reaches
 them by their place (`PushParentVariable`), and asks whether one of its
 own variables has the name of one of them (see `declarations`).

 The set of the names is made once, on the first question. Making it
 again for each handler took a time that grew with the square of their
 number: 7 seconds for a script with 4,000 handlers.
 */
final class NameScope: ExpressibleByArrayLiteral {
    let names: [String]
    /**
     For the variables of a handler: the code that names each one, when
     its name is stored as a code and it is printed with that code (see
     `Variable`). Empty for a table.
     */
    let codes: [Code4?]
    private lazy var set = Set(self.names)

    init(_ names: [String], codes: [Code4?] = []) {
        self.names = names
        self.codes = codes
    }

    /** The variable at `index`, as it is printed. */
    func variable(_ index: Int) -> Variable {
        if self.codes.indices.contains(index), let code = self.codes[index] {
            return Variable(code: code)
        }
        return Variable(name: self.names[index])
    }

    convenience init(arrayLiteral elements: String...) {
        self.init(elements)
    }

    var count: Int {
        self.names.count
    }

    subscript(index: Int) -> String {
        self.names[index]
    }

    func contains(_ name: String) -> Bool {
        self.set.contains(name)
    }
}

/**
 Rebuilds the syntax tree of one script: see `run`. It holds what the
 handlers of the script share: the diagnostics, the limits, the words
 and the names. Its methods are in the file of their subject:

 ```
 TableEntries               the `use` lines, the properties and the script objects of a table
 Handlers                   one handler: the checks of its code, then its statements
 VariableNames              the names of the variables of a function
 GlobalAndLocalLines        the `global` and `local` lines
 ScriptObjectsInHandlers    a script object defined inside a handler
 StoredSource, Comments     what the stored source gives: comments, layout, forms of expressions
 ```
 */
final class Decompiler {
    let script: CompiledScript
    let options: RebuildOptions
    let output = Script()
    /** How many comments of the file are in the syntax tree: see `keep`. */
    var commentCount = 0
    /**
     The comments before the statements of a script, or of a script
     object, for the function of its run handler: the statements are
     those of that handler (see `declarationComments`).
     */
    var statementComments: [ObjectIdentifier: [PlacedLine]] = [:]
    /**
     The stored source of the statements of a function that does not
     hold it itself: a handler of a script object defined in a handler,
     in a run-only script. The source of the script object has it (see
     `takeNote`).
     */
    var storedBodies: [ObjectIdentifier: Value] = [:]
    var diagnostics: [Diagnostic] = []
    /** The number of diagnostics that were not kept: see `add`. */
    var diagnosticsLeftOut = 0
    /** How many times each message was given, for the messages that are kept. */
    var diagnosticCounts: [String: Int] = [:]
    /** The number of instructions that can still be read: see `maximumInstructions`. */
    var instructionBudget = maximumInstructions
    /** What the `use` lines make the compiler tell by itself: see `CompilerTells`. */
    var compilerTells = CompilerTells()
    /**
     Where the `use` line of each script library is in the members of
     the script, by the block that holds the name of the library. The
     entry of a library with a name holds the same block: see `rootValue`.
     */
    var libraryLines: [ObjectIdentifier: Int] = [:]
    /**
     What each handler uses, by handler: its globals, its own
     variables, and how many tables up its farthest name is (0 for no
     such name). See `globalsLine`.
     */
    var handlerUse: [ObjectIdentifier: (globals: [String], locals: [String], parentDepth: Int)] = [:]
    /**
     The table around each script object that an entry of a table
     defines, by script object: see `propertiesUse`. A table is entered
     once, so a file whose tables hold each other ends the search.
     */
    lazy var tableAround: [ObjectIdentifier: ScriptTable] = {
        var around: [ObjectIdentifier: ScriptTable] = [:]
        var pending = [self.script.table]
        while let table = pending.popLast() {
            for object in table.scriptObjects where object !== self.script.table && around[ObjectIdentifier(object)] == nil {
                around[ObjectIdentifier(object)] = table
                pending.append(object)
            }
        }
        return around
    }()

    /**
     The stored table of each script object that was rebuilt from one,
     and the names of that table: see `globalsLine`.
     */
    var tableOfObject: [ObjectIdentifier: (table: ScriptTable, names: [String])] = [:]
    /**
     The initializers of the script objects being rebuilt, one inside
     the other, and how many more can be rebuilt: see `actor`.
     */
    var actorsBeingRebuilt: Set<ObjectIdentifier> = []
    var actorBudget = maximumScriptObjectsInHandlers
    var reportedActorLimit = false
    /** True once a diagnostic says that the script has too many instructions. */
    var reportedInstructionLimit = false
    /** True once a diagnostic says that a name is not written in full: see `checkName`. */
    var reportedLongName = false
    /** The code that was read, by the place of its bytes in memory: see `takeCode`. */
    var codeRead: Set<Int> = []
    /** True once a diagnostic says that code is not printed again. */
    var reportedRepeatedCode = false
    /** True once a diagnostic says that the way to a handler is not printed: see `name(_:of:from:in:)`. */
    var reportedLongWay = false
    /**
     The words known in the whole script: those of `options.terms`, and
     those of each application of a `use application` line.
     */
    var scriptTerms: Registry?
    /**
     The same words with those of the scripting additions, in a script
     that does not load them: it has a `use` line, and none is `use
     scripting additions`. `nil` in any other script.

     There the words of the scripting additions compile only inside
     `using terms from scripting additions`. Inside a handler the block
     leaves a mark in the code (see `State.usingTerms`). Around a
     handler, around a script object, or among the statements of a
     script, it leaves nothing. But the event of a command says how the
     source named it (see `EventIdentifier.isRawForm`):

     ```
     display dialog "x"        event("syso","dlog","askr",0,"TEXT",0)
     «event sysodlog» "x"      event("syso","dlog","****",0,"****",0x9000)
     ```

     So a command stored the first way, where no block of the code
     gives its word, proves a block around what holds it. The compiler
     was asked: nothing else gives the word there, not a `tell` block,
     and not `tell scripting additions`. The handler is then printed
     inside the block (see `State.wordsOfAdditions`,
     `Handler.usesWordsOfAdditions`).

     The compiler keeps one form for all the commands of a script that
     have the same event: the form of the first one in the source. So
     a command stored the second way keeps its code: its word would
     make the other event, where it is the first one.

     A property or a class of a scripting addition leaves no such
     proof: `button returned of x` and `«class bhit» of x` are the same
     code. The code is right for them outside a block.
     */
    var additionsTerms: Registry?
    /** The handlers that are being read: the first one is in a script table, and each other one is in a script object that the one before it defines. */
    var openStates: [State] = []
    /** The words to use inside a `tell` block, by application: see `State.terms`. */
    var scopedTerms: [ApplicationName: Registry] = [:]
    /**
     The script library that each name of a `use` line stands for:
     `use tools : script "Tools"`. The entry of the name holds the
     reference to the library (see `rootValue`), and it is read before
     the code: a handler can be read before that entry.
     */
    lazy var libraryNames: [String: String] = {
        var names: [String: String] = [:]
        for entry in self.script.table.entries where entry.kind.isValue {
            guard
                let name = entry.name?.bytes.map({ String(name: $0) }),
                let wrapper = entry.value.vector, wrapper.hasType, wrapper.type == 20, wrapper.children.count > 1,
                let reference = wrapper.children[1].vector, reference.hasType, reference.type == 24, reference.children.count > 3,
                reference.children[2].isConstant("scpt"),
                let library = reference.children[3].literalText
            else {
                continue
            }
            names[name] = library
        }
        return names
    }()

    /** The words inside `using terms from script "name"`, by the name of the script library: see `State.terms`. */
    var scopedLibraryTerms: [String: Registry] = [:]
    /** Converts the stored values, and counts how many can still be converted: see `literal(_:in:)`. */
    var literalPath = LiteralPath()
    /**
     The handlers that the code of a handler defines when it runs, not
     printed yet, and those that were rebuilt: see `State.defineHandler`.
     */
    var handlersDefinedAtRunTime: [Handler] = []
    var rebuiltAtRunTime: Set<ObjectIdentifier> = []
    /** How many of them are being rebuilt, one inside the other. */
    var runTimeDefinitionDepth = 0
    /**
     For each function that makes a script object, once it is read: the
     literals that it defines as handlers of the object, in order. See
     `actor`. There is none for a function that was not read to its
     end: it can define more handlers than the ones that were met.
     */
    var initializerDefinitions: [ObjectIdentifier: [Int]] = [:]
    /**
     For each of these functions, where it defines each handler: the
     instruction, by the literal (`State.definedCode`). It is there
     also for a function that was not read to its end, with the
     handlers that were met.
     */
    var initializerDefinitionCode: [ObjectIdentifier: [Int: Range<Int>]] = [:]

    init(script: CompiledScript, options: RebuildOptions) {
        self.script = script
        self.options = options
        // The handlers of every table of the script: see `printHeldHandlers`.
        var tables = [(table: script.table, depth: 0)]
        while let (table, depth) = tables.popLast() {
            self.literalPath.handlers.formUnion(table.functions.map { ObjectIdentifier($0.raw) })
            // Where each handler and each script object is defined: see `LiteralPath.name`.
            for defined in table.functions.map(\.raw) + table.scriptObjects.map(\.raw) where self.literalPath.definedIn[ObjectIdentifier(defined)] == nil {
                self.literalPath.definedIn[ObjectIdentifier(defined)] = (table, depth)
            }
            tables.append(contentsOf: table.scriptObjects.map { ($0, depth + 1) })
            for name in [table.name] + table.names {
                self.checkName(name, in: table.entryOffset)
            }
        }
        let terms = options.terms
        self.literalPath.functionName = { vector in
            vector.children.count > 1 ? vector.children[1].functionName(terms).name : ""
        }
    }

    /**
     Records a problem of the function in slot `function`.

     - `offset`: the position of the instruction that is the cause, when
       there is one.
     */
    func report(_ function: Int, at offset: Int? = nil, _ message: String) {
        self.add(Diagnostic(stage: .decompile, function: function, offset: offset, message: message))
    }

    /**
     Keeps a diagnostic, unless there are too many: the same message is
     kept `maximumRepeatedDiagnostics` times, and `maximumDiagnostics`
     are kept in all. The others are counted: `allDiagnostics` ends
     with their number.

     Damaged code can give the same diagnostic for each of its bytes. A
     megabyte of them took 600 MB, and nobody reads a million lines.
     The limit is for each message, so that a problem of another kind
     is still told after them.
     */
    func add(_ diagnostic: Diagnostic) {
        guard self.diagnostics.count < maximumDiagnostics else {
            self.diagnosticsLeftOut += 1
            return
        }
        let count = self.diagnosticCounts[diagnostic.message, default: 0] + 1
        self.diagnosticCounts[diagnostic.message] = count
        if count <= maximumRepeatedDiagnostics {
            self.diagnostics.append(diagnostic)
        } else {
            self.diagnosticsLeftOut += 1
        }
    }

    /** The diagnostics that were kept, and one more that tells how many were not. */
    var allDiagnostics: [Diagnostic] {
        guard self.diagnosticsLeftOut > 0 else {
            return self.diagnostics
        }
        let message = "\(self.diagnosticsLeftOut) more problems are not listed: "
            + "a problem is listed \(maximumRepeatedDiagnostics) times at most, and \(maximumDiagnostics) problems in all"
        return self.diagnostics + [Diagnostic(stage: .decompile, message: message)]
    }

    /**
     Converts a stored value (see `LiteralPath`). Every conversion of
     one decompilation knows what the others converted, so a value is
     written in full once.

     - `slot`: the entry or the function the value belongs to. It is
       named in the diagnostic, the first time a value is not written
       in full.
     */
    func literal(_ value: Value?, in slot: Int) -> any Expr {
        let wasWhole = self.literalPath.cut == 0
        let result = self.literalPath.literal(value)
        self.reportCut(after: wasWhole, in: slot)
        self.printHeldHandlers(in: slot)
        for note in self.literalPath.notes {
            self.report(slot, note)
        }
        self.literalPath.notes = []
        return result
    }

    /**
     Reports, the first time, a name that is not written in full: a
     text of more than `maximumNameBytes` where a name is expected
     (see `String.init(name:)`).

     - `slot`: the entry or the function the name belongs to.
     */
    func checkName(_ name: Value?, in slot: Int) {
        if !self.reportedLongName, let bytes = name?.bytes, bytes.count > maximumNameBytes {
            self.reportedLongName = true
            self.report(slot, "a name of \(bytes.count) bytes is longer than a compiler writes: it is not printed in full")
        }
    }

    /**
     Reports, the first time, that a value is not written in full.

     - `wasWhole`: true when every value was written in full before.
     */
    func reportCut(after wasWhole: Bool, in slot: Int) {
        if wasWhole, self.literalPath.cut > 0 {
            self.report(slot, "the script uses the same large value in more than one place: it is printed in full the first time only")
        }
    }

    /**
     The name of a handler, or of a script object, that the value of a
     property of `table` holds: see `LiteralPath.name`. The way to it
     can be too long to be written, which is reported the first time.

     - `slot`: the entry of the property.
     */
    func name(_ name: String, of object: Vector?, from table: ScriptTable?, in slot: Int) -> any Expr {
        let cut = self.literalPath.cut
        let result = self.literalPath.name(name, of: object, from: table)
        if self.literalPath.cut > cut, !self.reportedLongWay {
            self.reportedLongWay = true
            self.report(slot, "a property holds a handler or a script object of another script object, and the names on the way to it have more than \(smallBytes) bytes: the way is not printed")
        }
        return result
    }
}

/**
 How many script objects defined inside handlers are rebuilt for one
 script, and how deep one can be inside the others. A real script has a
 few of them.
 */
let maximumScriptObjectsInHandlers = 4096

/**
 How many `using terms from` blocks the stored source of one handler
 can have for the tool to use where they end. Each block that the code
 starts is looked up among them, so a file made with very many of them
 would be read slowly. A real handler has a few.
 */
let maximumUsingTermsBlocks = 1024

/**
 How many instructions are read in one script, all its handlers
 together. The 78 real scripts used for the tests have 27,000 of them
 together, and the longest handler is 754 bytes.

 What is made from an instruction takes about 300 times its size: 4 MB
 of made-up code took more than 1 GB. With this limit a file of any
 size takes a few hundred megabytes at most.
 */
let maximumInstructions = 1_000_000

/**
 What the source holds of a thing that the file holds once.

 A compiler stores a value once for each place of the source that has
 it, and the code of a handler once. A file changed by hand can use
 one of them a thousand times: one text pushed by each statement, one
 script object made by each instruction, one value copied with `Dup`
 and used twice. Written in full each time, 11 KB of file printed
 11 MB of source.

 So the source has each thing in full once, and what uses it again is
 short:

 ```
 a value of the file      a mark with its first characters    LiteralPath
 the code of a function   its first line and a comment        takeCode
 a value that code made   «value printed above»               State.emit
 ```

 Only what is small is written again: a text as long as a name can
 be (`smallBytes`), a value of a few nodes (`smallNodes`). Of what
 code made, it must also be plain: a call is written once, because
 the code runs it once (see `State.isPlain`).

 There is no count of what was written before, and no budget: the
 rule is the same for the first statement of a script and for the
 last one, so nothing can be hidden behind the statements that come
 before.

 The real scripts measured never need more. In 569 of them, the
 largest text that is converted again is a name of 27 bytes, the
 largest list has 3 values, the largest part that a statement prints
 again has 3 nodes, and no code is read twice.
 */
let smallNodes = 8
/** How many bytes a text prints at most for it to be written again: the longest name has 255 (`maximumNameBytes`). See `smallNodes`. */
let smallBytes = 256

/** What is printed in place of a part that was printed before, and that is not small: see `State.emit`. */
let printedAboveMark = "«value printed above»"

/**
 How many bytes the name of a variable, of a handler or of a label has
 at most. The system keeps such a name as a string with one byte for
 its length (`UASInternUserIdentifier`). The compiler refuses a longer
 word with the error -2742, "Way too long, dude."
 (`TASFlexTokenizer::CurrentTokenString`). The system refuses a file
 that has a longer one (`FasLoadUserIdentifier`, error -1702), and so
 does the parser. See `String.init(name:)`.

 The name of a file is another thing. It is a text, with up to 255
 characters of UTF-16, and this limit is not for it.
 */
let maximumNameBytes = 255

/** How many diagnostics one script keeps, and how many with the same message: see `Decompiler.add`. */
let maximumDiagnostics = 10000
let maximumRepeatedDiagnostics = 100
let maximumScriptObjectDepth = 16

/** The line of a script object whose code is not read a second time: see `Decompiler.actor`. */
let printedAboveObjectNote = "the code of this script object is printed above"

/** The first line of a handler whose code does not have the shape a compiler writes: see `Decompiler.checkShape`. */
let unstructuredMark = "the jumps of this code are not those a compiler writes: it may not run in the order printed"

/** What the diagnostic of each such place ends with. */
let unstructuredNote = "the handler may not run in the order printed"

/** The line before the statements that the initializer of a script object runs, and that are no property: see `Decompiler.addMembers`. */
let definitionCodeMark = "what follows runs when the script object is defined, not when it is run: a compiler writes only its properties there"

/** The line before the statements of the instructions that a run reaches inside other ones: see `Decompiler.hiddenStatements`. */
let hiddenMark = "reached inside the instructions above:"

/** The first line of a handler whose code does not use the stack as a compiler does: see `Decompiler.stackCheck`. */
let otherValuesMark = "the values of this code are not kept as a compiler keeps them: a statement may not run with the values printed"

/** What the diagnostic of each such place ends with. */
let otherValuesNote = "the handler may not run with the values printed"

/** The name printed for a script object whose name cannot be found. */
let unnamedScriptObject = "scriptObject"

extension Stmt {
    /** True for a block that `State.open` opens, and that is made a statement when it is closed. */
    var isOpenedBlock: Bool {
        self is If || self is Repeat || self is Try || self is Tell || self is Considering || self is Timeout || self is Transaction
    }

    /** Gives the statement new lists of statements, in the order of `bodies`. */
    func setBodies(_ bodies: [[any Stmt]]) {
        switch self {
        case let node as If where bodies.count == 2:
            node.then = bodies[0]
            node.else = bodies[1]
        case let node as Try where bodies.count == 2:
            node.body = bodies[0]
            node.errorBody = bodies[1]
        case let node as Repeat where bodies.count == 1:
            node.body = bodies[0]
        case let node as Tell where bodies.count == 1:
            node.body = bodies[0]
        case let node as Considering where bodies.count == 1:
            node.body = bodies[0]
        case let node as Timeout where bodies.count == 1:
            node.body = bodies[0]
        case let node as Transaction where bodies.count == 1:
            node.body = bodies[0]
        case let node as UsingTerms where bodies.count == 1:
            node.body = bodies[0]
        default:
            break
        }
    }
}
