@testable import Forks
import Testing
import TestSupport

/**
 Makes a MacBinary file: the header, then each fork in blocks of 128
 bytes.

 - `form`: 1 for MacBinary I, which has no check; 2 for MacBinary II,
   with its check; 3 for MacBinary III, with its magic too.
 */
func macBinary(name: String = "hello.scpt", data: [UInt8] = [], resources: [UInt8] = [], form: Int = 1, comment: [UInt8] = []) -> [UInt8] {
    var header = [UInt8](repeating: 0, count: 128)
    header[1] = UInt8(name.utf8.count)
    header.replaceSubrange(2 ..< 2 + name.utf8.count, with: Array(name.utf8))
    header.replaceSubrange(65 ..< 73, with: Array("osasToyS".utf8))
    header.replaceSubrange(83 ..< 87, with: bigEndian(data.count, 4))
    header.replaceSubrange(87 ..< 91, with: bigEndian(resources.count, 4))
    if form >= 2 {
        header.replaceSubrange(99 ..< 101, with: bigEndian(comment.count, 2))
        header[122] = form == 3 ? 130 : 129
        header[123] = 129
    }
    if form == 3 {
        header.replaceSubrange(102 ..< 106, with: Array("mBIN".utf8))
    }
    if form >= 2 {
        // The check of MacBinary II: a CRC of 16 bits with the polynomial 0x1021, from 0.
        var check: UInt16 = 0
        for byte in header[..<124] {
            check ^= UInt16(byte) << 8
            for _ in 0 ..< 8 {
                check = check & 0x8000 != 0 ? check << 1 ^ 0x1021 : check << 1
            }
        }
        header.replaceSubrange(124 ..< 126, with: bigEndian(Int(check), 2))
    }
    func blocks(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [UInt8](repeating: 0, count: (128 - bytes.count % 128) % 128)
    }
    return header + blocks(data) + blocks(resources) + blocks(comment)
}

/**
 `hello.scpt.bin` is a script that AppleScript 1.0 compiled on System
 7.1, as a run-only script. The Script Editor of that system kept a
 script in the resource fork of its file. The file was then made a
 MacBinary file, of the first form, to keep the fork.
 */
@Test func `a MacBinary file of System 7 holds the resource fork`() throws {
    let bytes = try TestData.bytes("forks/hello.scpt.bin")
    #expect(bytes.count == 768)
    let binary = try #require(MacBinary(bytes))
    #expect(binary.dataFork == nil)
    let fork = try #require(binary.resourceFork)
    #expect(fork == 128 ..< 692)

    let file = try #require(ResourceFile(bytes[fork]))
    #expect(file.resources.map(\.typeText) == ["scpt", "WPos"])
    let resource = try #require(file.resources.first)
    #expect(resource.id == 128)
    // The range is a place in the MacBinary file, not in the fork.
    #expect(resource.data == 388 ..< 600)
    #expect(bytes[resource.data].starts(with: "FasdUAS 1.00".utf8))
    #expect(MacBinary.hasHeader(bytes.prefix(128), size: bytes.count))
    #expect(MacBinary.hasHeader(bytes.prefix(4096), size: bytes.count))
}

/** The three forms of the file, with one fork or the two, and with a comment after the forks. */
@Test func `the two forks of a MacBinary file are found in each form`() throws {
    let data = Array("data of the file".utf8)
    let fork = try TestData.bytes("forks/hello.rsrc")
    for form in 1 ... 3 {
        let both = macBinary(data: data, resources: fork, form: form)
        let binary = try #require(MacBinary(both), "form \(form)")
        #expect(try Array(both[#require(binary.dataFork)]) == data)
        #expect(try Array(both[#require(binary.resourceFork)]) == fork)
        #expect(binary.resourceFork?.lowerBound == 256)

        let dataOnly = try #require(MacBinary(macBinary(data: data, form: form)))
        #expect(dataOnly.dataFork == 128 ..< 128 + data.count)
        #expect(dataOnly.resourceFork == nil)

        // A program can leave out the zeros after the last fork.
        let short = Array(both.prefix(256 + fork.count))
        #expect(MacBinary(short)?.resourceFork == 256 ..< 256 + fork.count, "form \(form)")
    }
    let comment = macBinary(data: data, resources: fork, form: 2, comment: Array("a comment of the Finder".utf8))
    #expect(MacBinary(comment)?.resourceFork == 256 ..< 256 + fork.count)
    #expect(MacBinary(Array(comment.dropLast(105))) != nil)
}

/**
 The first form has no magic. So other data is not taken for such a
 file: the bytes that must be zero are zero, the name has a length, a
 form is known, and the sizes of the header are the size of the file.
 */
@Test func `other data is not a MacBinary file`() throws {
    let fork = try TestData.bytes("forks/hello.rsrc")
    let good = macBinary(resources: fork)
    #expect(MacBinary(good) != nil)
    #expect(MacBinary([]) == nil)
    #expect(MacBinary(Array(good.prefix(127))) == nil)
    #expect(try MacBinary(TestData.bytes("demo.scpt")) == nil)
    #expect(MacBinary(fork) == nil)
    #expect(try MacBinary(TestData.bytes("forks/hello.appledouble")) == nil)
    #expect(MacBinary([UInt8](repeating: 0, count: 4096)) == nil)
    // A file with no fork holds nothing.
    #expect(MacBinary(macBinary()) == nil)

    for (offset, value) in [(0, 1), (74, 1), (82, 1), (1, 0), (1, 64), (110, 1), (127, 1)] {
        var bytes = good
        bytes[offset] = UInt8(value)
        #expect(MacBinary(bytes) == nil, "byte \(offset)")
    }
    // The check of MacBinary II is the one of its header: another name makes another check.
    var second = macBinary(resources: fork, form: 2)
    #expect(MacBinary(second) != nil)
    second[2] ^= 0x20
    #expect(MacBinary(second) == nil)
    // The magic of MacBinary III is enough.
    var third = macBinary(resources: fork, form: 3)
    third[124] ^= 0xff
    #expect(MacBinary(third) != nil)

    // The file ends before the end of its last fork, or it has more than its parts.
    #expect(MacBinary(Array(good.dropLast(good.count - 128 - fork.count + 1))) == nil)
    #expect(MacBinary(good + [0]) == nil)
    #expect(!MacBinary.hasHeader(good.prefix(128), size: good.count + 1))
    // Every part that is found is inside the bytes that were given.
    for count in stride(from: 0, to: good.count, by: 7) {
        if let binary = MacBinary(Array(good.prefix(count))) {
            #expect((binary.resourceFork?.upperBound ?? 0) <= count)
        }
    }
}
