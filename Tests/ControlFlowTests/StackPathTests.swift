import Bytecode
@testable import ControlFlow
import Extensions
import Testing

// The stack of code whose jumps are not those of a compiler, followed on
// every path a run can take: see `stackPathFindings`.

private func paths(_ lines: [Line]) -> [String] {
    stackPathFindings(assemble(lines).code, command: { $0 == 8 }) { $0 == 9 ? 4 : nil }.map(\.message)
}

/**
 The two checks of the stack must agree on compiled code: what
 `stackFindings` accepts in the order it is read has no finding on its
 paths either.
 */
@Test(arguments: compiled.indices)
func `what the compiler does with the stack has no finding on its paths`(index: Int) {
    let (name, lines) = compiled[index]
    #expect(paths(lines) == [], "\(name)")
}

@Test func `a jump over the instruction that makes a value is found`() {
    // `Push1`, a jump over `Push2`, then `Add`: it has one value to take.
    #expect(paths([.op(.push1), .to(.jump, "add"), .op(.push2), .label("add"), .op(.add), .op(.return)])
        == ["Add takes a value that the code did not put on the stack"])
    // A jump over a whole statement leaves the stack as it was: nothing is found.
    #expect(paths(statement + [.to(.jump, "after")] + statement + [.label("after"), .op(.pushUndefined), .op(.return)]) == [])
}

@Test func `two paths with stacks of different sizes are found`() {
    // The test jumps over `Push1`: `Push2` is reached with one value, and with none.
    let lines: [Line] = [.op(.pushTrue), .to(.testIf, "after"), .op(.push1), .to(.jump, "after"), .op(.push3), .label("after"), .op(.push2), .op(.return)]
    #expect(paths(lines).contains("two paths reach this instruction with 1 value on the stack, and with 0"))
    // A loop that no `repeat` makes, and that puts a value on the stack at each pass.
    #expect(paths([.label("top"), .op(.push1), .op(.pushTrue), .to(.testIf, "top"), .op(.return)])
        == ["two paths reach this instruction with 0 values on the stack, and with 1"])
    // The same loop with the stack as it was at each pass has no finding.
    #expect(paths([.label("top")] + statement + [.op(.pushTrue), .to(.testIf, "top"), .op(.pushUndefined), .op(.return)]) == [])
}

@Test func `a place is what it is on every path`() {
    // A number on one path and a variable on the other one: `MakeList` has no count written in the code.
    let lines: [Line] = [
        .op(.push1), .op(.pushTrue), .to(.testIf, "other"), .op(.push1), .to(.jump, "list"), .label("other"), .op(.pushVariable),
        .label("list"), .op(.makeList), .op(.return),
    ]
    #expect(paths(lines) == ["MakeList takes its count from a value that is not a number written in the code"])
    // A value on one path, and what `PushUndefined` left on the other one: no instruction takes it for a value.
    let mixed: [Line] = [
        .op(.pushTrue), .to(.testIf, "other"), .op(.push1), .to(.jump, "use"), .op(.push3), .label("other"), .op(.pushUndefined),
        .label("use"), .op(.push2), .op(.add), .op(.return),
    ]
    #expect(paths(mixed) == ["Add takes the value that another statement left"])
}

@Test func `the blocks are the frames on the stack`() {
    // A jump into a `tell`, past the instruction that starts it: `EndTell` has no frame under its value.
    // `flowGraph` tells that; here the path stops, and nothing more is said.
    #expect(paths([.to(.jump, "inside"), .op(.pushLiteral), .words(.tell, [0]), .label("inside"), .op(.push1), .op(.endTell), .op(.return)]) == [])
    // A jump out of a `tell`: `Return` leaves nothing of its own, but a statement of the block takes its target.
    #expect(paths([.op(.pushLiteral), .words(.tell, [0]), .to(.jump, "out"), .op(.push1), .op(.endTell), .label("out"), .op(.add), .op(.return)])
        == ["Add takes a value that the code did not put on the stack, under what a block keeps there"])
    // A block that ends with two values above its frame.
    #expect(paths([.to(.jump, "start"), .op(.return), .label("start"), .op(.push2), .op(.beginTimeout), .op(.push1), .op(.push2), .op(.endTimeout), .op(.return)])
        == ["EndTimeout ends a block with 2 values on the stack, where a compiler leaves one"])
    // `Exit` takes the loop away with what is above its frame: the code after the loop has its one value.
    #expect(paths([
        .to(.jump, "start"), .op(.return), .label("start"),
        .to(.linkRepeat, "end"), .op(.pushUndefined), .label("top"), .op(.pop), .op(.push1), .op(.push2), .op(.exit), .to(.jump, "top"),
        .label("end"), .op(.return),
    ]) == [])
}

/** The same rule as in `stackFindings`: see the test of that check. */
@Test func `the word of a command is alone only as a target, on the paths too`() {
    let target: [Line] = [.op(.pushCommand), .op(.specifierProperty)]
    #expect(paths(target + [.op(.copyData), .op(.return)]) == ["MakeObjectAlias takes a value that the code did not put on the stack"])
    #expect(paths([.op(.pushVariable)] + target + [.op(.return)]) == [])
    #expect(paths([.op(.pushVariable), .op(.pushLiteral), .op(.specifierProperty), .op(.copyData), .op(.return)])
        == ["CopyData takes a value that the code did not put on the stack"])
    // A jump into the statement, after the value: the word is alone on one path, and has a container on the other one.
    #expect(paths([.op(.pushVariable), .op(.pushTrue), .to(.testIf, "word"), .op(.pushVariable), .label("word")] + target + [.op(.copyData), .op(.return)])
        == ["two paths reach this instruction with 2 values on the stack, and with 1"])
}

@Test func `a stack without end is followed to a depth`() {
    let lines = [Line](repeating: .op(.push1), count: maximumPathDepth + 10) + [.to(.jump, "end"), .op(.push1), .label("end"), .op(.return)]
    #expect(paths(lines) == ["more than \(maximumPathDepth) values are on the stack on one path: it is not followed further"])
}

@Test func `the stack of any code can be followed on its paths`() {
    var random = SplitMix(seed: 0x9a7)
    for _ in 0 ..< 3000 {
        let code = (0 ..< Int(random.next() % 48 + 1)).map { _ in UInt8(truncatingIfNeeded: random.next()) }
        let found = stackPathFindings(code) { $0 % 3 == 0 ? $0 - 2 : nil }
        #expect(found.count <= maximumFindings + 1)
        #expect(found.allSatisfy { $0.kind == .stack && code.indices.contains($0.offset) })
    }
    // The compiled shapes, with a byte changed.
    for (_, lines) in compiled {
        let code = assemble(lines).code
        for position in code.indices {
            var changed = code
            changed[position] = UInt8(truncatingIfNeeded: random.next())
            _ = stackPathFindings(changed) { $0 == 9 ? 4 : nil }
        }
    }
}
