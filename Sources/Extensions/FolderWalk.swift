import Foundation

/** One entry of a folder, as `walkFolder` gives it. */
package struct FolderEntry {
    package enum Kind: Sendable {
        case file
        case folder
        /** A symbolic link. The walk does not follow it. */
        case link
        /** Anything else: a device, a socket, an entry that the system could not tell of. */
        case other
    }

    package var kind: Kind
    /** The name of the entry in its folder: `Info.plist`. Empty for the folder that was given. */
    package var name: String
    /** The folder as it was given, then the names down to the entry. */
    package var path: String
    /** How many names the path has after the folder: 0 for the folder itself. */
    package var depth: Int
    /** The size of the data of a file, in bytes. */
    package var size: Int
    /** The size of the resource fork of a file, in bytes: 0 for a file that has none. */
    package var forkSize: Int
    /** How many bytes of `path` are the folder that was given. */
    var folderCount: Int

    /** The path of the entry from the folder that was given: `Contents/Info.plist`. Empty for the folder itself. */
    package var pathFromFolder: String {
        // The path is cut by bytes: a slash and a combining mark after it are one character.
        String(decoding: self.path.utf8.dropFirst(self.folderCount).drop { $0 == UInt8(ascii: "/") }, as: UTF8.self)
    }
}

/**
 Gives every entry under a folder, at any depth: the folder itself,
 then each file, folder and link that it holds. A folder comes before
 what it holds.

 **An entry costs no call of its own:** The system gives all the
 entries of a folder at once, each with its kind, its size and the size
 of its resource fork (`getattrlistbulk`). So a walk of a million files
 is a matter of seconds, and what reads the files can leave most of
 them closed.

 **A link is not followed:** it is an entry of its own, so the walk
 cannot leave the folder, or come back to a place where it was. Only
 the folder that was given can be a link.

 **By name:** the entries of each folder are then sorted
 (`FolderItem.precedes`), and the files come in the order of their
 paths, byte by byte. The order is otherwise the one of the disk.

 A folder that cannot be read gives its own entry, and nothing of what
 it holds.

 - `each`: called for each entry. The walk stops when it returns `false`.
 - Returns: `false` when there is nothing at the path.
 */
@discardableResult
package func walkFolder(_ folder: String, byName: Bool = false, _ each: (FolderEntry) -> Bool) -> Bool {
    // Without its last slashes, the path of the folder is the start of every path.
    var root = folder
    while root.utf8.count > 1, root.hasSuffix("/") {
        root.removeLast()
    }
    var status = stat()
    guard unsafe stat(root, &status) == 0 else {
        return false
    }
    let kind: FolderEntry.Kind = switch status.st_mode & S_IFMT {
    case S_IFDIR: .folder
    case S_IFREG: .file
    default: .other
    }
    let folderCount = root.utf8.count
    guard each(FolderEntry(kind: kind, name: "", path: root, depth: 0, size: kind == .file ? Int(status.st_size) : 0, forkSize: 0, folderCount: folderCount)), kind == .folder else {
        return true
    }
    var listing = FolderListing()
    // The folders from the one that was given down to the one that is walked, each with its entries that are still to give.
    var levels = [(items: listing.items(at: root, isGiven: true, byName: byName), next: 0, path: root == "/" ? "" : root)]
    while let level = levels.last {
        guard level.next < level.items.count else {
            levels.removeLast()
            continue
        }
        let item = level.items[level.next]
        levels[levels.count - 1].next += 1
        let path = level.path + "/" + item.name
        guard each(FolderEntry(kind: item.kind, name: item.name, path: path, depth: levels.count, size: item.size, forkSize: item.forkSize, folderCount: folderCount)) else {
            break
        }
        if item.kind == .folder {
            levels.append((listing.items(at: path, isGiven: false, byName: byName), 0, path))
        }
    }
    return true
}

/** One entry of a folder, as the listing of the folder gives it. */
struct FolderItem: Equatable {
    var name: String
    var kind: FolderEntry.Kind
    var size = 0
    var forkSize = 0

    /**
     The order of a walk by name: the bytes of the names, and the name
     of a folder as if it ended with a slash. The files then come in
     the order of their paths, byte by byte:

     ```
     Scripts 2/a.scpt        " " comes before "."
     Scripts.scpt            "." comes before "/"
     Scripts/main.scpt
     ```
     */
    func precedes(_ other: FolderItem) -> Bool {
        var first = self.name.utf8.makeIterator()
        var second = other.name.utf8.makeIterator()
        /** The next byte of a name, then the slash of a folder, then nothing. */
        func next(_ bytes: inout String.UTF8View.Iterator, _ item: FolderItem, _ isEnded: inout Bool) -> UInt8? {
            if let byte = bytes.next() {
                return byte
            }
            defer { isEnded = true }
            return item.kind == .folder && !isEnded ? UInt8(ascii: "/") : nil
        }
        var isFirstEnded = false
        var isSecondEnded = false
        while true {
            let one = next(&first, self, &isFirstEnded)
            let two = next(&second, other, &isSecondEnded)
            guard let one, let two else {
                return one == nil && two != nil
            }
            if one != two {
                return one < two
            }
        }
    }
}

/** Reads the entries of folders, all with the same memory. */
struct FolderListing {
    /** Where the system writes the entries: some hundreds of them at a time. */
    private var buffer = [UInt8](repeating: 0, count: 256 * 1024)

