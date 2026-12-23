import Foundation
import OSAToolbox
import Testing
import TestSupport

/** The places of a result, each one with the text of its part of the source. */
func placedTexts(_ result: DecompileResult) -> [(place: CodePlace, text: String)] {
    let source = result.sourceData
    return result.codePlaces.map { ($0, String(decoding: source[$0.source], as: UTF8.self)) }
}

/**
 The fixture `stack_result_opcodes` starts like this (see
 `changedScript`):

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
 0000b  e3        PushLiteral      5
 0000c  02        GreaterThan
 0000d  1d000a    TestIf           → 0x18
 00010  e4        PushLiteral      "x is greater than 5"       log "x is greater than 5"
 …
 00018  68        PushUndefined                            end if
 00019  4f        StoreResult
 ```
 */
@Test func `each statement of the source has the place of its code`() throws {
    let result = try decompile(TestData.bytes("compiled/stack_result_opcodes.scpt"))
    let places = placedTexts(result)
    func code(of text: String) -> Range<Int>? {
        places.first { $0.text == text }?.place.code
    }
    // A line: from the first instruction read for it to the one that made it.
    #expect(code(of: "log \"=== Basic IF ===\"") == 0x0 ..< 0x6)
    #expect(code(of: "set x to 10") == 0x6 ..< 0xa)
    // A block: its test, its statements and its jumps. Its text has no margin in front, and no line feed at its end.
    #expect(code(of: "if x > 5 then\n        log \"x is greater than 5\"\n    end if") == 0xa ..< 0x19)
    #expect(code(of: "log \"x is greater than 5\"") == 0x10 ..< 0x18)

    // The handler is all of the code of its function, and its statements are inside it.
    let handler = try #require(places.first)
    #expect(handler.place.kind == .handler)
    #expect(handler.text.hasPrefix("on stackResultProbe()\n") && handler.text.hasSuffix("\nend stackResultProbe"))
    #expect(handler.place.code == 0x0 ..< 0x16f)
    #expect(handler.place.bytes == handler.place.function ..< handler.place.function + 0x16f)
    let inside = places.filter { $0.place.function == handler.place.function && $0.place.kind == .statement }
    #expect(inside.count > 40 && inside.allSatisfy { handler.place.source.contains($0.place.source.lowerBound) })

    // The statements of the script are its run handler: another function.
    let run = try #require(places.last { $0.place.kind == .handler })
    #expect(run.text == "return stackResultProbe()")
    #expect(run.place.function != handler.place.function)
    #expect(places.last?.place.kind == .statement && places.last?.text == run.text)
}

@Test func `each part of an if chain has the place of its code`() throws {
    let result = try decompile(TestData.bytes("compiled/stack_result_opcodes.scpt"))
    let places = placedTexts(result)
    let chain = try #require(places.first { $0.text.hasPrefix("if score ≥ 90 then\n") })
    #expect(chain.place.code == 0x42 ..< 0x73)
    #expect(chain.text.hasSuffix("\n    end if"))
    // An `else if` part is an `if` statement in the code: from its line to the line before `end if`.
    let second = try #require(places.first { $0.text.hasPrefix("else if score ≥ 80 then\n") })
    #expect(second.place.code == 0x50 ..< 0x73)
    #expect(second.text.hasSuffix("log \"Grade: F\""))
    let third = try #require(places.first { $0.text.hasPrefix("else if score ≥ 70 then\n") })
    #expect(third.place.code == 0x5e ..< 0x73)
    #expect(third.text == "else if score ≥ 70 then\n        log \"Grade: C\"\n    else\n        log \"Grade: F\"")
    // Each part is inside the one before it.
    #expect(chain.place.source.lowerBound < second.place.source.lowerBound && second.place.source.upperBound < chain.place.source.upperBound)
    #expect(second.place.source.lowerBound < third.place.source.lowerBound && third.place.source.upperBound == second.place.source.upperBound)
}

/** `if a then tell x to log 5`: three statements on one line, each one with its code. */
@Test func `the statements of one line have each their place`() throws {
    let result = try decompile(TestData.bytes("comments/forms.scpt"))
    let places = placedTexts(result)
    let line = places.filter { $0.text.hasSuffix("log 5") }
    #expect(line.map(\.text) == ["if a then tell x to log 5", "tell x to log 5", "log 5"])
    #expect(line.map(\.place.code) == [0x31 ..< 0x44, 0x36 ..< 0x40, 0x3a ..< 0x40])
    // A comment of the source at the end of a line is not in the place of the statement.
    #expect(result.source.contains("if a then log 10 -- after a one line if\n"))
    #expect(places.contains { $0.text == "if a then log 10" })
    #expect(!places.contains { !$0.text.contains("\n") && $0.text.contains("--") })
}

