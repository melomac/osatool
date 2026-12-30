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
 One compiled script that a file or a folder holds. It is public
 with what Script Decompiler app reads of it.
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
    /**
     The file that holds the script, for a script of a folder: its
     path from the folder. It is the name of a script that is a file,
     and the start of the name of a script inside a file:

     ```
     name    Contents/MacOS/applet/..namedfork/rsrc/scpt:128
     file    Contents/MacOS/applet
     ```

     `nil` when a file was given, not a folder: this file holds the
     script.
     */
    public internal(set) var file: String?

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

 The type is public with what Script Decompiler app reads of it:
 `init(at:maximumFiles:)`, `init(at:maximumFiles:sorted:found:isStopped:)`,
 `init(examining:)`, `scripts`, `defaultScript` and `isCut`. That app
 lists the files of a folder, opens the script of a file, and lists the
 scripts of a bundle. It also shows only the files of a folder that hold
 a script, each one as soon as the search finds it.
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
       stopped there. Script Decompiler app is such a caller: it gives
       a bundle and a bound, and it shows the scripts that `list`
       prints.
     - Throws: `ScriptError` when the file cannot be read, with the
       text of the system: `open missing.scpt: no such file or directory`.
     */
    public init(at path: String, maximumFiles: Int? = nil) throws {
        try self.init(at: path, maximumFiles: maximumFiles, sorted: false, found: { _ in })
    }

    /**
     Finds the scripts of a file or of a folder as
     `init(at:maximumFiles:)` does, and gives each script to `found`
     as soon as it is known. The search of a large folder is long, and
     its first scripts are known at once.

     ```
     sorted is false    a script is given when a reader has found it (see `FolderReaders`):
                        the order can change from one run to the next
     sorted is true     the scripts are given in the order of `scripts`
     ```

     The main script of a folder is given first in the two cases. The
     scripts of a file are given when the file was read, in the order
     of `scripts`.

     A caller that shows the scripts of a folder while it is searched,
     like a window that the user can close, stops the search with
     `isStopped`. Script Decompiler app is such a caller: `file` tells
     it which file of the folder holds each script.

     - `found`: called on the thread of the caller.
     - `isStopped`: asked before each file of a folder, on the thread
       of the caller. When it answers true, the search ends: no other
       file is looked at, `found` is not called again, and `isCut` is
       true. `scripts` has what was found.
     - Throws: as `init(at:maximumFiles:)` does.
     */
    public init(
        at path: String, maximumFiles: Int? = nil, sorted: Bool, found: (ContainedScript) -> Void, isStopped: () -> Bool = { false },
    ) throws {
        var status = stat()
        if unsafe stat(path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR {
            self.init(kind: .folder, data: nil)
            self.readFolder(path, maximumFiles: maximumFiles, sorted: sorted, found: found, isStopped: isStopped)
            self.sort()
        } else {
            try self.init(kind: .file, data: readFile(path))
            if let fork = try? readFile(path + "/" + resourceForkPath), let file = ResourceFile(fork[...]) {
                self.add(file, in: fork, prefix: resourceForkPath + "/")
            }
            self.searchData()
            self.sort()
            self.scripts.forEach(found)
        }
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

    /**
     How many threads look at the files of a folder (`FolderReaders`):
     one for each core, and 6 at most. With more of them, a solid-state
     disk gives its files no sooner, and the system works more.
     */
    static let folderReaders = min(ProcessInfo.processInfo.activeProcessorCount, 6)

    /** How many do on a slow disk. They wait for the disk, so the number of cores does not count. */
    static let slowDiskFolderReaders = 16

    /**
     Looks at every file under a folder.

     This thread walks the folder, and other threads look at the files
     (`FolderReaders`). A script is given to `found` before the walk
     ends:

     ```
     the main script        looked at before the walk: it is the first script of `scripts`
     sorted is false        each script, when a reader has found it
     sorted is true         each script, when no file that is still to be looked at can have a
                            script before it
     ```

     **By name:** The walk then takes the entries of each folder in the
     order of their names (`walkFolder`), so the files come in the
     order of their paths, byte by byte. A file gives its own name, and
     names that start with it: `applet`, then
     `applet/..namedfork/rsrc/scpt:128`. So every script of a file that
     the walk has not reached, or that a reader has not ended, comes
     after the path of that file. The scripts that were found wait in
     `late`, and the ones that come before the first such file are
     given:

     ```
     the walk      applet        applet.rsrc      applet0
     a reader      ended         at work
     late          applet/..namedfork/rsrc/scpt:128        waits: applet.rsrc/scpt:128 comes before it
     ```
     */
    private mutating func readFolder(_ path: String, maximumFiles: Int?, sorted: Bool, found: (ContainedScript) -> Void, isStopped: () -> Bool) {
        // The scripts of each file, with the rank of the file in the walk.
        var parts: [(rank: Int, scripts: [ContainedScript])] = []
        var late = ScriptsByName()
        var stopped = false

        /**
         Takes what the readers found.

         - `last`: the path of the last file that the walk gave, from
           the folder. `nil` before the first one.
         */
        func take(_ news: FolderReaders<FolderFile, ScriptContainer>.News, last: String?) {
            for (rank, part) in news.found {
                self.isCut = self.isCut || part.isCut
                self.unreadFiles += part.unreadFiles
                self.mainFile = part.mainFile ?? self.mainFile
                guard !part.scripts.isEmpty else {
                    continue
                }
                parts.append((rank, part.scripts))
                for script in part.scripts where !stopped {
                    if sorted, !script.isMain {
                        late.insert(script)
                    } else {
                        found(script)
                    }
                }
            }
            // No file that is still to be looked at comes before this path.
            guard !stopped, let bound = news.earliest?.name ?? last else {
                return
            }
            while let first = late.first, !bound.utf8.lexicographicallyPrecedes(first.name.utf8) {
                found(late.removeFirst())
            }
        }

        let readers = FolderReaders(readers: Self.folderReaders, slowDiskReaders: Self.slowDiskFolderReaders) { Self.look(at: $0) }
        var hasMain = false
        var seen = 0
        walkFolder(path, byName: sorted) { entry in
            if entry.depth == 0, let size = Self.sizeOfMainFile(under: entry.path) {
                // The main script of a bundle is looked at before the walk: it is the first script.
                let main = FolderFile(path: (entry.path == "/" ? "" : entry.path) + "/" + bundleScriptPath, name: bundleScriptPath, size: size)
                take(.init(found: Self.look(at: main).map { [(-1, $0)] } ?? []), last: nil)
                hasMain = true
            }
            seen += 1
            if let maximumFiles, seen > maximumFiles {
                self.isCut = true
                return false
            }
            if isStopped() {
                self.isCut = true
                stopped = true
                return false
            }
            guard entry.kind == .file else {
                return true
            }
            let name = entry.pathFromFolder
            if !hasMain || name != bundleScriptPath {
                take(readers.give(FolderFile(path: entry.path, name: name, size: entry.size)), last: name)
            }
            return true
        }
        if stopped {
            readers.leaveTheRest()
        }
        take(readers.finish(), last: nil)
        while !stopped, !late.isEmpty {
            found(late.removeFirst())
        }
        // The order of the walk, whichever reader ended first.
        parts.sort { $0.rank < $1.rank }
        self.scripts += parts.flatMap(\.scripts)
    }

    /** One file of a folder, as the walk gives it to a reader. */
    private struct FolderFile: Sendable {
        var path: String
        /** The path of the file from the folder that was given. */
        var name: String
        var size: Int
    }

    /**
     Looks at one file of a folder, on the thread of a reader. What the
     file gives is a container of its own, which `readFolder` adds to
     the one of the folder. `nil` for a file that gives nothing.
     */
    private static func look(at file: FolderFile) -> ScriptContainer? {
        var part = ScriptContainer(kind: .folder, data: nil)
        part.examine(file.path, named: file.name, size: file.size)
        if file.name == bundleScriptPath, !part.scripts.contains(where: { $0.name == file.name }) {
            part.mainFile = file.path
        }
        for index in part.scripts.indices {
            part.scripts[index].file = file.name
        }
        return part.scripts.isEmpty && !part.isCut && part.unreadFiles == 0 && part.mainFile == nil ? nil : part
    }

    /**
     The size of the main script of a folder, when the walk of the
     folder finds this file: it is a file, and each folder above it is
     a folder. The walk follows no link under the folder that was
     given.

     The file has this exact name on the disk. A disk that does not
     tell `Main.scpt` from `main.scpt` finds the file under a name
     that it does not have: the walk gives that file under its own
     name, and it must not be looked at two times.
     */
    private static func sizeOfMainFile(under root: String) -> Int? {
        var path = root == "/" ? "" : root
        var status = stat()
        let parts = bundleScriptPath.split(separator: "/")
        for (index, part) in parts.enumerated() {
            path += "/" + part
            guard unsafe lstat(path, &status) == 0, status.st_mode & S_IFMT == (index == parts.count - 1 ? S_IFREG : S_IFDIR) else {
                return nil
            }
        }
        // The system gives the path with the names that the disk has.
        guard let real = unsafe realpath(path, nil) else {
            return nil
        }
        defer {
            unsafe free(real)
        }
        return unsafe String(cString: real).hasSuffix("/" + bundleScriptPath) ? Int(status.st_size) : nil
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
        // The size of the fork is asked first: most files have none, and the fork is then not opened.
        let forkSize: Int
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
            // It is asked of the open file: the system does not look for the path one more time.
            forkSize = unsafe fgetxattr(descriptor, XATTR_RESOURCEFORK_NAME, nil, 0, 0, 0)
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
            } else if size <= Self.maximumForkSize, AppleDouble.hasMagic(head) || MacBinary.hasHeader(head, size: size) || ResourceFile.hasHeader(head, size: size) {
                Self.readingInFull(size) {
                    if AppleDouble.hasMagic(head), let bytes = try? readFile(path), let double = AppleDouble(bytes) {
                        self.add(dataFork: double.dataFork, resourceFork: double.resourceFork, in: bytes, prefix: prefix, path: path)
                    } else if MacBinary.hasHeader(head, size: size), let bytes = try? readFile(path), let binary = MacBinary(bytes) {
                        self.add(dataFork: binary.dataFork, resourceFork: binary.resourceFork, in: bytes, prefix: prefix, path: path)
                    } else if ResourceFile.hasHeader(head, size: size), let bytes = try? readFile(path), let file = ResourceFile(bytes[...]) {
                        self.add(file, in: bytes, prefix: prefix, path: path)
                    }
                }
            }
        } else {
            forkSize = unsafe getxattr(path, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW)
        }
        if forkSize >= Self.smallestScript, forkSize <= Self.maximumForkSize {
            Self.readingInFull(forkSize) {
                if let fork = try? readFile(path + "/" + resourceForkPath), let file = ResourceFile(fork[...]) {
                    self.add(file, in: fork, prefix: prefix + resourceForkPath + "/", path: path + "/" + resourceForkPath)
                }
            }
        }
    }

    /** A file over this size is read in full by one reader of a folder at a time. */
    static let largeFileSize = 1 << 20

    private static let largeFile = NSLock()

    /**
     Runs `body`, which reads a file of `size` bytes in full. The
     readers of a folder do it one at a time for a large file: together
     they keep the bytes of one large file, as one reader does.
     */
    private static func readingInFull(_ size: Int, _ body: () -> Void) {
        let isLarge = size > self.largeFileSize
        if isLarge {
            self.largeFile.lock()
        }
        defer {
            if isLarge {
                self.largeFile.unlock()
            }
        }
        body()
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


/**
 Scripts that wait to be given, the first one by name at hand: a binary
 heap. A folder can hold many scripts that wait for one slow file, so
 the first one is found without a search of all of them.
 */
private struct ScriptsByName {
    private var heap: [ContainedScript] = []

    var isEmpty: Bool {
        self.heap.isEmpty
    }

    /** The script whose name comes first, byte by byte. */
    var first: ContainedScript? {
        self.heap.first
    }

    private func precedes(_ first: Int, _ second: Int) -> Bool {
        self.heap[first].name.utf8.lexicographicallyPrecedes(self.heap[second].name.utf8)
    }

    mutating func insert(_ script: ContainedScript) {
        self.heap.append(script)
        var child = self.heap.count - 1
        while child > 0, self.precedes(child, (child - 1) / 2) {
            self.heap.swapAt(child, (child - 1) / 2)
            child = (child - 1) / 2
        }
    }

    mutating func removeFirst() -> ContainedScript {
        self.heap.swapAt(0, self.heap.count - 1)
        let first = self.heap.removeLast()
        var parent = 0
        while true {
            var least = parent
            for child in [2 * parent + 1, 2 * parent + 2] where child < self.heap.count && self.precedes(child, least) {
                least = child
            }
            guard least != parent else {
                return first
            }
            self.heap.swapAt(parent, least)
            parent = least
        }
    }
}
