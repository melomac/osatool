import Extensions
import Forks
import Foundation

/**
 The old dictionaries of one file: the words of its `aete` resources,
 and what the file says of itself.

 The resources of a file are found in four places:

 ```
 Name.rsrc              a resource file: the resources are the data of the file
 Name.bin               a MacBinary file, which holds the two forks of a file
 ._Name                 an AppleDouble file, which holds the resource fork of the file `Name`
 Name/..namedfork/rsrc  the resource fork of the file itself
 ```

 The first bytes of the file tell which of the first three it is, not
 its name.

 **The name:** A MacBinary file keeps the name that the file had, and
 an AppleDouble file is named after its file. So the three give the
 name of the application:

 ```
 CodeWarrior IDE 2.1.bin      "CodeWarrior IDE 2.1", from the header
 ._BBEdit 4.5                 "BBEdit 4.5"
 Thing.rsrc                   "Thing"
 ```

 A name of the classic Mac OS has no extension: `CodeWarrior IDE 2.1`
 is the whole name.

 **The language:** A file can have one resource for each language (see
 `AETEHeader`). The English ones are read. A file with none gives the
 words of its other resources in the Roman script.

 **Several resources:** Each one is read by its own rules (see
 `AETEDefinitions`), and a code keeps the word of the first resource
 that has it. The resource 0 comes first, then the others in the order
 of the file. The compiler of macOS reads the resource 0 of an
 application and no other, whatever its language. The classic Mac OS
 gave a script every resource: Find File has its words in the
 resource 128, and Apple System Profiler in the resource 1100.

 **A compressed resource** is not read. System 7 can keep the data of a
 resource in a compressed form, which starts with `A8 9F 65 72`, and
 Apple did so for its own files: the old scripting additions, the
 Finder. macOS does not expand this form either.
 */
struct ResourceTerminology {
    /** The name of the file, without what wraps it. */
    var name: String
    /** The words of the resources, or `nil` when the file gives none. */
    var dictionary: ScriptingDictionary?
    /** The type of the file, like `APPL`, when the file tells it. */
    var type: Code4?
    /** The creator of the file: the signature of its application. */
    var creator: Code4?
    /** The icon of the file, when its resources have one for its type: see `ClassicIcon`. */
    var icon: ClassicIcon?
    /** One line for each thing that is not read. */
    var problems: [String] = []

    /** True for a file that has words of its own: see `applicationFileTypes`. */
    var isApplication: Bool {
        self.type.map(applicationFileTypes.contains) == true
    }

    /** The type of the resource. */
    static let resourceType = Array("aete".utf8)

    /** The first bytes of the data of a compressed resource. */
    static let compressedSignature: [UInt8] = [0xa8, 0x9f, 0x65, 0x72]

    /** How many bytes tell what a file is: the header of a MacBinary file. */
    static let headSize = MacBinary.headerSize

