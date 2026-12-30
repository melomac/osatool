import Foundation
import OSAToolbox
import Testing
import TestSupport

/**
 Scripts whose code was changed by hand after it was compiled. The
 system runs a jump to any address, so such a file runs in an order
 that reading its code from the first byte does not show.

 Each one is made here from the fixture `stack_result_opcodes`, whose
 first handler starts like this:

 ```
 00000  e0        PushLiteral      "=== Basic IF ==="      log "=== Basic IF ==="
 00001  6a        Push0
 00002  0c0001    MessageSend      log
 00005  4f        StoreResult
 00006  e2        PushLiteral      10                      set x to 10
 00007  45        GetData
 00008  b0        PopVariable      "x"
 00009  4f        StoreResult
 0000a  a0        PushVariable     "x"                     if x > 5 then
 0000b  e3        PushLiteral      5                           log "x is greater than 5"
 0000c  02        GreaterThan                              end if
 0000d  1d000a    TestIf           → 0x18
 …
 0001a  e5        PushLiteral      "=== IF…ELSE ==="       log "=== IF…ELSE ==="
 ```
 */
func changedScript(at offset: Int, _ bytes: [UInt8]) throws -> [UInt8] {
    var script = try TestData.bytes("compiled/stack_result_opcodes.scpt")
    let start: [UInt8] = [0xe0, 0x6a, 0x0c, 0x00, 0x01, 0x4f, 0xe2, 0x45, 0xb0, 0x4f]
    let places = script.indices.filter { script[$0...].starts(with: start) }
    let code = try #require(places.count == 1 ? places.first : nil, "the code of the first handler")
    script.replaceSubrange(code + offset ..< code + offset + bytes.count, with: bytes)
    return script
}

/** `set x to 10` becomes a jump over the `if` that follows, to `log "=== IF…ELSE ==="`. */
let jumpOverIf: [UInt8] = [0x59, 0x00, 0x13]

/** The same jump, to the first operand byte of `TestIf`. */
let jumpIntoTestIf: [UInt8] = [0x59, 0x00, 0x07]