    /**
     The entries of the folder at a path, without `.` and `..`. Empty
     for a folder that cannot be read.

     - `isGiven`: the folder is the one that the walk was given. A link
       to it is followed, and a link is refused for any other folder.
     - `isBulk`: the entries come from `getattrlistbulk`. A file system
       that cannot answer it gets the slow way: the names, then one
       call for each entry. A test asks for it.
     */
    mutating func items(at path: String, isGiven: Bool, byName: Bool, isBulk: Bool = true) -> [FolderItem] {
        let descriptor = unsafe open(path, O_RDONLY | O_DIRECTORY | (isGiven ? 0 : O_NOFOLLOW))
        guard descriptor >= 0 else {
            return []
        }
        defer { close(descriptor) }
        var items = isBulk ? self.bulkItems(of: descriptor) : nil
        if items == nil {
            items = Self.namedItems(at: path)
        }
        if byName {
            items?.sort { $0.precedes($1) }
        }
        return items ?? []
    }

    /**
     The entries of an open folder, as `getattrlistbulk` gives them.
     One entry in the buffer:

     ```
     length          4 bytes     of the whole entry
     returned        20 bytes    which of the values below the entry has
     error           4 bytes     when the system could not tell of the entry
     name            8 bytes     where the name is, from here, and its length
     kind            4 bytes     file, folder, link, …
     data size       8 bytes     for a file
     fork size       8 bytes     for a file
     the name, and what else has no fixed size
     ```

     - Returns: `nil` when the file system cannot answer.
     */
    private mutating func bulkItems(of descriptor: Int32) -> [FolderItem]? {
        var wanted = attrlist()
        wanted.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_OBJTYPE)
        wanted.fileattr = attrgroup_t(ATTR_FILE_DATALENGTH) | attrgroup_t(ATTR_FILE_RSRCLENGTH)
        var items: [FolderItem] = []
        var isFirst = true
        while true {
            let count = self.buffer.withUnsafeMutableBytes { unsafe getattrlistbulk(descriptor, &wanted, $0.baseAddress, $0.count, 0) }
            if count < 0, isFirst {
                return nil
            }
            guard count > 0 else {
                return items
            }
            isFirst = false
            self.buffer.withUnsafeBytes { bytes in
                var start = 0
                for _ in 0 ..< count {
                    guard start + 24 <= bytes.count else {
                        return
                    }
                    let length = unsafe Int(bytes.loadUnaligned(fromByteOffset: start, as: UInt32.self))
                    let returned = unsafe bytes.loadUnaligned(fromByteOffset: start + 4, as: attribute_set_t.self)
                    var field = start + 4 + MemoryLayout<attribute_set_t>.size
                    guard length >= field - start, start + length <= bytes.count else {
                        return
                    }
                    defer { start += length }
                    /** Reads the next value of the entry, when the entry has it. */
                    func value<Value>(_ group: attrgroup_t, _ attribute: Int32, as type: Value.Type) -> Value? {
                        guard group & attrgroup_t(bitPattern: attribute) != 0, field + MemoryLayout<Value>.size <= start + length else {
                            return nil
                        }
                        defer { field += MemoryLayout<Value>.size }
                        return unsafe bytes.loadUnaligned(fromByteOffset: field, as: Value.self)
                    }
                    let error = value(returned.commonattr, ATTR_CMN_ERROR, as: UInt32.self) ?? 0
                    let nameField = field
                    guard let reference = value(returned.commonattr, ATTR_CMN_NAME, as: attrreference_t.self) else {
                        continue
                    }
                    // The length of a name counts the zero that ends it.
                    let nameStart = nameField + Int(reference.attr_dataoffset)
                    let nameCount = Int(reference.attr_length) - 1
                    guard nameStart >= start, nameCount > 0, nameStart + nameCount <= start + length else {
                        continue
                    }
                    let name = unsafe String(decoding: UnsafeRawBufferPointer(rebasing: bytes[nameStart ..< nameStart + nameCount]), as: UTF8.self)
                    let kind: FolderEntry.Kind = switch value(returned.commonattr, ATTR_CMN_OBJTYPE, as: UInt32.self) {
                    case VREG.rawValue: .file
                    case VDIR.rawValue: .folder
                    case VLNK.rawValue: .link
                    default: .other
                    }
                    let size = value(returned.fileattr, ATTR_FILE_DATALENGTH, as: off_t.self) ?? 0
                    let forkSize = value(returned.fileattr, ATTR_FILE_RSRCLENGTH, as: off_t.self) ?? 0
                    // A link has sizes too, the ones of its text: only a file keeps them.
                    let isFile = kind == .file && error == 0
                    items.append(FolderItem(name: name, kind: error == 0 ? kind : .other, size: isFile ? Int(size) : 0, forkSize: isFile ? Int(forkSize) : 0))
                }
            }
        }
    }

    /** The entries of a folder, from its names: one call for each entry, and one more for the fork of each file. */
    private static func namedItems(at path: String) -> [FolderItem] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            return []
        }
        return names.map { name in
            let entry = path + "/" + name
            var status = stat()
            guard unsafe lstat(entry, &status) == 0 else {
                return FolderItem(name: name, kind: .other)
            }
            switch status.st_mode & S_IFMT {
            case S_IFREG:
                let forkSize = unsafe getxattr(entry, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW)
                return FolderItem(name: name, kind: .file, size: Int(status.st_size), forkSize: max(forkSize, 0))
            case S_IFDIR:
                return FolderItem(name: name, kind: .folder)
            case S_IFLNK:
                return FolderItem(name: name, kind: .link)
            default:
                return FolderItem(name: name, kind: .other)
            }
        }
    }
}
