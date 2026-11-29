import Bytecode
@testable import ControlFlow
import Extensions
import Testing

// How code whose jumps are not those of a compiler is printed: see `RunPlan`.

private func plan(_ lines: [Line]) throws -> RunPlan {
    let code = assemble(lines).code
    let listed = try decode(2, code, strict: false).instructions
    return runPlan(code, listed: listed, findings: shapeFindings(listed, size: code.count))
}

@Test func `a jump that ends no block is printed as a jump to a label`() throws {
    // 0: a statement (4 bytes)   4: Jump → 11   7: a statement   11: PushUndefined, Return
    let found = try plan(statement + [.to(.jump, "after")] + statement + [.label("after"), .op(.pushUndefined), .op(.return)])
    #expect(found.jumps == [4])
    #expect(found.labels == [11: 1])
    #expect(found.notes.isEmpty && found.hiddenRuns.isEmpty)
    #expect(found.reaches(4) && !found.reaches(7) && !found.reaches(10) && found.reaches(11))
    #expect(found.place(11) == (1, "label 1"))
}

@Test func `a test that leads backward is printed as a jump`() throws {
    let found = try plan([.label("top")] + statement + [.op(.pushTrue), .to(.testIf, "top"), .op(.pushUndefined), .op(.return)])
    #expect(found.jumps == [5])
    #expect(found.labels == [0: 1])
}

@Test func `the labels are numbered in the order of their places`() throws {
    let found = try plan([
        .to(.jump, "b"), .label("a"), .op(.push1), .op(.return), .label("b"), .op(.pushTrue), .to(.testIf, "a"), .op(.push2), .op(.return),
    ])
    #expect(found.jumps == [0, 6])
    #expect(found.labels == [3: 1, 5: 2])
}

@Test func `a jump that no run makes has no label`() throws {
    // The second jump is after a `Return`: no run reaches it.
    let found = try plan([.to(.jump, "a"), .op(.push1), .label("a"), .op(.push2), .op(.return), .to(.jump, "b"), .op(.push1), .label("b"), .op(.push3), .op(.return)])
    #expect(found.jumps == [0, 6])
    #expect(found.labels == [4: 1])
    #expect(found.place(10) == (nil, "0xa"))
}

@Test func `a place outside the code has a text and no label`() throws {
    let found = try plan([.bytes([89, 0x00, 0x40]), .op(.return)])
    #expect(found.jumps == [0] && found.labels.isEmpty)
    #expect(found.place(0x41) == (nil, "0x41, outside the code"))
    #expect(found.place(4) == (nil, "the end of the code"))
    #expect(found.place(-2) == (nil, "-0x2, outside the code"))
    // The jump itself says where it leads: nothing more is said at its place.
    #expect(found.notes.isEmpty)
}

@Test func `the instructions reached inside other ones are in groups, each one with a label`() throws {
    // 0: Jump → 4, inside the instruction at 3 (`PushLiteralExtended`, 3 bytes: 97, 107, 107).
    // From 4 a run reads `Push1`, `Push1`, then goes on at 6: `Add`, `Return`.
    let found = try plan([.to(.jump, "inside"), .bytes([97]), .label("inside"), .bytes([107, 107]), .op(.add), .op(.return)])
    #expect(found.jumps == [0])
    #expect(found.hiddenRuns.map { $0.map(\.offset) } == [[4, 5]])
    #expect(found.hiddenRuns.first.flatMap { found.continuation(of: $0) } == 6)
    // One label where the group starts, and one where it goes on in the code read from the start.
    #expect(found.labels == [4: 1, 6: 2])
    #expect(!found.reaches(3) && found.reaches(4) && found.reaches(6))
}

@Test func `a group that ends with a jump or a return goes on nowhere`() throws {
    // From 4 a run reads `Push1`, then `Return` (15): the bytes 107, 15 inside `PushLiteralExtended`.
    let found = try plan([.to(.jump, "inside"), .bytes([97]), .label("inside"), .bytes([107, 15]), .op(.add), .op(.return)])
    #expect(found.hiddenRuns.map { $0.map(\.mnemonic) } == [["Push1", "Return"]])
    #expect(found.hiddenRuns.first.flatMap { found.continuation(of: $0) } == nil)
    #expect(found.labels == [4: 1])
}

@Test func `the other findings are said at their place`() throws {
    // `Exit` outside a loop: it is printed as `exit repeat`, with what was found.
    let found = try plan([.op(.exit), .op(.pushUndefined), .op(.return)])
    #expect(found.jumps.isEmpty && found.labels.isEmpty)
    #expect(found.notes[0]?.isEmpty == false)
    #expect(found.notes[0]?.contains("Exit runs with no repeat to leave: the system reports an error") == true)
}

@Test func `a plan can be made for any code`() throws {
    var random = SplitMix(seed: 0x2b)
    for _ in 0 ..< 3000 {
        let code = (0 ..< Int(random.next() % 48 + 1)).map { _ in UInt8(truncatingIfNeeded: random.next()) }
        let listed = try decode(2, code, strict: false).instructions
        let found = runPlan(code, listed: listed, findings: shapeFindings(listed, size: code.count))
        // Every label is at a place that a run reaches, and a group of hidden instructions is not empty.
        #expect(found.labels.keys.allSatisfy(found.reaches))
        #expect(found.hiddenRuns.allSatisfy { !$0.isEmpty })
        #expect(Set(found.labels.values).count == found.labels.count)
    }
}