@Test func `a jump over statements is told in the source`() throws {
    let result = try decompile(changedScript(at: 6, jumpOverIf))
    let lines = result.source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    // The jump is printed as one, with a label where it leads. What it goes over is in comments.
    #expect(result.source.hasPrefix("""
    on stackResultProbe()
        -- the jumps of this code are not those a compiler writes: it may not run in the order printed
        log "=== Basic IF ==="
        «jump to label 1»
        -- never reached:
        --     if x > 5 then
        --         log "x is greater than 5"
        --     end if
        «label 1»
        log "=== IF…ELSE ==="
        set x to 3
        if x > 5 then

    """))
    #expect(lines.count { $0.hasPrefix("«") } == 2)
    #expect(result.diagnostics.map(\.description) == [
        "decompile at 0x6: Jump leads to 0x1a and ends no if and no repeat: the handler may not run in the order printed",
    ])
    #expect(result.diagnostics.first?.function == 2)
    // The other handler of the script is as it was.
    #expect(result.source.hasSuffix("end stackResultProbe\n\nreturn stackResultProbe()\n"))
}

@Test func `a jump over statements is an error in strict mode`() throws {
    let script = try changedScript(at: 6, jumpOverIf)
    #expect(throws: (any Error).self) {
        try decompile(script, options: DecompileOptions(strict: true))
    }
}

@Test func `the listing tells what a run reaches`() throws {
    let listing = try disassemble(changedScript(at: 6, jumpOverIf))
    let function = try #require(listing.functions.first)
    #expect(function.findings == [DisassemblyFinding(offset: 6, message: "Jump leads to 0x1a and ends no if and no repeat")])
    #expect(function.hiddenInstructions.isEmpty)
    // From the jump to its target, nothing runs.
    let skipped = function.instructions.filter(\.unreachable).map(\.offset)
    #expect(skipped.first == 9 && skipped.contains(0xd) && skipped.contains(0x19))
    #expect(!skipped.contains(6) && !skipped.contains(0x1a))
    // The other function has no finding, and nothing is worked out for it.
    #expect(listing.functions.dropFirst().allSatisfy { $0.findings.isEmpty && !$0.instructions.contains(where: \.unreachable) })
    #expect(listing.diagnostics.map(\.description) == ["decode at 0x6: Jump leads to 0x1a and ends no if and no repeat"])

    let text = listing.text()
    #expect(text.contains("""
    function[2] "stackResultProbe" arguments=[]
      ; not the code of a compiler: a run may not follow the order of the listing
      ; 00006: Jump leads to 0x1a and ends no if and no repeat
      00000  e0           PushLiteral             literal-index=0     ; "=== Basic IF ==="
    """))
    #expect(text.contains("  0000a  a0           PushVariable            variable-index=0    ; \"x\", never reached\n"))
    let json = listing.json()
    #expect(json.contains("""
          "findings": [
            {
              "offset": 6,
              "kind": "order",
              "message": "Jump leads to 0x1a and ends no if and no repeat"
            }
          ],
    """))
    #expect(json.contains("\"unreachable\": true"))
    #expect(!json.contains("hidden_instructions"))
}

@Test func `the listing shows the instructions inside other instructions`() throws {
    let listing = try disassemble(changedScript(at: 6, jumpIntoTestIf))
    let function = try #require(listing.functions.first)
    #expect(function.findings.first == DisassemblyFinding(offset: 6, message: "Jump leads to 0xe, inside another instruction"))
    // 0xd is `TestIf 00 0a`: a run that lands on 0xe reads `Equal`, then `Or`.
    #expect(function.hiddenInstructions.prefix(2).map(\.mnemonic) == ["Equal", "Or"])
    #expect(function.hiddenInstructions.first?.offset == 0xe)
    #expect(function.instructions.first { $0.offset == 0xd }?.unreachable == true)
    #expect(listing.text().contains("  ; reached inside the instructions above:\n  0000e  00           Equal"))
    #expect(listing.json().contains("\"hidden_instructions\": ["))
    #expect(throws: (any Error).self) {
        try decompile(changedScript(at: 6, jumpIntoTestIf), options: DecompileOptions(strict: true))
    }
}

/**
 The fixture `control_forms` with the name of one variable changed:
 `entry` (variable 3) becomes `total`, the name of variable 1. The
 system finds a variable by its number, so the script runs as before.
 Printed with the stored names, the loop would read
 `repeat with total in inputValues` … `set total to total + total`.
 */
@Test func `two variables with one name are told apart in the source`() throws {
    var script = try TestData.bytes("compiled/control_forms.scpt")
    let old = Array("entry".utf8)
    let places = script.indices.filter { script[$0...].starts(with: old) }
    try #require(!places.isEmpty)
    for place in places {
        script.replaceSubrange(place ..< place + old.count, with: Array("total".utf8))
    }
    let result = try decompile(script)
    #expect(result.diagnostics.map(\.message) == [#"the variables 1 and 3 of the handler are both named "total": it is printed as total_3"#])
    #expect(result.source.contains("""
        repeat with total_3 in inputValues
            if total_3 = missing value then
                exit repeat
            end if
            set total to total + total_3
        end repeat
    """))
    #expect(throws: (any Error).self) {
        try decompile(script, options: DecompileOptions(strict: true))
    }
}

/**
 A jump into the bytes of `TestIf`. From there the system reads other
 instructions than the ones read from the start (`Equal`, then `Or`),
 and comes back to those at 0x12, in the middle of the statement
 `log "x is greater than 5"`:

 ```
 «jump to label 1»                  the jump, to 0xe
 if x > 5 then                      never reached, but the block is entered
     «label 2»                      at 0x12
     log "x is greater than 5"
 end if
 …
 -- reached inside the instructions above:
 «label 1»                          what a run reads from 0xe
 «jump to label 2»
 ```
 */
@Test func `a jump into an instruction is followed in the source`() throws {
    let result = try decompile(changedScript(at: 6, jumpIntoTestIf))
    #expect(result.source.contains("""
        log "=== Basic IF ==="
        «jump to label 1»
        -- no run reaches the first line of the block that follows: a jump leads inside it
        if x > 5 then
            «label 2»
            -- label 2 is inside the statement that follows, at 0x12: a run that jumps there has not made its first values
            log "x is greater than 5"
        end if
        log "=== IF…ELSE ==="

    """))
    #expect(result.source.contains("""
        -- reached inside the instructions above:
        -- at 0xe: Equal takes a value that the code did not put on the stack
        «label 1»
        -- at 0xf: the run goes to -0x1b86, outside the code after Or
        «jump to label 2»
    end stackResultProbe

    """))
    // The stack is followed on the path of the jump, up to the first thing found: it is a
    // diagnostic too, and it is in the listing.
    #expect(result.diagnostics.map(\.message).contains("Equal takes a value that the code did not put on the stack: the handler may not run with the values printed"))
    let listed = try #require(try disassemble(changedScript(at: 6, jumpIntoTestIf)).functions.first)
    #expect(listed.findings.map(\.kind) == [.order, .values])
    #expect(listed.findings.last == DisassemblyFinding(offset: 0xe, message: "Equal takes a value that the code did not put on the stack", kind: .values))
    // The listing names the same place.
    #expect(try disassemble(changedScript(at: 6, jumpIntoTestIf)).text().contains("Or                      branch-target=-0x1b86\n"))
}

/**
 The test of the first `if` leads backward, to the start of the
 handler: a loop that no `repeat` makes. The `Jump` that ended the
 first part of the `if` ends nothing any more.

 ```
 0000d  1dfff2    TestIf → 0x0
 00015  590003    Jump → 0x19
 ```
 */
@Test func `a test that leads backward is printed as a jump`() throws {
    let result = try decompile(changedScript(at: 0xe, [0xff, 0xf2]))
    #expect(result.source.hasPrefix("""
    on stackResultProbe()
        -- the jumps of this code are not those a compiler writes: it may not run in the order printed
        «label 1»
        log "=== Basic IF ==="
        set x to 10
        «jump to label 1 unless x > 5»
        log "x is greater than 5"
        «jump to label 2»
        «label 2»
        log "=== IF…ELSE ==="

    """))
    #expect(result.diagnostics.map(\.message) == [
        "TestIf leads backward, to 0x0: the handler may not run in the order printed",
        "Jump leads to 0x19 and ends no if and no repeat: the handler may not run in the order printed",
    ])
}

/**
 The first two statements, `log "=== Basic IF ==="` and `set x to 10`,
 become these, in the same ten bytes:

 ```
 00000  e0        PushLiteral   "=== Basic IF ==="     a statement that keeps
 00001  5b        Dup                                   a copy of its value
 00002  4f        StoreResult
 00003  e2        PushLiteral   10                      a value that is made
 00004  5a        Pop                                   and removed
 00005  6a        Push0
 00006  0c0001    MessageSend   log                     takes the copy: it logs the text
 00009  4f        StoreResult
 ```

 The code runs in the order it is read, and no jump is changed. Read
 one statement at a time, the call has nothing to take.
 */
let keptValue: [UInt8] = [0xe0, 0x5b, 0x4f, 0xe2, 0x5a, 0x6a, 0x0c, 0x00, 0x01, 0x4f]

@Test func `a value kept from another statement is told in the source`() throws {
    let script = try changedScript(at: 0, keptValue)
    let result = try decompile(script)
    let lines = result.source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    #expect(lines.prefix(3) == [
        "on stackResultProbe()",
        "-- the values of this code are not kept as a compiler keeps them: a statement may not run with the values printed",
        "\"=== Basic IF ===\"",
    ])
    #expect(result.diagnostics.first?.description == "decompile at 0x6: MessageSend takes the value that another statement left: the handler may not run with the values printed")
    #expect(result.diagnostics.first?.function == 2)
    #expect(throws: (any Error).self) {
        try decompile(script, options: DecompileOptions(strict: true))
    }
    // The strings pass follows no variable through such a handler.
    #expect(try decompile(script, options: DecompileOptions(passes: [.strings])).source.contains("if x > 5 then"))
}

@Test func `the listing tells that the stack is not used as a compiler does`() throws {
    let listing = try disassemble(changedScript(at: 0, keptValue))
    let function = try #require(listing.functions.first)
    #expect(function.findings == [DisassemblyFinding(offset: 6, message: "MessageSend takes the value that another statement left", kind: .values)])
    // The order of the listing is the order of a run: nothing is marked, and nothing is hidden.
    #expect(function.hiddenInstructions.isEmpty && !function.instructions.contains(where: \.unreachable))
    #expect(listing.diagnostics.map(\.description) == ["decode at 0x6: MessageSend takes the value that another statement left"])
    #expect(listing.text().contains("""
    function[2] "stackResultProbe" arguments=[]
      ; not the code of a compiler: an instruction may not take the values that seem to be its own
      ; 00006: MessageSend takes the value that another statement left
      00000  e0           PushLiteral             literal-index=0     ; "=== Basic IF ==="
    """))
    #expect(listing.json().contains("""
              "offset": 6,
              "kind": "values",
              "message": "MessageSend takes the value that another statement left"
    """))
}

/** No fixture and no sample was changed by hand: the check must say nothing about them. */
@Test(arguments: snapshotInputs)
func `compiled code has no finding`(input: String) throws {
    let listing = try disassemble(TestData.bytes("\(input).scpt"))
    #expect(listing.functions.allSatisfy { $0.findings.isEmpty && $0.hiddenInstructions.isEmpty })
    #expect(!listing.functions.contains { $0.instructions.contains(where: \.unreachable) })
}

/**
 An identifier is stored with a key and with the name as it was typed.
 The system knows it by the key, which the compiler makes from the name
 in lower case. Here the key of the handler `stackResultProbe` is
 changed, everywhere it is stored:

 ```
 key "stackresultprobe", name "stackResultProbe"   →   key "xtackresultprobe", name "stackResultProbe"
 ```

 The handler and its call are the ones of `xtackresultprobe` for the
 system. Printed with the name, they would read as another handler.
 */
@Test func `an identifier is printed by the name the system knows it by`() throws {
    var script = try TestData.bytes("compiled/stack_result_opcodes.scpt")
    let key = Array("stackresultprobe".utf8)
    let places = script.indices.filter { script[$0...].starts(with: key) }
    try #require(!places.isEmpty)
    for place in places {
        script[place] = UInt8(ascii: "x")
    }
    let result = try decompile(script)
    #expect(result.source.hasPrefix("on xtackresultprobe()\n"))
    #expect(result.source.hasSuffix("end xtackresultprobe\n\nreturn xtackresultprobe()\n"))
    #expect(result.diagnostics.map(\.message) == [
        #"an identifier is shown as "stackResultProbe" and kept as "xtackresultprobe": the system knows it by the second name, which is the one printed"#,
    ])
    #expect(throws: (any Error).self) {
        try decompile(script, options: DecompileOptions(strict: true))
    }
    // The file as the compiler wrote it has nothing to report.
    #expect(try decompile(TestData.bytes("compiled/stack_result_opcodes.scpt")).diagnostics.isEmpty)
}
