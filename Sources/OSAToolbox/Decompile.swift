import AST
import Decompilation
import Extensions
import FAS
import Foundation
import Model
import Passes
import Terminology

/**
 How `decompile` works.

 ```swift
 var options = DecompileOptions()
 options.passes = [.strings]
 options.limits.maxInputBytes = 1 << 20
 ```
 */
public struct DecompileOptions: Sendable {
    /** When true, any diagnostic makes the call fail. */
    public var strict: Bool
    /** When true, a compiled script stored inside the script is not opened. */
    public var disableEmbeddedUnwrap: Bool
    /**
     When true, a compiled script stored inside the script is opened
     also when the script does more than run it. The code of the script
     around it is then not in the result: see `omitsOuterCode`. It does
     nothing when `disableEmbeddedUnwrap` is set.
     */
    public var forceEmbeddedUnwrap: Bool
    /** Upper bounds for what the file can ask for. */
    public var limits: Limits
    /** The dictionaries used to name codes. `nil` means `ScriptingTerminology.builtIn()`. */
    public var terminology: ScriptingTerminology?
    /** Passes applied to the syntax tree, in order, before printing. */
    public var passes: [DecompilePass]
    /**
     When true, the comments that the file keeps are printed, and its
     empty lines. An editable script keeps all of them, and a run-only
     script those of a script object defined in a handler.

     A comment is text of the file, not code that the tool read: it
     says what its author wanted to say. It is printed so that it stays
     a comment, and `commentCount` tells how many there are.

     The file also keeps where a `using terms from` block ends in a
     handler, which the code does not say: the block ends there. And it
     keeps the form of a statement, where two forms are the same code:
     `if x then y` on one line, `tell x to y`, `get x`, `to` in place of
     `on`, a run handler with or without its `on run` line. It keeps the
     words of an expression in the same way: `first item of x`,
     `items of x`, `x's name`, `a is not b`, `the x`. They are printed
     only where they are the same code as the words of the code alone.

     Without all this, the source is made from the code alone, as the
     one of a run-only script is.
     */
    public var comments: Bool
    /**
     The script to read, of scripts that are stored one inside the
     other: the place of each one among those that the script around
     it carries, from the input (`CarriedScript.carried`).

     ```
     nil       the input, by the rules of `decompile`
     []        the input itself: what it carries is not opened
     [0]       the first script that the input carries
     [0, 1]    the second script that this one carries
     ```

     The script is read itself, and what it carries is not opened. The
     code of the scripts around it is not in the result
     (`omitsOuterCode`), loaders or not. The other two options about
     stored scripts do nothing then.
     */
    public var carriedPath: [Int]?
    /**
     For the tests: forms that every expression of the code gets, as a
     stored source made by hand could give them. See
     `RebuildOptions.forcedForms`.
     */
    package var forcedForms: [ExpressionForm]?

    public init(
        strict: Bool = false, disableEmbeddedUnwrap: Bool = false, forceEmbeddedUnwrap: Bool = false,
        limits: Limits = Limits(), terminology: ScriptingTerminology? = nil, passes: [DecompilePass] = [],
        comments: Bool = true, carriedPath: [Int]? = nil,
    ) {
        self.strict = strict
        self.disableEmbeddedUnwrap = disableEmbeddedUnwrap
        self.forceEmbeddedUnwrap = forceEmbeddedUnwrap
        self.carriedPath = carriedPath
        self.limits = limits
        self.terminology = terminology
        self.passes = passes
        self.comments = comments
    }
}

/** A change made to the syntax tree after decompilation and before printing. */
public enum DecompilePass: String, CaseIterable, Sendable {
    /**
     Puts back together text that a script cut into pieces to hide it:
     `"cu" & "rl"` becomes `"curl"`, and `ASCII character 45` becomes `"-"`.
     */
    case strings

    /** The pass of this name. */
    package func pass() throws -> any Pass {
        try Passes.named(self.rawValue)
    }
}

