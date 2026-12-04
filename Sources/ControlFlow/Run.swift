import Bytecode
import Extensions

/**
 How to print a function whose jumps are not those of a compiler, so
 that the text tells what runs.

 AppleScript has no jump. In compiled code a `Jump` is the end of an
 `if` part or of a `repeat`, a `TestIf` opens an `if`, and they are
 printed as those blocks. In code changed by hand, one that
 `shapeFindings` refuses is printed as what it does, with a mark at
 the place it leads to:

 ```
 00006  590013   Jump → 0x1a          «jump to label 1»
 00009  …        an if block          -- never reached:
                                      --     if x > 5 then …
 0001a  …                             «label 1»
 ```

 The rest of the function is read as before: its other blocks are
 those of a compiler.

 - `jumps`: the addresses of the `Jump` and `TestIf` instructions
   printed that way.
 - `labels`: the number of the label at each address a reached one
   leads to. The numbers follow the addresses, from 1.
 - `notes`: what is said before the instruction at an address: the
   other findings, and what the system would not run well there
   (`FlowGraph.problems`).
 - `hiddenRuns`: the instructions a run reaches inside other ones, in
   groups that follow one another in the code. They are printed after
   the function, each group under its own label.
 - `stackFindings`: where the code does not use the value stack as a
   compiler does, on the paths a run can take (`stackPathFindings`).
   They are in `notes` too.
 */
package struct RunPlan {
    package var jumps: Set<Int> = []
    package var labels: [Int: Int] = [:]
    package var notes: [Int: [String]] = [:]
    package var hiddenRuns: [[Instruction]] = []
    package var stackFindings: [Finding] = []
    let graph: FlowGraph

    /** True when a run can reach the instruction that starts at `offset`. */
    package func reaches(_ offset: Int) -> Bool {
        self.graph.reaches(offset)
    }

    /**
     What a jump to `target` is printed with: the number of its label,
     or a text for a place that has none.
     */
    package func place(_ target: Int) -> (label: Int?, text: String) {
        if let number = self.labels[target] {
            return (number, "label \(number)")
        }
        if target == self.graph.code.count {
            return (nil, "the end of the code")
        }
        return (nil, self.graph.code.indices.contains(target) ? target.address : "\(target.address), outside the code")
    }

    /**
     The address a group of hidden instructions goes on to after its
     last one, or `nil` when that one leads elsewhere, or nowhere.
     */
    package func continuation(of run: [Instruction]) -> Int? {
        guard
            let last = run.last,
            self.graph.successors(of: last.offset).contains(last.end)
        else {
            return nil
        }
        return last.end
    }
}

/**
 Makes the plan for a function that `shapeFindings` has findings for.

 - `code`: the bytecode of the function.
 - `listed`: the instructions read from the start (`decode`).
 - `findings`: what `shapeFindings` returned for them.
 - `command`: true for a literal that is an event identifier, the word
   of a command.
 - `word`: true for a literal that is a code and not a name.
 - `number`: the whole number that a literal of the function is, or
   `nil` for another literal.
 */
package func runPlan(
    _ code: [UInt8], listed: [Instruction], findings: [Finding], command: (Int) -> Bool = { _ in false },
    word: (Int) -> Bool = { _ in false }, number: (Int) -> Int? = { _ in nil },
) -> RunPlan {
    let graph = flowGraph(code, listed: listed)
    var plan = RunPlan(graph: graph)
    plan.stackFindings = stackPathFindings(code, command: command, word: word, number: number)
    // The findings of a `Jump` or a `TestIf` are about where it leads: it is printed as a jump.
    let refused = Set(findings.filter { $0.kind == .target || $0.kind == .jump }.map(\.offset))
    var targets: Set<Int> = []
    func take(_ instruction: Instruction, always: Bool) {
        let target: Int
        switch instruction.opcode {
        case let .jump(place), let .testIf(place): target = place
        default: return
        }
        guard always || refused.contains(instruction.offset) else {
            return
        }
        plan.jumps.insert(instruction.offset)
        // A jump that no run makes gets no label: nothing comes from it.
        if graph.reaches(instruction.offset), code.indices.contains(target) {
            targets.insert(target)
        }
    }
    for instruction in listed where instruction.missingOperands == 0 {
        take(instruction, always: false)
    }
    // Hidden instructions follow no shape: every jump of theirs is printed as one.
    for instruction in graph.hidden {
        if instruction.missingOperands == 0 {
            take(instruction, always: true)
        }
        if let last = plan.hiddenRuns.last?.last, last.end == instruction.offset, graph.successors(of: last.offset).contains(last.end) {
            plan.hiddenRuns[plan.hiddenRuns.count - 1].append(instruction)
        } else {
            plan.hiddenRuns.append([instruction])
        }
    }
    for run in plan.hiddenRuns {
        if let first = run.first {
            targets.insert(first.offset)
        }
        if let next = plan.continuation(of: run) {
            targets.insert(next)
        }
    }
    for (index, target) in targets.sorted().enumerated() {
        plan.labels[target] = index + 1
    }
    // What is found about the stack is said at the jump too: it is not about where the jump leads.
    for finding in findings + graph.problems + plan.stackFindings where finding.kind == .stack || !plan.jumps.contains(finding.offset) {
        if plan.notes[finding.offset]?.contains(finding.message) != true {
            plan.notes[finding.offset, default: []].append(finding.message)
        }
    }
    return plan
}
