import Forks
import Foundation

/**
 The data that a file holds for a source text, when the file is not
 the text itself: the app shows it as the source of a script when it
 is text. It is public on the branch `app` only: this branch is not
 pushed to the public repository.
 */
public struct WrappedText: Sendable, Equatable {
    /** The name of the file that was wrapped, when the file tells it: a MacBinary file does. */
    public var name: String?
    /** The bytes: a data fork, or a `TEXT` resource. They are not known to be text. */
    public var bytes: [UInt8]

    public init(name: String? = nil, bytes: [UInt8]) {
        self.name = name
        self.bytes = bytes
    }
}

/**
 Finds the data of a file where a source text can be, as
 `ScriptContainer` finds a compiled script:

 ```
 a MacBinary file                   its data fork, or else the first TEXT resource of its resource fork
 an AppleSingle, AppleDouble file   the same
 a resource file                    its first TEXT resource
 every other file                   the first TEXT resource of its resource fork
 ```

 The bytes are given as they are: the caller tells if they are text.
 A resource that is compressed is not read. A data fork that the file
 holds with no byte is none: the resource fork is then looked at.

 The file and its resource fork are read whole, so neither is read
 when it is larger than 64 MB (`ScriptContainer.maximumForkSize`).

 - Returns: `nil` when the file is no file or cannot be read, when it
   is too large, and when it has no such data.
 */
public func wrappedText(atPath path: String) -> WrappedText? {
    var status = stat()
    guard unsafe lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFREG, Int(status.st_size) <= ScriptContainer.maximumForkSize else {
        return nil
    }
    func text(ofResources bytes: [UInt8], in range: Range<Int>? = nil) -> [UInt8]? {
        let fork = bytes[range ?? bytes.startIndex ..< bytes.endIndex]
        guard let file = ResourceFile(fork) else {
            return nil
        }
        return file.resources.first { $0.typeText == "TEXT" && !$0.isCompressed && !$0.data.isEmpty }.map { Array(bytes[$0.data]) }
    }
    if let data = try? readFile(path), !data.isEmpty {
        // An AppleSingle file can have an entry for a data fork of no byte.
        func fork(_ range: Range<Int>?) -> [UInt8]? {
            range.flatMap { $0.isEmpty ? nil : Array(data[$0]) }
        }
        if let double = AppleDouble(data) {
            if let found = fork(double.dataFork) ?? double.resourceFork.flatMap({ text(ofResources: data, in: $0) }) {
                return WrappedText(name: nil, bytes: found)
            }
        } else if let binary = MacBinary(data) {
            if let found = fork(binary.dataFork) ?? binary.resourceFork.flatMap({ text(ofResources: data, in: $0) }) {
                // The header was checked: the name has 1 to 63 bytes, after its length.
                return WrappedText(name: String(macRoman: Array(data[2 ..< 2 + Int(data[1])])), bytes: found)
            }
        } else if let found = text(ofResources: data) {
            return WrappedText(name: nil, bytes: found)
        }
    }
    // The size of the fork is asked first: a file of a few bytes can have a fork of any size.
    let forkSize = unsafe getxattr(path, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW)
    if forkSize > 0, forkSize <= ScriptContainer.maximumForkSize, let fork = try? readFile(path + "/" + resourceForkPath), let found = text(ofResources: fork) {
        return WrappedText(name: nil, bytes: found)
    }
    return nil
}
