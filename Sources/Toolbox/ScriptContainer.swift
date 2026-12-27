import Extensions
import FAS
import Forks
import Foundation

/**
 Where a script bundle (`.scptd`) and an applet (`.app`) keep their
 compiled script, from the folder of the bundle.
 */
package let bundleScriptPath = "Contents/Resources/Scripts/main.scpt"

/**
 One compiled script that a file or a folder holds. It is public on
 the branch `app` only, with what the app reads of it: this branch is
 not pushed to the public repository.
 */
public struct ContainedScript: Sendable {
    /** The name that chooses the script: see `ScriptContainer`. */
    public internal(set) var name: String
    public internal(set) var language: ScriptLanguage
    /** The size of the script, in bytes. */
    public internal(set) var size: Int
    /**
     True for the script that the system reads when it is given the
     file or the folder: the data of a file, and the main script of a
     bundle.
     */
    public internal(set) var isMain = false

    /** Where the script starts, for a script that was found inside other data. */
    var offset: Int?

    /**
     Where the bytes are: read before, or still in a file. The scripts
     of a folder are read when they are asked for: a folder can hold
     thousands of them.
     */
    enum Storage: Sendable {
        case bytes(ArraySlice<UInt8>)
        case file(String)
        /** A part of a file: a resource of a resource file, of an AppleDouble file or of a resource fork. */
        case part(String, Range<Int>)
    }

    var storage: Storage

    /**
     The bytes of the script. A script that is a file is read now, and
     all of it: a program that keeps the bytes in memory looks at
     `size` first.

     - Throws: `ScriptError` when the file cannot be read.
     */
    public func bytes() throws -> [UInt8] {
        switch self.storage {
        case let .bytes(bytes): Array(bytes)
        case let .file(path): try readFile(path)
        case let .part(path, range):
            try {
                let bytes = try readFile(path)
                guard range.upperBound <= bytes.count else {
                    throw ScriptError("read \(path): the file changed since it was searched")
                }
                return Array(bytes[range])
            }()
        }
    }
}

/**
 The compiled scripts that a file or a folder holds.

 `decompile` and `disassemble` work on the bytes of one script. But what
 a reader is given is often not one script:

 ```
 Demo.scpt                        one script: the file
 Demo.scptd, Demo.app             a folder with a main script, and other scripts beside it
 an old script or applet          a script in a resource of the resource fork
 applet.rsrc, ._Demo.scpt         a resource file, or an AppleDouble file that holds a fork
 Demo.scpt.bin                    a MacBinary file, which holds the two forks of a file
 a program, a property list       other data with a script inside
 ```

 This type finds every script, and gives each one a name. A name is a
 path from what was given:

 ```
 .                                              the data of the file itself
 Contents/Resources/Scripts/main.scpt           a file of a folder
 scpt:128                                       a resource of a resource file: its type and its number
 scpt:128:2                                     the second resource with this type and this number
 data                                           the data fork that an AppleSingle or a MacBinary file holds
 ..namedfork/rsrc/scpt:128                      a resource of the resource fork of the file
 Contents/MacOS/applet/..namedfork/rsrc/scpt:128   the same, for a file of a folder
 0x1f40                                         a script inside other data: where it starts
 ```

 `..namedfork/rsrc` is the path that the system has for the resource
 fork of a file.

 A script is known by its bytes, not by its name or by the type of its
 resource: see `scriptKind`. A file whose name ends with `.scpt` and
 that holds text is not a script here.

 **A file:** Its data is a script, or a resource file, or an AppleDouble
 file, or a MacBinary file. Its resource fork is read too. When none of
 them gives a script, the data is searched for scripts (`findScripts`).

 **A folder:** Every file under the folder is looked at, by its first
 and last bytes. A link is not followed, but the folder itself can be
 given as a link. A file is not searched for a script inside its data:
 only the four forms above are known there.

 On the branch `app`, the type is public with what the app reads of
 it: `init(at:maximumFiles:)`, `init(examining:)`, `scripts`,
 `defaultScript` and `isCut`. The app lists the files of a folder,
 opens the script of a file, and lists the scripts of a bundle. This
 branch is not pushed to the public repository.
 */
public struct ScriptContainer: Sendable {
    /** What was given. */
    package enum Kind: Sendable {
        case file
        case folder
        /** Bytes with no file, like standard input. */
        case data
    }

    /** What the data of a file is, when it is not a script. */
    package enum Form: Sendable {
        case other
        case resourceFile
        case appleDouble
        case appleSingle
        case macBinary
    }

