@testable import Extensions
import Foundation
import Testing

/** Makes a folder for a test, and removes it when `body` ends. */
private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("osatool-walk-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

private func write(_ text: String, _ path: String, in folder: URL) throws {
    let file = folder.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
}

/** The entries of a walk, each as its kind and its path from the folder. */
private func entries(of folder: String, byName: Bool = true) -> [String] {
    var found: [String] = []
    walkFolder(folder, byName: byName) { entry in
        found.append("\(entry.kind) \(entry.pathFromFolder)")
        return true
    }
    return found
}

/**
 A walk by name gives the files in the order of their paths, byte by
 byte: the name of a folder counts as if it ended with a slash. A
 folder comes before what it holds, and the folder that was given comes
 first. A file whose name starts with a dot is a file like the others.
 */
@Test func `a walk by name gives the files in the order of their paths`() throws {
    try withFolder { folder in
        for path in ["Scripts/main.scpt", "Scripts 2/a.scpt", "Scripts.scpt", "Scripts0", "a/b/c/deep.txt", "a/b.txt", ".hidden", "._Scripts0"] {
            try write("x", path, in: folder)
        }
        let found = entries(of: folder.path)
        #expect(found == [
            "folder ", "file ._Scripts0", "file .hidden", "folder Scripts 2", "file Scripts 2/a.scpt", "file Scripts.scpt", "folder Scripts",
            "file Scripts/main.scpt", "file Scripts0", "folder a", "file a/b.txt", "folder a/b", "folder a/b/c", "file a/b/c/deep.txt",
        ])
        let files = found.filter { $0.hasPrefix("file ") }.map { String($0.dropFirst(5)) }
        #expect(files == files.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
        // The order of the disk has the same entries.
        #expect(entries(of: folder.path, byName: false).sorted() == found.sorted())
    }
}

/**
 An entry has its name, its path from the folder as it was given, its
 depth, and for a file its size and the size of its resource fork.
 */
@Test func `an entry of a walk has its path, its depth and its sizes`() throws {
    try withFolder { folder in
        try write("12345", "Contents/Info.plist", in: folder)
        try write("abc", "Contents/Resources/applet.rsrc", in: folder)
        let fork = folder.appendingPathComponent("Contents/Resources/applet.rsrc/..namedfork/rsrc")
        try Data(repeating: 7, count: 300).write(to: fork)
        var found: [String: FolderEntry] = [:]
        // The last slashes of the folder are not a part of the paths.
        #expect(walkFolder(folder.path + "//") { entry in
            found[entry.pathFromFolder] = entry
            return true
        })
        #expect(found.count == 5)
        #expect(found[""]?.kind == .folder)
        #expect(found[""]?.path == folder.path)
        #expect(found[""]?.depth == 0)
        #expect(found["Contents"]?.kind == .folder)
        let list = try #require(found["Contents/Info.plist"])
        #expect(list.kind == .file)
        #expect(list.name == "Info.plist")
        #expect(list.path == folder.path + "/Contents/Info.plist")
        #expect(list.depth == 2)
        #expect(list.size == 5)
        #expect(list.forkSize == 0)
        let resources = try #require(found["Contents/Resources/applet.rsrc"])
        #expect(resources.depth == 3)
        #expect(resources.size == 3)
        #expect(resources.forkSize == 300)
    }
}

/**
 A link is an entry of its own, and the walk does not go through it: a
 link to a folder above would never end. Only the folder that is given
 can be a link.
 */
@Test func `a walk follows no link but the folder that is given`() throws {
    try withFolder { folder in
        try write("x", "real/inside.txt", in: folder)
        try write("x", "other/far.txt", in: folder)
        let manager = FileManager.default
        try manager.createSymbolicLink(atPath: folder.appendingPathComponent("real/up").path, withDestinationPath: "..")
        try manager.createSymbolicLink(atPath: folder.appendingPathComponent("real/away").path, withDestinationPath: "../other")
        try manager.createSymbolicLink(atPath: folder.appendingPathComponent("real/gone").path, withDestinationPath: "nothing")
        try manager.createSymbolicLink(atPath: folder.appendingPathComponent("given").path, withDestinationPath: "real")
        let expected = ["folder ", "link away", "link gone", "file inside.txt", "link up"]
        #expect(entries(of: folder.appendingPathComponent("real").path) == expected)
        #expect(entries(of: folder.appendingPathComponent("given").path) == expected)
    }
}

/** The walk stops when it is told to, and it tells when there is nothing to walk. */
@Test func `a walk stops when it is asked, and tells a path with nothing`() throws {
    try withFolder { folder in
        for index in 0 ..< 50 {
            try write("x", "f\(index)/file.txt", in: folder)
        }
        var count = 0
        #expect(walkFolder(folder.path) { _ in
            count += 1
            return count < 7
        })
        #expect(count == 7)
        #expect(!walkFolder(folder.path + "/missing") { _ in true })
        // A file is its own only entry.
        var kinds: [FolderEntry.Kind] = []
        #expect(walkFolder(folder.path + "/f0/file.txt") { entry in
            kinds.append(entry.kind)
            return true
        })
        #expect(kinds == [.file])
    }
}

/** A folder that cannot be read gives its entry, and the walk goes on after it. */
@Test func `a walk goes on after a folder that cannot be read`() throws {
    try withFolder { folder in
        try write("x", "closed/secret.txt", in: folder)
        try write("x", "open/file.txt", in: folder)
        let closed = folder.appendingPathComponent("closed").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed) }
        #expect(entries(of: folder.path) == ["folder ", "folder closed", "folder open", "file open/file.txt"])
    }
}

/**
 A folder has more entries than the system gives at once: the walk asks
 again until it has all of them.
 */
@Test func `a walk gives every entry of a large folder`() throws {
    try withFolder { folder in
        let names = (0 ..< 3000).map { "a file with a rather long name, so that the entries do not fit in one answer \($0).txt" }
        for name in names {
            try write("x", name, in: folder)
        }
        var found: [String] = []
        walkFolder(folder.path) { entry in
            if entry.kind == .file {
                found.append(entry.name)
            }
            return true
        }
        #expect(found.sorted() == names.sorted())
    }
}

/**
 A file system that cannot give the entries of a folder at once gets
 one call for each entry. The two ways give the same entries.
 */
@Test func `the slow listing of a folder gives the same entries`() throws {
    try withFolder { folder in
        try write("12345", "file.txt", in: folder)
        try write("x", "sub/inner.txt", in: folder)
        try write("abc", "forked", in: folder)
        try Data(repeating: 7, count: 300).write(to: folder.appendingPathComponent("forked/..namedfork/rsrc"))
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("link").path, withDestinationPath: "file.txt")
        var listing = FolderListing()
        let fast = listing.items(at: folder.path, isGiven: true, byName: true)
        let slow = listing.items(at: folder.path, isGiven: true, byName: true, isBulk: false)
        #expect(fast == slow)
        #expect(fast == [
            FolderItem(name: "file.txt", kind: .file, size: 5),
            FolderItem(name: "forked", kind: .file, size: 3, forkSize: 300),
            FolderItem(name: "link", kind: .link),
            FolderItem(name: "sub", kind: .folder),
        ])
        // A link to a folder is refused for a folder of the walk.
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("to sub").path, withDestinationPath: "sub")
        #expect(listing.items(at: folder.path + "/to sub", isGiven: false, byName: true).isEmpty)
        #expect(listing.items(at: folder.path + "/to sub", isGiven: true, byName: true).map(\.name) == ["inner.txt"])
    }
}