/**
 The last statement of a loop has one instruction more, `Dup`, and
 the comments of the source are placed with the offset of that one
 (see `State.madeOffset`). The code of the statement still goes to
 after its `StoreResult`:

 ```
 000f0  17000c    LinkRepeat       → 0xfd          repeat 2 times
 000f3  6c        Push2                                get x
 000f4  6b        Push1
 000f5  68        PushUndefined
 000f6  18        RepeatNTimes
 000f7  a1        PushVariable     "x"
 000f8  5b        Dup
 000f9  4f        StoreResult
 000fa  59fffb    Jump             → 0xf6          end repeat
 ```
 */
@Test func `the last statement of a loop has its StoreResult`() throws {
    let result = try decompile(TestData.bytes("comments/forms.scpt"))
    let places = placedTexts(result)
    #expect(places.last { $0.text == "get x" }?.place.code == 0xf3 ..< 0xfa)
    // `if a then repeat 2 times`, then `log 8`: its `StoreResult` is at 0x7f.
    #expect(places.first { $0.text == "log 8" }?.place.code == 0x75 ..< 0x80)
}

/** A script object that a handler makes is in a statement of that handler, and its handlers are other functions. */
@Test func `a handler of a script object made in a handler is another function`() throws {
    let result = try decompile(TestData.bytes("comments/run_only_script_object.scpt"))
    let places = placedTexts(result)
    let outer = try #require(places.first { $0.text.hasPrefix("on make_counter(start)") })
    // The same text is also the initializer of the object, and the instruction that defines its handler: see below.
    let statement = try #require(places.first { $0.place.kind == .statement && $0.text.hasPrefix("script counter") })
    let inner = try #require(places.first { $0.place.kind == .handler && $0.text.hasPrefix("on bump()") })
    #expect(outer.place.kind == .handler && statement.place.kind == .statement && inner.place.kind == .handler)
    #expect(statement.place.function == outer.place.function)
    #expect(inner.place.function != outer.place.function)
    #expect(statement.place.source.lowerBound < inner.place.source.lowerBound && inner.place.source.upperBound < statement.place.source.upperBound)
    let bumped = try #require(places.first { $0.text == "set n to n + 1" })
    #expect(bumped.place.function == inner.place.function)
}

/** Every compiled AppleScript of the test data, with its path under the folder. */
let compiledFixturePaths: [String] = {
    let root = TestData.root.path
    let found = FileManager.default.enumerator(atPath: root)?.compactMap { $0 as? String } ?? []
    return found.filter { $0.hasSuffix(".scpt") && !$0.hasPrefix("jxa/") }.sorted()
}()

/**
 What a program that shows three views needs: the places are a tree in
 the source, each one names instructions of the listing, and the bytes
 of these instructions in the file are the ones of the listing.
 */
@Test func `the places tie the source, the listing and the file`() throws {
    var checked = 0
    for path in compiledFixturePaths {
        let input = try TestData.bytes(path)
        guard let result = try? decompile(input), result.language == .appleScript else {
            continue
        }
        let places = result.codePlaces
        let source = [UInt8](result.sourceData)
        let range = try #require(result.scriptRange, "\(path)")
        #expect(result.embedded == (range != 0 ..< input.count), "\(path)")
        let script = Array(input[range])
        guard let listing = try? disassemble(script) else {
            continue
        }
        checked += 1

        // The listing: where each instruction starts and ends, for each function, and its bytes in the script.
        var functions: [Int: (starts: Set<Int>, ends: Set<Int>, size: Int)] = [:]
        for function in listing.functions {
            guard let offset = function.codeOffset else {
                continue
            }
            var known = functions[offset] ?? ([], [], 0)
            for instruction in function.instructions + function.hiddenInstructions {
                let end = instruction.offset + instruction.rawHex.count / 2
                known.starts.insert(instruction.offset)
                known.ends.insert(end)
                known.size = max(known.size, end)
                let bytes = script[offset + instruction.offset ..< offset + end]
                #expect(bytes.map { unsafe String(format: "%02x", $0) }.joined() == instruction.rawHex, "\(path): the bytes at \(offset + instruction.offset)")
            }
            functions[offset] = known
        }

        var open: [CodePlace] = []
        var last: CodePlace?
        for place in places {
            let text = "\(path): \(place.kind) \(place.source)"
            // A part of the text: whole characters, with no margin in front and no line feed at its end.
            guard place.source.lowerBound >= 0, place.source.upperBound <= source.count, !place.source.isEmpty else {
                Issue.record("\(text): not in the source")
                continue
            }
            let first = source[place.source.lowerBound]
            #expect(first != 0x20 && first != 0x0a && first & 0xc0 != 0x80, "\(text): the start")
            #expect(source[place.source.upperBound - 1] != 0x0a, "\(text): the end")
            #expect(place.source.upperBound == source.count || source[place.source.upperBound] & 0xc0 != 0x80, "\(text): the end")
            // In the order of the text, one inside the other or one after the other.
            if let last {
                #expect(last.source.lowerBound <= place.source.lowerBound, "\(text): the order")
            }
            last = place
            while let parent = open.last, parent.source.upperBound <= place.source.lowerBound {
                open.removeLast()
            }
            if let parent = open.last {
                #expect(place.source.upperBound <= parent.source.upperBound, "\(text): crosses \(parent.source)")
                // A block has the instructions of its statements.
                if parent.kind == .statement, place.kind == .statement, parent.function == place.function {
                    #expect(parent.code.lowerBound <= place.code.lowerBound && place.code.upperBound <= parent.code.upperBound, "\(text): code outside its block")
                }
            }
            if place.kind == .statement {
                #expect(open.contains { $0.kind == .handler && $0.function == place.function }, "\(text): outside the handler of its function")
            }
            open.append(place)

            // The instructions are those of a function of the listing.
            guard let function = functions[place.function] else {
                Issue.record("\(text): no function of the listing has its code at \(place.function)")
                continue
            }
            if place.kind == .handler {
                #expect(place.code == 0 ..< function.size, "\(text): the code of a handler")
            } else {
                #expect(function.starts.contains(place.code.lowerBound), "\(text): starts at no instruction")
                #expect(function.ends.contains(place.code.upperBound), "\(text): ends at no instruction")
            }
        }
    }
    #expect(checked > 100)
}

