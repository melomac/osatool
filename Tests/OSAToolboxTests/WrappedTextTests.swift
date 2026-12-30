import Foundation
@testable import OSAToolbox
import Testing

/** A MacBinary file of the first form, with a data fork and a resource fork. */
private func macBinaryFile(name: String, data: [UInt8], resources: [UInt8] = []) -> [UInt8] {
    var header = [UInt8](repeating: 0, count: 128)
    header[1] = UInt8(name.utf8.count)
    header.replaceSubrange(2 ..< 2 + name.utf8.count, with: name.utf8)
    for (offset, size) in [(83, data.count), (87, resources.count)] {
        for index in 0 ..< 4 {
            header[offset + index] = UInt8(size >> (8 * (3 - index)) & 0xff)
        }
    }
    func blocks(_ part: [UInt8]) -> [UInt8] {
        part + [UInt8](repeating: 0, count: (128 - part.count % 128) % 128)
    }
    return header + blocks(data) + blocks(resources)
}

/** The text of a wrapped file is its data fork, or a TEXT resource: a file that is the text itself has none. */
@Test func `a source text is found in a MacBinary file, in a resource file and in a resource fork`() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wrapped-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func write(_ name: String, _ bytes: [UInt8]) throws -> String {
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url.path
    }
    let text = Array("display dialog \"hi\"\n".utf8)
    let script = Array("// hi\n".utf8)
    let resources = resourceFile([(type: "STR ", id: 1, data: [1, 2]), (type: "TEXT", id: 128, data: text)])

    let binary = try #require(wrappedText(atPath: write("a.bin", macBinaryFile(name: "hello.js", data: script))))
    #expect(binary.name == "hello.js")
    #expect(binary.bytes == script)

    // An empty data fork: the text is a resource of the other fork.
    let forked = try #require(wrappedText(atPath: write("b.bin", macBinaryFile(name: "hello", data: [], resources: resources))))
    #expect(forked.bytes == text)

    let file = try #require(wrappedText(atPath: write("c.rsrc", resources)))
    #expect(file.name == nil)
    #expect(file.bytes == text)

    // The resource fork of a file whose data is something else.
    let path = try write("d.txt", Array("words".utf8))
    try Data(resources).write(to: URL(fileURLWithPath: path + "/..namedfork/rsrc"))
    #expect(wrappedText(atPath: path)?.bytes == text)

    #expect(try wrappedText(atPath: write("e.txt", Array("words".utf8))) == nil)
    #expect(wrappedText(atPath: folder.appendingPathComponent("missing").path) == nil)
}

/** An AppleSingle or an AppleDouble file: the parts that it lists, with `kind` 1 for a data fork and 2 for a resource fork. */
private func appleFile(single: Bool, parts: [(kind: Int, bytes: [UInt8])]) -> [UInt8] {
    func bigEndian(_ value: Int, _ size: Int) -> [UInt8] {
        (0 ..< size).map { UInt8(value >> (8 * (size - 1 - $0)) & 0xff) }
    }
    var bytes: [UInt8] = [0x00, 0x05, 0x16, single ? 0x00 : 0x07, 0x00, 0x02, 0x00, 0x00] + [UInt8](repeating: 0, count: 16) + bigEndian(parts.count, 2)
    var start = 26 + parts.count * 12
    for part in parts {
        bytes += bigEndian(part.kind, 4) + bigEndian(start, 4) + bigEndian(part.bytes.count, 4)
        start += part.bytes.count
    }
    return bytes + parts.flatMap(\.bytes)
}

/** The text of an AppleSingle or an AppleDouble file is its data fork, or a TEXT resource when it has no byte of data. */
@Test func `a source text is found in an AppleSingle and in an AppleDouble file`() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wrapped-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func write(_ name: String, _ bytes: [UInt8]) throws -> String {
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url.path
    }
    let text = Array("display dialog \"hi\"\n".utf8)
    let data = Array("log 1\n".utf8)
    let resources = resourceFile([(type: "TEXT", id: 128, data: text)])

    let single = try #require(wrappedText(atPath: write("a.as", appleFile(single: true, parts: [(1, data), (2, resources)]))))
    #expect(single.bytes == data)
    #expect(single.name == nil)
    // A data fork that is listed with no byte is none: the text is a resource.
    let empty = try #require(wrappedText(atPath: write("b.as", appleFile(single: true, parts: [(1, []), (2, resources)]))))
    #expect(empty.bytes == text)
    let double = try #require(wrappedText(atPath: write("._c", appleFile(single: false, parts: [(2, resources)]))))
    #expect(double.bytes == text)
    // No data and no TEXT resource: nothing.
    let other = resourceFile([(type: "STR ", id: 1, data: [1, 2])])
    #expect(try wrappedText(atPath: write("d.as", appleFile(single: true, parts: [(1, []), (2, other)]))) == nil)
    // A folder is no file.
    #expect(wrappedText(atPath: folder.path) == nil)
}
