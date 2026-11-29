import Bytecode
@testable import ControlFlow
import Extensions
import Testing

@Test func `a jump over a statement leaves it out of the run`() throws {
    let lines: [Line] = statement + [.to(.jump, "over"), .label("skipped")] + statement + [.label("over")] + statement + [.op(.return)]
    let program = assemble(lines)
    let reached = try graph(program.code)
    #expect(reached.reaches(0) && reached.reaches(program["over"]))
    #expect(!reached.reaches(program["skipped"]) && !reached.reaches(program["skipped"] + 3))
    #expect(reached.successors(of: 4) == [program["over"]])
    #expect(reached.hidden.isEmpty && reached.problems.isEmpty)
}

@Test func `a jump into an instruction shows what is hidden there`() throws {
    // 0: Jump → 5.  3: PushLiteralExtended 0x000f.  5 is its last byte: Return.
    let code: [UInt8] = [89, 0, 4, 97, 0, 15, 15]
    let reached = try graph(code)
    #expect(reached.reached.map(\.offset) == [0, 5])
    #expect(reached.hidden.map(\.offset) == [5])
    #expect(reached.hidden.first?.mnemonic == "Return")
    #expect(!reached.reaches(3))
}

@Test func `Exit leads to the end of the repeat that is linked`() throws {
    // The first loop is left with a jump, so its frame stays linked: the
    // Exit that follows, outside of any loop in the code, leads to its end.
    let lines: [Line] = [
        .to(.linkRepeat, "end"), .op(.pushUndefined),
        .to(.jump, "out"),
        .label("end"), .op(.storeResult), .op(.return),
        .label("out"), .op(.exit), .op(.return),
    ]
    let program = assemble(lines)
    let reached = try graph(program.code)
    #expect(reached.successors(of: program["out"]) == [program["end"]])
    #expect(reached.frameDepth(at: program["out"]) == 1)
    #expect(reached.frameDepth(at: program["end"]) == 0)
    #expect(reached.problems.isEmpty)
    // The reading gives it to no loop.
    #expect(try findings(lines).contains { $0.kind == .exit })
}

@Test func `Exit with no repeat linked leads nowhere`() throws {
    let reached = try graph([Line.op(.exit), .op(.return)])
    #expect(reached.problems.map(\.kind) == [.exit])
    #expect(reached.successors(of: 0) == [])
    #expect(!reached.reaches(1))
}

@Test func `the test of a loop leads into the loop and to its end`() throws {
    let program = assemble(repeatWhile)
    let reached = try graph(program.code)
    let test = program["top"] + 1
    #expect(reached.successors(of: test).sorted() == [test + 1, program["end"]])
    #expect(reached.frameDepth(at: test) == 1)
    #expect(reached.frameDepth(at: program["end"]) == 0)
}

@Test func `an error leads to the handler with the try unlinked`() throws {
    let program = assemble(tryBlock)
    let reached = try graph(program.code)
    #expect(reached.successors(of: 0).sorted() == [3, program["handler"]])
    #expect(reached.frameDepth(at: 3) == 1)
    #expect(reached.frameDepth(at: program["handler"]) == 0)
    #expect(reached.frameDepth(at: program["end"]) == 0)
}

@Test func `two paths with different blocks open are a problem`() throws {
    // One side of the if opens a tell, and both go on at the same place.
    let lines: [Line] = [
        .op(.pushTrue), .to(.testIf, "join"),
        .op(.pushTrue), .words(.tell, [0]),
        .label("join"), .op(.storeResult), .op(.return),
    ]
    let program = assemble(lines)
    let problems = try graph(program.code).problems
    #expect(problems.map(\.kind) == [.frames])
    #expect(problems.first?.offset == program["join"])
}

@Test func `an end instruction with another block on top is a problem`() throws {
    let lines: [Line] = [.to(.linkRepeat, "end"), .op(.endTell), .label("end"), .op(.return)]
    #expect(try graph(lines).problems.map(\.kind) == [.block])
    #expect(try graph([Line.op(.pushTrue), .op(.repeatWhile), .op(.return)]).problems.map(\.kind) == [.loop])
}

@Test func `a run that leaves the code is a problem`() throws {
    #expect(try graph(statement).problems.first?.message == "the run goes past the end of the code after StoreResult")
    #expect(try graph([89, 0x10, 0, 15]).problems.first?.message == "the run goes to 0x1001, outside the code after Jump")
    #expect(try graph([101, 29, 0]).problems.first?.message == "the code ends inside TestIf")
    #expect(try graph([UInt8]()).reached.isEmpty)
}

@Test func `bytes without an operation`() throws {
    // 119 stops the run. 72 does nothing.
    let stopped = try graph([Line.op(.none), .op(.return)])
    #expect(stopped.problems.map(\.kind) == [.stop])
    #expect(!stopped.reaches(1))
    let passed = try graph([72, 15])
    #expect(passed.problems.isEmpty && passed.reaches(1))
}

