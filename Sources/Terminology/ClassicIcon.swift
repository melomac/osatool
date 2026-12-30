import Extensions
import Forks
import Foundation

/**
 The icon of a file of the classic Mac OS, as the Finder draws it on a
 screen of 256 colours: 32 by 32 points, each one with a colour of the
 system or with nothing.

 ```
 icl8    1024 bytes    one byte for each point, row by row: the number of a colour
 ICN#     256 bytes    two pictures of one bit for each point: the icon in black
                       and white, then its mask
 ```

 **Which icon:** A file can hold many icons: its own, and one for each
 kind of document. The `BNDL` resource of an application tells which
 is which, through its `FREF` resources:

 ```
 FREF 128    type APPL, icon 0     ┐
 BNDL 128    ICN#: icon 0 → 128    ┴→  icl8 128 and ICN# 128
 ```

 A file with no such resources can have an icon of its own, which has
 the number -16455.

 **A dictionary keeps it**, so that a program can show the application
 of an old dictionary, which is on no Mac of today. The dictionary and
 the saved file keep the icon as a PNG picture: see `png()`.
 */
package struct ClassicIcon: Equatable, Sendable {
    /** The side of the picture, in points. */
    package static let side = 32
    /** The number of an icon that a file has for itself (`kCustomIconResource`). */
    static let customIconNumber = -16455

    /** The number of the colour of each point, row by row: see `classicColors`. A point that is not drawn has 0. */
    package private(set) var colors: [UInt8]
    /** True for each point that is drawn. */
    package private(set) var mask: [Bool]

    /**
     Makes an icon from the data of its two resources.

     - `colors`: 1024 bytes, as an `icl8` resource has them.
     - `mask`: 128 bytes, one bit for each point: the second half of an
       `ICN#` resource.
     - Returns: `nil` when a size is another one, or when no point is drawn.
     */
    package init?(colors: some Collection<UInt8>, mask: some Collection<UInt8>) {
        let count = Self.side * Self.side
        guard colors.count == count, mask.count == count / 8 else {
            return nil
        }
        let drawn = mask.bits
        guard drawn.contains(true) else {
            return nil
        }
        self.mask = drawn
        self.colors = zip(colors, drawn).map { $1 ? $0 : 0 }
    }

    /**
     Makes an icon in black and white, for a file that has no `icl8`
     resource.

     - `picture`, `mask`: 128 bytes each, one bit for each point: the
       two halves of an `ICN#` resource.
     */
    package init?(blackAndWhite picture: some Collection<UInt8>, mask: some Collection<UInt8>) {
        guard picture.count == Self.side * Self.side / 8 else {
            return nil
        }
        // The first colour of the system is white, and the last one is black.
        self.init(colors: picture.bits.map { $0 ? 255 : 0 }, mask: mask)
    }

    /**
     Finds the icon of a file among its resources.

     - `bytes`: the bytes that `file` was read from.
     - `type`: the type of the file, or `nil` for a file that does not
       tell it: such a file is read as an application.
     - Returns: `nil` when the file has no icon for its type, or when
       the icon is in the compressed form of System 7.
     */
    package init?(of file: ResourceFile, in bytes: [UInt8], type: Code4?) {
        /** The data of a resource, or `nil` when the file has none with this type and number, or when it is compressed. */
        func data(_ type: String, _ number: Int) -> ArraySlice<UInt8>? {
            guard
                let resource = file.resources.first(where: { $0.id == number && $0.type.elementsEqual(type.utf8) }),
                resource.data.lowerBound >= 0, resource.data.upperBound <= bytes.count
            else {
                return nil
            }
            let data = bytes[resource.data]
            return resource.isCompressed && data.starts(with: ResourceTerminology.compressedSignature) ? nil : data
        }
        var numbers: [Int] = []
        for bundle in file.resources where bundle.type.elementsEqual("BNDL".utf8) {
            guard let lists = data("BNDL", bundle.id).flatMap(Self.bundleLists) else {
                continue
            }
            // The `FREF` resource of the type of the file names an icon of the bundle.
            for reference in lists.references.values.sorted() {
                guard let found = data("FREF", reference), found.count >= 6, Code4(bytes: found.prefix(4)) == type ?? "APPL" else {
                    continue
                }
                let local = Array(found.dropFirst(4).prefix(2)).signed
                if let number = lists.icons[local] {
                    numbers.append(number)
                }
            }
        }
        for number in numbers + [Self.customIconNumber] {
            guard let pictures = data("ICN#", number), pictures.count >= Self.side * Self.side / 4 else {
                continue
            }
            let half = Self.side * Self.side / 8
            let mask = pictures.dropFirst(half).prefix(half)
            let colored = data("icl8", number).flatMap { ClassicIcon(colors: $0, mask: mask) }
            if let icon = colored ?? ClassicIcon(blackAndWhite: pictures.prefix(half), mask: mask) {
                self = icon
                return
            }
        }
        return nil
    }

    /**
     Reads a `BNDL` resource: for each icon and each `FREF` resource of
     the bundle, its number in the bundle and the number of its
     resource.

     ```
     4 bytes    the creator
     2 bytes    a version
     2 bytes    the number of lists, less one
     each list:
       4 bytes  the type of the resources: ICN# or FREF
       2 bytes  the number of entries, less one
       each entry: 2 bytes, the number in the bundle; 2 bytes, the number of the resource
     ```

     - Returns: `nil` when the data stops inside a list.
     */
    static func bundleLists(_ data: ArraySlice<UInt8>) -> (icons: [Int: Int], references: [Int: Int])? {
        let bytes = Array(data)
        var position = 6
        func number() -> Int? {
            guard position + 2 <= bytes.count else {
                return nil
            }
            defer { position += 2 }
            return Array(bytes[position ..< position + 2]).signed
        }
        guard let last = number(), last >= -1 else {
            return nil
        }
        var icons: [Int: Int] = [:]
        var references: [Int: Int] = [:]
        for _ in 0 ..< last + 1 {
            guard position + 4 <= bytes.count else {
                return nil
            }
            let type = Array(bytes[position ..< position + 4])
            position += 4
            guard let lastEntry = number(), lastEntry >= -1 else {
                return nil
            }
            for _ in 0 ..< lastEntry + 1 {
                guard let local = number(), let resource = number() else {
                    return nil
                }
                if type.elementsEqual("ICN#".utf8), icons[local] == nil {
                    icons[local] = resource
                } else if type.elementsEqual("FREF".utf8), references[local] == nil {
                    references[local] = resource
                }
            }
        }
        return (icons, references)
    }
}

