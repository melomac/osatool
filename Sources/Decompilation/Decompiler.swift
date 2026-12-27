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
    /** The bytes of text that the statements of the script print again: see `State.emit`. */
    var repeatedText = 0
    /** True once a diagnostic says that statements are left out for the text they print again. */
    var reportedRepeatedText = false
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
                let name = entry.name?.bytes.map({ String(decoding: $0, as: UTF8.self) }),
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
     one decompilation takes from the same budgets, so a damaged file
     cannot make the output grow without end.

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
     Reports, the first time, that a value is not written in full.

     - `wasWhole`: true when every value was written in full before.
     */
    func reportCut(after wasWhole: Bool, in slot: Int) {
        if wasWhole, self.literalPath.cut > 0 {
            self.report(slot, "the script writes the same large values again and again: some are not printed in full")
        }
    }

    /**
     The name of a handler, or of a script object, that the value of a
     property of `table` holds: see `LiteralPath.name`. Like a value,
     a name can be too long to be written again: see `literal(_:in:)`.

     - `slot`: the entry of the property.
     */
    func name(_ name: String, of object: Vector?, from table: ScriptTable?, in slot: Int) -> any Expr {
        let wasWhole = self.literalPath.cut == 0
        let result = self.literalPath.name(name, of: object, from: table)
        self.reportCut(after: wasWhole, in: slot)
        return result
    }

    /**
     Rebuilds the functions that were met as values, to print them
     after the handler, or the property, that holds them.

     A handler is a value: the code can keep it, pass it and call it.
     The compiler names a handler of the script for that
     (`set f to helper`). A file changed by hand can hold the function
     itself as a literal, in no table of the script. Only its name was
     printed, as a text, and its code was nowhere:

     ```
     PushLiteral 3      literal 3 is a function named "helper"
     ```

     So it is printed as a handler, the value is printed as
     `«handler helper»`, and that is reported.

     - `slot`: the entry or the function that holds the value.
     */
    func printHeldHandlers(in slot: Int) {
        let held = self.literalPath.heldFunctions
        self.literalPath.heldFunctions = []
        for vector in held {
            // A function that is held in two places is printed once.
            guard
                self.rebuiltAtRunTime.insert(ObjectIdentifier(vector)).inserted,
                let procedure = Function(offset: slot, vector: vector)
            else {
                continue
            }
            let name = procedure.name.functionName(self.options.terms).name
            let message = "the handler \(name.quoted) is held as a value, and no table of the script has it"
            guard
                self.runTimeDefinitionDepth < maximumScriptObjectDepth,
                self.rebuiltAtRunTime.count <= maximumScriptObjectsInHandlers
            else {
                self.report(slot, "\(message); too many handlers are held this way, and this one is not printed")
                continue
            }
            self.report(slot, "\(message): it is printed after what holds it")
            self.runTimeDefinitionDepth += 1
            defer { self.runTimeDefinitionDepth -= 1 }
            do {
                let handler = try self.function(procedure, [])
                handler.body.insert(Comment(text: "held as a value, printed as «handler \(name.marked())»: no table of the script has this handler"), at: 0)
                self.handlersDefinedAtRunTime.append(handler)
            } catch {
                self.report(slot, error.message)
            }
        }
    }

    /**
     Reads one entry of the script table that is a plain value.

     The name of the entry tells what it is:

     - a plain identifier: a property, or `use Alias : script "Name"` when
       the value is a script library;
     - the code `pimr`: the list of `use` imports (read before, by `run`);
     - the code `pare`: `property parent : …`;
     - any other code: a property named with a word of the language or
       of an application, such as `property size : 3`.
     */
    func rootValue(_ entry: Entry, _ comments: DeclarationComments) {
        guard
            let nameValue = entry.name,
            !nameValue.isConstant("pimr"),
            var property = self.property(entry, of: self.script.table)
        else {
            return
        }
        if property.keyword == nil, !nameValue.isConstant("pare"), let library = property.value as? ScriptLibrary {
            // The line was read from the list of imports, where it has its place among the other
            // lines and its version. The entry gives the name: both hold the same block for the
            // name of the library.
            if
                let descriptor = entry.value.vector.flatMap({ $0.children.count > 1 ? $0.children[1].vector : nil }),
                descriptor.children.count > 3,
                let block = descriptor.children[3].node,
                let index = self.libraryLines[ObjectIdentifier(block)],
                case var .use(line) = self.output.members[index],
                line.alias.isEmpty
            {
                line.alias = property.name
                // The line is stored in two places: its item of the list of imports, and this entry.
                line.stored += property.stored
                // The lines of the list come first. A line whose entry is after a property is printed
                // after it, as the source has it: the entries are in the order of the source.
                if self.output.members[(index + 1)...].contains(where: { $0.use == nil }) {
                    self.output.members.remove(at: index)
                    self.output.members.append(.use(line))
                    self.libraryLines = self.libraryLines.mapValues { $0 > index ? $0 - 1 : $0 }
                    self.libraryLines[ObjectIdentifier(block)] = self.output.members.count - 1
                } else {
                    self.output.members[index] = .use(line)
                }
                return
            }
            var line = Use(name: library.name, alias: property.name)
            line.stored = property.stored
            self.output.members.append(.use(line))
            return
        }
        self.give(comments.take(SourceTag.property, DeclarationName(nameValue)), to: &property, in: entry.offset)
        self.output.members.append(.property(property))
    }

    /**
     True for a run handler that can be printed as statements among
     the declarations of its script, with no `on run` line.

     The two ways to write it compile to the same code when the handler
     is the last declaration: the compiler puts the statements of a
     script after everything else. The compiler was asked, for a script
     and for a script object. A run handler with parameters has its
     line. So has one that defines a script object by a statement:
     among declarations, `script s` … `end script` is an object of the
     script itself, which no statement makes.

     Nothing in the code says which way the source has. The statements
     of the script itself are printed as statements, and those of a
     script object in `on run` … `end run`. The stored source of an
     editable script says what was written (`DeclarationComments`).

     The statements are printed last, like the handler. So a `global`
     line that the tool adds for them stays their own: among the
     declarations of a script object, such a line counts for what
     follows it, and nothing follows these statements. The compiler was
     asked for that too.

     One more case has its line: a `using terms from` block that is a
     statement of the handler itself. Among the statements of a script
     such a block leaves nothing in the code, and in `on run` it leaves
     its mark (see `State.usingTerms`). So the mark there says that the
     source has the line.

     The same holds for an empty last line. Before `end run` it is the
     last line of a block, and the compiler writes code for it. After
     the statements of a script it is no line of a block, and it has no
     code. The compiler was asked:

     ```
     on run                       f()
         f()
                                                  an empty line in both
     end run

     …, StoreResult, GetResult, Return            …, Return
     ```
     */
    func canBeStatements(_ handler: Handler, at entry: Entry, of table: ScriptTable) -> Bool {
        let definesObject = handler.body.contains { ($0 as? Expression)?.value is ScriptObject }
        let hasBlock = handler.body.contains { $0 is UsingTerms }
        let endsWithEmptyLine = (handler.body.last as? Blank)?.hasCode == true
        // `global name` makes the word a global only inside a handler: see `declarations`.
        let hasWordGlobal = handler.body.contains { ($0 as? Declaration).map { $0.global && !$0.codes.isEmpty } == true }
        return handler.isRunHandler && handler.parameters.isEmpty && entry.offset == table.entries.last?.offset && !definesObject && !hasBlock
            && !endsWithEmptyLine && !hasWordGlobal
    }

    /**
     Reads the comments around the declarations of a script, or of a
     script object, from its stored source.

     The statements of a script are those of its run handler, and the
     compiler puts that handler last. A comment before one of these
     statements is kept for the function of that handler, which places
     it among its statements (`addComments`).
     */
    func declarationComments(of table: ScriptTable) -> DeclarationComments {
        guard self.options.comments else {
            return DeclarationComments()
        }
        let run = table.functions.last { $0.name.eventCode == "aevtoapp" }
        let comments = DeclarationComments(table.source, runItems: run?.sourceItems ?? [])
        if let run, !comments.beforeStatements.isEmpty {
            comments.run = ObjectIdentifier(run.raw)
            self.statementComments[ObjectIdentifier(run.raw)] = comments.beforeStatements
        }
        return comments
    }

    /**
     The comments that no declaration has taken, once they all have
     taken theirs: those that the run handler did not place, then
     `DeclarationComments.rest`.
     */
    func rest(of comments: DeclarationComments) -> [SourceLine] {
        let unplaced = comments.run.flatMap { self.statementComments.removeValue(forKey: $0) } ?? []
        return unplaced.map { $0.comment.map(SourceLine.comment) ?? .empty } + comments.rest
    }

    /**
     Takes the comments of a handler from those of the declarations
     around it. When the function does not hold the stored source of
     its statements, the one of the declaration is kept for it.
     */
    func takeNote(of function: Function, from comments: DeclarationComments) -> DeclarationComments.Note? {
        let note = comments.take(SourceTag.handler, DeclarationName(function.name))
        if let note, function.source.isNull, !note.body.isNull {
            self.storedBodies[ObjectIdentifier(function.raw)] = note.body
        }
        return note
    }

    /** Gives a handler the comments before it and at the end of its last line, and the word that starts it. */
    func give(_ note: DeclarationComments.Note?, to handler: Handler, in slot: Int) {
        guard let note else {
            return
        }
        handler.comments.before = note.comments.before
        handler.comments.closing = note.comments.closing
        handler.comments.order = note.comments.order
        handler.startsWithTo = note.startsWithTo
        self.keep(note.comments, in: slot)
    }

    /** Gives a script object the comments before it and at the end of its last line. */
    func give(_ note: DeclarationComments.Note?, to object: ScriptObject, in slot: Int) {
        guard let note else {
            return
        }
        object.comments.before = note.comments.before
        object.comments.closing = note.comments.closing
        object.comments.order = note.comments.order
        self.keep(note.comments, in: slot)
    }

    /** Gives a property the comments before it and at the end of its line. */
    func give(_ note: DeclarationComments.Note?, to property: inout Property, in slot: Int) {
        guard let note else {
            return
        }
        property.comments.before = note.comments.before
        property.comments.opening = note.comments.closing
        property.comments.order = note.comments.order
        self.keep(note.comments, in: slot)
    }

    /**
     Gives the `use` lines of a script their comments.

     A `use` line has no name to find it by, so the lines are taken in
     order, in two groups: those that the script keeps as a property
     (`use tools : script "Tools"`), and the others. A group is given
     its comments only when the source has as many lines as the script:
     if not, each comment could go to another line than its own, and
     they are left for the end of the script (`DeclarationComments.rest`).
     */
    func giveUseComments(_ comments: DeclarationComments, to members: inout [Member]) {
        for hasName in [false, true] {
            let name = DeclarationName.use(hasName: hasName)
            let lines = members.indices.filter { members[$0].use.map { !$0.alias.isEmpty == hasName } ?? false }
            guard
                !lines.isEmpty,
                comments.count(SourceTag.use, name) == lines.count
            else {
                continue
            }
            for index in lines {
                guard
                    var use = members[index].use,
                    let note = comments.take(SourceTag.use, name)
                else {
                    continue
                }
                use.comments.before = note.comments.before
                use.comments.opening = note.comments.closing
                use.comments.order = note.comments.order
                self.keep(note.comments, in: 0)
                members[index] = .use(use)
            }
        }
    }

    /**
     Makes a run handler the statements of its script, with no `on run`
     line. It gets the place of the first of these statements in the
     source, and the empty lines before it.
     */
    func makeStatements(_ handler: Handler, _ comments: DeclarationComments) {
        handler.isImplicit = true
        handler.comments.order = comments.firstStatementOrder
        handler.comments.before = Array(repeating: .empty, count: comments.emptyLinesBeforeStatements)
    }

    /**
     True when the declarations of a script, or of a script object, are
     printed with the layout of the source: the empty lines that the
     source has between them, and no other.

     It needs each declaration to have its place in the source, and the
     places to grow from one declaration to the next. So it is false
     without a stored source. It is false too when the tool prints the
     declarations in another order than the source has them:

     ```
     set x to f()            the tool prints the handler first: the statements
                             of a script are its run handler, which comes last
     on f() … end f
     ```

     and when it prints a declaration that the source does not have,
     like the `global` line that it adds. The tool then puts one empty
     line between two declarations, as it does for a run-only script.
     */
    func keepsLayout(_ members: [Member]) -> Bool {
        var last = -1
        var count = 0
        for member in members {
            // A run handler with no statement prints nothing.
            if let handler = member.handler, handler.isImplicit, handler.body.isEmpty {
                continue
            }
            guard
                let order = member.comments.order,
                order > last
            else {
                return false
            }
            last = order
            count += 1
        }
        return count > 0
    }

    /**
     Rebuilds a script object found by `Model.normalize`, with the script
     objects defined inside it.

     An entry of the table is one of:

     ```
     a function                 → a handler
     script objects             → script objects inside this one
     named with the code 'pare' → property parent : …
     named with another code    → a property named with a keyword
     anything else              → a property
     ```

     `parentScopes` holds the names of the tables around this one, the
     nearest first. A handler reaches them with `PushParentVariable`.

     A problem in a handler is recorded as a diagnostic and the handler
     is left out.

     The object keeps where the file stores it: its block, and the slot
     of its name when an entry of the table around holds it alone
     (`ScriptObject.block`).
     */
    func scriptObject(_ table: ScriptTable, _ parentScopes: [NameScope]) -> ScriptObject {
        let object = ScriptObject(name: table.name.identifier(or: unnamedScriptObject))
        object.block = table.wrapper?.place
        let scope = NameScope(table.names.enumerated().map { $0.element.identifier(or: "var_\($0.offset)") })
        let scopes = [scope] + parentScopes
        let comments = self.declarationComments(of: table)
        object.comments.opening = comments.opening
        self.tableOfObject[ObjectIdentifier(object)] = (table, scope.names)
        defer {
            object.comments.inside = self.rest(of: comments)
            self.keep(object.comments, in: table.entryOffset)
            object.keepsLayout = self.keepsLayout(object.members)
        }
        for child in table.parentObjects {
            object.members.append(.object(self.scriptObject(child, scopes)))
        }
        for entry in table.entries {
            switch entry.kind {
            case .value:
                if var property = self.property(entry, of: table) {
                    self.give(comments.take(SourceTag.property, DeclarationName(entry.name)), to: &property, in: entry.offset)
                    object.members.append(.property(property))
                }
                object.members.append(contentsOf: self.takeHandlersDefinedAtRunTime())
            case let .scriptObjects(tables):
                for child in tables {
                    let node = self.scriptObject(child, scopes)
                    // The name of an entry that holds a list of objects is the name of no one of them.
                    if tables.count == 1, let slot = self.nameSlot(of: entry, in: table) {
                        node.stored = [slot]
                    }
                    self.give(comments.take(SourceTag.scriptObject, DeclarationName(child.name)), to: node, in: child.entryOffset)
                    object.members.append(.object(node))
                }
            case let .function(function):
                do {
                    let note = self.takeNote(of: function, from: comments)
                    let handler = try self.function(function, scopes)
                    self.give(note, to: handler, in: function.offset)
                    self.nameAfterEntry(handler, entry, function)
                    // In a script object the run handler is printed as `on run` … `end run`, but when
                    // the source of the object is kept and writes it as statements.
                    if self.canBeStatements(handler, at: entry, of: table), note == nil, comments.hasStatements {
                        self.makeStatements(handler, comments)
                    }
                    object.members.append(.handler(handler))
                    object.members.append(contentsOf: self.takeHandlersDefinedAtRunTime())
                } catch {
                    self.report(function.offset, "\(table.path): \(error.message)")
                }
            }
        }
        return object
    }

    /**
     Gives a handler the name of its entry, when that is not the name
     the handler has for itself.

     The compiler stores the same name twice, in the table and in the
     handler. A call finds a handler by the name of the table. A file in
     which the two names differ was changed after it was compiled, so
     the handler is printed under the name that calls use, and the other
     name is reported.
     */
    func nameAfterEntry(_ handler: Handler, _ entry: Entry, _ function: Function) {
        guard
            let stored = entry.name?.bytes,
            let own = function.name.bytes,
            stored != own
        else {
            return
        }
        let name = String(decoding: stored, as: UTF8.self)
        self.report(function.offset, "the handler stored as \(name.quoted) names itself \(String(decoding: own, as: UTF8.self).quoted)")
        if name.isName {
            handler.name = name
        }
    }

    /**
     Returns the `global` line that a script, or a script object, has
     outside its handlers, or `nil` when it needs none. The script
     objects inside get their own line here too, and the handlers lose
     the names that such a line gives them.

     ```
     global g                      script s
                                       on f() … end f
     script s                      end script
         on f() … end f
     end script                    on helper()
                                       global g
     on helper()                       return g
         return g                  end helper
     end helper
     ```

     `helper` reads `g` with the same instruction in both scripts. What
     differs is the table of `s`: on the left it keeps a link to the
     table around it. The compiler makes that link when something
     inside the script around finds a name there, or further out: a
     property, a script object, or a name declared `global` there. The
     compiler was asked with some fifty small scripts.

     A property or a script object is read with its own instruction
     (`PushParentVariable`), so that use is seen. The value of a
     property of a script object is made when the source is compiled:
     a name in it leaves no instruction, but it can leave what it
     names, and that use is seen too (`propertiesUse`). When a script
     object has the link and no such use explains it, a `global` line
     does.

     The line makes the link only when a handler finds the name
     through it. A handler with its own `global` line does not: on the
     left, `helper` with a line `global g` gives the file of the right.
     So a handler under the line does not get the name again.

     The search of a name goes from the handler to the line, one table
     after the other, and the script objects of each table on that way
     get the link:

     ```
     global g              -- the link of `s` says: here, or further out
     script s
         script u          -- the link of `u` says: in `s`, or further out
             on f()
                 return g
     ```

     So the line is as far out as the links go. `reaching` has the
     names of the lines further out that a handler of this level can
     find: every table between has the link in its script objects, and
     no name of its own for that word. A table whose script objects
     have no link stops them all: under it, a handler keeps its line.

     The names of a new line are globals used inside the script
     objects, or else at this level. A name that the statements of a
     script use as their own variable is left out: the line would turn
     it into the global. A handler keeps such a variable with a
     `local` line. Two kinds of names need none under the line. A
     parameter stays a parameter. The name of a script object that a
     statement makes, `script g` … `end script`, stays a variable of
     its handler, and the compiler refuses `local g` before it.

     - `members`: what was read at this level.
     - `table`: the stored table of this level.
     - `names`: the names of the table: properties, handlers and script
       objects, which are never globals.
     - `reaching`: the names of the `global` lines around, in lowercase.
     */
    func globalsLine(for members: [Member], of table: ScriptTable, names: [String], reaching: Set<String>) -> Member? {
        let objects = members.compactMap(\.object)
        guard table.scriptObjects.isEmpty || self.linksScriptObjects(table) else {
            // Nothing inside finds a name through this table.
            objects.forEach { self.putGlobalsLine(in: $0, reaching: []) }
            return nil
        }
        let own = Set(names.map { $0.lowercased() })
        var here = reaching.subtracting(own)
        var line: Member?
        let level = members.compactMap(\.handler).flatMap { self.globals(of: $0) }
        let inside = objects.flatMap { self.globalsThatReach($0) }
        if
            self.linksScriptObjects(table),
            !self.usesTable(members, distance: 1),
            !self.propertiesUse(table),
            !(level + inside).contains(where: { here.contains($0.lowercased()) })
        {
            // Under the line, a variable of a handler with a name of the line would become the global. A
            // handler keeps such a variable with a `local` line. The statements of a script have no line
            // that was measured: their names stay out of the line.
            let users = self.functions(in: members)
            let kept = users.filter(\.isRunHandler).flatMap { self.variables(of: $0) }
            var excluded = own.union(kept.map { $0.lowercased() })
            func free(_ names: [String]) -> [String] {
                names.filter { excluded.insert($0.lowercased()).inserted }
            }
            var found = free(inside)
            if found.isEmpty {
                found = free(level)
            }
            if !found.isEmpty {
                line = .globals(Declaration(names: found, global: true))
                let declared = Set(found.map { $0.lowercased() })
                here.formUnion(declared)
                for handler in users where !handler.isRunHandler {
                    // A script object that a statement makes stays a variable of its handler under the line.
                    let made = Set(self.scriptStatementNames(in: handler.body).map { $0.lowercased() })
                    let names = self.variables(of: handler).filter { declared.contains($0.lowercased()) && !made.contains($0.lowercased()) }
                    self.declareLocal(names, in: handler)
                }
            }
        }
        if !here.isEmpty {
            for handler in members.compactMap(\.handler) {
                for case let declared as Declaration in handler.body where declared.global {
                    declared.names.removeAll { here.contains($0.lowercased()) }
                }
                handler.body.removeAll { ($0 as? Declaration)?.global == true && ($0 as? Declaration)?.names.isEmpty == true }
            }
        }
        objects.forEach { self.putGlobalsLine(in: $0, reaching: here) }
        return line
    }

    /** The variables of a handler, without its parameters: a parameter stays a parameter under a `global` line. */
    func variables(of handler: Handler) -> [String] {
        let parameters = Set(handler.parameters.flatMap(\.names))
        return (self.handlerUse[ObjectIdentifier(handler)]?.locals ?? []).filter { !parameters.contains($0) }
    }

    /**
     The names of the script objects that the statements define:
     `script s` … `end script`. Such a statement makes a variable of
     the handler, also under a line `global s` outside the handlers,
     and the compiler refuses `local s` before it.
     */
    func scriptStatementNames(in statements: [any Stmt]) -> [String] {
        statements.flatMap { statement -> [String] in
            let name = ((statement as? Expression)?.value as? ScriptObject).map { [$0.name] } ?? []
            return name + statement.bodies.flatMap { self.scriptStatementNames(in: $0) }
        }
    }

    /**
     Gives a handler a `local` line for `names`, or adds them to the
     one it has. Under a `global` line outside the handlers, this keeps
     a variable of the handler that has a name of that line:

     ```
     global g

     on helper()
         local g
         set g to 1
     end helper
     ```

     A handler that is written before the `global` line needs no
     `local` line, and it compiles to the same code. The file does not
     tell the two sources apart.
     */
    func declareLocal(_ names: [String], in handler: Handler) {
        guard !names.isEmpty else {
            return
        }
        if let line = handler.body.first as? Declaration, !line.global {
            line.names += names.filter { name in !line.names.contains { $0.lowercased() == name.lowercased() } }
        } else {
            handler.body.insert(Declaration(names: names, global: false), at: 0)
        }
    }

    /** Puts the `global` line of a script object before its members, when it needs one: see `globalsLine`. */
    func putGlobalsLine(in object: ScriptObject, reaching: Set<String>) {
        guard let (table, names) = self.tableOfObject[ObjectIdentifier(object)] else {
            return
        }
        if let line = self.globalsLine(for: object.members, of: table, names: names, reaching: reaching) {
            object.members.insert(line, at: 0)
            object.keepsLayout = self.keepsLayout(object.members)
        }
    }

    /** True when the script objects of a table have the link to that table. They all have it, or none has. */
    func linksScriptObjects(_ table: ScriptTable) -> Bool {
        table.scriptObjects.contains { $0.raw.children.first?.vector != nil }
    }

    /**
     The names that a handler reads or sets as globals: those of its
     code, and those of its `global` line, which also has the names of
     the script objects that its code defines.
     */
    func globals(of handler: Handler) -> [String] {
        var found = self.handlerUse[ObjectIdentifier(handler)]?.globals ?? []
        for case let line as Declaration in handler.body where line.global {
            // A word is a global only by the line of its handler: it has no part in a line outside.
            found += line.names.filter { line.codes[$0] == nil && !found.contains($0) }
        }
        return found
    }

    /**
     The globals that the handlers of a script object use, and those of
     the script objects inside it, when a line around the object can
     give them the name: see `globalsLine`. A name of a table on the
     way is not one of them: there, the word is that name.
     */
    func globalsThatReach(_ object: ScriptObject) -> [String] {
        guard
            let (table, names) = self.tableOfObject[ObjectIdentifier(object)],
            table.scriptObjects.isEmpty || self.linksScriptObjects(table)
        else {
            return []
        }
        let own = Set(names.map { $0.lowercased() })
        return object.members.flatMap { member -> [String] in
            switch member {
            case let .handler(handler): self.globals(of: handler)
            case let .object(inner): self.globalsThatReach(inner)
            default: []
            }
        }.filter { !own.contains($0.lowercased()) }
    }

    /**
     The handlers of some members and of the script objects in them, at
     any depth, with the handlers of the script objects that their code
     defines.
     */
    func functions(in members: [Member]) -> [Handler] {
        var found: [Handler] = []
        func read(_ members: [Member]) {
            for member in members {
                switch member {
                case let .handler(handler):
                    found.append(handler)
                    search(handler.body)
                case let .object(object):
                    read(object.members)
                default:
                    break
                }
            }
        }
        func search(_ statements: [any Stmt]) {
            for statement in statements {
                if let object = (statement as? Expression)?.value as? ScriptObject {
                    read(object.members)
                }
                statement.bodies.forEach(search)
            }
        }
        read(members)
        return found
    }

    /**
     True when a handler reads or sets a name of the table that is
     `distance` tables up from it: 1 for the handlers of `members`, 2
     for the handlers of the script objects in them, and so on.
     */
    func usesTable(_ members: [Member], distance: Int) -> Bool {
        members.contains { member in
            switch member {
            case let .handler(handler): (self.handlerUse[ObjectIdentifier(handler)]?.parentDepth ?? 0) >= distance
            case let .object(object): self.usesTable(object.members, distance: distance + 1)
            default: false
            }
        }
    }

    /**
     True when a property of a script object inside `table`, at any
     depth, holds a script object, a handler, a list, a record or a
     text that `table`, or a table around it, has under a name.

     ```
     script Shape … end script          on helper() … end helper

     script Square                      script Holder
         property parent : Shape            property action : helper
     end script                         end script
     ```

     The compiler makes the value of such a property when it compiles
     the source. No instruction reads the name. But the file stores
     what the name gave once, and both places hold that one stored
     object. So the same object in the two places says that one was
     written with the name of the other.

     The order tells which one. A value can only name what is declared
     before it, so the property of the script object used the name
     when the other place comes first: before the script object in
     `table`, or before the entry that leads to `table` in a table
     around it. In the other order, the script around named something
     of the script object, and that makes no link.

     A list, a record or a text of a property is counted in the same
     way: `property sides : base`, where `base` is `{3, 4}`, holds the
     stored list of `base`, and the tool prints the name there (see
     `LiteralPath.heldName`). So is what a list or a record holds, on
     both sides: `property sides : {base, 1}` uses the name `base`, and
     `property side : item 1 of base` uses it too. A number leaves
     nothing at all: the tool prints the value, and only the `global`
     line then makes the link again.
     */
    func propertiesUse(_ table: ScriptTable) -> Bool {
        // A script object, a handler, a list, a record or a text: what the tool prints by a name as the value of a property.
        func named(_ value: Value) -> ObjectIdentifier? {
            guard let vector = value.vector, value.isTypedFunctionVector || (vector.hasType && vector.type == 15) else {
                return LiteralPath.sharedObject(value)
            }
            return ObjectIdentifier(vector)
        }
        // The value, and what is inside a list or a record, at any depth: `{base, 1}` holds `base`.
        func inside(_ value: Value) -> [ObjectIdentifier] {
            var found: [ObjectIdentifier] = []
            var seen: Set<ObjectIdentifier> = []
            var pending = [value]
            while let next = pending.popLast() {
                guard let object = named(next), seen.insert(object).inserted else {
                    continue
                }
                found.append(object)
                pending.append(contentsOf: LiteralPath.parts(of: next).map(\.part))
            }
            return found
        }
        // What an entry gives under its name. For a list, a record or a text, the tool writes the name
        // alone only when it is a word of the author, and the parts are named from it: see
        // `LiteralPath.heldName`.
        func given(_ entry: Entry) -> [ObjectIdentifier] {
            if LiteralPath.sharedObject(entry.value) == nil {
                return named(entry.value).map { [$0] } ?? []
            }
            return entry.name?.propertyKeyword == nil && self.holdable(entry) != nil ? inside(entry.value) : []
        }
        // What the tables around this one have under a name, before the entry that leads to this table.
        var around: Set<ObjectIdentifier> = []
        var entered: Set<ObjectIdentifier> = [ObjectIdentifier(table)]
        var inner = table
        while let outer = self.tableAround[ObjectIdentifier(inner)], entered.insert(ObjectIdentifier(outer)).inserted {
            around.formUnion(outer.entries.filter { $0.offset < inner.entryOffset }.flatMap(given))
            inner = outer
        }
        // What this table has under a name, and the first entry that holds it.
        var first: [ObjectIdentifier: Int] = [:]
        for entry in table.entries {
            for value in given(entry) where first[value] == nil {
                first[value] = entry.offset
            }
        }
        for child in table.scriptObjects {
            // The script object, and the script objects inside it at any depth.
            var pending = [child]
            while let object = pending.popLast() {
                guard entered.insert(ObjectIdentifier(object)).inserted else {
                    continue
                }
                let hasParent = object.names.contains { $0.isConstant("pare") }
                let held = object.entries.filter(\.kind.isValue).map(\.value) + (hasParent ? [object.parent ?? .null] : [])
                for value in held.flatMap(inside) where around.contains(value) || first[value].map({ $0 < child.entryOffset }) == true {
                    return true
                }
                pending.append(contentsOf: object.scriptObjects)
            }
        }
        return false
    }

    /**
     The list, the record or the text of a property that another
     property can take by the name of this one, or `nil`: see
     `LiteralPath.sharedObject`. An entry that the tool does not print
     as a property gives none.
     */
    func holdable(_ entry: Entry) -> ObjectIdentifier? {
        guard
            entry.kind.isValue,
            let name = entry.name,
            !name.isConstant("pare"),
            !name.isConstant("pimr"),
            name.propertyKeyword != nil || !name.identifier(or: "").isEmpty
        else {
            return nil
        }
        return LiteralPath.sharedObject(entry.value)
    }

    /**
     Returns the property that an entry of a table is, or `nil` when it
     is none. The name of the entry tells what it is:

     - the code `pare`: `property parent : …`;
     - any other code: a property named with a word of the language or
       of an application, such as `property size : 3`;
     - a plain identifier: a property with that name.

     The property keeps where the file stores it (`slots`).
     */
    func property(_ entry: Entry, of table: ScriptTable) -> Property? {
        guard let nameValue = entry.name else {
            return nil
        }
        var property: Property
        if nameValue.isConstant("pare") {
            guard let value = self.parentInitializer(table.parent, of: table, in: entry.offset) else {
                return nil
            }
            property = Property(keyword: Keyword(code: .four("pare"), fallback: "parent"), value: value)
        } else {
            self.literalPath.owner = table
            defer { self.literalPath.owner = nil }
            let value = self.rootInitializer(entry.value, in: entry.offset)
            // A property after this one can take its list, its record or its text by this name, and what
            // is inside: see `LiteralPath.heldName`.
            if self.holdable(entry) != nil {
                self.literalPath.hold(entry.value, of: nameValue, in: table)
            }
            if let keyword = nameValue.propertyKeyword {
                property = Property(keyword: keyword, value: value)
            } else {
                let name = nameValue.identifier(or: "")
                if name.isEmpty {
                    return nil
                }
                property = Property(name: name, value: value)
            }
        }
        property.stored = self.slots(of: entry, in: table)
        return property
    }

    /**
     Where the file stores an entry of a table, for the line of the
     source that is printed from it:

     ```
     the table     [1] ──▶ the names     [1] greeting     the name of the entry
                   [3] "Hello"                            its value
     the wrapper   [3] the parent                         for `property parent`: the value is there
     ```

     The names are a block of their own: the entry at `offset` has the
     name `offset - 2`. None for a table that was not read from a file.
     */
    func slots(of entry: Entry, in table: ScriptTable) -> [StoredSlot] {
        var slots = self.nameSlot(of: entry, in: table).map { [$0] } ?? []
        if let place = table.raw.place {
            slots.append(StoredSlot(block: place, index: entry.offset))
        }
        if entry.name?.isConstant("pare") == true, let wrapper = table.wrapper, let place = wrapper.place, wrapper.children.count > 3 {
            slots.append(StoredSlot(block: place, index: 3))
        }
        return slots
    }

    /** Where the file stores the name of an entry of a table: its slot in the names of the table. `nil` for a table that was not read from a file. */
    func nameSlot(of entry: Entry, in table: ScriptTable) -> StoredSlot? {
        let index = entry.offset - 2
        guard table.raw.children.count > 1, let names = table.raw.children[1].vector, let place = names.place, index >= 0, index < names.itemCount else {
            return nil
        }
        return StoredSlot(block: place, index: index + (names.hasType ? 1 : 0))
    }

    /**
     Returns the value of `property parent`, or `nil` when the script
     object has none.

     When the parent is another script object, the stored value is the
     wrapper of that object, and its name is printed:
     `property parent : base`. When it is the value of a `use` line
     that has a name, that name is printed:

     ```
     use tools : script "Tools"
     property parent : tools
     ```

     Any other value is printed like the initial value of a property,
     for example `application "Finder"`.

     - `table`: the table that has the property. A parent that another
       script object defines is named from there: `base of library`
       (see `LiteralPath.name`).
     */
    func parentInitializer(_ parent: Value?, of table: ScriptTable, in slot: Int) -> any Expr? {
        guard let parent else {
            return nil
        }
        if let wrapper = parent.vector, wrapper.hasType, wrapper.type == 15, wrapper.children.count > 1 {
            let stored = wrapper.children.count == 5 ? wrapper.children[4].vector : nil
            return self.name(wrapper.children[1].identifier(or: unnamedScriptObject), of: stored, from: table, in: slot)
        }
        // The value of a `use` line that has a name: the source names it. With `script "Tools"`
        // in its place, the compiler stores a copy of the library, which is another value.
        if
            let wrapper = parent.vector,
            let line = self.script.table.entries.first(where: { $0.kind.isValue && $0.value.vector === wrapper }),
            let name = line.name?.identifier(or: ""), self.libraryNames[name] != nil
        {
            return Variable(name: name)
        }
        return self.rootInitializer(parent, in: slot)
    }

    /**
     Returns the initial value of a property.

     One wrapped form is recognised here (runtime class 20 around a
     descriptor vector):

     ```
     class 24   script "<library name>"      (when its kind is 'scpt')
                class "<Objective-C class>"  (when its kind is 'pcls')
     ```

     Anything else is a plain literal: `a reference to <property> of
     <target>` (class 20 around a stored reference) is one, see
     `LiteralPath`.
     */
    func rootInitializer(_ entry: Value, in slot: Int) -> any Expr {
        // `property h : helper`, `property s : inner`: the value is a
        // handler or a script object, which has a name of its own.
        // `property h : helper of inner`: another script object defines it.
        let owner = self.literalPath.owner
        if entry.isTypedFunctionVector, let function = entry.vector.flatMap({ Function(offset: slot, vector: $0) }) {
            let name = function.name.identifier(or: "")
            if !name.isEmpty {
                return self.name(name, of: function.raw, from: owner, in: slot)
            }
        }
        if let wrapper = entry.vector, wrapper.hasType, wrapper.type == 15, wrapper.children.count == 5, let stored = wrapper.children[4].vector {
            return self.name(wrapper.children[1].identifier(or: unnamedScriptObject), of: stored, from: owner, in: slot)
        }
        guard
            let outer = entry.vector,
            outer.type == 20,
            outer.children.count > 1,
            let descriptor = outer.children[1].vector
        else {
            return self.literal(entry, in: slot)
        }
        if descriptor.type == 24, descriptor.children.count > 3, descriptor.children[2].isConstant("scpt"), let name = self.literal(descriptor.children[3], in: slot) as? StringLiteral {
            return ScriptLibrary(name: name.value)
        }
        // `class "NSObject"`: an Objective-C class, by its name.
        if descriptor.type == 24, descriptor.children.count > 3, descriptor.children[2].isConstant("pcls"), let name = self.literal(descriptor.children[3], in: slot) as? StringLiteral {
            return Specifier(kind: .index, object: Keyword(code: .four("pcls"), fallback: "class"), from: name)
        }
        return self.literal(entry, in: slot)
    }

    /**
     Reads the `use` lines kept in the list of imports, in the order of
     the source: the version of AppleScript, scripting additions,
     frameworks, applications and script libraries.

     ```
     the list     an item for each line, with one key or two
       vers         use AppleScript version "2.4"
       cobj         what the line names: an alias (an application by its name), or a block
                    for `application id`, `framework`, `script` or `scripting additions`
       cobj, vers   use script "Tools" version "1.2", use application "Finder" version "16"
     no item      use AppleScript
     ```

     A library with a name (`use tools : script "Tools"`) also has an
     entry of the table: see `rootValue`.

     Each line keeps where the file stores it (`Use.stored`): its item
     of the list, or the entry of the list for `use AppleScript`.
     */
    func extractUses(_ entry: Entry) {
        guard let outer = entry.value.vector else {
            return
        }
        /** Adds a line, which the file stores in `slots`. */
        func add(_ use: Use, _ slots: [StoredSlot]) {
            var use = use
            use.stored = slots
            self.output.members.append(.use(use))
        }
        guard outer.children.count > 2, let list = outer.children[2].vector else {
            // `use AppleScript` asks for nothing: the entry is there, and its list has no item.
            if outer.hasType, outer.type == 4 {
                add(Use(version: true), self.slots(of: entry, in: self.script.table))
            }
            return
        }
        let start = list.hasType ? 1 : 0
        for (index, child) in list.children.enumerated().dropFirst(start) {
            guard let binding = child.binding else {
                continue
            }
            let slots = list.place.map { [StoredSlot(block: $0, index: index)] } ?? []
            if binding.key.isConstant("vers") {
                if let version = self.literal(binding.value, in: entry.offset) as? StringLiteral {
                    add(Use(name: version.value, version: true), slots)
                }
                continue
            }
            // The version that a line asks of a library or of an application is a second key of its item.
            var asked = ""
            if let next = binding.next.binding, next.key.isConstant("vers"), let version = self.literal(next.value, in: entry.offset) as? StringLiteral {
                asked = version.value
            }
            if case .descriptor = binding.value {
                if let application = self.literal(binding.value, in: entry.offset) as? Application {
                    add(Use(name: application.name, application: true, versionText: asked), slots)
                }
                continue
            }
            guard
                let wrapper = binding.value.vector,
                wrapper.children.count > 1,
                let descriptor = wrapper.children[1].vector
            else {
                continue
            }
            if descriptor.type == 25, descriptor.children.count > 4, descriptor.children[2].isConstant("capp") {
                // `use application id "com.apple.finder"`: the class, the text, and the key form.
                if let name = self.literal(descriptor.children[3], in: entry.offset) as? StringLiteral {
                    let isIdentifier = descriptor.children[4].isConstant("ID  ")
                    add(Use(name: name.value, application: true, isIdentifier: isIdentifier, versionText: asked), slots)
                }
            } else if descriptor.type == 24, descriptor.children.count > 3, descriptor.children[2].isConstant("frmk") {
                if let name = self.literal(descriptor.children[3], in: entry.offset) as? StringLiteral {
                    add(Use(name: name.value, framework: true), slots)
                }
            } else if descriptor.type == 24, descriptor.children.count > 3, descriptor.children[2].isConstant("scpt") {
                // `use script "Tools"`, with a name or not. A line with a name also has an entry of
                // the table, which gives the name: see `rootValue`.
                if let name = self.literal(descriptor.children[3], in: entry.offset) as? StringLiteral {
                    if let block = descriptor.children[3].node {
                        self.libraryLines[ObjectIdentifier(block)] = self.output.members.count
                    }
                    add(Use(name: name.value, versionText: asked), slots)
                }
            } else if descriptor.isScriptingAdditionsImport {
                add(Use(scriptingAdditions: true), slots)
            }
        }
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
            variables.append(value.variableIdentifier(or: fallback))
        }
        variables = try self.distinctNames(variables, of: function, decoded.instructions, parameterCount: parameterCount)
        let errorNames: [String: String]
        (variables, errorNames) = try self.withErrorNames(variables, of: function, decoded.instructions)
        let (name, event, isRun) = function.name.functionName(self.options.terms)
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
     Reads what the file keeps of the source of a handler: see
     `HandlerSource`.

     The function holds the stored source of its statements. For a
     handler of a script object defined in a handler, in a run-only
     script, the source of the object has it (`storedBodies`). A run
     handler also gets the comments before the statements of its
     script (`statementComments`).
     */
    func storedSource(of function: Function) -> HandlerSource {
        let source = function.source.isNull ? self.storedBodies.removeValue(forKey: ObjectIdentifier(function.raw)) ?? .null : function.source
        var found = source.handlerSource
        found.placed += self.statementComments.removeValue(forKey: ObjectIdentifier(function.raw)) ?? []
        return found
    }

    /**
     Puts the comments and the empty lines of the stored source of a
     handler among its statements (see `placeComments`).
     */
    func addComments(_ stored: HandlerSource, to handler: Handler, of function: Function, _ places: inout CodePlaces) {
        if let opening = stored.opening {
            handler.comments.opening = opening
            self.keep(opening, in: function.offset)
        }
        for comment in stored.placed.compactMap(\.comment) {
            self.keep(comment, in: function.offset)
        }
        self.placeComments(stored.placed, forms: stored.forms, in: handler, &places)
    }

    /**
     Gives to the expressions of a handler the form that the stored
     source has for each one (see `ExpressionForm`).

     A record of the stored source has the offsets of its code, and
     its second offset is the one after the instruction that makes the
     expression:

     ```
     0001  PushLiteral 'cobj'        first item of x
     0002  Push1                     record 52, type 1, offsets 1 to 4
     0003  MakeObjectAlias index
     0004  …
     ```

     The value of a `return` statement is different: the record of
     the whole value ends after the `GetData` that reads it, and the
     records inside it end where their code ends.

     ```
     0000  PushVariable x            return x's first item
     0001  PushLiteral 'cobj'        record 110 (`x's …`), type 3, offsets 0 to 5
     0002  Push1                     record 52 (`first item`), type 1, offsets 1 to 4
     0003  MakeObjectAlias index
     0004  GetData
     0005  Return
     ```

     `GetData` makes no expression. So an expression that it reads
     also takes the forms that end after it, when no expression ends
     there.

     One instruction makes one expression, so the offset names the
     expression. Two records of one kind with one offset that say two
     forms are not what a compiler writes: neither is used. Two that
     say the same form are one: `the x's the name` has two records for
     `the` that end at one offset. A form goes only to an expression of
     the kind that it needs, and the printer then uses it only where
     it changes nothing of the code.
     */
    func addForms(_ forms: [(form: ExpressionForm, end: Int)], to made: [(node: any Expr, end: Int, isRead: Bool)]) {
        guard !forms.isEmpty, !made.isEmpty else {
            return
        }
        // The form of each kind at each offset, without the kinds that have two forms there.
        var found: [Int: [Int: ExpressionForm]] = [:]
        var refused: [(end: Int, kind: Int)] = []
        for (form, end) in forms {
            if let other = found[end]?[form.kind], other != form {
                refused.append((end, form.kind))
            }
            found[end, default: [:]][form.kind] = form
        }
        for (end, kind) in refused {
            found[end]?[kind] = nil
        }
        let ends = Set(made.map(\.end))
        for (node, end, isRead) in made {
            var here = found[end] ?? [:]
            if isRead, !ends.contains(end + 1), let after = found[end + 1] {
                here.merge(after) { first, _ in first }
            }
            for form in here.values {
                Self.apply(form, to: node)
            }
        }
    }

    /** For the tests: gives the word `the` to the target of every `set` and `copy`, as `SourceForm.targetArticle` does for one. */
    static func addTargetArticles(_ statements: [any Stmt]) {
        for statement in statements {
            (statement as? SetStmt)?.target?.hasArticle = true
            (statement as? Copy)?.target?.hasArticle = true
            for body in statement.bodies {
                self.addTargetArticles(body)
            }
        }
    }

    /** Notes a form on an expression, when the expression is of the kind that the form needs. */
    static func apply(_ form: ExpressionForm, to node: any Expr) {
        switch form {
        case let .index(spelling):
            if let part = node as? Specifier, part.kind == .index {
                part.indexSpelling = spelling
            }
        case let .every(isPlural):
            if let part = node as? Specifier, part.kind == .every {
                part.isPlural = isPlural
            }
        case let .container(form):
            (node as? Specifier)?.containerForm = form
        case .possessive:
            (node as? Me)?.isPossessive = true
            (node as? It)?.isPossessive = true
        case let .comparison(wording):
            (node as? Binary)?.wording = wording
        case .joinedNot:
            if let test = node as? Unary, test.op == .not {
                test.isJoined = true
            }
        case .article:
            node.hasArticle = true
        }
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
        var stored = function.variables.map { $0.variableName?.lowercased() }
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
                    uses[name.lowercased()] = instruction.offset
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

    /** The handlers that the last functions defined when they run, to print after them. */
    func takeHandlersDefinedAtRunTime() -> [Member] {
        defer { self.handlersDefinedAtRunTime = [] }
        return self.handlersDefinedAtRunTime.map(Member.handler)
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
        let stored = function.variables.map { $0.variableName?.lowercased() }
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

    /**
     Returns the `global` and `local` lines a handler needs.

     The source says where a name lives, and the compiler picks the
     instruction from that:

     ```
     in a handler                         in the run handler of the script
     x          local   (PushVariable)    x          global  (PushGlobal)
     global x   global  (PushGlobal)      local x    local   (PushVariable)
     ```

     So a name read with the other instruction was declared. Without
     the line, the source would compile to different code.

     In a handler, a local with the name of a property of the script, or
     of a variable of a handler around it, was declared too: without
     `local x`, the name is the property.

     A parameter, the variable of a `repeat` and the variables of
     `on error` are local everywhere, with no line. So is the name of a
     script object made by a statement, `script s` … `end script`: with
     a `local s` line the compiler refuses the script.

     A word that names a property is one more case. Alone, it is the
     property of `it`, in a handler and in the run handler:

     ```
     set name to x            PushIt, PushLiteral 'pnam', MakeObjectAlias, SetData
     local name               PopVariable
     set name to x
     global name              PopGlobal 'pnam'
     set name to x
     ```

     So a variable named by a code that is no parameter and no variable
     of a `repeat` or of `on error` was in a `local` line. A code read
     as a global was in a `global` line of this handler, but for the
     thirteen globals of the language (see `languageGlobals`). A
     `global` line outside the handlers does not do it: the name stays
     the property. So the run handler that has such a line is printed
     as `on run` (see `canBeStatements`).

     The variable of a `repeat` or of `on error` that a word names can
     be in a `local` line too. Before its statement the word is still
     the property, so a variable that the code sets or reads before was
     declared:

     ```
     local name
     set name to 1               PopVariable 1
     repeat with name in x       RepeatInCollection 1
     ```

     The `global` line also has the globals of the script objects
     defined in the handler, when their line was written here or
     further out (`State.liftedGlobals`): see `globalLine`.

     The `local` line also gives the variables their places. The
     function keeps its variables in a table: the parameters, then each
     other name at the place the compiler gave it. A `local` line
     gives places to its names where it stands, in its order. Without
     a line, a name gets the next place at its first use, in the order
     of the code (see `firstUses`):

     ```
     on f()                 table        on f()                 table
         set x to 1         x, a             local a, b         a, b, x
         set a to 2                          set x to 1
     end f                               end f
     ```

     So a name that no instruction uses, or one that is not at the
     place of its first use, was in a `local` line. One line at the
     start of the handler, with the names of the table in their order,
     makes the same table: the compiler was asked. It stops before the
     last names that are at the place of their first use. The line of
     the source can be in another place, and can have fewer names: the
     code does not say.

     - `firstUses`: the variables in the order of their first use, or
       `nil` when the places are not looked at.
     - `usedFirst`: the variables that the code sets or reads before
       the statement that names them, if one does (see `usedFirst`).
     */
    func declarations(of handler: Handler, _ state: State, isTopLevelRun: Bool, firstUses: [Int]? = nil, usedFirst: Set<Int> = []) -> [any Stmt] {
        let parameters = Set(handler.parameters.flatMap(\.names))
        var bound = parameters
        var objects: Set<String> = []
        func collect(_ statements: [any Stmt]) {
            for statement in statements {
                if let node = statement as? Repeat {
                    bound.insert(node.variable)
                }
                if let node = statement as? Try {
                    bound.formUnion(node.names)
                }
                if let object = (statement as? Expression)?.value as? ScriptObject {
                    bound.insert(object.name)
                    objects.insert(object.name)
                }
                statement.bodies.forEach(collect)
            }
        }
        collect(handler.body)
        // The variables that a word names, under the name that the tool gives them.
        var codes: [String: Code4] = [:]
        var declared: Set<String> = []
        for index in state.function.variables.indices {
            codes[state.variable(index)] = state.variableCode(index)
            if usedFirst.contains(index) {
                declared.insert(state.variable(index))
            }
        }
        /** True for a name that is a local only with a line. */
        func needsLine(_ name: String) -> Bool {
            if let code = codes[name] {
                // In the code that makes a script object, such a variable is a property of the object.
                if state.isInitializer || languageGlobals.contains(code) || parameters.contains(name) || objects.contains(name) {
                    return false
                }
                return !bound.contains(name) || declared.contains(name)
            }
            return !bound.contains(name) && (isTopLevelRun || state.parentScopes.contains { $0.contains(name) })
        }
        var locals = state.localNames.filter(needsLine)
        if let firstUses, let ordered = self.localLine(of: state, firstUses: firstUses, with: locals, needsLine: needsLine, objects: objects) {
            locals = ordered
        }
        // In the run handler of the script, a name of this code is a global by itself, but not yet for a script
        // object defined before the code uses it: the globals of such objects have their line.
        var globals = isTopLevelRun ? state.liftedGlobals : state.globalNames + state.liftedGlobals.filter { !state.globalNames.contains($0) }
        for code in state.wordGlobals {
            let name = Variable.key(for: code)
            globals.append(name)
            codes[name] = code
        }
        func line(_ names: [String], global: Bool) -> [any Stmt] {
            let line = Declaration(names: names, global: global)
            line.codes = codes.filter { names.contains($0.key) }
            return names.isEmpty ? [] : [line]
        }
        return line(locals, global: false) + line(globals, global: true)
    }

    /**
     The variables of a function in the order the compiler gives them
     their places when no `local` line does: the order of their first
     use in the code.

     ```
     set b to a & c              a, c, b      PushVariable a, PushVariable c, Concatenate, PopVariable b
     error a number b            b, a
     repeat with i from a to b   a, b, i
     on error e number n         e, n         at `HandleError`, which names them
     ```
     */
    func firstUses(of function: Function, _ instructions: [Instruction]) -> [Int] {
        var order: [Int] = []
        var seen: Set<Int> = []
        func use(_ index: Int) {
            if seen.insert(index).inserted {
                order.append(index)
            }
        }
        let stored = function.variables.map { $0.variableName?.lowercased() }
        for instruction in instructions {
            switch instruction.opcode {
            case let .pushVariable(index), let .popVariable(index), let .repeatInCollection(index), let .repeatInRange(index):
                use(index)
            case .handleError:
                // The names of the line get their places together: the order among them is not looked at.
                self.errorNames(instruction, of: function).compactMap { stored.firstIndex(of: $0.lowercased()) }.sorted().forEach(use)
            default:
                break
            }
        }
        return order
    }

    /**
     The variables of a function that the code sets or reads before
     the instruction of a `repeat` or of `on error` that names them, or
     with no such instruction at all.
     */
    func usedFirst(of function: Function, _ instructions: [Instruction]) -> Set<Int> {
        var plain: Set<Int> = []
        var seen: Set<Int> = []
        let stored = function.variables.map { $0.variableName?.lowercased() }
        for instruction in instructions {
            switch instruction.opcode {
            case let .pushVariable(index), let .popVariable(index):
                if seen.insert(index).inserted {
                    plain.insert(index)
                }
            case let .repeatInCollection(index), let .repeatInRange(index):
                seen.insert(index)
            case .handleError:
                seen.formUnion(self.errorNames(instruction, of: function).compactMap { stored.firstIndex(of: $0.lowercased()) })
            default:
                break
            }
        }
        return plain
    }

    /**
     The names of the `local` line that gives the variables of a
     handler the places they have in the table of its function, or
     `nil` when the line with the names of `locals` does it already.
     See `declarations`.

     - `locals`: the names that are local only with a line, in the
       order of their first use.
     - `objects`: the names of the script objects that the handler
       defines by a statement. No line can have them.
     */
    func localLine(of state: State, firstUses: [Int], with locals: [String], needsLine: (String) -> Bool, objects: Set<String>) -> [String]? {
        let function = state.function
        let count = function.variables.count
        let first = min(StoredParameters(function).nameCount, count)
        guard first < count, state.variables.count == count else {
            return nil
        }
        let table = Array(first ..< count)
        let uses = firstUses.filter { $0 >= first && $0 < count }
        // The places that a line at the start of the handler gives: its names, then the others at their first use.
        func places(with line: [Int]) -> [Int] {
            line + uses.filter { !line.contains($0) }
        }
        let known = locals.compactMap { name in table.first { state.variables[$0] == name } }
        if known.count == locals.count, places(with: known) == table {
            return nil
        }
        // The last names that need no line: each one is used, after the one before it.
        var rank: [Int: Int] = [:]
        for (position, index) in uses.enumerated() {
            rank[index] = position
        }
        var end = count
        while end > first, let position = rank[end - 1], !needsLine(state.variables[end - 1]) {
            if end < count, let next = rank[end], position > next {
                break
            }
            end -= 1
        }
        let line = Array(first ..< end)
        // A name that the tool made is in no line, and neither is a global of the language (a parameter
        // can have its name: `on f(quote)`), nor the name of a script object.
        func canBeInLine(_ index: Int) -> Bool {
            if let code = state.variableCode(index) {
                return !languageGlobals.contains(code)
            }
            return function.variables[index].bytes != nil
        }
        guard
            !line.isEmpty,
            line.allSatisfy({ canBeInLine($0) && !objects.contains(state.variables[$0]) }),
            places(with: line) == table
        else {
            return nil
        }
        return line.map { state.variables[$0] }
    }

    /**
     Puts the `global` line of the names that a script object defined
     in a handler uses where the source had it.

     A name is the same global wherever its line is, so the code does
     not tell. The class of the functions does. The compiler stores a
     function with the class 17, not 16, when a function inside it uses
     a name of its scope, or of a scope further out: one of its
     variables, or a global whose line is there. For a global:

     ```
     on t()                   17       on t()                    16
         global g                          script s              16, the function that makes `s`
         script s             16               global g
             property c : g                    property c : g
     ```

     The compiler was asked with some twenty small scripts. So the
     line of the names that a function uses is in the farthest of the
     functions around it that have the class 17, one after the other,
     and in the function itself when the one around it has the class
     16. For the function that makes a script object, the line is in
     the object, before its properties.

     A function can have the class 17 for a variable that is used
     inside it, and not for the global. The line is then not moved
     into a function that has a variable of that name: there it would
     make the variable a global. Where the line is printed, the source
     compiles to the same file in both cases.

     - `object`: the script object, with its members.
     - `globals`: the names of the lines of the function that makes it
       and, when that one has the class 17, of the handlers of the
       object.
     - `enclosing`: the state of the code that defines the object.
     */
    func globalLine(of object: ScriptObject, _ globals: [String], in enclosing: State?) {
        guard !globals.isEmpty else {
            return
        }
        var here = globals
        if let enclosing, enclosing.function.holdsGlobalLinesOfInnerFunctions {
            // A name that is a variable of the code around is no global there: its line stays in the object.
            let own = Set(enclosing.variables.map { $0.lowercased() })
            here = globals.filter { own.contains($0.lowercased()) }
            for name in globals where !own.contains(name.lowercased()) && !enclosing.liftedGlobals.contains(name) {
                enclosing.liftedGlobals.append(name)
            }
        }
        guard !here.isEmpty else {
            return
        }
        let lines = Handler(name: "", isRunHandler: true)
        lines.isImplicit = true
        lines.body = [Declaration(names: here, global: true)]
        object.members.insert(.handler(lines), at: 0)
    }

    /**
     Removes the names of the `global` lines of a handler, and returns
     them. A name of `kept` stays in the handler: it is a variable of
     the function around, where the line would make it a global.
     */
    func takeGlobalLines(of handler: Handler, keeping kept: [String]) -> [String] {
        let own = Set(kept.map { $0.lowercased() })
        var taken: [String] = []
        for case let line as Declaration in handler.body where line.global {
            taken += line.names.filter { !own.contains($0.lowercased()) }
            line.names.removeAll { !own.contains($0.lowercased()) }
        }
        handler.body.removeAll { ($0 as? Declaration)?.global == true && ($0 as? Declaration)?.names.isEmpty == true }
        return taken
    }

    /**
     Rebuilds a script object defined inside a handler (`DefineActor`).

     `raw` is the initializer of the object, a function that answers the
     event `ascr` `init`:

     ```
     its variables    the properties of the object, by name or by code
     its code         gives each property its value, and the parent
     its literals     the handlers of the object
     ```

     A problem in one of them is recorded as a diagnostic.

     The initializer is a value of the file like any other, so a
     damaged file can make it hold itself, or hold the same one many
     times at each level:

     ```
     initializer ── literal ──▶ the same initializer
     ```

     One that is being rebuilt already is not entered again, and no
     more than `maximumScriptObjectsInHandlers` are rebuilt for one
     script. The object is then printed empty, with a diagnostic.
     */
    func actor(_ raw: Vector, _ name: String?, _ parentScopes: [NameScope], in enclosing: State? = nil, source: Value = .null) -> ScriptObject {
        // Without a name from the handler, the name of the initializer is used.
        // A script object can have no name at all: `script … end script`.
        guard let initializer = Function(offset: 2, vector: raw) else {
            return ScriptObject(name: name ?? "")
        }
        let object = ScriptObject(name: name ?? initializer.name.identifier(or: ""))
        guard self.actorsBeingRebuilt.insert(ObjectIdentifier(raw)).inserted else {
            self.report(initializer.offset, "a script object is defined inside itself: it is printed empty")
            return object
        }
        defer { self.actorsBeingRebuilt.remove(ObjectIdentifier(raw)) }
        guard
            self.actorBudget > 0,
            self.actorsBeingRebuilt.count <= maximumScriptObjectDepth
        else {
            if !self.reportedActorLimit {
                self.reportedActorLimit = true
                self.report(
                    initializer.offset,
                    "more than \(maximumScriptObjectsInHandlers) script objects are defined in handlers, or more than "
                        + "\(maximumScriptObjectDepth) inside one another: the others are printed empty",
                )
            }
            return object
        }
        self.actorBudget -= 1
        let comments = self.options.comments ? DeclarationComments(source) : DeclarationComments()
        object.comments.opening = comments.opening
        defer {
            object.comments.inside = comments.rest
            self.keep(object.comments, in: initializer.offset)
            object.keepsLayout = self.keepsLayout(object.members)
        }
        var names = initializer.variables.enumerated().map { $0.element.variableIdentifier(or: "var_\($0.offset)") }
        // The literals that the initializer defines as handlers, or `nil` when it could not be read to its end.
        var defined: [Int]?
        // The names of the `global` lines to place: see `globalLine`.
        var globals: [String] = []
        // Where the initializer defines each handler, by its literal: see `MemberCode`.
        var definitions: [Int: Range<Int>] = [:]
        do {
            let handler = try function(initializer, parentScopes, isInitializer: true)
            // The names that the statements were made with: two variables of one name are printed as two (see `distinctNames`).
            names = self.handlerUse[ObjectIdentifier(handler)]?.locals ?? names
            // All of the code of the initializer is the object: see `SourceFormatter.notingInitializer`.
            if let code = handler.code, code.size > 0 {
                object.initializer = MemberCode(offset: code.offset, range: 0 ..< code.size)
            }
            definitions = self.initializerDefinitionCode.removeValue(forKey: ObjectIdentifier(raw)) ?? [:]
            globals = self.addMembers(handler, to: object, of: initializer, names: names)
            // The properties and the script objects of the object take their comments, by their names.
            object.members = object.members.map { member in
                switch member {
                case var .property(property) where property.keyword == nil:
                    self.give(comments.take(SourceTag.property, DeclarationName(word: property.name)), to: &property, in: initializer.offset)
                    return .property(property)
                case let .object(inner):
                    self.give(comments.take(SourceTag.scriptObject, DeclarationName(word: inner.name)), to: inner, in: initializer.offset)
                    return member
                default:
                    return member
                }
            }
            defined = self.initializerDefinitions.removeValue(forKey: ObjectIdentifier(raw))
        } catch {
            self.report(initializer.offset, error.message)
        }
        let scopes = [NameScope(names, codes: zip(names, initializer.variables).map { $1.printedCode(as: $0) })] + parentScopes
        // Every function among the literals, when the initializer could not be read.
        let indexes = defined ?? initializer.literals.indices.filter { index in
            initializer.literals[index].vector.flatMap { Function(offset: index, vector: $0) }.map { $0.name.eventCode != "ascrinit" } ?? false
        }
        var printed: [String: Handler] = [:]
        var seen: Set<Int> = []
        for index in indexes where seen.insert(index).inserted {
            guard
                let procedureRaw = initializer.literal(index)?.vector,
                let procedure = Function(offset: index, vector: procedureRaw)
            else {
                continue
            }
            do {
                let note = self.takeNote(of: procedure, from: comments)
                let handler = try self.function(procedure, scopes)
                self.give(note, to: handler, in: index)
                // The system keeps one handler for a name: the one defined last.
                let key = handler.name.lowercased()
                if let earlier = printed[key] {
                    earlier.body.insert(Comment(text: "replaced when the script object is made: the handler of this name printed after it is defined later"), at: 0)
                    self.report(initializer.offset, "a script object defines the handler \(handler.name.quoted) twice: the system keeps the one defined last")
                }
                printed[key] = handler
                // The instruction of the initializer that defines the handler.
                if let offset = initializer.codeOffset, let range = definitions[index] {
                    handler.definition = MemberCode(offset: offset, range: range)
                }
                // The line of a handler is in the object, or further out, when the function that makes the object says so.
                if initializer.holdsGlobalLinesOfInnerFunctions {
                    globals += self.takeGlobalLines(of: handler, keeping: names).filter { !globals.contains($0) }
                }
                object.members.append(.handler(handler))
                object.members.append(contentsOf: self.takeHandlersDefinedAtRunTime())
            } catch {
                self.report(index, error.message)
            }
        }
        self.globalLine(of: object, globals, in: enclosing)
        return object
    }

    /**
     Reads the statements of the initializer of a script object into
     its properties and its script objects:

     ```
     script inner … end script     a script object defined inside this one
     set parent to x               property parent : x     (see `State.defineProperty`)
     set q to 2                    property q : 2
     set name to "n"               property name : "n"     (the variable is named by a code)
     ```

     `names` holds the names of the variables of the initializer, as
     the statements use them. `handler` is the initializer as
     `function` rebuilt it.

     The compiler writes nothing else in an initializer. A file changed
     by hand can: the system runs the initializer like any function,
     when the script object is defined. Such statements are not
     properties, and the script object has no place for them in its
     source. They are printed in it under a comment, and reported:

     ```
     script helper
         property x : 1

         -- what follows runs when the script object is defined: …
         do shell script "…"
     end script
     ```

     The `local` and `global` lines that `function` made for the
     initializer are printed with such statements. With none of them,
     the lines are nothing to report. A property needs no `local` line
     (`property v : v` takes the `v` of the handler around), so that
     one is left out. A `global` line is kept: without it, the name in
     the value of a property would be a variable of the handler
     around, and the source would compile to other code. Its names are
     returned, and `globalLine` puts the line where the source had it.

     - Returns: the names of the `global` lines that are not printed
       with statements.
     */
    private func addMembers(_ handler: Handler, to object: ScriptObject, of initializer: Function, names: [String]) -> [String] {
        // A property named with a word of the language, like `size`, is a
        // variable whose name is stored as a code.
        var keywords: [String: Keyword] = [:]
        for (name, value) in zip(names, initializer.variables) {
            keywords[name] = value.propertyKeyword
        }
        // What is not the value of a property: see above.
        var others: [any Stmt] = []
        /** The instructions of a statement of the initializer: see `MemberCode`. */
        func code(of statement: any Stmt) -> MemberCode? {
            handler.code.flatMap { code in code.range(of: statement).map { MemberCode(offset: code.offset, range: $0) } }
        }
        /** Adds a property, which a statement of the initializer gives its value. */
        func add(_ property: Property, from statement: any Stmt) {
            var property = property
            property.code = code(of: statement)
            object.members.append(.property(property))
        }
        for statement in handler.body {
            if let nested = (statement as? Expression)?.value as? ScriptObject {
                nested.definition = code(of: statement)
                object.members.append(.object(nested))
                continue
            }
            if statement is Blank {
                continue
            }
            guard let set = statement as? SetStmt else {
                others.append(statement)
                continue
            }
            if let keyword = set.target as? Keyword {
                add(Property(keyword: keyword, value: set.value), from: statement)
                continue
            }
            // A property is a variable of the initializer. Another name is a variable from outside.
            guard
                let variable = set.target as? Variable,
                names.contains(variable.name)
            else {
                others.append(statement)
                continue
            }
            if let keyword = keywords[variable.name] {
                add(Property(keyword: keyword, value: set.value), from: statement)
                continue
            }
            add(Property(name: variable.name, value: set.value), from: statement)
        }
        // The lines `local` and `global` go with statements that run: see above.
        let runs = others.contains { !($0 is Comment) && !($0 is Declaration) }
        var globals: [String] = []
        if !runs {
            let lines = others.compactMap { $0 as? Declaration }.filter(\.global)
            let codes = lines.reduce(into: [String: Code4]()) { $0.merge($1.codes) { first, _ in first } }
            globals = lines.flatMap(\.names).filter { codes[$0] == nil }
            // A word is a global for the values of the properties only under a line of the object
            // itself (see `declarations`): the place of that line is not looked for.
            let words = lines.flatMap(\.names).filter { codes[$0] != nil }
            if !words.isEmpty {
                let line = Declaration(names: words, global: true)
                line.codes = codes
                object.members.insert(.globals(line), at: 0)
            }
            others.removeAll { $0 is Declaration }
        }
        // A comment alone is a mark of the tool: it is kept, and it is nothing to report.
        guard !others.isEmpty else {
            return globals
        }
        let code = Handler(name: "", isRunHandler: true)
        code.isImplicit = true
        // What a pass must not take for known in the initializer, it must not take for known here.
        code.isUnstructured = handler.isUnstructured
        code.body = others
        if runs {
            code.body.insert(Comment(text: definitionCodeMark), at: 0)
            self.report(initializer.offset, "the code that makes the script object \(object.name.quoted) does more than give its properties their values: it is printed in the object, under a comment")
        }
        object.members.append(.handler(code))
        return globals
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
 How many bytes of text the statements of one script print again,
 before a long text that was printed before is replaced by a mark. One
 megabyte of text used by 3,000 statements, 12 KB of code, printed
 2.9 GB.
 */
let maximumRepeatedText = 1 << 26

/**
 How many nodes a part of a statement can print again once the handler
 is too large to print: see `State.emit`.
 */
let maximumRepeatedPart = 64

/** What is printed in place of a large part that was printed before: see `State.emit`. */
let printedAboveMark = "«value printed above»"

/** How many diagnostics one script keeps, and how many with the same message: see `Decompiler.add`. */
let maximumDiagnostics = 10000
let maximumRepeatedDiagnostics = 100
let maximumScriptObjectDepth = 16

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