    package var kind: Kind
    /** What the data is. `other` for a folder, and for a file whose data is a script. */
    package var form = Form.other
    /** The scripts: the main one first, then the others by name. */
    public internal(set) var scripts: [ContainedScript] = []
    /** The data of a file, or the bytes that were given. `nil` for a folder. */
    package var data: [UInt8]?
    /**
     The path of the main script of a folder, when this file is there
     and is not a compiled script. The file is still what a reader of
     the bundle is given.
     */
    package var mainFile: String?
    /** True when the search stopped at one of its bounds: there can be more scripts. */
    public internal(set) var isCut = false
    /** How many files of a folder could not be opened. */
    package var unreadFiles = 0

    /**
     The script that is read when no name chooses one: the main script,
     or the only script when there is no main one.

     `nil` when a choice is needed, when there is no script, and when
     the main script of a folder is a file that is not a script
     (`mainFile`).
     */
    public var defaultScript: ContainedScript? {
        if let first = self.scripts.first, first.isMain {
            return first
        }
        return self.scripts.count == 1 && self.mainFile == nil ? self.scripts.first : nil
    }

    /** A file of a folder is read in full, as a resource file, an AppleDouble file or a MacBinary file, up to this size. */
    static let maximumForkSize = 64 << 20

    /** The smallest data that is looked at: a magic, a version and a trailer. */
    static let smallestScript = 28

    /**
     Finds the scripts of a file or of a folder.

     - `maximumFiles`: how many files and folders are looked at under
       a folder. `nil`: all of them. A folder needs no bound: each
       file is looked at once and no link is followed, so the work is
       in proportion to the folder. A bound is for a caller that must
       answer in a short time. `isCut` then says that the search
       stopped there. The app is such a caller: it gives a bundle and
       a bound, and it shows the scripts that `list` prints.
     - Throws: `ScriptError` when the file cannot be read, with the
       text of the system: `open missing.scpt: no such file or directory`.
     */
    public init(at path: String, maximumFiles: Int? = nil) throws {
        var status = stat()
        if unsafe stat(path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR {
            self.init(kind: .folder, data: nil)
            self.readFolder(path, maximumFiles: maximumFiles)
        } else {
            try self.init(kind: .file, data: readFile(path))
            if let fork = try? readFile(path + "/" + resourceForkPath), let file = ResourceFile(fork[...]) {
                self.add(file, in: fork, prefix: resourceForkPath + "/")
            }
            self.searchData()
        }
        self.sort()
    }

    /**
     Looks at one file as a file of a folder is looked at: by its first
     and last bytes, then as an AppleDouble file, a MacBinary file or a
     resource file, then by its resource fork. The scripts have the
     names that `init(at:)` gives them.

     It is for a caller that looks at many files, like a list of the
     files of a folder, and that must answer in a short time:

     ```
     init(at:)          reads all of the file, keeps its data, and searches the data for a script inside it
     init(examining:)   reads the first and the last bytes of a file that is a script or holds none
     ```

     So the data is not kept (`data` is `nil`), `form` is not told, and
     a script inside other data is not found. A script is read when it
     is asked for (`ContainedScript.bytes`).

     Nothing is thrown. A file that cannot be opened holds no script,
     and is counted (`unreadFiles`). A folder and a link hold none: a
     link is not followed.
     */
    public init(examining path: String) {
        self.init(kind: .file, data: nil)
        var status = stat()
        guard unsafe lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
            return
        }
        self.examine(path, named: ".", size: Int(status.st_size))
        self.sort()
    }

    /** Finds the scripts of bytes that have no file, like standard input. */
    package init(data: [UInt8]) {
        self.init(kind: .data, data: data)
        self.searchData()
        self.sort()
    }

    /** Reads the data of a file, when there is one: a script, a resource file, an AppleDouble file or a MacBinary file. */
    private init(kind: Kind, data: [UInt8]?) {
        self.kind = kind
        self.data = data
        guard let data else {
            return
        }
        // The trailer of a JavaScript script makes any data one: a program with such a script as its last
        // bytes is not text, and it is searched like other data.
        if let language = scriptKind(data[...]), language == .appleScript || (try? javaScriptSource(data)) != nil {
            self.scripts.append(ContainedScript(name: ".", language: ScriptLanguage(language), size: data.count, isMain: true, storage: .bytes(data[...])))
        } else if let double = AppleDouble(data) {
            self.form = double.isSingle ? .appleSingle : .appleDouble
            self.add(dataFork: double.dataFork, resourceFork: double.resourceFork, in: data, prefix: "")
        } else if let binary = MacBinary(data) {
            self.form = .macBinary
            self.add(dataFork: binary.dataFork, resourceFork: binary.resourceFork, in: data, prefix: "")
        } else if let file = ResourceFile(data[...]) {
            self.form = .resourceFile
            self.add(file, in: data, prefix: "")
        }
    }

