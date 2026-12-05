import Extensions

/** One resource of a resource file. */
package struct Resource: Equatable, Sendable {
    /** The four bytes of the type, like `scpt`. */
    package var type: [UInt8]
    /** The number of the resource. It is stored in 16 bits, with a sign. */
    package var id: Int
    /** The name of the resource, when it has one. */
    package var name: String?
    /** The attributes of the resource. See `isCompressed`. */
    package var attributes: UInt8
    /** Where the data of the resource is, in the bytes that were read. */
    package var data: Range<Int>

    /**
     True when the data is stored in a compressed form (`resCompressed`,
     bit 0 of the attributes). The bytes are then not the content of
     the resource, and this reader does not expand them.
     */
    package var isCompressed: Bool {
        self.attributes & 1 != 0
    }

    /**
     The type as text: its four MacRoman characters, or `0x` and eight
     hexadecimal digits when a byte is a control character, a space, a
     colon or a slash. The name of a resource is made with this text
     (`Contents/Resources/applet.rsrc/scpt:128`), and such a byte would
     change how the name is read.
     */
    package var typeText: String {
        if self.type.contains(where: { $0 <= 0x20 || $0 == 0x7f || $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: "/") }) {
            return "0x" + self.type.hex
        }
        return String(macRoman: self.type)
    }
}

/**
 The resources of a resource file.

 A file of the classic Mac OS has two forks. The data fork is what every
 other system calls the file. The resource fork holds resources: blocks
 of data with a type of four characters and a number. A compiled script
 was first kept there, as the resource `scpt` 128, and `osacompile -r`
 still writes one.

 The bytes of a resource fork are a resource file. The same bytes are
 also found in the data fork of a file (`applet.rsrc` in an applet), and
 in an AppleDouble file (see `AppleDouble`).

 ```
 header, 16 bytes
   4  where the data of the resources starts
   4  where the map starts
   4  the size of the data
   4  the size of the map
 data
   for each resource: 4 bytes for its size, then its bytes
 map
   16  a copy of the header (or zeros)
   4   handle to the next map       used in memory only
   2   file reference number        used in memory only
   2   attributes of the file
   2   where the list of types starts, from the start of the map
   2   where the list of names starts, from the start of the map
 list of types
   2   the number of types, minus one
   for each type:
     4  the type
     2  the number of resources of this type, minus one
     2  where its list of references starts, from the start of the list of types
 list of references of one type, 12 bytes for each resource
   2   the number of the resource
   2   where its name starts, from the start of the list of names; ffff: no name
   1   attributes
   3   where its data starts, from the start of the data
   4   handle                       used in memory only
 list of names
   for each name: 1 byte for its length, then its bytes in MacRoman
 ```

 Every number has its high byte first. The layout is the one of
 "Inside Macintosh: More Macintosh Toolbox", chapter 1.

 The reader takes what the map says only where it stays inside the
 bytes. A resource whose data is not all there is left out.
 */
package struct ResourceFile: Sendable {
    /** The resources, in the order of the map. */
    package var resources: [Resource] = []

    /**
     True when the map names more references than `maximumReferences`.
     The others are not read. A map can make every type name the same
     list of references: a small file would then have thousands of
     millions of resources.
     */
    package var isCut = false

    /** How many references of a map are read. */
    package static let maximumReferences = 65536

    /** The four numbers of the header. */
    struct Header {
        var dataOffset: Int
        var mapOffset: Int
        var dataLength: Int
        var mapLength: Int

        /** The bytes of a map before its lists, and the two bytes of the number of types. */
        static let smallestMap = 30

        /**
         Reads the header of a resource file of `size` bytes.

         - Returns: `nil` when the data and the map that it tells are
           not two areas of the file, one after the other.
         */
        init?(_ bytes: some Collection<UInt8>, size: Int) {
            var numbers: [Int] = []
            var value = 0
            for (index, byte) in bytes.prefix(16).enumerated() {
                value = value << 8 | Int(byte)
                if index % 4 == 3 {
                    numbers.append(value)
                    value = 0
                }
            }
            guard numbers.count == 4 else {
                return nil
            }
            (self.dataOffset, self.mapOffset, self.dataLength, self.mapLength) = (numbers[0], numbers[1], numbers[2], numbers[3])
            let dataEnd = self.dataOffset + self.dataLength
            let mapEnd = self.mapOffset + self.mapLength
            guard
                self.dataOffset >= 16, self.mapOffset >= 16, self.mapLength >= Self.smallestMap,
                dataEnd <= size, mapEnd <= size,
                dataEnd <= self.mapOffset || mapEnd <= self.dataOffset
            else {
                return nil
            }
        }
    }

    /**
     True when the bytes can start a resource file of `size` bytes: see
     `Header`. Only the first 16 bytes are read. So a folder can be
     searched for resource files without reading each file in full.
     */
    package static func hasHeader(_ bytes: some Collection<UInt8>, size: Int) -> Bool {
        Header(bytes, size: size) != nil
    }

    /**
     Reads a resource file.

     The ranges of the resources are indices of the array that `data`
     is a part of: a fork inside an AppleDouble file is read in place.

     - Returns: `nil` when the bytes are not a resource file.
     */
    package init?(_ data: ArraySlice<UInt8>) {
        let size = data.count
        let base = data.startIndex
        guard let header = Header(data, size: size) else {
            return nil
        }
        func number(_ offset: Int, _ width: Int) -> Int? {
            guard offset >= 0, offset + width <= size else {
                return nil
            }
            return data[base + offset ..< base + offset + width].reduce(0) { $0 << 8 | Int($1) }
        }
        let map = header.mapOffset
        guard
            let typeListOffset = number(map + 24, 2),
            let nameListOffset = number(map + 26, 2),
            let lastType = number(map + typeListOffset, 2)
        else {
            return nil
        }
        let typeList = map + typeListOffset
        let nameList = map + nameListOffset
        // `ffff` is the number of an empty list: zero types, minus one.
        let typeCount = (lastType + 1) & 0xffff
        var seen = 0
        types: for typeIndex in 0 ..< typeCount {
            let entry = typeList + 2 + typeIndex * 8
            guard let lastReference = number(entry + 4, 2), let referenceOffset = number(entry + 6, 2) else {
                break
            }
            let type = Array(data[base + entry ..< base + entry + 4])
            for referenceIndex in 0 ... lastReference {
                let reference = typeList + referenceOffset + referenceIndex * 12
                guard
                    let rawID = number(reference, 2),
                    let nameOffset = number(reference + 2, 2),
                    let attributes = number(reference + 4, 1),
                    let dataOffset = number(reference + 5, 3)
                else {
                    break
                }
                if seen == Self.maximumReferences {
                    self.isCut = true
                    break types
                }
                seen += 1
                let start = header.dataOffset + dataOffset
                guard let length = number(start, 4), start + 4 + length <= size else {
                    continue
                }
                var name: String?
                if nameOffset != 0xffff, let nameLength = number(nameList + nameOffset, 1), nameList + nameOffset + 1 + nameLength <= size {
                    let nameStart = base + nameList + nameOffset + 1
                    name = String(macRoman: data[nameStart ..< nameStart + nameLength])
                }
                self.resources.append(Resource(
                    type: type, id: rawID >= 0x8000 ? rawID - 0x10000 : rawID, name: name, attributes: UInt8(attributes),
                    data: base + start + 4 ..< base + start + 4 + length,
                ))
            }
        }
    }
}
