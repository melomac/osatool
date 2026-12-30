import AST
import Decompilation
import Extensions
import FAS
import Foundation
import Model
import Terminology

/**
 A compiled script, with the compiled scripts that it carries as data.

 A script can hold a compiled script as data, and that one can hold
 another one. `decompile` opens a loader by itself, and one more script
 when it is asked: see its rules. This type tells all of them, so that
 a reader can choose any one (`DecompileOptions.carriedPath`):

 ```
 set res to run script «data scpt…»              the input: a loader          path []
   set res to do shell script «data scpt…»       carried[0], which it runs    path [0]
     use framework "Foundation" …                carried[0] of that one       path [0, 0]
 ```

 A script that is stored twice in one script is there once, as in
 `decompile`.
 */
public struct CarriedScript: Sendable, Equatable {
    /** The size of the script, in bytes. */
    public var size: Int
    public var language: ScriptLanguage
    /** The compiled scripts that this one carries as data, in the order of the file. */
    public var carried: [CarriedScript] = []
    /**
     The one of `carried` that `decompile` opens in place of this
     script by itself: this script only runs it (a loader), or it is
     that data alone (`isDataAlone`). `nil` for any other script: one
     that carries no script, or that does more than run one.
     */
    public var opened: Int?
    /** True when this is the data of a script alone, with no code of its own. */
    public var isDataAlone = false
    /**
     True when the script carries scripts that are not in `carried`:
     the scripts that are looked for have limits
     (`maximumCarriedDepth`, `maximumCarriedScripts`).
     */
    public var isCut = false

    public init(size: Int, language: ScriptLanguage = .appleScript) {
        self.size = size
        self.language = language
    }
}

/** How many scripts stored one inside the other are looked for, under the input. */
public let maximumCarriedDepth = 16

/** How many scripts are looked for in all, under the input. A file can be made of thousands of them. */
public let maximumCarriedScripts = 64

/** What is told when `DecompileOptions.carriedPath` is the place of no script. */
let noSuchCarriedScript = "the script does not carry the compiled script that was asked for"

/**
 Finds the compiled scripts that a script carries as data, and the ones
 that these carry.

 Each script is parsed, and a script that carries one is rebuilt, to
 tell if it only runs it: `opened` is what `decompile` does with the
 same options. A script that is carried and cannot be read is in the
 tree, with nothing under it.

 The work is done on another thread with a large stack, and the call
 waits for it: it can be made from any thread.

 - Throws: when the input is not a compiled script.
 */
public func carriedScripts(of input: [UInt8], options: DecompileOptions = DecompileOptions()) throws -> CarriedScript {
    try carriedScripts(of: input, options: options, most: maximumCarriedScripts)
}

/** The same, with another limit than `maximumCarriedScripts`: a test asks for a small one. */
func carriedScripts(of input: [UInt8], options: DecompileOptions = DecompileOptions(), most: Int) throws -> CarriedScript {
    try withLargeStack {
        var left = most
        return try carriedTree(of: input, options: options, depth: 0, left: &left)
    }
}

/**
 - `depth`: how many scripts are around this one.
 - `left`: how many more scripts can be added to the tree.
 */
private func carriedTree(of input: [UInt8], options: DecompileOptions, depth: Int, left: inout Int) throws -> CarriedScript {
    var found = CarriedScript(size: input.count)
    if isJavaScript(input) {
        // A JavaScript script holds a text: it carries no script.
        found.language = .javaScript
        return found
    }
    let document = try FAS.parse(input, options: ParseOptions(strict: false, limits: options.limits.parseLimits))
    // The graph can have loops, which Swift does not free. The scripts that it carries are copies of their bytes.
    defer { document.takeApart() }
    let carried = document.root.carriedScripts
    guard !carried.isEmpty else {
        return found
    }
    if case let .rawData(data) = document.root, data.bytes.compiledScript != nil {
        // The data is the first value that is looked at: its script is the first one.
        found.isDataAlone = true
        found.opened = 0
    } else if let script = try? normalize(document) {
        // What `decompile` does: a script that cannot be rebuilt is no loader.
        let known = try options.terminology?.registry ?? Registry.default()
        let terms = known.naming(document.root.storedApplications) { document.root.storedCodes }
        let rebuilt = try? Decompilation.run(script, options: RebuildOptions(strict: false, terms: terms, comments: options.comments))
        found.opened = rebuilt?.script.loaderPayload.flatMap { carried.firstIndex(of: $0) }
    }
    for payload in carried {
        guard depth < maximumCarriedDepth, left > 0 else {
            found.isCut = true
            break
        }
        left -= 1
        // A script that is carried and is no script to read has nothing under it.
        let inner = try? carriedTree(of: payload, options: options, depth: depth + 1, left: &left)
        found.carried.append(inner ?? CarriedScript(size: payload.count))
    }
    // The script that is opened is one of those that are in the tree.
    if let opened = found.opened, opened >= found.carried.count {
        found.opened = nil
    }
    return found
}