/** The language a script is written in. The raw value is the name `osacompile -l` takes. */
public enum ScriptLanguage: String, Sendable {
    case appleScript = "AppleScript"
    /** JavaScript for Automation (JXA). */
    case javaScript = "JavaScript"
}

/**
 What `decompile` gives back. The syntax tree is not part of it: the
 tree can be very deep, and it is made and freed on the thread that
 does the work (see `withLargeStack`).
 */
public struct DecompileResult: Sendable {
    /** The source text. */
    public var source: String {
        didSet {
            // The kinds and the places are those of the text that the printer wrote.
            self.pieces = []
            self.places = []
        }
    }

    /**
     The kind and the size of each piece of an AppleScript source, as
     the printer wrote it: see `tokens`. Empty for a text that the
     printer did not write.
     */
    var pieces: [SourceText.Piece] = []
    /** The parts of an AppleScript source that were made from code, as the printer noted them: see `codePlaces`. */
    var places: [SourcePlace] = []
    /**
     Where the script that the source text is of is in the input, as a
     range of its bytes: all of the input, or a script that is stored
     inside it (`embedded`). The offsets of `codePlaces` are counted
     from the start of that script. `nil` when the place of a stored
     script is not known.
     */
    public var scriptRange: Range<Int>?
    /** The problems the tool recovered from. */
    public var diagnostics: [Diagnostic]
    /** True when the result comes from a script stored inside the input. */
    public var embedded: Bool
    /**
     True when the script holds another compiled script as data and
     that one was not opened, because the script does more than run
     it. The data is in the source text, as `«data scpt…»`.

     With `forceEmbeddedUnwrap`, it is also true when the script around
     the one that was opened holds more than that one: the other ones
     are not in the source text at all.
     */
    public var holdsUnopenedScript: Bool
    /**
     True when the script that was opened was stored in a script that
     does more than run it (`forceEmbeddedUnwrap`). The code of that
     outer script is not in the source text.
     */
    public var omitsOuterCode: Bool
    /**
     True when the script that was opened was all of the input: a file
     that is the data of a compiled script alone, with no script
     around it. No loader was left out, and with
     `disableEmbeddedUnwrap` there is nothing to print.
     */
    public var inputIsDataAlone: Bool
    /** The language of the source text. */
    public var language: ScriptLanguage
    /**
     How many comments of the file are in the source text (see
     `DecompileOptions.comments`). Every other line that starts with
     `--` is one that the tool wrote.
     */
    public var commentCount: Int
    /**
     True for a compiled AppleScript that was saved as run-only: it
     does not keep the source text that an editor shows, so its
     wrapper has nothing in the slot of that text. False for a script
     whose wrapper has no such slot, and for a JavaScript for
     Automation script, which is its source text. It is public for
     Script Decompiler app.
     */
    public var isRunOnly = false

    public init(
        source: String = "", diagnostics: [Diagnostic] = [], embedded: Bool = false, holdsUnopenedScript: Bool = false,
        omitsOuterCode: Bool = false, inputIsDataAlone: Bool = false, language: ScriptLanguage = .appleScript,
        commentCount: Int = 0,
    ) {
        self.source = source
        self.diagnostics = diagnostics
        self.embedded = embedded
        self.holdsUnopenedScript = holdsUnopenedScript
        self.omitsOuterCode = omitsOuterCode
        self.inputIsDataAlone = inputIsDataAlone
        self.language = language
        self.commentCount = commentCount
    }

    /**
     The AppleScript source text as data, in UTF-8: the form to write to
     a file or to a pipe, or to hash. `source` is the same text as a
     `String`, the form to show or to search.
     */
    public var sourceData: Data {
        Data(self.source.utf8)
    }
}

/**
 Thrown in strict mode when decompilation finished but reported
 diagnostics. It carries the source text that was produced and those
 diagnostics.
 */
public struct StrictDecompilationError: LocalizedError, CustomStringConvertible, Sendable {
    /** The source text that was produced. */
    public var source: String
    public var diagnostics: [Diagnostic]

