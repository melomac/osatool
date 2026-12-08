import Extensions
import Foundation

/** The language of a compiled script. */
package enum ScriptKind: Equatable, Sendable {
    case appleScript
    case javaScript
}

/** How many bytes of the start of a file `scriptKind(head:tail:size:)` needs: enough for a `#!` line. */
package let scriptHeadSize = 4096

/** How many bytes of the end of a file `scriptKind(head:tail:size:)` needs: the fixed part of a trailer. */
package let scriptTailSize = 12

/**
 Says whether data of `size` bytes is a compiled script that the tool
 reads, from its first and its last bytes alone. So a folder can be
 searched for scripts without reading each file in full.

 The answer is the one of `decompile`:

 ```
 the trailer names the JavaScript component, or the data starts with "JsOsaDAS"    JavaScript
 the data starts with "FasdUAS "                                                   AppleScript
 ```

 Both are looked for after a `#!` line. A line that does not end inside
 `head` gives no script.

 - `head`: the first bytes of the data, `scriptHeadSize` of them or all.
 - `tail`: the last bytes of the data, `scriptTailSize` of them or all.
 */
package func scriptKind(head: [UInt8], tail: [UInt8], size: Int) -> ScriptKind? {
    guard let start = endOfHashbang(head), start <= head.count else {
        return nil
    }
    let body = head[start...]
    // A trailer counts only when all of it comes after the `#!` line.
    let trailer = size - start >= scriptTailSize ? scriptTrailer(tail[...]) : nil
    if trailer?.component == javaScriptComponent || body.starts(with: javaScriptMagic) {
        return .javaScript
    }
    if body.starts(with: appleScriptMagic) {
        return .appleScript
    }
    return nil
}

/** Says whether the data is a compiled script that the tool reads: see `scriptKind(head:tail:size:)`. */
package func scriptKind(_ data: ArraySlice<UInt8>) -> ScriptKind? {
    scriptKind(head: Array(data.prefix(scriptHeadSize)), tail: Array(data.suffix(scriptTailSize)), size: data.count)
}

/** A compiled script that was found inside other data. */
package struct FoundScript: Equatable, Sendable {
    /** Where the script is, from its magic to the end of its trailer. */
    package var range: Range<Int>
    package var kind: ScriptKind
}

/** How many compiled scripts `findScripts` gives for one file. */
package let maximumFoundScripts = 64

/** How many times `findScripts` reads data to see whether it is a script. */
let maximumFindAttempts = 1024

/** How many trailers `findScripts` keeps the place of. */
let maximumFindTrailers = 1 << 20

/** How many times `findScripts` looks at a trailer after a magic, for all the magics of the data. */
let maximumFindChecks = 4 << 20

/**
 Finds the compiled scripts that other data holds as they are: a
 program, a property list in the binary form, an archive that does not
 compress, a memory image.

 A script starts with its magic, `FasdUAS ` or `JsOsaDAS`, and it ends
 with a trailer that names its component. Between the two, nothing says
 how long the script is. So each trailer after a magic is tried, the
 nearest first, and the data from the magic to that trailer must be read
 as a script with no error:

 ```
 … FasdUAS 1.101.10 … FasdUAS 1.101.10 … ascr 0001 000d fadedead … ascr 0001 000d fadedead …
   └ a script that carries another one as data: the first trailer ends the inner script,
     and the outer script is cut there; the second trailer gives the whole script
 ```

 A script inside a script that was found is not given again:
 `decompile` opens it from the script that carries it.

 The size of a script is even, as a compiler writes it, and as the
 system wants it for a file.

 The work stays in proportion to the size of the data, whatever the
 data is. A file can be made of magics and trailers alone, and each
 pair of them would be one more reading:

 ```
 the scripts that are given                          maximumFoundScripts
 the readings of data as a script                    maximumFindAttempts
 the bytes of all these readings                     eight times the size of the data
 the trailers whose place is kept                    maximumFindTrailers
 the trailers that are looked at, for all magics     maximumFindChecks
 ```

 `isCut` says that one of these bounds stopped the search: there can be
 more scripts.
 */
package func findScripts(in data: [UInt8]) -> (scripts: [FoundScript], isCut: Bool) {
    var found: [FoundScript] = []
    var isCut = false
    data.withUnsafeBytes { buffer in
        guard let base = buffer.baseAddress else {
            return
        }
        /** The first place of `needle` at or after `offset`. */
        func next(_ needle: [UInt8], from offset: Int) -> Int? {
            guard offset >= 0, offset + needle.count <= buffer.count, let match = unsafe memmem(base + offset, buffer.count - offset, needle, needle.count) else {
                return nil
            }
            return unsafe base.distance(to: UnsafeRawPointer(match))
        }
        // The end of each trailer, in the order of the data.
        var ends: [Int] = []
        var offset = 0
        while let position = next(trailerMagic, from: offset) {
            if ends.count == maximumFindTrailers {
                isCut = true
                break
            }
            ends.append(position + trailerMagic.count)
            offset = position + 1
        }
        guard !ends.isEmpty else {
            return
        }
        var attempts = 0
        var checks = 0
        var readable = data.count.multipliedReportingOverflow(by: 8).partialValue
        // The next magic of each language is looked for only once the search has passed the last one.
        var appleScript = next(appleScriptMagic, from: 0)
        var javaScript = next(javaScriptMagic, from: 0)
        while appleScript != nil || javaScript != nil {
            let isAppleScript = appleScript != nil && (javaScript == nil || appleScript! < javaScript!)
            let start = (isAppleScript ? appleScript : javaScript)!
            let kind: ScriptKind = isAppleScript ? .appleScript : .javaScript
            let component = isAppleScript ? appleScriptComponent : javaScriptComponent
            // The first end that leaves room for a magic, two versions and a trailer.
            var low = 0
            var high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if ends[middle] < start + 16 + scriptTailSize {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            var after = start + 1
            for end in ends[low...] {
                if checks == maximumFindChecks {
                    isCut = true
                    return
                }
                checks += 1
                // The form of the trailer, read in place: this line runs for every pair of a magic and a trailer.
                guard (end - start) % 2 == 0, unsafe buffer[end - 8] == 0, unsafe buffer[end - 7] == 1, unsafe memcmp(base + end - scriptTailSize, component, 4) == 0 else {
                    continue
                }
                let candidate = data[start ..< end]
                if found.count == maximumFoundScripts || attempts == maximumFindAttempts || candidate.count > readable {
                    isCut = true
                    return
                }
                attempts += 1
                readable -= candidate.count
                let bytes = Array(candidate)
                let isScript = switch kind {
                case .appleScript: (try? parse(bytes, options: ParseOptions())) != nil
                case .javaScript: (try? javaScriptSource(bytes)) != nil
                }
                if isScript {
                    found.append(FoundScript(range: start ..< end, kind: kind))
                    after = end
                    break
                }
            }
            // A magic inside a script that was found is passed over.
            if let position = appleScript, position < after {
                appleScript = next(appleScriptMagic, from: after)
            }
            if let position = javaScript, position < after {
                javaScript = next(javaScriptMagic, from: after)
            }
        }
    }
    return (found, isCut)
}
