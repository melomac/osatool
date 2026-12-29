import Extensions
@testable import FAS
import Testing
import TestSupport

/**
 A script object stores a reference to the script around it, its parent.
 While the file is read, that outer script is not finished yet:

 ```
 script table (being loaded)  ──▶  …  ──▶  script object "main"
        ▲                                         │
        └──────────────── parent ─────────────────┘
 ```

 The parser once registered a block only after its children. It then did
 not know the outer script, reported `RefID mismatch`, and used `nil` for
 the parent. With six script objects it gave up and the file could not be
 read at all.

 Every file in `testdata/backrefs` did that. For each source there is a
 run-only build (`name.scpt`) and a normal one (`name.editable.scpt`).
 */
@Test(arguments: (try? TestData.names(in: "backrefs", suffix: ".scpt")) ?? [])
func `a script object points back to the script around it`(name: String) throws {
    let document = try parse(TestData.bytes("backrefs/\(name).scpt"), options: ParseOptions(strict: true))
    #expect(document.diagnostics.isEmpty)

    // The script table is the last child of the root vector.
    let top = try #require(document.root.vector)
    let table = try #require(top.children.last?.vector)

    // One arrival comes from the root. Every other one is a script object
    // that points back to the table, so the graph has a cycle.
    #expect(arrivals(at: table, from: document.root) >= 2)
}

@Test func `the back reference fixtures are present`() throws {
    let names = try TestData.names(in: "backrefs", suffix: ".scpt")
    let sources = try TestData.names(in: "backrefs", suffix: ".applescript")
    #expect(sources.count == 4)
    for source in sources {
        #expect(names.contains(source), "\(source) has no run-only build")
        #expect(names.contains(source + ".editable"), "\(source) has no editable build")
    }
}

/**
 Counts the references to `target` in the object graph under `root`.
 Each container is entered once, so a cycle does not loop.
 */
private func arrivals(at target: Vector, from root: Value) -> Int {
    var count = 0
    var entered = Visited()
    func visit(_ value: Value) {
        if value.vector === target {
            count += 1
        }
        guard entered.enter(value) else {
            return
        }
        value.children.forEach { visit($0.value) }
    }
    visit(root)
    return count
}

// MARK: Taking the graph apart

/**
 A weak reference to one container of a graph: it tells whether the
 container is freed, and it does not keep it.
 */
private final class WeakContainer {
    weak var container: AnyObject?

    init(_ container: AnyObject) {
        self.container = container
    }
}

/** The containers of the graph under `root`, each one held weakly. */
private func weakContainers(under root: Value) -> [WeakContainer] {
    var found: [WeakContainer] = []
    var entered = Visited()
    var waiting = [root]
    while let value = waiting.popLast() {
        guard entered.enter(value) else {
            continue
        }
        if let node = value.node {
            found.append(WeakContainer(node))
        }
        value.appendChildren(to: &waiting)
    }
    return found
}

/**
 Swift frees an object when nothing holds it any more, and the
 containers of a loop hold each other. A script with a script object
 has such a loop, so its graph stayed in memory until the program
 ended: about 0.5 MB each time `showcase.scpt` was parsed. A fuzzer
 reached its limit of 2 GB after seven hours that way.

 `Document.takeApart` empties the containers, and Swift then frees
 them all.
 */
@Test(arguments: ["showcase"] + ((try? TestData.names(in: "backrefs", suffix: ".scpt")) ?? []).map { "backrefs/\($0)" })
func `the graph of a script with a loop is freed when it is taken apart`(name: String) throws {
    let document = try parse(TestData.bytes("\(name).scpt"), options: ParseOptions())
    let containers = weakContainers(under: document.root)
    #expect(containers.count > 10)
    #expect(containers.count { $0.container == nil } == 0)

    document.takeApart()
    #expect(document.root == .null)
    #expect(containers.count { $0.container != nil } == 0)
}

/**
 The smallest loop: a list of one item, which is the list itself.

 ```
 02 0000 0002    a list cell with the reference 0
 0000            its item: the object with the reference 0
 ffff            its tail: the next object
 02 ffff 0000    the empty list
 ```
 */
private let listInItself: [UInt8] = Array("FasdUAS 1.101.10".utf8) + [2, 0, 0, 0, 2, 0, 0, 0xff, 0xff, 2, 0xff, 0xff, 0, 0]

@Test func `a loop is freed only when the graph is taken apart`() throws {
    var document: Document? = try parse(listInItself, options: ParseOptions())
    weak let cell = document?.root.pair
    #expect(cell != nil)
    #expect(cell?.head.pair === cell)
    document?.takeApart()
    document = nil
    #expect(cell == nil)

    // Without the call, the cell holds itself when the document is gone.
    var other: Document? = try parse(listInItself, options: ParseOptions())
    weak let kept = other?.root.pair
    other = nil
    #expect(kept != nil)
    // The test opens the loop by hand, to leave nothing behind.
    kept?.head = .null
    #expect(kept == nil)
}

/**
 A file can be refused after a loop was read. No document owns what was
 read of such a file, so the parser takes it apart before it reports
 the error. A fuzzer makes thousands of such files each second.
 */
@Test func `the loops of a file that is refused are freed`() {
    // The list above, cut in the middle of its tail.
    var parser: Parser? = Parser(data: Array(listInItself.dropLast(2)), options: ParseOptions(limits: .defaults()))
    #expect(throws: ScriptError.self) { try parser?.parse() }
    // The cell is still in the table of the parser, with no item.
    weak let cell = parser?.refs.first??.pair
    #expect(cell != nil)
    #expect(cell?.head == .null)
    parser = nil
    #expect(cell == nil)
}

/** The search for scripts in other data reads each candidate, and keeps nothing of it. */
@Test func `data is told to be a compiled script or not`() throws {
    #expect(try isCompiledScript(TestData.bytes("showcase.scpt")))
    #expect(isCompiledScript(listInItself))
    #expect(!isCompiledScript(Array(listInItself.dropLast(2))))
    #expect(!isCompiledScript(Array("FasdUAS".utf8)))
}
