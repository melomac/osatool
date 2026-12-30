import Extensions
import Forks
import Foundation
import ImageIO
import Terminology
import Testing
import TestSupport

/**
 Tests of the icon of a file of the classic Mac OS: how it is found
 among the resources of a file, and its PNG picture.

 `aete/Thing.rsrc` has two icons, which `Thing.r` draws: a diamond for
 the application and a sheet of paper for its documents.
 */

/** True for a point of the diamond of `Thing.r`. */
private func isInDiamond(_ x: Int, _ y: Int) -> Bool {
    abs(2 * x - 31) + abs(2 * y - 31) <= 30
}

/** True for a point of the sheet of paper of `Thing.r`. */
private func isInSheet(_ x: Int, _ y: Int) -> Bool {
    (6 ... 25).contains(x) && (2 ... 29).contains(y)
}

/** One value for each point of an icon, row by row. */
private func points<T>(_ value: (Int, Int) -> T) -> [T] {
    (0 ..< 32 * 32).map { value($0 % 32, $0 / 32) }
}

/** One bit for each point, the highest bit of a byte first: the form of a mask. */
private func bits(_ isSet: (Int, Int) -> Bool) -> [UInt8] {
    let set = points(isSet)
    return stride(from: 0, to: set.count, by: 8).map { start in (0 ..< 8).reduce(UInt8(0)) { $0 | (set[start + $1] ? 0x80 >> UInt8($1) : 0) } }
}

/** The icon of the first dictionary that a scan of one file gives. */
private func scannedIcon(_ file: [UInt8], named name: String = "Thing.bin") throws -> ClassicIcon? {
    var icon: ClassicIcon?
    try withFolder([name: file]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty)
        icon = try #require(result.dictionaries.first).icon
    }
    return icon
}

/** A file of the classic Mac OS with words, and with these other resources. */
private func application(type: String = "APPL", _ resources: [(type: String, id: Int, attributes: UInt8, data: [UInt8])]) -> [UInt8] {
    macBinary(name: Array("Thing".utf8), type: type, creator: "thng", resources: resourceFile([("aete", 0, 0, aete("widget", "wdgt"))] + resources))
}

/** The bundle resources that give a file of a type the icon with a number. */
private func bundle(type: String = "APPL", icon: Int) -> [(type: String, id: Int, attributes: UInt8, data: [UInt8])] {
    let lists = Array("ICN#".utf8) + bigEndian(0, 2) + bigEndian(7, 2) + bigEndian(icon, 2) + Array("FREF".utf8) + bigEndian(0, 2) + bigEndian(0, 2) + bigEndian(300, 2)
    return [
        ("BNDL", 128, 0, Array("thng".utf8) + bigEndian(0, 2) + bigEndian(1, 2) + lists),
        ("FREF", 300, 0, Array(type.utf8) + bigEndian(7, 2) + [0]),
    ]
}

/** The CRC-32 of the bytes, as a PNG file has it after each piece. */
private func crc32(_ bytes: [UInt8]) -> UInt32 {
    ~bytes.reduce(UInt32(0xffff_ffff)) { crc, byte in
        (0 ..< 8).reduce(crc ^ UInt32(byte)) { value, _ in value & 1 == 0 ? value >> 1 : value >> 1 ^ 0xedb8_8320 }
    }
}

/** The pieces of a PNG picture: the type and the data of each one. */
private func pieces(_ picture: Data) -> [(type: String, data: [UInt8])] {
    let bytes = [UInt8](picture)
    var result: [(String, [UInt8])] = []
    var position = 8
    while position + 12 <= bytes.count {
        let count = bytes[position ..< position + 4].reduce(0) { $0 << 8 | Int($1) }
        result.append((String(decoding: bytes[position + 4 ..< position + 8], as: UTF8.self), Array(bytes[position + 8 ..< position + 8 + count])))
        position += 12 + count
    }
    return result
}

/** A PNG picture with these pieces, each with a right checksum. */
private func picture(_ pieces: [(type: String, data: [UInt8])]) -> Data {
    Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] + pieces.flatMap { piece in
        let body = Array(piece.type.utf8) + piece.data
        return bigEndian(piece.data.count, 4) + body + bigEndian(Int(crc32(body)), 4)
    })
}