@Test func `a loop that links a block each time ends`() throws {
    // Tell, then back: each turn would link one more frame.
    let lines: [Line] = [.label("top"), .op(.pushTrue), .words(.tell, [0]), .to(.jump, "top")]
    let reached = try graph(lines)
    #expect(reached.reached.count == 3)
    #expect(reached.problems.map(\.kind) == [.frames])
}

@Test func `a megabyte of jumps is followed once`() throws {
    // Three jumps in a circle: each one is read once.
    #expect(try graph([89, 0, 2, 89, 0, 2, 89, 0xff, 0xf9]).reached.count == 3)
    // Each jump leads to the next one, and the last one to a Return.
    var code: [UInt8] = []
    for _ in 0 ..< 300_000 {
        code += [89, 0, 2]
    }
    code.append(15)
    #expect(try graph(code).reached.count == 300_001)
}

/**
 What the two checks say must agree: code with no finding is code whose
 run has no problem and shows nothing hidden. Small programs are made
 from the instructions that change the flow, with short distances, so
 that many of them have a shape and many are near one.
 */
@Test func `code with no finding runs with no problem`() throws {
    var generator = SplitMix(seed: 0x05a7_0015)
    let simple: [UInt8] = [
        Op.pushTrue.rawValue, Op.push1.rawValue, Op.pushUndefined.rawValue, Op.storeResult.rawValue, Op.pop.rawValue,
        Op.return.rawValue, Op.exit.rawValue, Op.repeatWhile.rawValue, Op.repeatNTimes.rawValue,
        Op.endTell.rawValue, Op.endTimeout.rawValue, Op.beginTimeout.rawValue, Op.error.rawValue, Op.popVariable.rawValue,
    ]
    let branches: [UInt8] = [
        Op.testIf.rawValue, Op.jump.rawValue, Op.linkRepeat.rawValue, Op.and.rawValue,
        Op.errorHandler.rawValue, Op.endErrorHandler.rawValue,
    ]
    var shaped = 0
    var branching = 0
    for _ in 0 ..< 400_000 {
        var code: [UInt8] = []
        let count = 2 + Int(generator.next() % 9)
        for _ in 0 ..< count {
            let pick = generator.next() % 100
            if pick < 45 {
                code.append(simple[Int(generator.next() % UInt64(simple.count))])
            } else if pick < 90 {
                let distance = Int(generator.next() % 18) - 5
                code += [branches[Int(generator.next() % UInt64(branches.count))], UInt8(truncatingIfNeeded: distance >> 8), UInt8(truncatingIfNeeded: distance)]
            } else if pick < 95 {
                code += [Op.tell.rawValue, 0, 0]
            } else {
                code += [Op.handleError.rawValue, 0, 0, 0, 1]
            }
        }
        code.append(Op.return.rawValue)
        guard try findings(code).isEmpty else {
            continue
        }
        shaped += 1
        let reached = try graph(code)
        if !reached.flowProblems.isEmpty || !reached.hidden.isEmpty {
            Issue.record("no finding, but \(reached.flowProblems.map(\.message)) in \(code.hex)")
            return
        }
        if reached.reached.contains(where: { reached.successors(of: $0.offset).count > 1 }) {
            branching += 1
        }
    }
    // Enough programs had a shape, and blocks, for the test to mean something.
    #expect(shaped > 1000, "\(shaped) programs with a shape")
    #expect(branching > 100, "\(branching) programs with a shape and a branch")
}

/**
 The same, from the other side. A program made of blocks one inside the
 other, as the compiler writes them, has no finding and no problem. One
 or two of its bytes are then changed: when the check still finds
 nothing, the run must still have no problem.
 */
@Test func `changed bytes are found, or change nothing in the run`() throws {
    var maker = ProgramMaker(generator: SplitMix(seed: 0x0b10c5))
    let bytes: [UInt8] = [
        0, 1, 2, 3, 4, 5, 0xff, 0xfe, 0xfc, 0xf8,
        Op.jump.rawValue, Op.testIf.rawValue, Op.exit.rawValue, Op.return.rawValue, Op.linkRepeat.rawValue, Op.repeatWhile.rawValue,
        Op.endTell.rawValue, Op.tell.rawValue, Op.endErrorHandler.rawValue, Op.errorHandler.rawValue, Op.and.rawValue,
        Op.storeResult.rawValue, Op.pushTrue.rawValue, Op.pop.rawValue,
    ]
    var unchangedRuns = 0
    for _ in 0 ..< 1500 {
        let code = assemble(maker.program()).code
        #expect(try findings(code) == [], "\(code.hex)")
        let whole = try graph(code)
        #expect(whole.problems == [] && whole.hidden.isEmpty, "\(code.hex)")
        for _ in 0 ..< 40 {
            var changed = code
            for _ in 0 ... Int(maker.generator.next() % 2) {
                changed[Int(maker.generator.next() % UInt64(changed.count))] = bytes[Int(maker.generator.next() % UInt64(bytes.count))]
            }
            guard
                changed != code,
                try findings(changed).isEmpty
            else {
                continue
            }
            unchangedRuns += 1
            let reached = try graph(changed)
            if !reached.flowProblems.isEmpty || !reached.hidden.isEmpty {
                Issue.record("no finding, but \(reached.flowProblems.map(\.message)) in \(changed.hex), made from \(code.hex)")
                return
            }
        }
    }
    #expect(unchangedRuns > 5000, "\(unchangedRuns) changed programs with no finding")
}