// MARK: - The colours

/**
 The 256 colours of the classic Mac OS, each with its red, its green
 and its blue: the colour table 8 of the system. An `icl8` resource has
 the number of a colour for each point.

 ```
   0 … 214    6 × 6 × 6 colours: each of red, green and blue is FF, CC, 99, 66, 33 or 00.
              White is the first one. Black would be the last one, and it is left out.
 215 … 224    ten reds: EE, DD, BB, AA, 88, 77, 55, 44, 22, 11
 225 … 234    ten greens
 235 … 244    ten blues
 245 … 254    ten greys
 255          black
 ```
 */
let classicColors: [[UInt8]] = {
    let levels: [UInt8] = [0xff, 0xcc, 0x99, 0x66, 0x33, 0x00]
    var colors: [[UInt8]] = []
    for red in levels {
        for green in levels {
            for blue in levels {
                colors.append([red, green, blue])
            }
        }
    }
    colors.removeLast()
    let ramp: [UInt8] = [0xee, 0xdd, 0xbb, 0xaa, 0x88, 0x77, 0x55, 0x44, 0x22, 0x11]
    colors += ramp.map { [$0, 0, 0] } + ramp.map { [0, $0, 0] } + ramp.map { [0, 0, $0] } + ramp.map { [$0, $0, $0] }
    colors.append([0, 0, 0])
    return colors
}()

/** The number of each colour of `classicColors`. */
private let classicColorNumbers: [[UInt8]: UInt8] = Dictionary(uniqueKeysWithValues: classicColors.enumerated().map { ($0.element, UInt8($0.offset)) })

// MARK: - The PNG picture

