import Extensions
@testable import Forks
import Testing
import TestSupport

/** The bytes of a number, the high byte first. */
func bigEndian(_ value: Int, _ width: Int) -> [UInt8] {
    (0 ..< width).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

/**
 Makes a resource file as the system lays it out: a header of 256
 bytes, the data, then the map with its three lists.

 - `resources`: for each one, its type, its number, the bytes of its
   name and its data. Resources of one type are given one after the
   other.
 */
func resourceFile(_ resources: [(type: String, id: Int, name: [UInt8]?, data: [UInt8])]) -> [UInt8] {
    var data: [UInt8] = []
    var names: [UInt8] = []
    var types: [(type: String, references: [UInt8])] = []
    for resource in resources {
        var reference = bigEndian(resource.id, 2)
        if let name = resource.name {
            reference += bigEndian(names.count, 2)
            names += [UInt8(name.count)] + name
        } else {
            reference += [0xff, 0xff]
        }
        reference += [0] + bigEndian(data.count, 3) + [0, 0, 0, 0]
        data += bigEndian(resource.data.count, 4) + resource.data
        if types.last?.type == resource.type {
            types[types.count - 1].references += reference
        } else {
            types.append((resource.type, reference))
        }
    }
    // The list of types: its count, then eight bytes for each type. The lists of references follow it.
    var typeList = bigEndian(types.count - 1, 2)
    var references: [UInt8] = []
    for type in types {
        typeList += Array(type.type.utf8) + bigEndian(type.references.count / 12 - 1, 2) + bigEndian(2 + types.count * 8 + references.count, 2)
        references += type.references
    }
    let lists = typeList + references
    let mapLength = 28 + lists.count + names.count
    let header = bigEndian(256, 4) + bigEndian(256 + data.count, 4) + bigEndian(data.count, 4) + bigEndian(mapLength, 4)
    let map = header + [UInt8](repeating: 0, count: 8) + bigEndian(28, 2) + bigEndian(28 + lists.count, 2) + lists + names
    return header + [UInt8](repeating: 0, count: 240) + data + map
}

/**
 `osacompile -r scpt:128` writes an empty file with the script in its
 resource fork. `hello.rsrc` is this fork, kept as a file (see
 `Scripts/update-forks.sh`). The fork has one resource, and its data is
 a compiled script from its magic to its trailer.
 */
@Test func `the resource fork that osacompile writes has the script as its resource scpt 128`() throws {
    let bytes = try TestData.bytes("forks/hello.rsrc")
    let file = try #require(ResourceFile(bytes[...]))
    #expect(!file.isCut)
    let resource = try #require(file.resources.first)
    #expect(file.resources.count == 1)
    #expect(resource.type == Array("scpt".utf8))
    #expect(resource.typeText == "scpt")
    #expect(resource.id == 128)
    #expect(resource.name == nil)
    #expect(!resource.isCompressed)
    // The data starts after the header of 256 bytes and the four bytes of its size.
    #expect(resource.data.lowerBound == 260)
    #expect(bytes[resource.data].starts(with: "FasdUAS 1.101.10".utf8))
    #expect(bytes[resource.data].suffix(4).elementsEqual([0xfa, 0xde, 0xde, 0xad]))
}

/**
 A map has one list of references for each type. A resource has a
 number with a sign, and it can have a name, in MacRoman.
 */
@Test func `types, numbers and names are read from the map`() throws {
    let bytes = resourceFile([
        (type: "scpt", id: 128, name: nil, data: [1, 2, 3]),
        (type: "scpt", id: -2, name: Array("caf".utf8) + [0x8e], data: []),
        (type: "aete", id: 0, name: Array("second".utf8), data: [9]),
    ])
    let file = try #require(ResourceFile(bytes[...]))
    #expect(file.resources.map(\.typeText) == ["scpt", "scpt", "aete"])
    #expect(file.resources.map(\.id) == [128, -2, 0])
    // The name is not UTF-8: its last byte is the letter é of MacRoman.
    #expect(file.resources.map(\.name) == [nil, "café", "second"])
    #expect(file.resources.map { Array(bytes[$0.data]) } == [[1, 2, 3], [], [9]])

    // The ranges are places in the array that the slice comes from.
    let padded = [UInt8](repeating: 0xee, count: 7) + bytes
    let moved = try #require(ResourceFile(padded[7...]))
    #expect(moved.resources.map { Array(padded[$0.data]) } == [[1, 2, 3], [], [9]])

    // A file with no resource: the number of types, minus one, is ffff.
    let empty = try #require(ResourceFile(resourceFile([])[...]))
    #expect(empty.resources.isEmpty)
}

/**
 The name of a resource is made with the text of its type:
 `scpt:128`. A type with a byte that would change how the name is read
 is written as a number.
 */
@Test func `a type that would not read as one word is written in hexadecimal`() {
    func text(_ type: [UInt8]) -> String {
        Resource(type: type, id: 0, name: nil, attributes: 0, data: 0 ..< 0).typeText
    }
    #expect(text(Array("STR#".utf8)) == "STR#")
    #expect(text([0x73, 0x69, 0x7a, 0x8e]) == "sizé")
    #expect(text(Array("TEXT".utf8)) == "TEXT")
    #expect(text(Array("to  ".utf8)) == "0x746f2020")
    #expect(text(Array("a:b/".utf8)) == "0x613a622f")
    #expect(text([0, 0, 0, 1]) == "0x00000001")
}

/** Data that is not a resource file: its header does not tell two areas inside the file. */
@Test func `data without a header of a resource file is refused`() throws {
    #expect(ResourceFile([UInt8]()[...]) == nil)
    #expect(ResourceFile([UInt8](repeating: 0, count: 15)[...]) == nil)
    #expect(ResourceFile([UInt8](repeating: 0, count: 4096)[...]) == nil)
    #expect(try ResourceFile(TestData.bytes("demo.scpt")[...]) == nil)

    let good = try TestData.bytes("forks/hello.rsrc")
    #expect(ResourceFile.hasHeader(good.prefix(16), size: good.count))
    // The same header, for a file that is cut: the map would end after the file.
    #expect(!ResourceFile.hasHeader(good.prefix(16), size: good.count - 1))
    #expect(!ResourceFile.hasHeader(good.prefix(15), size: good.count))
    // The data and the map share bytes.
    var shared = good
    shared.replaceSubrange(4 ..< 8, with: bigEndian(300, 4))
    #expect(ResourceFile(shared[...]) == nil)
    // A map that is too small to have its lists.
    var small = good
    small.replaceSubrange(12 ..< 16, with: bigEndian(29, 4))
    #expect(ResourceFile(small[...]) == nil)
}

/**
 A resource whose data is not all inside the file is left out, and the
 other resources are still read. A compressed resource is told: its
 bytes are not its content.
 */
@Test func `a resource is read only when its data is all there`() throws {
    var bytes = resourceFile([
        (type: "scpt", id: 1, name: nil, data: [1, 2, 3]),
        (type: "scpt", id: 2, name: nil, data: [4, 5]),
    ])
    // The size of the first resource is now more than the file has.
    bytes.replaceSubrange(256 ..< 260, with: bigEndian(0x00ff_ffff, 4))
    let file = try #require(ResourceFile(bytes[...]))
    #expect(file.resources.map(\.id) == [2])

    // The attributes are the fifth byte of a reference: the first reference is 12 bytes after the list of types.
    var compressed = resourceFile([(type: "scpt", id: 1, name: nil, data: [1, 2, 3])])
    let map = 256 + 7
    compressed[map + 28 + 10 + 4] = 1
    #expect(try #require(ResourceFile(compressed[...])).resources.first?.isCompressed == true)
}

/**
 A map can give the same list of references to every type. A small
 file would then have thousands of millions of resources. The reader
 stops at `maximumReferences`, and says so.
 */
@Test func `a map whose types share one list of references is cut`() throws {
    let types = 700
    let references = 100
    // The list of types, then one list of 100 references that every type names.
    var typeList = bigEndian(types - 1, 2)
    for _ in 0 ..< types {
        typeList += Array("scpt".utf8) + bigEndian(references - 1, 2) + bigEndian(2 + types * 8, 2)
    }
    var list: [UInt8] = []
    for id in 0 ..< references {
        list += bigEndian(id, 2) + [0xff, 0xff, 0, 0, 0, 0, 0, 0, 0, 0]
    }
    let data = bigEndian(1, 4) + [0x2a]
    let lists = typeList + list
    let header = bigEndian(256, 4) + bigEndian(256 + data.count, 4) + bigEndian(data.count, 4) + bigEndian(28 + lists.count, 4)
    let bytes = header + [UInt8](repeating: 0, count: 240) + data + header + [UInt8](repeating: 0, count: 8) + bigEndian(28, 2) + bigEndian(28 + lists.count, 2) + lists
    let file = try #require(ResourceFile(bytes[...]))
    #expect(file.isCut)
    #expect(file.resources.count == ResourceFile.maximumReferences)
}

/**
 Anyone can write a resource file. Whatever the bytes are, the reader
 gives resources whose data is inside the bytes, or nothing: it never
 reads past the end.
 */
@Test func `a damaged resource file is read without a fault`() throws {
    let good = try TestData.bytes("forks/hello.rsrc")
    func check(_ bytes: [UInt8]) {
        guard let file = ResourceFile(bytes[...]) else {
            return
        }
        for resource in file.resources {
            #expect(resource.data.lowerBound >= 0 && resource.data.upperBound <= bytes.count)
        }
    }
    for count in 0 ..< good.count {
        check(Array(good.prefix(count)))
    }
    // Every byte of the header and of the map, with three other values.
    let map = good.count - 50
    for index in Array(0 ..< 16) + Array(map ..< good.count) {
        for value: UInt8 in [0x00, 0x7f, 0xff] {
            var changed = good
            changed[index] = value
            check(changed)
        }
    }
}
