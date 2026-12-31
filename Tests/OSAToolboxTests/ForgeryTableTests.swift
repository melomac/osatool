import AST
import Decompilation
import FAS
import Foundation
import Model
import OSAToolbox
import Terminology
import Testing
import TestSupport

/**
 A table of forged scripts.

 A fuzzer changes the bytes of a file. Most of its files are refused
 by the parser, and a file with a sound structure and one strange
 value comes by chance. The findings of the fuzzers were often such
 files: a text where a name is expected, a list that holds itself.

 This table makes such files on purpose, and the same ones at each
 run. It takes the graph of values of a compiled script. For each
 place of the graph that stores a value, and for each value of a
 small catalogue, it puts the value in the place and decompiles the
 graph:

 ```
 places      the root, each item of a vector or of a statement,
             the two parts of a pair, the four parts of a binding
 values      nothing, a number, a long text, a long list, a deep list,
             the container of the place, the root of the script
 ```

 The tool can refuse a forged script with an error. It must not
 crash, it must end, and its source must not be too large for a file
 of that size (`largestOutput`).

 The table starts after the parser: no file is written. The fuzzers
 check the parser.

 The scripts are the compiled probes of `Tests/testdata/compiled`,
 which are small and have one construct each. A normal run of the
 tests takes the twelve smallest: about 2,000 cases. The whole table
 has 86 scripts and about 36,000 cases, and it takes about a minute:

 ```
 make forgery                                   # the whole table
 OSATOOL_FORGERY=1 swift test --filter forged   # the same
 ```
 */

/** The values of the catalogue, each with the bytes that it would add to a file. */
private let forgeries: [(name: String, size: Int, make: @Sendable (_ holder: Value, _ root: Value) -> Value)] = [
    ("nothing", 1, { _, _ in .null }),
    ("a number", 5, { _, _ in .integer(7) }),
    ("a long text", 4096, { _, _ in .bytes([UInt8](repeating: 0x6e, count: 4096)) }),
    ("a long list", 12000, { _, _ in list((0 ..< 2000).map { .integer(Int64($0)) }) }),
    ("a deep list", 4800, { _, _ in (0 ..< 300).reduce(Value.integer(1)) { inner, _ in list([inner]) } }),
    ("its container", 4, { holder, _ in holder }),
    ("the root", 4, { _, root in root }),
]

/** A stored list: a vector of class 4 around the items. */
private func list(_ items: [Value]) -> Value {
    let stored = Value.vector(Vector(hasType: true, children: [.null] + items))
    return .vector(Vector(type: 4, hasType: true, children: [.null, .integer(Int64(items.count)), stored]))
}

/**
 The places of a graph that store a value, in the order of a walk from
 the root. Each one has its container, and a way to store another
 value there.
 */
private func places(of document: Document) -> [(holder: Value, put: (Value) -> Void)] {
    var found: [(holder: Value, put: (Value) -> Void)] = [(document.root, { document.root = $0 })]
    var seen = Visited()
    var waiting = [document.root]
    while let value = waiting.popLast() {
        switch value {
        case let .object(inner):
            // A wrapper has no place of its own: the place is the one that holds it.
            waiting.append(inner)
        case let .pair(pair) where seen.enter(pair):
            found.append((value, { pair.head = $0 }))
            found.append((value, { pair.tail = $0 }))
            waiting += [pair.tail, pair.head]
        case let .binding(binding) where seen.enter(binding):
            found.append((value, { binding.key = $0 }))
            found.append((value, { binding.value = $0 }))
            found.append((value, { binding.extra = $0 }))
            found.append((value, { binding.next = $0 }))
            waiting += [binding.next, binding.extra, binding.value, binding.key]
        case let .vector(vector) where seen.enter(vector):
            for index in vector.children.indices {
                found.append((value, { vector.children[index] = $0 }))
            }
            waiting += vector.children.reversed()
        case let .statement(statement) where seen.enter(statement):
            for index in statement.children.indices {
                found.append((value, { statement.children[index] = $0 }))
            }
            waiting += statement.children.reversed()
        default:
            break
        }
    }
    return found
}

/** What one forged script gave. */
private struct Outcome {
    var source = ""
    var diagnostics = 0
    var seconds = 0.0
    /** The tool refused the script with an error. */
    var isRefused = false
}