package extension ClassicIcon {
    /** The first bytes of every PNG file. */
    private static let signature: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
    /** The header of the picture: 32 by 32 points, each with 8 bits of red, of green, of blue and of opacity. */
    private static let header: [UInt8] = [0, 0, 0, UInt8(side), 0, 0, 0, UInt8(side), 8, 6, 0, 0, 0]
    /** How many bytes the points of the picture take: each row starts with one byte, its filter. */
    private static let pointsSize = side * (1 + 4 * side)
    /** No picture that `png()` writes is larger, in bytes. */
    static let maximumPNGSize = 8192

    /**
     The icon as a PNG picture: the form that the saved file has, and
     that any program draws.

     ```
     IHDR    32 by 32 points, each with its red, its green, its blue and its opacity
     IDAT    the points, row by row, as a zlib stream:
               FF 00 00 FF    a point that is drawn, here in red
               00 00 00 00    a point that is not drawn
     IEND
     ```

     An icon takes about 300 to 600 bytes, where the two resources take
     1152. A picture with a palette would be smaller by one sixth, but
     a palette has 256 colours at most, and an icon can have the 256
     colours of the system and points that are not drawn.

     - Throws: when Foundation cannot compress the points.
     */
    func png() throws -> Data {
        var points: [UInt8] = []
        points.reserveCapacity(Self.pointsSize)
        for row in 0 ..< Self.side {
            // Each row starts with its filter: none.
            points.append(0)
            for index in row * Self.side ..< (row + 1) * Self.side {
                points += self.mask[index] ? classicColors[Int(self.colors[index])] + [255] : [0, 0, 0, 0]
            }
        }
        func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
            let body = Array(type.utf8) + data
            return UInt32(data.count).bigEndianBytes + body + body.crc32.bigEndianBytes
        }
        let stream = try [UInt8](Data(points).zlibCompressed())
        return Data(Self.signature + chunk("IHDR", Self.header) + chunk("IDAT", stream) + chunk("IEND", []))
    }

    /**
     Reads a picture that `png()` wrote, and nothing else.

     A saved file can be written by anyone, and a program gives the
     picture to the system to draw it. So the picture is read here
     first, piece by piece, and it is written again for the program:
     what the system gets is always a picture of this tool.

     - Returns: `nil` for any other PNG picture: another size, another
       kind of colour, a colour that the classic Mac OS has not, a
       point that is half drawn, a piece more, a checksum that is
       wrong.
     */
    init?(png: Data) {
        let bytes = [UInt8](png)
        guard bytes.count <= Self.maximumPNGSize, bytes.starts(with: Self.signature) else {
            return nil
        }
        var position = Self.signature.count
        /** The data of the next piece, which must have this type and a right checksum. */
        func chunk(_ type: String) -> [UInt8]? {
            guard position + 8 <= bytes.count else {
                return nil
            }
            let count = Int(bytes[position ..< position + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            let end = position + 8 + count
            guard count <= bytes.count, end + 4 <= bytes.count, bytes[position + 4 ..< position + 8].elementsEqual(type.utf8) else {
                return nil
            }
            let body = bytes[position + 4 ..< end]
            guard Array(bytes[end ..< end + 4]) == body.crc32.bigEndianBytes else {
                return nil
            }
            position = end + 4
            return Array(body.dropFirst(4))
        }
        guard
            chunk("IHDR") == Self.header,
            let stream = chunk("IDAT"), chunk("IEND") == [], position == bytes.count,
            let points = try? [UInt8](Data(stream).zlibDecompressed(limit: Self.pointsSize)),
            points.count == Self.pointsSize
        else {
            return nil
        }
        var colors: [UInt8] = []
        var mask: [Bool] = []
        for row in 0 ..< Self.side {
            let start = row * (1 + 4 * Self.side)
            guard points[start] == 0 else {
                return nil
            }
            for point in stride(from: start + 1, to: start + 1 + 4 * Self.side, by: 4) {
                let color = Array(points[point ..< point + 3])
                switch points[point + 3] {
                case 0 where color == [0, 0, 0]:
                    colors.append(0)
                    mask.append(false)
                case 255:
                    guard let number = classicColorNumbers[color] else {
                        return nil
                    }
                    colors.append(number)
                    mask.append(true)
                default:
                    return nil
                }
            }
        }
        guard mask.contains(true) else {
            return nil
        }
        self.colors = colors
        self.mask = mask
    }
}

private extension Collection<UInt8> {
    /** One value for each bit, the highest bit of each byte first. */
    var bits: [Bool] {
        self.flatMap { byte in (0 ..< 8).map { byte & (0x80 >> $0) != 0 } }
    }

    /**
     The CRC-32 of the bytes: the checksum that a PNG file has after
     each of its pieces.
     */
    var crc32: UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in self {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = crc & 1 == 0 ? crc >> 1 : crc >> 1 ^ 0xedb8_8320
            }
        }
        return ~crc
    }
}

private extension [UInt8] {
    /** Two bytes as a number with a sign, the high byte first. */
    var signed: Int {
        self.count == 2 ? Int(Int16(bitPattern: UInt16(self[0]) << 8 | UInt16(self[1]))) : 0
    }
}

private extension UInt32 {
    /** The four bytes of the number, the high byte first. */
    var bigEndianBytes: [UInt8] {
        (0 ..< 4).map { UInt8(truncatingIfNeeded: self >> (24 - 8 * $0)) }
    }
}
