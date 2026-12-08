import Extensions
import FAS
import Forks
import Foundation
import OSAToolbox

/**
 The entry point libFuzzer calls for the fourth target: the readers of
 what holds a script.

 `list`, `decompile` and `disassemble` are given files of every kind: a
 file with a resource fork, an AppleDouble file of an archive, a
 MacBinary file, a program with a script inside. Each input is given to
 every reader:

 ```
 input ─┬─ ResourceFile       a resource fork, or a resource file
        ├─ AppleDouble        a fork kept in a file of its own, and AppleSingle
        ├─ MacBinary          the two forks of a file of the classic Mac OS, in one file
        ├─ scriptKind         a script, known by its first and last bytes
        ├─ findScripts        the scripts inside other data
        └─ ScriptContainer    all of them, as the commands use them
 ```

 An input that a reader refuses is fine. A crash, a run that takes too
 long, or too much memory is a finding. So is a promise of a reader
 that is broken:

 * a resource, a part and a script are inside the input;
 * a reader gives the same answer for the input alone, and for the
   input as a part of a larger array;
 * the first bytes that say whether a file of a folder is read in full
   (`hasHeader`, `hasMagic`) accept every file that the reader accepts;
 * a script that the search found is read again as a script, and the
   scripts are in the order of the data, with no byte in two of them;
 * each script of the container has a name of its own, and it gives its
   bytes, of the size that it tells.

 A folder is not fuzzed: the walk reads no format, and what it does
 with a file is decided by the functions above.
 */
@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzContainerInput(_ start: UnsafePointer<UInt8>?, _ count: Int) -> CInt {
    let input: [UInt8] = if let start = unsafe start, count > 0 {
        unsafe Array(UnsafeBufferPointer(start: start, count: count))
    } else {
        []
    }
    // Foundation frees its objects when a pool ends, and libFuzzer has none around its loop.
    autoreleasepool {
        checkResourceFile(input)
        checkAppleDouble(input)
        checkMacBinary(input)
        checkFoundScripts(input)
        checkContainer(input)
    }
    return 0
}

/** Stops the run when a promise is broken: libFuzzer then saves the input. */
private func check(_ condition: Bool, _ message: @autoclosure () -> String) {
    if !condition {
        fatalError(message())
    }
}

/** How many bytes are put before the input, to read it as a part of a larger array. */
private let padding = 3

private func checkResourceFile(_ input: [UInt8]) {
    let file = ResourceFile(input[...])
    let padded = [UInt8](repeating: 0xa5, count: padding) + input + [0x5a]
    let moved = ResourceFile(padded[padding ..< padding + input.count])
    check((file == nil) == (moved == nil), "a resource file is read alone and not as a part, or the reverse")
    guard let file, let moved else {
        return
    }
    check(ResourceFile.hasHeader(input.prefix(16), size: input.count), "a resource file is read, and its header is refused")
    check(file.resources.count <= ResourceFile.maximumReferences, "a resource file gives more resources than its bound")
    check(file.isCut == moved.isCut && file.resources.count == moved.resources.count, "a resource file as a part gives other resources")
    for (resource, other) in zip(file.resources, moved.resources) {
        check(resource.data.lowerBound >= 0 && resource.data.upperBound <= input.count, "a resource is not inside the file")
        var back = other
        back.data = other.data.lowerBound - padding ..< other.data.upperBound - padding
        check(resource == back, "a resource file as a part gives another resource")
        _ = resource.typeText
        _ = resource.isCompressed
    }
}

private func checkMacBinary(_ input: [UInt8]) {
    guard let binary = MacBinary(input) else {
        return
    }
    check(MacBinary.hasHeader(input.prefix(scriptHeadSize), size: input.count), "a MacBinary file is read, and its header is refused")
    for fork in [binary.dataFork, binary.resourceFork].compactMap(\.self) {
        check(fork.lowerBound >= MacBinary.headerSize && fork.upperBound <= input.count, "a fork of a MacBinary file is not inside the file")
    }
    if let data = binary.dataFork, let resources = binary.resourceFork {
        check(data.upperBound <= resources.lowerBound, "the two forks of a MacBinary file share bytes")
    }
}

private func checkAppleDouble(_ input: [UInt8]) {
    guard let double = AppleDouble(input) else {
        return
    }
    check(AppleDouble.hasMagic(input.prefix(scriptHeadSize)), "an AppleDouble file is read, and its magic is refused")
    for entry in double.entries {
        check(entry.data.lowerBound >= 0 && entry.data.upperBound <= input.count, "a part of an AppleDouble file is not inside the file")
    }
    if let fork = double.resourceFork, let file = ResourceFile(input[fork]) {
        for resource in file.resources {
            check(resource.data.lowerBound >= fork.lowerBound && resource.data.upperBound <= fork.upperBound, "a resource is not inside its fork")
        }
    }
    _ = double.dataFork
}

private func checkFoundScripts(_ input: [UInt8]) {
    // What the walk of a folder asks for each file.
    let head = Array(input.prefix(scriptHeadSize))
    _ = scriptKind(head: head, tail: Array(input.suffix(scriptTailSize)), size: input.count)

    let found = findScripts(in: input)
    check(found.scripts.count <= maximumFoundScripts, "the search gives more scripts than its bound")
    var end = 0
    for script in found.scripts {
        check(script.range.lowerBound >= end && script.range.upperBound <= input.count, "a found script is not after the one before it, or not inside the data")
        end = script.range.upperBound
        let bytes = Array(input[script.range])
        check(scriptKind(bytes[...]) == script.kind, "a found script is not known by its bytes")
        switch script.kind {
        case .appleScript: check((try? parse(bytes, options: ParseOptions())) != nil, "a found script is not read again")
        case .javaScript: check((try? javaScriptSource(bytes)) != nil, "a found JavaScript script is not read again")
        }
    }
}

/** How many scripts of one container are asked for their bytes: a small map can name thousands of them. */
private let readScripts = 64

private func checkContainer(_ input: [UInt8]) {
    let container = ScriptContainer(data: input)
    var names: Set<String> = []
    for (index, script) in container.scripts.enumerated() {
        check(names.insert(script.name).inserted, "two scripts have the name \(script.name)")
        check(!script.isMain || index == 0, "the main script is not the first one")
        if index < readScripts {
            guard let bytes = try? script.bytes() else {
                fatalError("the script \(script.name) does not give its bytes")
            }
            check(bytes.count == script.size, "the script \(script.name) does not have the size that it tells")
            check(scriptKind(bytes[...]) != nil, "the script \(script.name) is not known by its bytes")
        }
    }
    if let chosen = container.defaultScript {
        check(chosen.name == container.scripts.first?.name, "the script that is read by default is not the first one")
    }
}