    /**
     Searches the data of a file for scripts, when nothing else gave
     one. A script that is found in a script would be one that the
     script carries, which `decompile` opens itself.
     */
    private mutating func searchData() {
        guard self.scripts.isEmpty, self.form == .other, let data = self.data else {
            return
        }
        let found = findScripts(in: data)
        self.isCut = self.isCut || found.isCut
        for script in found.scripts {
            self.scripts.append(ContainedScript(
                name: "0x" + script.range.lowerBound.hex, language: ScriptLanguage(script.kind), size: script.range.count,
                offset: script.range.lowerBound, storage: .bytes(data[script.range]),
            ))
        }
    }

    /**
     Adds the resources of a resource file that are scripts.

     - `path`: the file that `bytes` was read from, for a file of a
       folder. The bytes are then read again when a script is asked
       for, and they are not kept.
     */
    private mutating func add(_ file: ResourceFile, in bytes: [UInt8], prefix: String, path: String? = nil) {
        self.isCut = self.isCut || file.isCut
        // The places of the scripts that have each name, so that a name chooses one script.
        var places: [String: Set<Range<Int>>] = [:]
        for resource in file.resources where !resource.isCompressed && resource.data.count >= Self.smallestScript {
            let data = bytes[resource.data]
            guard let language = scriptKind(data) else {
                continue
            }
            var name = "\(prefix)\(resource.typeText):\(resource.id)"
            let others = places[name, default: []]
            // A map can name one resource twice: the script is given once.
            guard !others.contains(resource.data) else {
                continue
            }
            places[name, default: []].insert(resource.data)
            // A map can give one type and one number to two resources. The first one keeps the name, as the
            // system reads the first one. The next ones get their rank: `scpt:128:2`.
            if !others.isEmpty {
                name += ":\(others.count + 1)"
            }
            self.scripts.append(ContainedScript(
                name: name, language: ScriptLanguage(language), size: data.count,
                storage: path.map { .part($0, resource.data) } ?? .bytes(data),
            ))
        }
    }

    /**
     Adds the scripts of a file that holds the forks of another file,
     an AppleDouble, AppleSingle or MacBinary file: its data fork, and
     the resources of its resource fork.
     */
    private mutating func add(dataFork: Range<Int>?, resourceFork: Range<Int>?, in bytes: [UInt8], prefix: String, path: String? = nil) {
        if let range = dataFork, let language = scriptKind(bytes[range]) {
            self.scripts.append(ContainedScript(
                name: prefix + "data", language: ScriptLanguage(language), size: range.count, isMain: prefix.isEmpty,
                storage: path.map { .part($0, range) } ?? .bytes(bytes[range]),
            ))
        }
        if let range = resourceFork, let file = ResourceFile(bytes[range]) {
            self.add(file, in: bytes, prefix: prefix, path: path)
        }
    }

    /** Looks at every file under a folder. */
    private mutating func readFolder(_ path: String, maximumFiles: Int?) {
        // `fts` gives each path from the one it was given: without its last slashes, the rest is the name.
        var root = path
        while root.count > 1, root.hasSuffix("/") {
            root.removeLast()
        }
        var paths: [UnsafeMutablePointer<CChar>?] = unsafe [strdup(root), nil]
        defer { unsafe free(paths[0]) }
        // `FTS_PHYSICAL`: a link is an entry of its own, and it is not followed. `FTS_COMFOLLOW`: only the
        // folder that was given is, when it is a link.
        guard let stream = unsafe fts_open(&paths, FTS_PHYSICAL | FTS_COMFOLLOW | FTS_NOCHDIR, nil) else {
            return
        }
        defer { unsafe fts_close(stream) }
        var seen = 0
        while let entry = unsafe fts_read(stream) {
            let kind = unsafe Int32(entry.pointee.fts_info)
            // A folder comes twice: before and after what it holds.
            if kind == FTS_DP {
                continue
            }
            seen += 1
            if let maximumFiles, seen > maximumFiles {
                self.isCut = true
                break
            }
            guard kind == FTS_F, let status = unsafe entry.pointee.fts_statp, let found = unsafe entry.pointee.fts_path else {
                continue
            }
            let file = unsafe String(cString: found)
            // The path is cut by bytes: a slash and a combining mark after it are one character.
            guard file.utf8.starts(with: root.utf8) else {
                continue
            }
            let name = String(decoding: file.utf8.dropFirst(root.utf8.count).drop { $0 == UInt8(ascii: "/") }, as: UTF8.self)
            unsafe self.examine(file, named: name, size: Int(status.pointee.st_size))
            if name == bundleScriptPath, !self.scripts.contains(where: { $0.name == name }) {
                self.mainFile = file
            }
        }
    }