/** What the system draws for a PNG picture: the red, the green, the blue and the opacity of each point, row by row. */
private func drawn(_ picture: Data) throws -> (width: Int, height: Int, points: [[UInt8]]) {
    let source = try #require(CGImageSourceCreateWithData(picture as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    try bytes.withUnsafeMutableBytes { buffer in
        // The context is made outside `#require`: the pointer cannot be marked `unsafe` inside the macro.
        let made = unsafe CGContext(
            data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        let context = try #require(made)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return (image.width, image.height, stride(from: 0, to: bytes.count, by: 4).map { Array(bytes[$0 ..< $0 + 4]) })
}

@Test func `scan finds the icon of an application through its bundle resources`() throws {
    let fork = try TestData.bytes("aete/Thing.rsrc")
    let icon = try #require(try scannedIcon(macBinary(name: Array("Thing 2.1".utf8), type: "APPL", creator: "thng", resources: fork)))
    #expect(icon.mask == points(isInDiamond))
    func color(_ x: Int, _ y: Int) -> UInt8 {
        icon.colors[y * 32 + x]
    }
    // The edge is black, the four parts have a colour each, and the middle is white.
    #expect([color(16, 1), color(8, 12), color(20, 10), color(10, 20), color(20, 20), color(15, 15)] == [255, 35, 5, 210, 185, 0])
    // Where nothing is drawn, the resource has the colour 42, and the icon has none.
    #expect(color(0, 0) == 0 && Set(zip(icon.colors, icon.mask).filter { !$0.1 }.map(\.0)) == [0])

    // A file of another type has the icon of its type: the sheet of paper.
    let sheet = try #require(try scannedIcon(macBinary(name: Array("Paper".utf8), type: "TEXT", creator: "thng", resources: fork)))
    #expect(sheet.mask == points(isInSheet))
    #expect(sheet.colors == points { x, y in !isInSheet(x, y) ? 0 : x == 6 || x == 25 || y == 2 || y == 29 ? 255 : 245 })
    // A resource file tells no type: it is read as an application.
    #expect(try scannedIcon(fork, named: "Thing.rsrc") == icon)
    // A file of a type that the bundle does not name has no icon.
    #expect(try scannedIcon(macBinary(name: Array("Other".utf8), type: "PanL", creator: "thng", resources: fork)) == nil)

    // A bundle is an application of today, and the system has its icon: its dictionary keeps none.
    let information = #"<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.thing</string></dict></plist>"#
    try withFolder(["Thing.app/Contents/Info.plist": Array(information.utf8), "Thing.app/Contents/Resources/Thing.rsrc": fork]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty && result.dictionaries.map(\.name) == ["Thing"])
        #expect(result.dictionaries.map(\.iconPNG) == [nil])
    }
}

@Test func `an icon is read with its mask, in colours or in black and white`() throws {
    let colors = points { x, y in UInt8((x * 7 + y * 13) % 256) }
    let mask = bits { x, _ in x >= 16 }
    let picture = bits { x, y in (x + y) % 2 == 0 }
    let icon = try #require(try scannedIcon(application(bundle(icon: 500) + [("ICN#", 500, 0, picture + mask), ("icl8", 500, 0, colors)])))
    #expect(icon.mask == points { x, _ in x >= 16 })
    #expect(icon.colors == points { x, y in x >= 16 ? UInt8((x * 7 + y * 13) % 256) : 0 })
    #expect(icon == ClassicIcon(colors: colors, mask: mask))

    // With no `icl8` resource, the picture in black and white is the icon: black is the last colour.
    let plain = try #require(try scannedIcon(application(bundle(icon: 500) + [("ICN#", 500, 0, picture + mask)])))
    #expect(plain.mask == icon.mask)
    #expect(plain.colors == points { x, y in x >= 16 && (x + y) % 2 == 0 ? 255 : 0 })
    #expect(plain == ClassicIcon(blackAndWhite: picture, mask: mask))

    // A file with no bundle resources can have an icon of its own, with the number -16455.
    let own = try scannedIcon(application([("ICN#", -16455, 0, picture + mask), ("icl8", -16455, 0, colors)]))
    #expect(own == icon)
    // The icon of the bundle comes before it.
    let both = try scannedIcon(application(bundle(icon: 500) + [("ICN#", 500, 0, picture + mask), ("ICN#", -16455, 0, mask + mask)]))
    #expect(both == plain)
}

