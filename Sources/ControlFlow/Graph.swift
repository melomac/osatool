import Bytecode
import Extensions

/**
 What a run of the code of one function can reach.

 `decode` reads the code from its start to its end. This follows it as
 the system runs it (`UASExecute1`): from the first byte, to each place
 an instruction can lead. The two agree for code a compiler wrote. For
 code changed by hand, this is the one that tells what runs:

 ```
 00000  590004    Jump → 0x5             reached
 00003  61000f    PushLiteralExtended    never reached
 00005      0f    Return                 reached: it is inside the instruction above
 ```

 - `hidden`: the reached instructions that the reading from the start
   does not show, because they start inside one of its instructions.
 - `problems`: what the system itself would not run well: frames that
   differ at one place, a run that leaves the code, a byte that stops it.

 What is kept for each byte of the code is small (nine bytes), so that
 a large function made to be slow to read costs little here.
 */
package struct FlowGraph {
    let code: [UInt8]
    /** True at each address where a reached instruction starts. */
    var seen: [Bool]
    /** The frames linked when the instruction at each address runs. */
    var frames: [Frame?]
    package var hidden: [Instruction] = []
    package var problems: [Finding] = []

    init(code: [UInt8]) {
        self.code = code
        self.seen = [Bool](repeating: false, count: code.count)
        self.frames = [Frame?](repeating: nil, count: code.count)
    }

    /** True when a run can reach the instruction that starts at `offset`. */
    package func reaches(_ offset: Int) -> Bool {
        self.seen.indices.contains(offset) && self.seen[offset]
    }

    /** The instructions a run can reach, in the order of their addresses. One can start inside another one. */
    package var reached: [Instruction] {
        self.seen.indices.filter { self.seen[$0] }.map { decodeInstruction(self.code, at: $0) }
    }

    /** How many frames are linked when the instruction at `offset` runs, or `nil` when it is not reached. */
    package func frameDepth(at offset: Int) -> Int? {
        self.reaches(offset) ? self.frames[offset]?.depth ?? 0 : nil
    }

    /** Where the reached instruction at `offset` can lead: the addresses inside the code. */
    package func successors(of offset: Int) -> [Int] {
        guard self.reaches(offset) else {
            return []
        }
        let instruction = decodeInstruction(self.code, at: offset)
        if instruction.missingOperands > 0 {
            return []
        }
        return leads(instruction, self.frames[offset]).places.map(\.offset).filter(self.code.indices.contains)
    }
}

/**
 Follows the code of a function from its first byte.

 Each instruction is read once, with the frames of the first path that
 reaches it. Another path that reaches it with other frames is a
 problem, and is not followed again: so the work is in proportion to
 the size of the code.

 - `code`: the bytecode of the function.
 - `listed`: the instructions read from the start (`decode`), to tell
   which reached instructions are hidden.
 */
package func flowGraph(_ code: [UInt8], listed: [Instruction]) -> FlowGraph {
    var graph = FlowGraph(code: code)
    var problems = FindingList()
    // The addresses where two paths came with different frames: told once each.
    var mixed: Set<Int> = []
    // The places still to read, each with the frames linked on the way to it.
    var waiting: [(offset: Int, frames: Frame?)] = code.isEmpty ? [] : [(0, nil)]
    while let (offset, frames) = waiting.popLast() {
        if graph.seen[offset] {
            if !sameFrames(graph.frames[offset], frames), mixed.insert(offset).inserted {
                problems.add(Finding(.frames, at: offset, "two paths reach this instruction with different blocks open"))
            }
            continue
        }
        graph.seen[offset] = true
        graph.frames[offset] = frames
        let instruction = decodeInstruction(code, at: offset)
        if instruction.missingOperands > 0 {
            problems.add(Finding(.target, at: offset, "the code ends inside \(instruction.mnemonic)"))
            continue
        }
        let (places, problem) = leads(instruction, frames)
        if let problem {
            problems.add(problem)
        }
        for (target, linked) in places {
            if code.indices.contains(target) {
                waiting.append((target, linked))
            } else {
                let place = target == code.count ? "past the end of the code" : "to \(target.address), outside the code"
                problems.add(Finding(.target, at: offset, "the run goes \(place) after \(instruction.mnemonic)"))
            }
        }
    }
    graph.problems = problems.listed
    var starts = [Bool](repeating: false, count: code.count)
    for instruction in listed where code.indices.contains(instruction.offset) {
        starts[instruction.offset] = true
    }
    graph.hidden = code.indices.filter { graph.seen[$0] && !starts[$0] }.map { decodeInstruction(code, at: $0) }
    return graph
}