    public init(source: String, diagnostics: [Diagnostic]) {
        self.source = source
        self.diagnostics = diagnostics
    }

    /** The source text that was produced, as data in UTF-8: see `DecompileResult.sourceData`. */
    public var sourceData: Data {
        Data(self.source.utf8)
    }

    public var description: String {
        "strict decompilation produced \(self.diagnostics.count) diagnostics"
    }

    public var errorDescription: String? {
        self.description
    }
}

/**
 Decompiles a compiled script (`.scpt`) to AppleScript source. The
 script is only read: nothing in it is run.

 ```
 bytes ─ FAS.parse ─▶ object graph ─ Model.normalize ─▶ function tables
       ─ Decompilation.run ─▶ syntax tree ─ passes ─▶ syntax tree
       ─ AST.format ─▶ source text
 ```

 Some scripts only carry another compiled script as data (a loader).
 Unless `disableEmbeddedUnwrap` is set, that inner script is decompiled
 instead, and `embedded` is true in the result. Up to eight scripts
 stored one inside the other are opened that way.

 A loader is a script that does nothing but run the script it carries
 (see `Script.loaderPayload`), or a file that is that data alone. A
 script with any other code is printed itself, and
 `holdsUnopenedScript` is true: opening the inner script in its place
 would hide that code.

 `forceEmbeddedUnwrap` opens the inner script of such a script all the
 same, for a caller that has read the outer one and wants the other.
 `omitsOuterCode` is then true in the result. It is done once: the
 script that is opened is printed by the rule above, also when it holds
 a script too. Of several scripts held by one script, the first one in
 the file is opened.

 `carriedScripts(of:options:)` tells all the scripts that are stored
 one inside the other, and `carriedPath` reads any one of them.

 A compiled JavaScript for Automation (JXA) script has no bytecode: it
 holds its source text, also when it is run-only. The result is that
 text as it is stored, and its `language` is `.javaScript`. The options
 other than `strict` and `limits.maxInputBytes` have no use for such a
 script. The trailer of a file says which language the system reads: a
 file that starts as a compiled AppleScript, with a trailer for
 JavaScript, is read as JavaScript text, and the result has a
 diagnostic.

 A file that starts as a compiled AppleScript and does not end with the
 trailer of one is source text for the system. The compiled script that
 it holds is still printed, and the first diagnostic of the result says
 what is wrong with the end of the file.

 The work is done on another thread with a large stack, and the call
 waits for it: it can be made from any thread.

 - Throws: when the data is not a compiled script; in strict mode, on any
   problem (`StrictDecompilationError` when source text exists).
 */
public func decompile(_ input: [UInt8], options: DecompileOptions = DecompileOptions()) throws -> DecompileResult {
    try withLargeStack { try decompileOnThisThread(input, options: options) }
}

/** Decompiles a compiled script held as `Data`: see `decompile(_:options:)` for bytes. */
public func decompile(_ input: Data, options: DecompileOptions = DecompileOptions()) throws -> DecompileResult {
    try decompile([UInt8](input), options: options)
}

/**
 How many scripts stored one inside the other are opened. A loader
 around a loader is rare; a file made of thousands of them, each around
 the next, would be read thousands of times.
 */
let maximumEmbeddedScripts = 8

/**
 Does the work of `decompile`, on the stack of the calling thread.

 - `opened`: how many scripts around this one were opened to reach it.
 */
