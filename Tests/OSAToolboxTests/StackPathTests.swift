import Bytecode
import ControlFlow
import FAS
import Foundation
import Model
import Testing
import TestSupport

/** Every function of a script: those of its tables, and those that other functions hold as literals. */
private func functions(of input: [UInt8]) throws -> [Function] {
    let script = try normalize(FAS.parse(input, options: ParseOptions()))
    var found: [Function] = []
    var seen: Set<ObjectIdentifier> = []
    func add(_ function: Function) {
        guard seen.insert(ObjectIdentifier(function.raw)).inserted else {
            return
        }
        found.append(function)
        for (index, literal) in function.literals.enumerated() {
            if let vector = literal.vector, let inner = Function(offset: index, vector: vector) {
                add(inner)
            }
        }
    }
    func add(_ table: ScriptTable) {
        table.functions.forEach(add)
        table.scriptObjects.forEach(add)
    }
    add(script.table)
    return found
}

/**
 The stack of a function is followed in two ways: in the order the code
 is read, for code with the shape of compiled code (`stackFindings`),
 and on every path a run can take, for the other code
 (`stackPathFindings`). Compiled code must have no finding in either:
 what the second one says of a file changed by hand is worth
 something only then.
 */
private func checkBothWays(_ input: [UInt8], _ name: String) throws {
    for function in try functions(of: input) {
        let instructions = try decode(function.offset, function.code, strict: false).instructions
        guard shapeFindings(instructions, size: function.code.count).isEmpty else {
            continue
        }
        let onPaths = stackPathFindings(
            function.code, command: function.isCommand(literal:), word: function.isCode(literal:), number: function.wholeNumber(ofLiteral:),
        )
        #expect(onPaths.map(\.message) == [], "\(name), function \(function.offset)")
    }
}

@Test(arguments: snapshotInputs)
func `the stack of compiled code has no finding on its paths`(input: String) throws {
    try checkBothWays(TestData.bytes("\(input).scpt"), input)
}

@Test func `the stack of the compiled probes has no finding on its paths`() throws {
    try #require(!compiledProbes.isEmpty)
    for probe in compiledProbes {
        let data = try #require(Data(base64Encoded: probe.source, options: .ignoreUnknownCharacters), "\(probe.name)")
        // A JXA probe has no bytecode.
        guard let found = try? functions(of: [UInt8](data)), !found.isEmpty else {
            continue
        }
        try checkBothWays([UInt8](data), probe.name)
    }
}
