import FAS
import Forks
@testable import OSAToolbox
import Testing
import TestSupport

/**
 A small random generator (SplitMix64) with a fixed seed.

 The test below feeds a few files that hold a script, and a fixed list
 of damaged copies of them. The list is the same on every run, so a
 failure can be reproduced. The coverage-guided fuzzer is separate: see
 `Scripts/fuzz.sh containers`.
 */
private struct ContainerFuzzGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        self.state &+= 0x9e37_79b9_7f4a_7c15
        var mixed = self.state
        mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return mixed ^ (mixed >> 31)
    }

    /** Returns a number from 0 to `bound - 1`. `bound` must be positive. */
    mutating func below(_ bound: Int) -> Int {
        Int(self.next() % UInt64(bound))
    }

    /** The marks that the readers look for: a magic, a trailer, a type. */
    static let marks: [[UInt8]] = [
        Array("FasdUAS 1.101.10".utf8), Array("JsOsaDAS1.001.00".utf8),
        Array("ascr".utf8) + [0x00, 0x01, 0x00, 0x0d, 0xfa, 0xde, 0xde, 0xad], Array("jscr".utf8) + [0x00, 0x01, 0x00, 0x0d, 0xfa, 0xde, 0xde, 0xad],
        [0x00, 0x05, 0x16, 0x07], [0x00, 0x05, 0x16, 0x00], Array("scpt".utf8), Array("#!\n".utf8),
    ]

    /**
     Returns a damaged copy of `input`: one to four small changes. Most
     numbers of these files are sizes and places of two or four bytes,
     so a change often writes such a number at one of its ends.
     */
    mutating func mutate(_ input: [UInt8]) -> [UInt8] {
        var data = input
        for _ in 0 ..< (1 + self.below(4)) {
            if data.isEmpty {
                data.append(UInt8(truncatingIfNeeded: self.next()))
                continue
            }
            let position = self.below(data.count)
            switch self.below(8) {
            case 0:
                data[position] ^= 1 << UInt8(self.below(8))
            case 1:
                data[position] = UInt8(truncatingIfNeeded: self.next())
            case 2:
                data.removeSubrange(position...)
            case 3:
                let count = min(1 + self.below(16), data.count - position)
                data.removeSubrange(position ..< position + count)
            case 4:
                let count = min(1 + self.below(64), data.count - position)
                data.insert(contentsOf: Array(data[position ..< position + count]), at: position)
            case 5:
                data.insert(contentsOf: Self.marks[self.below(Self.marks.count)], at: position)
            default:
                // A number of two or four bytes: nothing, one, the size of the file and near it, the largest.
                let ends = [0, 1, 16, 0xff, 0x100, data.count - 1, data.count, data.count + 1, 0x7fff, 0xffff, 0x7fff_ffff, 0xffff_ffff]
                let value = ends[self.below(ends.count)]
                let width = self.below(2) == 0 ? 2 : 4
                for index in 0 ..< width where position + index < data.count {
                    data[position + index] = UInt8(truncatingIfNeeded: value >> ((width - 1 - index) * 8))
                }
            }
        }
        return data
    }
}

/**
 The promises of the readers that are broken for one input. They are
 the ones that the fuzz target checks: see `Fuzz/ContainersFuzzTarget.swift`.
 */