    /**
     Looks at one file: its first and last bytes, then its resource
     fork. `name` is its path from the folder that was given, or `.`
     for a file that was given alone (`init(examining:)`): its scripts
     then have no name of a file in front of theirs.
     */
    private mutating func examine(_ path: String, named name: String, size: Int) {
        let isAlone = name == "."
        let prefix = isAlone ? "" : name + "/"
        if size >= Self.smallestScript {
            let descriptor = unsafe open(path, O_RDONLY | O_NOFOLLOW)
            guard descriptor >= 0 else {
                self.unreadFiles += 1
                return
            }
            var head = [UInt8](repeating: 0, count: min(size, scriptHeadSize))
            let headCount = unsafe pread(descriptor, &head, head.count, 0)
            var tail = [UInt8](repeating: 0, count: scriptTailSize)
            let tailCount = unsafe size > head.count ? pread(descriptor, &tail, tail.count, off_t(size - tail.count)) : 0
            close(descriptor)
            guard headCount == head.count, tailCount == (size > head.count ? tail.count : 0) else {
                self.unreadFiles += 1
                return
            }
            if size <= head.count {
                tail = Array(head.suffix(scriptTailSize))
            }
            if let language = scriptKind(head: head, tail: tail, size: size) {
                self.scripts.append(ContainedScript(
                    name: name, language: ScriptLanguage(language), size: size, isMain: isAlone || name == bundleScriptPath, storage: .file(path),
                ))
            } else if size <= Self.maximumForkSize, AppleDouble.hasMagic(head), let bytes = try? readFile(path), let double = AppleDouble(bytes) {
                self.add(dataFork: double.dataFork, resourceFork: double.resourceFork, in: bytes, prefix: prefix, path: path)
            } else if size <= Self.maximumForkSize, MacBinary.hasHeader(head, size: size), let bytes = try? readFile(path), let binary = MacBinary(bytes) {
                self.add(dataFork: binary.dataFork, resourceFork: binary.resourceFork, in: bytes, prefix: prefix, path: path)
            } else if size <= Self.maximumForkSize, ResourceFile.hasHeader(head, size: size), let bytes = try? readFile(path), let file = ResourceFile(bytes[...]) {
                self.add(file, in: bytes, prefix: prefix, path: path)
            }
        }
        // The size of the fork is asked first: most files have none, and the fork is then not opened.
        let forkSize = unsafe getxattr(path, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW)
        if forkSize >= Self.smallestScript, forkSize <= Self.maximumForkSize, let fork = try? readFile(path + "/" + resourceForkPath), let file = ResourceFile(fork[...]) {
            self.add(file, in: fork, prefix: prefix + resourceForkPath + "/", path: path + "/" + resourceForkPath)
        }
    }

    /**
     Puts the main script first, then the others by their name, byte by
     byte. Scripts that were found inside other data are in the order
     of the data: their names are numbers.
     */
    private mutating func sort() {
        self.scripts.sort { first, second in
            if first.isMain != second.isMain {
                return first.isMain
            }
            if let firstOffset = first.offset, let secondOffset = second.offset {
                return firstOffset < secondOffset
            }
            return first.name.utf8.lexicographicallyPrecedes(second.name.utf8)
        }
    }
}

/** The path of the resource fork of a file, from the file. */
package let resourceForkPath = "..namedfork/rsrc"

extension ScriptLanguage {
    init(_ kind: ScriptKind) {
        self = kind == .javaScript ? .javaScript : .appleScript
    }
}

/**
 Returns all the bytes of a file.

 - Throws: `ScriptError`, with the text of the system:
   `open missing.scpt: no such file or directory`.
 */
package func readFile(_ path: String) throws -> [UInt8] {
    guard let file = unsafe fopen(path, "rb") else {
        throw ScriptError("open \(path): \(errno.systemErrorText)")
    }
    defer { unsafe fclose(file) }
    var data: [UInt8] = []
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
        let count = unsafe fread(&buffer, 1, buffer.count, file)
        if count > 0 {
            data.append(contentsOf: buffer[..<count])
        }
        if count < buffer.count {
            if unsafe ferror(file) != 0 {
                throw ScriptError("read \(path): \(errno.systemErrorText)")
            }
            break
        }
    }
    return data
}

package extension Int32 {
    /** The system text for an error number, starting with a lowercase letter. */
    var systemErrorText: String {
        let text = unsafe String(cString: strerror(self))
        return text.prefix(1).lowercased() + text.dropFirst()
    }
}