/**
 `comments/run_only_script_object.scpt`: a handler makes a script
 object. The system runs a function of the object for that, its
 initializer, which answers the event `ascr` `init`:

 ```
 function "make_counter"        PushLiteral "counter" … DefineActor … PopVariable "counter"    0x00 ..< 0x08
 function event("ascr","init")  PushParentVariable "start", PopVariable "n", StoreResult       0x00 ..< 0x07
                                DefineProcedure                                                0x07 ..< 0x0a
                                Return
 function "bump"                …
 ```

 The text of the object is the statement of `make_counter` that makes
 it, and all of the code of the initializer, which is told first: it
 is around the statement. A property is a statement of the
 initializer, and the instruction that defines a handler is around the
 handler.
 */
@Test func `a script object that a handler makes has the code of its initializer`() throws {
    let data = try TestData.bytes("comments/run_only_script_object.scpt")
    let result = try decompile(data)
    let listing = try disassemble(data)
    let names = listing.functions.compactMap { function in
        function.codeOffset.map { ($0, function.name.contains("\"init\"") ? "the initializer" : function.name.replacingOccurrences(of: "\"", with: "")) }
    }
    let functions = Dictionary(names) { first, _ in first }
    /** `handler make_counter 0x0..<0xb: on make_counter(start)`. */
    let told = placedTexts(result).map { place, text in
        let code = "0x\(String(place.code.lowerBound, radix: 16))..<0x\(String(place.code.upperBound, radix: 16))"
        let line = text.split(separator: "\n").first.map(String.init) ?? ""
        return "\(place.kind) \(functions[place.function] ?? "?") \(code): \(line.components(separatedBy: " --").first ?? line)"
    }
    #expect(told == [
        "handler make_counter 0x0..<0xb: on make_counter(start)",
        "handler the initializer 0x0..<0xb: script counter",
        "statement make_counter 0x0..<0x8: script counter",
        "statement the initializer 0x0..<0x7: property n : start",
        "statement the initializer 0x7..<0xa: on bump()",
        "handler bump 0x0..<0x15: on bump()",
        "statement bump 0x0..<0xe: set n to n + 1",
        "statement bump 0xe..<0x14: return n",
        "statement make_counter 0x8..<0xa: return counter",
    ])
    // The two places of the object have the same text, and so have the two of its handler.
    let places = result.codePlaces
    #expect(places[1].source == places[2].source && places[4].source == places[5].source)
}

/**
 An object that such an object makes is a statement of the initializer
 around it, and it has an initializer of its own:
 `compiled/script_objects.scpt` has `script |item|` in a handler of
 `script Workflow`, which a handler makes.
 */