private func brokenPromises(_ input: [UInt8]) -> [String] {
    var broken: [String] = []
    func check(_ condition: Bool, _ message: String) {
        if !condition {
            broken.append(message)
        }
    }
    // A resource file, alone and as a part of a larger array.
    let padded = [0xa5, 0xa5, 0xa5] + input + [0x5a]
    let file = ResourceFile(input[...])
    let moved = ResourceFile(padded[3 ..< 3 + input.count])
    check((file == nil) == (moved == nil), "a resource file is read alone and not as a part, or the reverse")
    if let file, let moved {
        check(ResourceFile.hasHeader(input.prefix(16), size: input.count), "a resource file is read, and its header is refused")
        check(file.resources.count == moved.resources.count, "a resource file as a part gives other resources")
        for (resource, other) in zip(file.resources, moved.resources) {
            check(resource.data.lowerBound >= 0 && resource.data.upperBound <= input.count, "a resource is not inside the file")
            check(resource.data.lowerBound == other.data.lowerBound - 3 && resource.data.count == other.data.count, "a resource file as a part gives another resource")
        }
    }
    if let double = AppleDouble(input) {
        for entry in double.entries {
            check(entry.data.lowerBound >= 0 && entry.data.upperBound <= input.count, "a part of an AppleDouble file is not inside the file")
        }
    }
    if let binary = MacBinary(input) {
        check(MacBinary.hasHeader(input.prefix(scriptHeadSize), size: input.count), "a MacBinary file is read, and its header is refused")
        for fork in [binary.dataFork, binary.resourceFork].compactMap(\.self) {
            check(fork.lowerBound >= MacBinary.headerSize && fork.upperBound <= input.count, "a fork of a MacBinary file is not inside the file")
        }
        if let data = binary.dataFork, let resources = binary.resourceFork {
            check(data.upperBound <= resources.lowerBound, "the two forks of a MacBinary file share bytes")
        }
    }
    // The scripts inside the data: in its order, with no byte in two of them, and each one a script.
    var end = 0
    for script in findScripts(in: input).scripts {
        check(script.range.lowerBound >= end && script.range.upperBound <= input.count, "a found script is not after the one before it, or not inside the data")
        end = max(end, min(script.range.upperBound, input.count))
        check(scriptKind(input[script.range.clamped(to: 0 ..< input.count)]) == script.kind, "a found script is not known by its bytes")
    }
    // The container: a name chooses one script, and each script gives its bytes.
    let container = ScriptContainer(data: input)
    var names: Set<String> = []
    for (index, script) in container.scripts.enumerated() {
        check(names.insert(script.name).inserted, "two scripts have the name \(script.name)")
        check(!script.isMain || index == 0, "the main script is not the first one")
        let bytes = try? script.bytes()
        check(bytes?.count == script.size, "the script \(script.name) does not give the bytes that it tells")
        check(bytes.map { scriptKind($0[...]) != nil } == true, "the script \(script.name) is not known by its bytes")
    }
    return broken
}

/**
 The readers of a resource file, of an AppleDouble file, of a MacBinary
 file and of the scripts inside other data may refuse an input, but
 they must not crash, and what they give must be inside the input.
 */
@Test func `fuzz the readers of what holds a script`() throws {
    let script = try TestData.bytes("renamed-handler.scpt")
    let javaScript = try TestData.bytes("jxa/hello.scpt")
    let fork = try TestData.bytes("forks/hello.rsrc")
    func bigEndian(_ value: Int) -> [UInt8] {
        (0 ..< 4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
    // An AppleSingle file: the data fork, then the resource fork.
    let single: [UInt8] = [0x00, 0x05, 0x16, 0x00, 0x00, 0x02, 0x00, 0x00] + Array("Mac OS X        ".utf8) + [0x00, 0x02]
        + bigEndian(1) + bigEndian(50) + bigEndian(script.count)
        + bigEndian(2) + bigEndian(50 + script.count) + bigEndian(fork.count)
        + script + fork
    let seeds: [[UInt8]] = try [
        fork,
        TestData.bytes("forks/hello-javascript.rsrc"),
        TestData.bytes("forks/hello.appledouble"),
        TestData.bytes("forks/hello.scpt.bin"),
        single,
        resourceFile([("scpt", 128, script), ("scpt", 128, javaScript), ("scpt", -1, script), ("TEXT", 0, [1, 2, 3])]),
        Array("other data ".utf8) + script + [0x00] + javaScript + Array(" and more".utf8),
        Array("#!/usr/bin/osascript\n".utf8) + script,
    ]
    var generator = ContainerFuzzGenerator(state: 0x466f_726b_7320_2121)
    var inputs = 0
    func run(_ input: [UInt8]) {
        let broken = brokenPromises(input)
        #expect(broken.isEmpty, "\(broken.prefix(3)) for an input of \(input.count) bytes")
        inputs += 1
    }
    for seed in seeds {
        run(seed)
        // Every cut of the first bytes: the headers and the first entries.
        for length in 0 ..< min(seed.count, 64) {
            run(Array(seed[..<length]))
        }
        for _ in 0 ..< 400 {
            run(generator.mutate(seed))
        }
    }
    #expect(inputs == 8 * 465)
}
