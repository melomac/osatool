import Foundation
import OSAToolbox

/**
 The entry point libFuzzer calls, once for every input it creates.

 libFuzzer starts from the sample scripts, changes some bytes, runs this
 function, and looks at which branches of the code were reached. An
 input that reaches new code is kept and changed again:

 ```
 corpus ──▶ mutate ──▶ fuzzScriptsInput ──▶ new coverage? ──yes──▶ add to corpus
    ▲                         │
    └─────────────────────────┘      crash, hang or memory growth ──▶ saved to artifacts
 ```

 The whole library runs on each input:

 1. `disassemble`, then the text and JSON printers.
 2. `decompile` with the `strings` pass, then the source printer. A
    JavaScript for Automation script goes another way there: its source
    is taken out of a property list.
 3. The tokens of the source and the places of its code, which a
    program that shows the source reads.
 4. `carriedScripts`: the compiled scripts that the script holds as
    data.
 5. `templateTree`, which reads the same bytes with code of its own,
    then its JSON printer and the pieces of each line.

 An input that the tool refuses with an error is fine. A crash, a run
 that takes too long, and too much memory are findings. So is a broken
 promise:

 - tokens that are not all of the source;
 - two places of the code that overlap;
 - a line of the tree that shows bytes after the end of the file;
 - a source, a listing or a tree that is too large for the input (see
   `checkSize`).

 The limits are small, so that one input cannot ask for a very large
 allocation through the parser.
 */
@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzScriptsInput(_ start: UnsafePointer<UInt8>?, _ count: Int) -> CInt {
    let input: [UInt8] = if let start = unsafe start, count > 0 {
        unsafe Array(UnsafeBufferPointer(start: start, count: count))
    } else {
        []
    }
    let limits = Limits(maxInputBytes: 1 << 20, maxObjects: 10000, maxReferences: 10000, maxDepth: 128, maxBlobBytes: 1 << 20)

    // Foundation frees its objects when a pool ends, and libFuzzer has none around its loop.
    autoreleasepool {
        if let listing = try? disassemble(input, options: DisassembleOptions(limits: limits)) {
            checkSize(of: listing.text(), "listing", for: input)
            checkSize(of: listing.json(), "listing as JSON", for: input)
        }
        if let result = try? decompile(input, options: DecompileOptions(limits: limits, passes: [.strings])) {
            checkSize(of: result.source, "source", for: input)
            readSource(result)
        }
        _ = try? carriedScripts(of: input, options: DecompileOptions(limits: limits))
        readTemplate(input)
    }
    return 0
}

/**
 Stops the run when a text that the tool made is too large for its
 input (`largestOutput`): libFuzzer then saves the input.

 Without this check, a fuzzer sees such an input only when a run
 takes 10 seconds: an input of 14 KB had to print 124 MB of source.
 */
private func checkSize(of text: String, _ name: String, for input: [UInt8]) {
    let limit = largestOutput(for: input.count)
    let size = text.utf8.count
    if size > limit {
        fatalError("the \(name) has \(size) bytes for an input of \(input.count) bytes: more than \(limit)")
    }
}

/** Reads a result as a program that shows the source does: its tokens, then the places of its code. */
private func readSource(_ result: DecompileResult) {
    let size = result.source.utf8.count
    var end = 0
    result.readTokens { token, text in
        guard token.range.lowerBound == end, token.range.count == text.utf8.count else {
            fatalError("a token of the source is at \(token.range), and the one before ends at \(end)")
        }
        end = token.range.upperBound
    }
    guard end == size else {
        fatalError("the tokens of the source end at \(end), and the text at \(size)")
    }

    // Two places never overlap: one is inside the other, or after it.
    var around: [Range<Int>] = []
    var start = 0
    for place in result.codePlaces {
        let range = place.source
        guard range.lowerBound >= start, range.upperBound <= size else {
            fatalError("the place \(range) of the code is not in the order of the text")
        }
        start = range.lowerBound
        while let last = around.last, last.upperBound <= range.lowerBound {
            around.removeLast()
        }
        if let last = around.last, range.upperBound > last.upperBound {
            fatalError("the places \(last) and \(range) of the code overlap")
        }
        around.append(range)
    }
    for place in result.declarationPlaces where place.source.upperBound > size {
        fatalError("the declaration at \(place.source) is after the end of the text")
    }
}

/** Makes the template tree of the bytes, and reads it as a program that prints it or draws it. */
private func readTemplate(_ input: [UInt8]) {
    let tree = templateTree(input)
    _ = tree.error
    checkSize(of: tree.json(), "tree as JSON", for: input)
    // The text of the tree, part by part. `text(of:)` gives the same text in one piece.
    tree.readTokens(of: input) { _, _ in }
    if !input.isEmpty {
        _ = tree.path(to: 0 ..< input.count)
        _ = tree.path(to: input.count / 2 ..< input.count / 2 + 1)
    }

    var rest = tree.nodes
    while let node = rest.popLast() {
        if let range = node.range {
            guard range.upperBound <= input.count else {
                fatalError("the line \(node.label) of the tree shows the bytes \(range), and the file has \(input.count)")
            }
            _ = TemplateTree.preview(of: range, in: input)
        }
        var pieces = [(node.label, TemplateSyntax.label(node.label))]
        if let value = node.value {
            pieces.append((value, TemplateSyntax.value(value, label: node.label)))
        }
        for (text, parts) in pieces where !parts.map(\.text).joined().utf8.elementsEqual(text.utf8) {
            fatalError("the pieces of the line \(node.label) of the tree are not its text")
        }
        rest.append(contentsOf: node.children)
    }
}
