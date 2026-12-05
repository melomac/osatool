/**
 The parts of an AppleDouble or an AppleSingle file.

 A volume or an archive that has no resource forks keeps the fork of a
 file in a second file. macOS names it `._` and the name of the file,
 and an archive made by the Finder or by `ditto` has it in the folder
 `__MACOSX`. This second file is an AppleDouble file. An AppleSingle
 file has the same layout, and it holds the data fork too.

 ```
 4    magic: 00 05 16 07 (AppleDouble), 00 05 16 00 (AppleSingle)
 4    version: 00 02 00 00
 16   filler: "Mac OS X        " from macOS
 2    the number of entries
 for each entry:
   4  what the entry is: 1 the data fork, 2 the resource fork, 9 the Finder information
   4  where its bytes start, from the start of the file
   4  the size of its bytes
 ```

 Every number has its high byte first.
 */
package struct AppleDouble: Sendable {
    /** One part of the file. */
    package struct Entry: Equatable, Sendable {
        /** What the part is: 1 for the data fork, 2 for the resource fork. */
        package var kind: Int
        /** Where the bytes of the part are, in the file. */
        package var data: Range<Int>
    }

    /** The parts whose bytes are all inside the file, in the order of the file. */
    package var entries: [Entry] = []

    /** True for an AppleSingle file, which also holds the data fork. */
    package var isSingle: Bool

    /** The first four bytes of an AppleDouble file. */
    package static let magic: [UInt8] = [0x00, 0x05, 0x16, 0x07]

    /** The first four bytes of an AppleSingle file. */
    package static let singleMagic: [UInt8] = [0x00, 0x05, 0x16, 0x00]

    /** The size of what comes before the entries. */
    static let headerSize = 26

    /** True when the bytes start as an AppleDouble or an AppleSingle file does. */
    package static func hasMagic(_ bytes: some Collection<UInt8>) -> Bool {
        bytes.starts(with: self.magic) || bytes.starts(with: self.singleMagic)
    }

    /**
     Reads the list of the parts.

     - Returns: `nil` when the bytes are not such a file.
     */
    package init?(_ bytes: [UInt8]) {
        guard bytes.count >= Self.headerSize, Self.hasMagic(bytes) else {
            return nil
        }
        self.isSingle = bytes.starts(with: Self.singleMagic)
        func number(_ offset: Int, _ width: Int) -> Int {
            bytes[offset ..< offset + width].reduce(0) { $0 << 8 | Int($1) }
        }
        let count = number(24, 2)
        for index in 0 ..< count {
            let entry = Self.headerSize + index * 12
            guard entry + 12 <= bytes.count else {
                break
            }
            let start = number(entry + 4, 4)
            let length = number(entry + 8, 4)
            if start + length <= bytes.count {
                self.entries.append(Entry(kind: number(entry, 4), data: start ..< start + length))
            }
        }
    }

    /** Where the resource fork is, when the file has one. */
    package var resourceFork: Range<Int>? {
        self.entries.first { $0.kind == 2 }?.data
    }

    /** Where the data fork is. Only an AppleSingle file has one. */
    package var dataFork: Range<Int>? {
        self.entries.first { $0.kind == 1 }?.data
    }
}