extension FlowGraph {
    /**
     The problems that are about where the code leads. A byte without
     an operation is not one of them: the shape check leaves it to
     `Decompilation`, which reports it as an unsupported opcode.
     */
    var flowProblems: [Finding] {
        self.problems.filter { $0.kind != .stop }
    }
}

/** Makes programs of blocks one inside the other, in the shapes of `ShapeTests`. */
struct ProgramMaker {
    var generator: SplitMix
    var labels = 0

    mutating func label() -> String {
        self.labels += 1
        return "l\(self.labels)"
    }

    mutating func program() -> [Line] {
        self.block(depth: 0, inLoop: false) + [.op(.return)]
    }

    mutating func block(depth: Int, inLoop: Bool) -> [Line] {
        var lines: [Line] = []
        for _ in 0 ... Int(self.generator.next() % 3) {
            lines += self.oneStatement(depth: depth, inLoop: inLoop)
        }
        return lines
    }

    mutating func condition() -> [Line] {
        if self.generator.next() % 3 > 0 {
            return [.op(.pushTrue)]
        }
        let end = self.label()
        return [.op(.pushTrue), .to(.and, end), .op(.pushTrue), .label(end)]
    }

    mutating func oneStatement(depth: Int, inLoop: Bool) -> [Line] {
        let pick = depth > 3 ? 0 : self.generator.next() % 10
        let (first, second, end) = (self.label(), self.label(), self.label())
        switch pick {
        case 1:
            let elsePart = self.generator.next() % 2 == 0 ? [.op(.pushUndefined)] : self.block(depth: depth + 1, inLoop: inLoop)
            return self.condition() + [.to(.testIf, first)] + self.block(depth: depth + 1, inLoop: inLoop)
                + [.to(.jump, end), .label(first)] + elsePart + [.label(end), .op(.storeResult)]
        case 2:
            return [.to(.linkRepeat, end), .op(.pushUndefined), .label(first)] + self.condition() + [.op(.repeatWhile)]
                + self.block(depth: depth + 1, inLoop: true) + [.to(.jump, first), .label(end), .op(.storeResult)]
        case 3:
            return [.to(.linkRepeat, end), .op(.push2), .op(.push1), .op(.pushUndefined), .label(first), .op(.repeatNTimes)]
                + self.block(depth: depth + 1, inLoop: true) + [.to(.jump, first), .label(end), .op(.storeResult)]
        case 4:
            return [.to(.linkRepeat, end), .op(.pushUndefined), .label(first), .op(.pop)]
                + self.block(depth: depth + 1, inLoop: true) + [.to(.jump, first), .label(end), .op(.storeResult)]
        case 5:
            return [.to(.errorHandler, second)] + self.block(depth: depth + 1, inLoop: inLoop)
                + [.to(.endErrorHandler, end), .label(second), .words(.handleError, [0, 1])]
                + self.block(depth: depth + 1, inLoop: inLoop) + [.label(end), .op(.storeResult)]
        case 6:
            return [.op(.pushTrue), .words(.tell, [0])] + self.block(depth: depth + 1, inLoop: inLoop) + [.op(.endTell), .op(.storeResult)]
        case 7:
            return inLoop ? [.op(.exit)] : statement
        case 8:
            return [.op(.pushTrue), .op(.return)]
        default:
            return statement
        }
    }
}

/** A small generator of numbers that gives the same ones each time. */
struct SplitMix {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        self.state &+= 0x9e37_79b9_7f4a_7c15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

/**
 `shapeFindings` accepts blocks one inside the other down to a depth,
 and a path links as many frames: code that has the shape of compiled
 code has no problem of blocks, however deep its blocks are.
 */
@Test func `blocks as deep as the shape accepts are followed`() throws {
    let depth = 2000
    var lines: [Line] = []
    for _ in 0 ..< depth {
        lines += [.op(.pushMe), .words(.tell, [0])]
    }
    lines.append(.op(.pushMe))
    lines += [Line](repeating: .op(.endTell), count: depth)
    lines.append(.op(.return))
    let code = assemble(lines).code
    #expect(try findings(code).isEmpty)
    #expect(try graph(code).problems.isEmpty)
}
