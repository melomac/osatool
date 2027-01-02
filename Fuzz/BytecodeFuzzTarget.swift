import AST
import Bytecode
import ControlFlow
import Decompilation
import Extensions
import FAS
import Foundation
import Model
import OSAToolbox
import Passes
import Terminology

/**
 The entry point libFuzzer calls for the code of one function.

 The target for scripts (`ScriptsFuzzTarget`) changes the bytes of a whole
 file, and most of what it makes is refused by the reader of the file
 before any code is looked at. This one starts where the code starts:

 ```
 input:   1 byte    how many variables the function has (the low 3 bits)
          the rest  the bytecode of the function
 ```

 The function has sixteen literals of the kinds a compiler writes (see
 `literals`), so that `PushLiteral 0` to `PushLiteral 15` each find
 one: a text, the small numbers that are counts, codes, a handler, the
 function that makes a script object. Four more are large, for code
 that uses a large value in many places.

 On each input:

 1. the code is read, and checked for the shape of compiled code
    (`shapeFindings`);
 2. what a run reaches is followed (`flowGraph`);
 3. with the shape, the value stack is followed (`stackFindings`);
    without it, the plan to print the jumps is made (`runPlan`);
 4. the function is rebuilt as a handler, the `strings` pass is
    applied, and the source is printed.

 A crash, a run that takes too long, or too much memory is a finding,
 as for the other targets. So is a broken promise of the checks, which
 stops the program (`check`):

 - code that has the shape reaches no instruction inside another one,
   and the system runs it with no problem of blocks;
 - code that has the shape, and whose stack has no finding in the order
   it is read, has none either when the stack is followed on its paths
   (`stackPathFindings`);
 - the stack check tells what the stack holds for every instruction;
 - every label of a plan is at a place that a run reaches, and the
   labels are numbered from 1 with no gap;
 - the source is not too large for the code (`largestOutput`).

 With `OSATOOL_FUZZ_VALUES` set, it is also a finding when code that
 passes both checks is read by the tool in another way than the system
 runs it (the diagnostic `… values to read where the system has …`).
 That one is not a promise: it is a way to look for instructions that
 the tool and the checks do not see alike.
 */
@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzBytecodeInput(_ start: UnsafePointer<UInt8>?, _ count: Int) -> CInt {
    guard
        let start = unsafe start,
        count > 1
    else {
        return 0
    }
    let input = unsafe Array(UnsafeBufferPointer(start: start, count: count))
    let variables = (0 ..< Int(input[0] & 7)).map { Value.bytes(Array("v\($0)".utf8)) }
    let code = Array(input.dropFirst())
    // The tool reads a script on a thread with a large stack: so does this.
    try? withLargeStack {
        checkCode(code)
        rebuild(code, variables)
    }
    return 0
}

/** Stops the program when a promise of the checks is broken: libFuzzer keeps the input. */
private func check(_ condition: Bool, _ message: @autoclosure () -> String) {
    if !condition {
        fatalError(message())
    }
}

/** The whole number that a literal of the function is, as `Function.wholeNumber` gives it. */
private func number(_ index: Int) -> Int? {
    if unsafe literals.indices.contains(index), case let .integer(value) = unsafe literals[index] {
        return Int(exactly: value)
    }
    return nil
}

private func checkCode(_ code: [UInt8]) {
    guard let instructions = try? decode(2, code, strict: false).instructions else {
        return
    }
    let shape = shapeFindings(instructions, size: code.count)
    let graph = flowGraph(code, listed: instructions)
    guard !shape.isEmpty else {
        // The order that is read is the order that runs.
        check(graph.hidden.isEmpty, "code with the shape reaches \(graph.hidden.count) instructions inside other ones")
        let problems = graph.problems.filter { $0.kind != .stop }
        check(problems.isEmpty, "code with the shape has a problem: \(problems.first?.message ?? "")")
        let stack = stackFindings(instructions, implicitTell: { $0 == 10 }, number: number)
        check(stack.depths.count == instructions.count, "the stack check tells \(stack.depths.count) depths for \(instructions.count) instructions")
        // The two ways to follow the stack agree on code that the first one accepts.
        if stack.findings.isEmpty {
            let onPaths = stackPathFindings(code, number: number)
            check(onPaths.isEmpty, "no finding in the order of the code, but on its paths: \(onPaths.first?.message ?? "") at \(onPaths.first?.offset ?? 0)")
        }
        return
    }
    let plan = runPlan(code, listed: instructions, findings: shape)
    check(plan.labels.keys.allSatisfy(plan.reaches), "a label is at a place that no run reaches")
    check(plan.labels.values.sorted() == Array(1 ..< plan.labels.count + 1), "the labels are not numbered from 1")
    check(plan.hiddenRuns.allSatisfy { !$0.isEmpty }, "a group of hidden instructions is empty")
    check(plan.jumps.allSatisfy { $0 >= 0 && $0 < code.count }, "a jump of the plan is outside the code")
}