/**
 Puts the value `forgery` in the place `index` of the graph of
 `bytes`, and decompiles the graph as `decompile` does after the
 parser. Returns `nil` when the graph has no such place.
 */
private func forge(_ bytes: [UInt8], place index: Int, _ forgery: Int, terms: Registry) throws -> Outcome? {
    let document = try FAS.parse(bytes, options: ParseOptions())
    // The graph can have loops, which Swift does not free.
    defer { document.takeApart() }
    let all = places(of: document)
    guard all.indices.contains(index) else {
        return nil
    }
    all[index].put(forgeries[forgery].make(all[index].holder, document.root))
    var outcome = Outcome()
    let clock = ContinuousClock()
    let time = clock.measure {
        do {
            let script = try normalize(document)
            let rebuilt = try Decompilation.run(script, options: RebuildOptions(terms: terms))
            outcome.source = formatPieces(rebuilt.script, terms: terms).text
            outcome.diagnostics = document.diagnostics.count + rebuilt.diagnostics.count
        } catch {
            outcome.isRefused = true
        }
    }
    outcome.seconds = Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18
    return outcome
}

/** The scripts of the table: the compiled probes, or the twelve smallest of them without `OSATOOL_FORGERY`. */
private let tableScripts: [String] = {
    let all = TestData.compiledFixtures.map { "compiled/\($0).scpt" }
    if ProcessInfo.processInfo.environment["OSATOOL_FORGERY"] != nil {
        return all
    }
    let sizes = all.map { ((try? TestData.bytes($0))?.count ?? 0, $0) }
    return sizes.sorted { $0 < $1 }.prefix(12).map(\.1)
}()

/**
 Runs the table for one script. Returns the number of cases, and a
 line for each case that breaks a promise.

 With `OSATOOL_FORGERY_TRACE=1`, each case is printed before it runs:
 the last line names the case of a crash, or of a run that does not
 end. With `OSATOOL_FORGERY_SOURCES=<folder>`, the source of the first
 case of each script that breaks a promise is written to the folder:
 no file holds a forged script, so the source is what there is to
 read.
 */
private func runTable(_ path: String, _ bytes: [UInt8], terms: Registry) throws -> (cases: Int, problems: [String]) {
    let trace = ProcessInfo.processInfo.environment["OSATOOL_FORGERY_TRACE"] != nil
    let folder = ProcessInfo.processInfo.environment["OSATOOL_FORGERY_SOURCES"].map { URL(fileURLWithPath: $0) }
    var cases = 0
    var problems: [String] = []
    var index = 0
    while true {
        var hasPlace = false
        for forgery in forgeries.indices {
            let name = "\(path), place \(index), \(forgeries[forgery].name)"
            if trace {
                FileHandle.standardError.write(Data("forgery: \(name)\n".utf8))
            }
            guard let outcome = try forge(bytes, place: index, forgery, terms: terms) else {
                break
            }
            hasPlace = true
            cases += 1
            let before = problems.count
            let size = outcome.source.utf8.count
            if size > largestOutput(for: bytes.count + forgeries[forgery].size) {
                problems.append("\(name): the source has \(size) bytes")
            }
            if outcome.seconds > 5 {
                problems.append("\(name): \(outcome.seconds) seconds")
            }
            // The tool keeps 10,000 diagnostics, and one line for the others.
            if outcome.diagnostics > 10100 {
                problems.append("\(name): \(outcome.diagnostics) diagnostics")
            }
            if before == 0, !problems.isEmpty, let folder {
                let file = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent + ".applescript"
                try Data("-- \(name)\n\(outcome.source)".utf8).write(to: folder.appendingPathComponent(file))
            }
        }
        if !hasPlace {
            return (cases, problems)
        }
        index += 1
    }
}

@Test(arguments: tableScripts)
func `a forged script is refused or printed, in a short time and a small source`(path: String) throws {
    let bytes = try TestData.bytes(path)
    let terms = try Registry.default()
    // The tool reads a script on a thread with a large stack: so does the table.
    let table = try withLargeStack { try runTable(path, bytes, terms: terms) }
    #expect(table.cases > 0)
    #expect(table.problems.isEmpty, "\(table.problems.count) cases, the first ones: \(table.problems.prefix(5))")
}