    /**
     Reads the `aete` resources of the file at `path`.

     Only the first bytes of the file are read at first. The rest is
     read when they start a resource file, a MacBinary file or an
     AppleDouble file.

     - Returns: `nil` when the file holds no resources: it is no such
       file, and it has no resource fork.
     */
    init?(at path: String) {
        self.name = (path as NSString).lastPathComponent
        // The bytes that hold a resource fork, and where the fork is in them.
        var forks: [(bytes: [UInt8], fork: Range<Int>)] = []
        if let head = path.fileHead(Self.headSize),
           AppleDouble.hasMagic(head.bytes) || MacBinary.hasHeader(head.bytes, size: head.size) || ResourceFile.hasHeader(head.bytes, size: head.size),
           let data = try? path.definitionFileData()
        {
            let bytes = [UInt8](data)
            if let double = AppleDouble(bytes) {
                if self.name.hasPrefix("._") {
                    self.name.removeFirst(2)
                }
                // The Finder information starts with the type and the creator.
                if let information = double.entries.first(where: { $0.kind == 9 })?.data, information.count >= 8 {
                    self.type = Code4(bytes: bytes[information.lowerBound ..< information.lowerBound + 4])
                    self.creator = Code4(bytes: bytes[information.lowerBound + 4 ..< information.lowerBound + 8])
                }
                if let fork = double.resourceFork {
                    forks.append((bytes, fork))
                }
            } else if let binary = MacBinary(bytes) {
                self.name = String(macRoman: bytes[2 ..< 2 + Int(bytes[1])])
                self.type = Code4(bytes: bytes[65 ..< 69])
                self.creator = Code4(bytes: bytes[69 ..< 73])
                if let fork = binary.resourceFork {
                    forks.append((bytes, fork))
                }
            } else {
                if (self.name as NSString).pathExtension.lowercased() == "rsrc" {
                    self.name = (self.name as NSString).deletingPathExtension
                }
                forks.append((bytes, 0 ..< bytes.count))
            }
        }
        // The resource fork of the file itself: the system gives it as a file of its own.
        let forkPath = path + "/..namedfork/rsrc"
        if let size = (try? FileManager.default.attributesOfItem(atPath: forkPath))?[.size] as? Int, size > 0,
           let data = try? forkPath.definitionFileData()
        {
            forks.append(([UInt8](data), 0 ..< data.count))
            // The Finder information of the file: a code of four zeros is no code.
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            func code(_ key: FileAttributeKey) -> Code4? {
                (attributes?[key] as? NSNumber).flatMap { $0.uint32Value == 0 ? nil : Code4(rawValue: $0.uint32Value) }
            }
            self.type = self.type ?? code(.hfsTypeCode)
            self.creator = self.creator ?? code(.hfsCreatorCode)
        }
        if forks.isEmpty {
            return nil
        }

        var english: [(id: Int, data: ArraySlice<UInt8>)] = []
        var others: [(id: Int, data: ArraySlice<UInt8>)] = []
        var compressed = 0
        var otherScripts = 0
        for (bytes, fork) in forks {
            guard let file = ResourceFile(bytes[fork]) else {
                continue
            }
            self.icon = self.icon ?? ClassicIcon(of: file, in: bytes, type: self.type)
            for resource in file.resources where resource.type == Self.resourceType {
                let data = bytes[resource.data]
                let header = AETEHeader(data)
                // The attribute alone does not tell: some resources have it with plain data.
                if resource.isCompressed, data.starts(with: Self.compressedSignature) {
                    compressed += 1
                } else if header?.isRoman == false {
                    otherScripts += 1
                } else if header?.isEnglish == true {
                    english.append((resource.id, data))
                } else {
                    others.append((resource.id, data))
                }
            }
        }
        let chosen = english.isEmpty ? others : english
        for (_, data) in chosen.filter({ $0.id == 0 }) + chosen.filter({ $0.id != 0 }) {
            do {
                let words = try parseAETE(name: self.name, data: data)
                if self.dictionary == nil {
                    self.dictionary = words
                } else {
                    self.dictionary?.merge(words)
                }
            } catch {
                self.problems.append("\(path): \(error.message)")
            }
        }
        // A resource with no suite, or with suites that have nothing, gives no dictionary.
        if let dictionary = self.dictionary, dictionary.commands.isEmpty, dictionary.terms.isEmpty, dictionary.enums.isEmpty, dictionary.plurals.isEmpty {
            self.dictionary = nil
        }
        self.dictionary?.sources = [path]
        self.dictionary?.icon = self.icon
        if compressed == 1 {
            self.problems.append("\(path): 1 aete resource is compressed, and it is not read")
        } else if compressed > 1 {
            self.problems.append("\(path): \(compressed) aete resources are compressed, and they are not read")
        }
        if otherScripts > 0, compressed == 0, english.isEmpty, others.isEmpty {
            self.problems.append("\(path): no aete resource is in the Roman script, so none is read")
        }
    }
}