private func rebuild(_ code: [UInt8], _ variables: [Value]) {
    let vector = unsafe functionVector("f", variables: variables, literals: literals, code: code)
    guard let function = Function(offset: 2, vector: vector) else {
        return
    }
    let entry = Entry(offset: 2, name: .bytes(Array("f".utf8)), value: .vector(vector), kind: .function(function))
    let script = CompiledScript(table: ScriptTable(entries: [entry]))
    // Without strict mode a function is always rebuilt: what is wrong with it is reported.
    guard let rebuilt = try? Decompilation.run(script, options: RebuildOptions(terms: terms)) else {
        fatalError("a function was not rebuilt")
    }
    if lookForOtherValues, let found = rebuilt.diagnostics.first(where: { $0.message.contains("values to read where the system has") }) {
        fatalError(found.message)
    }
    var tree = rebuilt.script
    if let pass = try? Passes.named("strings") {
        tree = pass.rewrite(tree).0
    }
    let size = format(tree, terms: terms).utf8.count
    check(size <= largestOutput(for: code.count), "the source has \(size) bytes for code of \(code.count) bytes")
    // In strict mode the first problem is an error, which is fine.
    _ = try? Decompilation.run(script, options: RebuildOptions(strict: true, terms: terms))
}

/** The words of the tool, read once. */
private let terms = try? Registry.default()

private let lookForOtherValues = ProcessInfo.processInfo.environment["OSATOOL_FUZZ_VALUES"] != nil

/** A function as the file stores it: see `Model.Function`. */
private func functionVector(_ name: String, variables: [Value] = [], literals: [Value] = [], code: [UInt8]) -> Vector {
    Vector(type: 16, hasType: true, children: [
        .null, .bytes(Array(name.utf8)), .null, .null, .null,
        .vector(Vector(children: variables)), .vector(Vector(children: literals)), .bytes(code),
    ])
}

/** A code of four or eight characters, as a literal. */
private func constant(_ code: String) -> Value {
    .object(.constant(StoredCode(code.utf8.reduce(0) { $0 << 8 | UInt64($1) }, count: code.utf8.count)))
}

/**
 The literals of the function. The ones a compiler writes most are at
 the first indexes, which one byte reaches (`PushLiteral 0` to `15`).

 ```
 0 – 2    texts                    8 – 9    the codes of `count … each item`
 3 – 7    the numbers 0 to 4       10       current application
 11       a handler                12       the function that makes a script object
 13       a real number            14 – 15  the codes of `name` and of `count`
 ```

 The last four are large, and `PushLiteralExtended` reaches them. A
 file can use one value many times, and the size of the source must
 not grow with the size of the value times the number of its uses: the
 check of the size finds code that makes it grow so.

 ```
 16       a text of 4,096 bytes    17       a list of 2,000 numbers
 18       a handler with a name of 4,096 bytes
 19       a text of 1,024 control characters, which prints as 20 KB
 ```
 */
private nonisolated(unsafe) let literals: [Value] = {
    // `return "a"`, and a script object that has it as a handler: `DefineProcedure 0`, `Return`.
    let handler = functionVector("h", literals: [.bytes(Array("a".utf8))], code: [0xe0, 0x0f, 0x0f])
    let object = functionVector("s", literals: [.vector(handler)], code: [0x4c, 0x00, 0x00, 0x0f])
    return [
        .bytes(Array("ls".utf8)), .bytes(Array("x".utf8)), .bytes(Array("run".utf8)),
        .integer(0), .integer(1), .integer(2), .integer(3), .integer(4),
        constant("kocl"), constant("cobj"), constant("misccura"),
        .vector(handler), .vector(object),
        .real(1.5), constant("pnam"), constant("corecnte"),
        .bytes([UInt8](repeating: 0x61, count: 4096)),
        .vector(Vector(type: 4, hasType: true, children: [.null, .integer(2000), .vector(Vector(hasType: true, children: [.null] + (0 ..< 2000).map { .integer($0) }))])),
        .vector(functionVector(String(repeating: "h", count: 4096), literals: [.bytes(Array("a".utf8))], code: [0xe0, 0x0f, 0x0f])),
        .bytes([UInt8](repeating: 0x11, count: 1024)),
    ]
}()