/**
 Where an instruction can lead, each place with the frames linked on
 arrival, and what the system would not run well there
 (`BC…` in AppleScript.framework):

 ```
 Jump                  its target
 TestIf, And, Or       the next instruction, or its target
 LinkRepeat            the next one, with a repeat frame linked
 RepeatWhile, …        the next one, or the end the repeat frame holds
 Exit                  the end the nearest repeat frame holds
 ErrorHandler          the next one, with a try frame linked;
                       an error in the block leads to its target
 EndErrorHandler       its target, with the try frame unlinked
 Return, Error         nowhere in this code
 a byte 119 to 127     nowhere: the system has no operation for it
 ```

 - `frames`: the frames linked when the instruction runs.
 */
func leads(_ instruction: Instruction, _ frames: Frame?) -> (places: [(offset: Int, frames: Frame?)], problem: Finding?) {
    let next = instruction.end
    var problem: Finding?

    func link(_ kind: FrameKind, resume: Int? = nil) -> Frame? {
        if let frames, frames.depth >= maximumFrameDepth {
            problem = Finding(.frames, at: instruction.offset, "more than \(maximumFrameDepth) blocks are open on one path: the ones past that are not counted")
            return frames
        }
        return Frame(kind, resume: resume, parent: frames)
    }

    // An end instruction unlinks the newest frame, whatever its kind is.
    func unlink(_ kind: FrameKind) -> Frame? {
        guard
            let frame = frames,
            frame.kind == kind
        else {
            problem = Finding(.block, at: instruction.offset, "\(instruction.mnemonic) runs where the newest block is not its own")
            return frames
        }
        return frame.parent
    }

    let places: [(Int, Frame?)]
    switch instruction.opcode {
    case let .jump(target):
        places = [(target, frames)]
    case let .testIf(target), let .and(target), let .or(target):
        places = [(next, frames), (target, frames)]
    case let .linkRepeat(end):
        places = [(next, link(.repeat, resume: end))]
    case .repeatNTimes, .repeatWhile, .repeatUntil, .repeatInCollection, .repeatInRange:
        // The test takes the newest frame for the one of its loop.
        if let frame = frames, frame.kind == .repeat, let end = frame.resume {
            places = [(next, frames), (end, frame.parent)]
        } else {
            problem = Finding(.loop, at: instruction.offset, "\(instruction.mnemonic) runs where the newest block is not a repeat")
            places = [(next, frames)]
        }
    case .exit:
        if let frame = frames?.nearest(.repeat), let end = frame.resume {
            places = [(end, frame.parent)]
        } else {
            problem = Finding(.exit, at: instruction.offset, "Exit runs with no repeat to leave: the system reports an error")
            places = []
        }
    case let .errorHandler(handler):
        // An error in the block unlinks the frame and goes to the handler.
        places = [(next, link(.try, resume: handler)), (handler, frames)]
    case let .endErrorHandler(end):
        places = [(end, unlink(.try))]
    case .tell:
        places = [(next, link(.tell))]
    case .endTell:
        places = [(next, unlink(.tell))]
    case .consider:
        places = [(next, link(.considerations))]
    case .endConsider:
        places = [(next, unlink(.considerations))]
    case .beginTimeout:
        places = [(next, link(.timeout))]
    case .endTimeout:
        places = [(next, unlink(.timeout))]
    case .beginTransaction:
        places = [(next, link(.transaction))]
    case .endTransaction:
        places = [(next, unlink(.transaction))]
    case .return, .error:
        places = []
    case .invalid where (119 ... 127).contains(instruction.byte):
        // These bytes have no operation at all (`BCGetOperation` gives none).
        // The other bytes without a meaning do nothing (`BCUndefined`).
        problem = Finding(.stop, at: instruction.offset, "the system has no operation for the byte 0x\(instruction.byte.hex(width: 2)): the run stops here")
        places = []
    default:
        places = [(next, frames)]
    }
    return (places, problem)
}