@Test func `a file with no icon that can be read gives its words with no icon`() throws {
    let colors = points { _, _ in UInt8(35) }
    let mask = bits { _, _ in true }
    let icon: [(type: String, id: Int, attributes: UInt8, data: [UInt8])] = [("ICN#", 500, 0, mask + mask), ("icl8", 500, 0, colors)]
    #expect(try scannedIcon(application(bundle(icon: 500) + icon)) != nil)
    // No resource names the icon, or the resources name an icon that is not there, or one for another type.
    #expect(try scannedIcon(application(icon)) == nil)
    #expect(try scannedIcon(application(bundle(icon: 501) + icon)) == nil)
    #expect(try scannedIcon(application(bundle(type: "TEXT", icon: 500) + icon)) == nil)
    // Nothing is drawn: no point is in the mask.
    #expect(try scannedIcon(application(bundle(icon: 500) + [("ICN#", 500, 0, mask + bits { _, _ in false }), ("icl8", 500, 0, colors)])) == nil)
    // The mask is in the compressed form of System 7, or it is cut.
    let compressed: [UInt8] = [0xa8, 0x9f, 0x65, 0x72] + [UInt8](repeating: 0, count: 252)
    #expect(try scannedIcon(application(bundle(icon: 500) + [("ICN#", 500, 1, compressed), ("icl8", 500, 0, colors)])) == nil)
    #expect(try scannedIcon(application(bundle(icon: 500) + [("ICN#", 500, 0, Array((mask + mask).dropLast())), ("icl8", 500, 0, colors)])) == nil)
    // The colours are compressed or cut: the icon is in black and white.
    let plain = ClassicIcon(blackAndWhite: mask, mask: mask)
    #expect(try scannedIcon(application(bundle(icon: 500) + [("ICN#", 500, 0, mask + mask), ("icl8", 500, 1, [0xa8, 0x9f, 0x65, 0x72] + colors.dropFirst(4))])) == plain)
    #expect(try scannedIcon(application(bundle(icon: 500) + [("ICN#", 500, 0, mask + mask), ("icl8", 500, 0, Array(colors.dropLast()))])) == plain)
    // The bundle resource stops inside a list.
    var cut = bundle(icon: 500)
    cut[0].data.removeLast(3)
    #expect(try scannedIcon(application(cut + icon)) == nil)
    // A size that is not the size of an icon gives none.
    #expect(ClassicIcon(colors: colors.dropLast(), mask: mask) == nil && ClassicIcon(colors: colors, mask: mask + [0]) == nil)
}

@Test func `the words of a plug-in have the icon and the creator of its application`() throws {
    let colors = points { _, _ in UInt8(210) }
    let mask = bits { x, y in x > y }
    let icon: [(type: String, id: Int, attributes: UInt8, data: [UInt8])] = bundle(icon: 500) + [("ICN#", 500, 0, mask + mask), ("icl8", 500, 0, colors)]
    let other = bundle(type: "PanL", icon: 600) + [("ICN#", 600, 0, mask + mask)]
    func panel(_ word: String, _ code: String) -> [UInt8] {
        macBinary(name: Array("Panel".utf8), type: "PanL", creator: "thng", resources: resourceFile([("aete", 0, 0, aete(word, code))] + other))
    }
    try withFolder([
        // An application with words, and one that has its words in a plug-in only.
        "Thing Folder/Thing 2.1.bin": application(icon),
        "Thing Folder/Plugins/Panel.bin": panel("polisher", "plsh"),
        "Bare Folder/Bare.bin": macBinary(name: Array("Bare".utf8), type: "APPL", creator: "thng", resources: resourceFile(icon)),
        "Bare Folder/Panel.bin": panel("loose", "loos"),
        // A plug-in with no application around it keeps the icon of its own type.
        "Alone/Panel.bin": panel("alone", "alon"),
    ]) { folder in
        let result = scanTerminology(paths: [folder])
        #expect(result.problems.isEmpty)
        #expect(result.dictionaries.map(\.name) == ["Bare", "Panel", "Thing"])
        #expect(result.dictionaries.map(\.creator) == ["thng", Code4(), "thng"])
        let ofApplication = ClassicIcon(colors: colors, mask: mask)
        #expect(result.dictionaries.map(\.icon) == [ofApplication, ClassicIcon(blackAndWhite: mask, mask: mask), ofApplication])
        #expect(result.dictionaries.map(\.terms) == [["loos": "loose"], ["alon": "alone"], ["wdgt": "widget", "plsh": "polisher"]])
    }
}