func decompileOnThisThread(_ input: [UInt8], options asked: DecompileOptions, opened: Int = 0) throws -> DecompileResult {
    var options = asked
    if options.carriedPath?.isEmpty == true {
        // The script that was asked for is this one: it is read itself.
        options.carriedPath = nil
        options.disableEmbeddedUnwrap = true
    }
    if isJavaScript(input) {
        // A JavaScript script holds a text: it carries no script.
        if options.carriedPath != nil {
            throw ScriptError(noSuchCarriedScript)
        }
        var result = try DecompileResult(source: javaScriptSource(input, limits: options.limits.parseLimits), language: .javaScript)
        result.scriptRange = 0 ..< input.count
        // The trailer decides which language the system reads. A file that starts as a compiled
        // AppleScript was made to show one script to a reader of its first bytes, and to run another.
        if javaScriptStartsAsAppleScript(input) {
            let message = "the file starts as a compiled AppleScript, but its trailer names the JavaScript component: the system reads the file as JavaScript source text"
            result.diagnostics.append(Diagnostic(stage: .parse, message: message))
        }
        if options.strict, !result.diagnostics.isEmpty {
            throw StrictDecompilationError(source: result.source, diagnostics: result.diagnostics)
        }
        return result
    }
    let known = try options.terminology?.registry ?? Registry.default()
    let passes = try options.passes.map { try $0.pass() }
    let document = try FAS.parse(input, options: ParseOptions(strict: options.strict, limits: options.limits.parseLimits))
    // The graph can have loops, which Swift does not free. The result holds no value of the graph.
    defer { document.takeApart() }
    // The end of a file says what the file is for the system. It is checked for the file itself,
    // not for a script that the file carries, and it is told first.
    let trailerProblems = opened > 0 ? [] : [appleScriptTrailerProblem(input)].compactMap(\.self).map {
        Diagnostic(stage: .parse, message: $0)
    }
    // `isAlone`: the data is all of the input, not what a script carries.
    // `isAsked`: the reader asked for this script. The number of scripts that are opened without that has a limit.
    func open(_ payload: [UInt8], _ options: DecompileOptions, isAlone: Bool = false, isAsked: Bool = false) throws -> DecompileResult {
        if opened >= maximumEmbeddedScripts, !isAsked {
            throw ScriptError("more than \(maximumEmbeddedScripts) scripts are stored one inside the other")
        }
        var nested = try decompileOnThisThread(payload, options: options, opened: opened + 1)
        // The script is in the data of this one, and the script that is printed is in it, or is all of it.
        let place = document.place(ofScript: payload, in: input)
        nested.scriptRange = nested.scriptRange.flatMap { inner in
            place.map { $0.lowerBound + inner.lowerBound ..< $0.lowerBound + inner.upperBound }
        }
        nested.embedded = true
        nested.inputIsDataAlone = isAlone
        nested.diagnostics.insert(contentsOf: trailerProblems, at: 0)
        if options.strict, !nested.diagnostics.isEmpty {
            throw StrictDecompilationError(source: nested.source, diagnostics: nested.diagnostics)
        }
        return nested
    }
    // The reader asked for one script of those that this one carries, or for one inside it.
    if let path = options.carriedPath, let index = path.first {
        let carried = document.root.carriedScripts
        guard path.count <= maximumCarriedDepth, carried.indices.contains(index) else {
            throw ScriptError(noSuchCarriedScript)
        }
        var inner = options
        inner.carriedPath = Array(path.dropFirst())
        var nested = try open(carried[index], inner, isAsked: true)
        nested.omitsOuterCode = true
        return nested
    }
    // A file that is the data alone has no code of its own.
    if !options.disableEmbeddedUnwrap, case let .rawData(data) = document.root, let payload = data.bytes.compiledScript {
        return try open(payload, options, isAlone: true)
    }
    let script = try normalize(document)
    // The name of an application in a script can be the one of another version: its creator code finds the dictionary.
    let terms = known.naming(document.root.storedApplications) { document.root.storedCodes }
    var rebuildOptions = RebuildOptions(strict: options.strict, terms: terms, comments: options.comments)
    rebuildOptions.forcedForms = options.forcedForms
    let rebuilt = try Decompilation.run(script, options: rebuildOptions)
    var tree = rebuilt.script
    if !options.disableEmbeddedUnwrap, let payload = tree.loaderPayload {
        return try open(payload, options)
    }
    let carried = options.disableEmbeddedUnwrap ? [] : document.root.carriedScripts
    if options.forceEmbeddedUnwrap, let payload = carried.first {
        // Only this script is opened that way, not the ones inside it.
        var inner = options
        inner.forceEmbeddedUnwrap = false
        var nested = try open(payload, inner)
        nested.omitsOuterCode = true
        nested.holdsUnopenedScript = nested.holdsUnopenedScript || carried.count > 1
        return nested
    }
    var result = DecompileResult(diagnostics: trailerProblems + (document.diagnostics + rebuilt.diagnostics).map(Diagnostic.init))
    result.scriptRange = 0 ..< input.count
    result.holdsUnopenedScript = !carried.isEmpty
    result.commentCount = rebuilt.commentCount
    result.isRunOnly = script.table.hasSourceSlot && script.table.source.isNull
    for pass in passes {
        let (rewritten, diagnostics) = pass.rewrite(tree)
        tree = rewritten
        // The note of a pass starts with the name of the pass.
        for var item in diagnostics {
            item.message = "\(pass.name): \(item.message)"
            result.diagnostics.append(Diagnostic(item))
        }
    }
    let text = formatPieces(tree, terms: terms)
    result.source = text.text
    result.pieces = text.pieces
    result.places = text.places
    if options.strict, !result.diagnostics.isEmpty {
        throw StrictDecompilationError(source: result.source, diagnostics: result.diagnostics)
    }
    return result
}