@Test func `every instruction of an initializer is of a place`() throws {
    var checked = 0
    for path in compiledFixturePaths {
        let input = try TestData.bytes(path)
        guard let result = try? decompile(input), result.language == .appleScript, let range = result.scriptRange, let listing = try? disassemble(Array(input[range])) else {
            continue
        }
        let places = result.codePlaces
        for function in listing.functions where function.name.contains("\"ascr\",\"init\"") {
            guard let offset = function.codeOffset else {
                continue
            }
            let own = places.filter { $0.function == offset }
            // A file with no source that the printer wrote has no place at all.
            guard !places.isEmpty else {
                continue
            }
            #expect(own.count(where: { $0.kind == .handler }) == 1, "\(path): the initializer at \(offset)")
            let size = function.instructions.last.map { $0.offset + $0.rawHex.count / 2 } ?? 0
            #expect(own.first { $0.kind == .handler }?.code == 0 ..< size, "\(path): the initializer at \(offset)")
            checked += 1
        }
    }
    #expect(checked >= 4)
}

/**
 `seccon.scpt` is a loader: the script that is printed is the one it
 carries as data. The places are counted in that script, and the
 result says where it is in the file.
 */
@Test func `the places of a script inside the file are counted in that script`() throws {
    let data = try TestData.bytes("seccon.scpt")
    let result = try decompile(data)
    #expect(result.embedded)
    let range = try #require(result.scriptRange)
    #expect(range == 190 ..< 9990)
    let script = Array(data[range])
    #expect(script.starts(with: "FasdUAS ".utf8))

    // The script alone gives the same source and the same places.
    let alone = try decompile(script)
    #expect(!alone.embedded && alone.scriptRange == 0 ..< script.count)
    #expect(alone.source == result.source)
    #expect(alone.codePlaces == result.codePlaces && result.codePlaces.count > 100)

    // The listing of the file is the one of the loader: the functions of the places are in the listing of the script.
    let offsets = try Set(disassemble(script).functions.compactMap(\.codeOffset))
    #expect(Set(result.codePlaces.map(\.function)).isSubset(of: offsets))
    #expect(try disassemble(data).functions.count == 1)
}

/** The line `#!/usr/bin/osascript` in front of a script is part of the file: an offset in the file counts it. */
@Test func `an offset in the file counts the hashbang line`() throws {
    let data = try TestData.bytes("compiled/stack_result_opcodes.scpt")
    let line = Array("#!/usr/bin/osascript\n".utf8)
    let plain = try decompile(data)
    let result = try decompile(line + data)
    #expect(result.source == plain.source)
    #expect(result.scriptRange == 0 ..< line.count + data.count)
    #expect(!plain.codePlaces.isEmpty)
    #expect(result.codePlaces == plain.codePlaces.map {
        CodePlace(kind: $0.kind, source: $0.source, function: $0.function + line.count, code: $0.code)
    })
    let offsets = try disassemble(data).functions.compactMap(\.codeOffset)
    #expect(try disassemble(line + data).functions.compactMap(\.codeOffset) == offsets.map { $0 + line.count })
    #expect(offsets.count == 2)
}

/**
 In code that no compiler wrote, a label and a note of the tool are
 lines about an address: they are no code. The jump is an instruction.

 ```
 log "=== Basic IF ==="
 «jump to label 1»          00006  590013  Jump → 0x1a
 -- never reached:
 --     if x > 5 then …
 «label 1»
 log "=== IF…ELSE ==="
 ```
 */
@Test func `a label has no place and a jump has one`() throws {
    let result = try decompile(changedScript(at: 6, jumpOverIf))
    let places = placedTexts(result)
    #expect(result.source.contains("\n    «label 1»\n"))
    #expect(!places.contains { $0.text.hasPrefix("«label") })
    #expect(places.first { $0.text == "«jump to label 1»" }?.place.code == 0x6 ..< 0x9)
    #expect(!places.contains { $0.text.hasPrefix("-- the jumps of this code") })
    // What no run reaches is printed as comments, and these are the instructions that it was read from:
    // from the `StoreResult` that the jump left, at 0x9.
    let unreached = try #require(places.first { $0.text.hasPrefix("-- never reached:") })
    #expect(unreached.place.code == 0x9 ..< 0x19)
    #expect(places.first { $0.text == "log \"=== IF…ELSE ===\"" }?.place.code == 0x19 ..< 0x20)
}

@Test func `a source that the printer did not write has no places`() throws {
    var result = try decompile(TestData.bytes("compiled/stack_result_opcodes.scpt"))
    #expect(!result.codePlaces.isEmpty)
    result.source += "\n"
    #expect(result.codePlaces.isEmpty)

    // A JavaScript for Automation script holds its source text, and no code.
    let script = try decompile(TestData.bytes("jxa/hello.scpt"))
    #expect(script.language == .javaScript && script.codePlaces.isEmpty && script.scriptRange != nil)
    #expect(DecompileResult(source: "log 1").codePlaces.isEmpty)
}