@Test func `an icon is a PNG picture that the system draws with the colours of the classic Mac OS`() throws {
    let fork = try TestData.bytes("aete/Thing.rsrc")
    let icon = try #require(try scannedIcon(fork, named: "Thing.rsrc"))
    let picture = try icon.png()
    #expect(picture.count < 400 && picture.count <= ClassicIcon.maximumPNGSize)
    // The pieces of the picture: 32 by 32 points, each with its red, its green, its blue and its opacity.
    #expect(pieces(picture).map(\.type) == ["IHDR", "IDAT", "IEND"])
    #expect(pieces(picture)[0].data == [0, 0, 0, 32, 0, 0, 0, 32, 8, 6, 0, 0, 0])
    // The picture of an icon is always the same, and it gives the icon back.
    #expect(try icon.png() == picture)
    #expect(ClassicIcon(png: picture) == icon)

    let image = try drawn(picture)
    #expect(image.width == 32 && image.height == 32)
    func point(_ x: Int, _ y: Int) -> [UInt8] {
        image.points[y * 32 + x]
    }
    // Black, red, yellow, blue, green and white, and nothing at a corner.
    #expect([point(16, 1), point(8, 12), point(20, 10)] == [[0, 0, 0, 255], [255, 0, 0, 255], [255, 255, 0, 255]])
    #expect([point(10, 20), point(20, 20), point(15, 15)] == [[0, 0, 255, 255], [0, 255, 0, 255], [255, 255, 255, 255]])
    #expect(point(0, 0) == [0, 0, 0, 0])
    #expect(image.points.map { $0[3] == 255 } == points(isInDiamond))

    // The reds and the greys of the system, which are not in the cube of 6 by 6 by 6 colours.
    let ramps = try #require(ClassicIcon(colors: points { x, _ in [215, 224, 225, 235, 245, 254, 36, 214][x / 4] }, mask: bits { _, _ in true }))
    let shades = try drawn(try ramps.png()).points
    #expect([0, 4, 8, 12, 16, 20].map { shades[$0] } == [[238, 0, 0, 255], [17, 0, 0, 255], [0, 238, 0, 255], [0, 0, 238, 255], [238, 238, 238, 255], [17, 17, 17, 255]])
    #expect([24, 28].map { shades[$0] } == [[204, 255, 255, 255], [0, 0, 51, 255]])

    // An icon with every colour, in no order, is the largest picture. Some of its points are not drawn.
    var state: UInt32 = 1
    let noise = (0 ..< 32 * 32).map { index in
        state = state &* 1_103_515_245 &+ 12345
        return index < 256 ? UInt8(index) : UInt8(truncatingIfNeeded: state >> 16)
    }
    let all = try #require(ClassicIcon(colors: noise, mask: bits { _, y in y < 31 }))
    #expect(Set(all.colors).count == 256 && all.mask.contains(false))
    let large = try all.png()
    #expect(large.count > 1500 && large.count <= ClassicIcon.maximumPNGSize && ClassicIcon(png: large) == all)
}

