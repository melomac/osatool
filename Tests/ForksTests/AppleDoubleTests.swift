@testable import Forks
import Testing
import TestSupport

/**
 `hello.appledouble` is the file `__MACOSX/._hello.scpt` of an archive
 that `ditto` made for a script kept in a resource fork (see
 `Scripts/update-forks.sh`). It has two parts: the Finder information,
 and the resource fork. The fork is the one of `hello.rsrc`.
 */
@Test func `the AppleDouble file of an archive holds the resource fork`() throws {
    let bytes = try TestData.bytes("forks/hello.appledouble")
    let double = try #require(AppleDouble(bytes))
    #expect(!double.isSingle)
    #expect(double.entries.map(\.kind) == [9, 2])
    #expect(double.dataFork == nil)
    let fork = try #require(double.resourceFork)
    #expect(try Array(bytes[fork]) == TestData.bytes("forks/hello.rsrc"))

    let file = try #require(ResourceFile(bytes[fork]))
    let resource = try #require(file.resources.first)
    #expect(resource.typeText == "scpt")
    #expect(resource.id == 128)
    // The range is a place in the AppleDouble file, not in the fork.
    #expect(resource.data.lowerBound == fork.lowerBound + 260)
    #expect(bytes[resource.data].starts(with: "FasdUAS ".utf8))
}

/** An AppleSingle file has the same layout, another magic, and the data fork as one more part. */
@Test func `an AppleSingle file holds the data fork too`() throws {
    let fork = try TestData.bytes("forks/hello.rsrc")
    let data = Array("data of the file".utf8)
    let start = 26 + 2 * 12
    var bytes: [UInt8] = [0x00, 0x05, 0x16, 0x00, 0x00, 0x02, 0x00, 0x00] + [UInt8](repeating: 0, count: 16) + bigEndian(2, 2)
    bytes += bigEndian(1, 4) + bigEndian(start, 4) + bigEndian(data.count, 4)
    bytes += bigEndian(2, 4) + bigEndian(start + data.count, 4) + bigEndian(fork.count, 4)
    bytes += data + fork
    let single = try #require(AppleDouble(bytes))
    #expect(single.isSingle)
    #expect(try Array(bytes[#require(single.dataFork)]) == data)
    #expect(try Array(bytes[#require(single.resourceFork)]) == fork)
}

/** A part whose bytes are not all inside the file is left out. Other data is not such a file. */
@Test func `a part of an AppleDouble file is read only when it is all there`() throws {
    let good = try TestData.bytes("forks/hello.appledouble")
    #expect(AppleDouble([]) == nil)
    #expect(AppleDouble(Array(good.prefix(25))) == nil)
    #expect(try AppleDouble(TestData.bytes("demo.scpt")) == nil)
    #expect(try AppleDouble(TestData.bytes("forks/hello.rsrc")) == nil)
    // The fork is the last part: a file that is cut has only the Finder information.
    #expect(AppleDouble(Array(good.dropLast()))?.entries.map(\.kind) == [9])
    // The header says two parts, and the file ends inside the list.
    #expect(AppleDouble(Array(good.prefix(40)))?.entries.isEmpty == true)
    for count in 0 ..< 130 {
        for entry in AppleDouble(Array(good.prefix(count)))?.entries ?? [] {
            #expect(entry.data.upperBound <= count)
        }
    }
}
