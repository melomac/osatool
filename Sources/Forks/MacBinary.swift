/**
 The parts of a MacBinary file.

 A file of the classic Mac OS has two forks, and the Finder keeps its
 type and its creator. A MacBinary file holds all of this as one stream
 of bytes, for a server, an archive or a volume that keeps the data of
 a file only. Its name often ends with `.bin`.

 ```
 0     1    0
 1     1    the length of the name, 1 to 63
 2     63   the name
 65    4    the type of the file: "osas" for a compiled script
 69    4    its creator: "ToyS" for the Script Editor
 74    1    0
 82    1    0
 83    4    the size of the data fork
 87    4    the size of the resource fork
 99    2    the size of the comment                     MacBinary II
 102   4    "mBIN"                                      MacBinary III
 120   2    the size of a second header                 MacBinary II
 124   2    a check of the 124 bytes before it          MacBinary II
 128        the second header, the data fork, the resource fork, the comment
 ```

 Every number has its high byte first. Each part after the header
 fills blocks of 128 bytes: the last block of a part ends with zeros.

 The first form of the file, MacBinary I, has no magic and no check.
 So the bytes are such a file only when all of this is true:

 ```
 the three bytes that are 0 are 0, and the name has 1 to 63 bytes
 MacBinary III      "mBIN" at 102
 MacBinary II       the check at 124 is the one of the 124 bytes before it
 MacBinary I        every byte from 99 to 127 is 0
 the file has a fork, and its parts end where the file ends: see `hasHeader`
 ```
 */
package struct MacBinary: Sendable {
    /** Where the data fork is, in the file. `nil` when it is empty. */
    package var dataFork: Range<Int>?

    /** Where the resource fork is, in the file. `nil` when it is empty. */
    package var resourceFork: Range<Int>?

    /** The size of the header, and of a block. */
    package static let headerSize = 128

    /**
     True when the bytes can start a MacBinary file of `size` bytes.
     Only the first 128 bytes are read. So a folder can be searched for
     such files without reading each file in full.

     The sizes of the header must be the size of the file. A program
     that writes such a file can leave out the zeros after the last
     part, and the comment is the last part:

     ```
     128 + second header + data fork + resource fork, each with its zeros, + comment    the most
     the same without the zeros after the last part that is not empty                   the least
     ```
     */
    package static func hasHeader(_ bytes: some Collection<UInt8>, size: Int) -> Bool {
        self.forks(Array(bytes.prefix(self.headerSize)), size: size) != nil
    }

    /**
     Reads where the forks are.

     - Returns: `nil` when the bytes are not a MacBinary file.
     */
    package init?(_ bytes: [UInt8]) {
        guard let forks = Self.forks(Array(bytes.prefix(Self.headerSize)), size: bytes.count) else {
            return nil
        }
        self.dataFork = forks.data.isEmpty ? nil : forks.data
        self.resourceFork = forks.resource.isEmpty ? nil : forks.resource
    }

    /** Where the two forks are, from the header alone: see `hasHeader`. */
    private static func forks(_ header: [UInt8], size: Int) -> (data: Range<Int>, resource: Range<Int>)? {
        guard header.count == self.headerSize, header[0] == 0, header[74] == 0, header[82] == 0, (1 ... 63).contains(header[1]) else {
            return nil
        }
        func number(_ offset: Int, _ width: Int) -> Int {
            header[offset ..< offset + width].reduce(0) { $0 << 8 | Int($1) }
        }
        let isThird = header[102 ..< 106].elementsEqual("mBIN".utf8)
        let isSecond = number(124, 2) == self.check(header[..<124])
        guard isThird || isSecond || header[99...].allSatisfy({ $0 == 0 }) else {
            return nil
        }
        // The first form has none of the two: its bytes there are zeros.
        let parts = [number(120, 2), number(83, 4), number(87, 4), number(99, 2)]
        guard parts[1] > 0 || parts[2] > 0 else {
            return nil
        }
        // Where each part starts, and the least and the most that the file can be.
        var starts: [Int] = []
        var end = self.headerSize
        var least = end
        for part in parts {
            starts.append(end)
            if part > 0 {
                least = end + part
            }
            end += (part + self.headerSize - 1) / self.headerSize * self.headerSize
        }
        guard size >= least, size <= end else {
            return nil
        }
        return (starts[1] ..< starts[1] + parts[1], starts[2] ..< starts[2] + parts[2])
    }

    /** The check of MacBinary II: a CRC of 16 bits with the polynomial 0x1021, from 0. */
    private static func check(_ bytes: ArraySlice<UInt8>) -> Int {
        var check: UInt16 = 0
        for byte in bytes {
            check ^= UInt16(byte) << 8
            for _ in 0 ..< 8 {
                check = check & 0x8000 != 0 ? check << 1 ^ 0x1021 : check << 1
            }
        }
        return Int(check)
    }
}