/**
 The types of a file that has words of its own: an application, the
 Finder, a control panel or a desk accessory that is an application,
 and an application that runs in the background.
 */
let applicationFileTypes: Set<Code4> = ["APPL", "FNDR", "APPC", "APPD", "appe"]

/**
 The creators whose files give their words to an application with
 another creator. In System 7.5 the words of the Finder are in the
 file "Finder Scripting Extension", with a creator of its own.
 */
let creatorsOfAnotherApplication: [Code4: Code4] = ["fsfx": "MACS"]

/**
 Gives each old dictionary the name of its application.

 An application of the classic Mac OS can take words from its
 plug-ins: when it runs, it can answer for its terminology itself, with
 its own `aete` resource and those of its plug-ins. The files show it
 by their creator:

 ```
 Metrowerks CodeWarrior/
   CodeWarrior IDE 2.1                 APPL  CWIE    the application
   CodeWarrior Plugins/
     Preference Panels/
       68K CodeGen                     PanL  CWIE    its words go to "CodeWarrior IDE 2.1"
 ```

 So a file that is no application gives its words to the application
 with its creator in the nearest folder around it: its dictionary gets
 the name, the creator and the icon of that application. A file with
 no such application stays a dictionary of its own name.

 - `files`: for each file, its path and what was read from it.
 - Returns: the dictionaries, the applications first, each in path order.
 */
func namedAfterApplications(_ files: [(path: String, resources: ResourceTerminology)]) -> [ScriptingDictionary] {
    let sorted = files.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
    func folder(_ path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }
    /** The first application with a creator in a folder: its name and its icon. */
    var applications: [String: (name: String, icon: ClassicIcon?)] = [:]
    func key(_ creator: Code4, _ folder: String) -> String {
        creator.text + "\u{0}" + folder
    }
    for (path, resources) in sorted where resources.isApplication {
        if let creator = resources.creator, applications[key(creator, folder(path))] == nil {
            applications[key(creator, folder(path))] = (resources.name, resources.icon)
        }
    }
    func application(around path: String, creator: Code4) -> (name: String, creator: Code4, icon: ClassicIcon?)? {
        let wanted = creatorsOfAnotherApplication[creator] ?? creator
        var around = folder(path)
        while true {
            if let found = applications[key(wanted, around)] {
                return (found.name, wanted, found.icon)
            }
            let parent = folder(around)
            if parent == around || around.isEmpty {
                return nil
            }
            around = parent
        }
    }
    // Only an application is found by its creator: a document has the creator of its editor.
    var result: [ScriptingDictionary] = sorted.filter(\.resources.isApplication).compactMap { file in
        var dictionary = file.resources.dictionary
        dictionary?.creator = file.resources.creator.flatMap { $0.isCreator ? $0 : nil } ?? Code4()
        return dictionary
    }
    for (path, resources) in sorted where !resources.isApplication {
        guard var dictionary = resources.dictionary else {
            continue
        }
        if let creator = resources.creator, let application = application(around: path, creator: creator) {
            // The words are now words of the application: a script finds them as it finds the application.
            dictionary.name = application.name
            dictionary.creator = application.creator.isCreator ? application.creator : Code4()
            dictionary.icon = application.icon
        }
        result.append(dictionary)
    }
    return result
}

extension String {
    /**
     The first bytes of the file at this path, and the size of the file.

     - Returns: `nil` when the path does not lead to a file that can be read.
     */
    func fileHead(_ count: Int) -> (bytes: [UInt8], size: Int)? {
        let real = (self as NSString).resolvingSymlinksInPath
        guard
            let attributes = try? FileManager.default.attributesOfItem(atPath: real),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let size = attributes[.size] as? Int,
            let handle = FileHandle(forReadingAtPath: real)
        else {
            return nil
        }
        defer { try? handle.close() }
        return ([UInt8]((try? handle.read(upToCount: count)) ?? Data()), size)
    }
}