extension Value {
    /**
     The compiled scripts stored as raw data somewhere in the object
     graph, in the order of the file. A script that is stored twice is
     there once.
     */
    var carriedScripts: [[UInt8]] {
        // The values still to visit wait in a list: a long list does not use the stack.
        var seen = Visited()
        var waiting = [self]
        var scripts: [[UInt8]] = []
        while let value = waiting.popLast() {
            if case let .rawData(data) = value, let script = data.bytes.compiledScript, !scripts.contains(script) {
                scripts.append(script)
            }
            if seen.enter(value) {
                value.appendChildren(to: &waiting, alsoData: true)
            }
        }
        return scripts
    }
}

extension Script {
    /**
     The compiled script that this script runs, when it does nothing
     else: it is a loader.

     ```
     run script «data scpt…»          set res to run script «data scpt…»
                                      return res
     return run script «data scpt…»
     ```

     Nothing else is a loader: not a script with a property, a handler
     or one more statement, and not `run script` with parameters. The
     inner script is printed in place of a loader, so anything else in
     it would not be printed at all, and a file could keep its real
     code there, beside a harmless script that it never runs.

     The data is taken from the statement, not looked for in the file:
     it is the script that runs.
     */
    var loaderPayload: [UInt8]? {
        guard
            self.members.count == 1,
            let handler = self.members[0].handler,
            handler.isRunHandler,
            handler.parameters.isEmpty,
            !handler.isUnstructured
        else {
            return nil
        }
        // A comment of the source is no code: a loader with comments is a loader.
        var statements = handler.body.filter { !($0 is Blank || $0 is SourceComment) }
        guard let first = statements.first else {
            return nil
        }
        statements.removeFirst()
        var call: any Expr?
        switch first {
        case let node as AST.Expression:
            call = node.value
        case let node as Return:
            call = node.value
        case let node as SetStmt:
            // `set res to run script …` can be followed by `return res`.
            guard let target = node.target as? Variable else {
                return nil
            }
            call = node.value
            if let last = statements.first as? Return, (last.value as? Variable)?.name == target.name {
                statements.removeFirst()
            }
        default:
            return nil
        }
        guard
            statements.isEmpty,
            let command = call as? CommandCall,
            command.code == "sysodsct",
            command.target == nil,
            command.arguments.count == 1,
            let data = (command.arguments[0] as? DirectArgument)?.value as? RawDataLiteral,
            data.type == "scpt",
            data.data.starts(with: "Fasd".utf8)
        else {
            return nil
        }
        return data.data
    }
}