@Test func `only a picture that the tool wrote is read as an icon`() throws {
    let colors = points { x, y in UInt8(x < 16 ? 35 : y < 16 ? 5 : 210) }
    let icon = try #require(ClassicIcon(colors: colors, mask: bits { x, y in x != y }))
    let written = try icon.png()
    let parts = pieces(written)
    #expect(picture(parts) == written && ClassicIcon(png: written) == icon)

    func changed(_ index: Int, _ data: [UInt8]) -> Data {
        var parts = parts
        parts[index].data = data
        return picture(parts)
    }
    // A byte that is changed, with the checksum that was there.
    var damaged = written
    damaged[40] ^= 1
    #expect(ClassicIcon(png: damaged) == nil)
    // Another size, or points with no opacity.
    #expect(ClassicIcon(png: changed(0, [0, 0, 0, 32, 0, 0, 0, 33, 8, 6, 0, 0, 0])) == nil)
    #expect(ClassicIcon(png: changed(0, [0, 0, 0, 32, 0, 0, 0, 32, 8, 2, 0, 0, 0])) == nil)
    // A piece more, a piece less, and bytes after the end.
    #expect(ClassicIcon(png: picture(parts.dropLast() + [("tEXt", Array("Comment\u{0}x".utf8))] + parts.suffix(1))) == nil)
    #expect(ClassicIcon(png: picture(parts.prefix(2) + parts.suffix(2))) == nil)
    #expect(ClassicIcon(png: picture(Array(parts.dropLast()))) == nil)
    #expect(ClassicIcon(png: written + [0]) == nil)
    #expect(ClassicIcon(png: Data()) == nil && ClassicIcon(png: written.prefix(60)) == nil)

    /** The picture with other points: a zlib stream of these bytes. */
    func withRows(_ bytes: [UInt8]) throws -> Data {
        try changed(1, [UInt8](Data(bytes).zlibCompressed()))
    }
    let rows = try [UInt8](Data(parts[1].data).zlibDecompressed())
    #expect(rows.count == 32 * 129)
    #expect(try ClassicIcon(png: withRows(rows)) == icon)
    // The first point is not drawn, and the second one is red.
    #expect(rows.prefix(9) == [0, 0, 0, 0, 0, 255, 0, 0, 255])
    func withPoint(_ index: Int, _ point: [UInt8]) throws -> Data {
        var rows = rows
        rows.replaceSubrange(1 + 4 * index ..< 5 + 4 * index, with: point)
        return try withRows(rows)
    }
    #expect(try ClassicIcon(png: withPoint(1, [255, 255, 0, 255])) != icon && ClassicIcon(png: withPoint(1, [255, 255, 0, 255])) != nil)
    // A colour that the classic Mac OS has not, a point that is half drawn, a colour where nothing is drawn.
    #expect(try ClassicIcon(png: withPoint(1, [255, 0, 1, 255])) == nil)
    #expect(try ClassicIcon(png: withPoint(1, [255, 0, 0, 128])) == nil)
    #expect(try ClassicIcon(png: withPoint(0, [255, 0, 0, 0])) == nil)
    // A row with a filter, a row less, a row more.
    #expect(try ClassicIcon(png: withRows([1] + rows.dropFirst())) == nil)
    #expect(try ClassicIcon(png: withRows(Array(rows.dropLast(129)))) == nil)
    #expect(try ClassicIcon(png: withRows(rows + rows.suffix(129))) == nil)
    // Nothing is drawn.
    #expect(try ClassicIcon(png: withRows([UInt8](repeating: 0, count: rows.count))) == nil)
    // A picture that is larger than any icon.
    #expect(ClassicIcon(png: picture(parts.prefix(1) + [("IDAT", parts[1].data + [UInt8](repeating: 0, count: 8192))] + parts.suffix(1))) == nil)
}

@Test func `store keeps the icon of a dictionary as a PNG picture`() throws {
    var dictionary = ScriptingDictionary(name: "Thing")
    dictionary.terms = ["wdgt": "widget"]
    dictionary.creator = "thng"
    dictionary.icon = ClassicIcon(colors: points { x, _ in UInt8(x) }, mask: bits { x, y in x + y < 40 })
    let written = TerminologyStore(system: "test system", dictionaries: [dictionary]).data()
    let text = String(decoding: written, as: UTF8.self)
    let picture = try #require(dictionary.icon).png()
    #expect(text.contains("\"creator\": \"thng\",\n      \"icon\": \"\(picture.base64EncodedString())\",\n"))

    let read = try TerminologyStore(data: written)
    #expect(read.dictionaries.map(\.icon) == [dictionary.icon])
    #expect(read.data() == written)
    // The compact form and the compressed form keep it too.
    let compact = try TerminologyStore(data: TerminologyStore(data: written).data(compact: true))
    #expect(compact.dictionaries.map(\.icon) == [dictionary.icon])

    // An icon that is no picture of the tool is left out, and the words are kept.
    let long = String(repeating: "A", count: 4 * ClassicIcon.maximumPNGSize)
    for icon in ["not base64 !", Data("text".utf8).base64EncodedString(), Data(picture.dropLast()).base64EncodedString(), long] {
        let other = try TerminologyStore(data: Data(text.replacingOccurrences(of: picture.base64EncodedString(), with: icon).utf8))
        #expect(other.dictionaries.map(\.icon) == [nil])
        #expect(other.dictionaries.map(\.terms) == [["wdgt": "widget"]])
        #expect(!String(decoding: other.data(), as: UTF8.self).contains("\"icon\""))
    }

    // A dictionary that is merged keeps its icon, or takes the one of the other.
    var first = ScriptingDictionary(name: "Thing")
    first.merge(dictionary)
    #expect(first.icon == dictionary.icon)
    var second = dictionary
    second.icon = ClassicIcon(blackAndWhite: bits { _, _ in true }, mask: bits { _, _ in true })
    dictionary.merge(second)
    #expect(dictionary.icon != second.icon && dictionary.icon != nil)
}
