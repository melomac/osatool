import Foundation
import OSAToolbox

/**
 The entry point libFuzzer calls for the fifth target: the readers of a
 text.

 A program that shows a script also draws two kinds of text: a source
 file that its author wrote (`.applescript` or `.js`), and the lines of
 the template tree. Such a text can come from anywhere. Each input is
 one text, and every reader reads it:

 ```
 input ─┬─ sourceTokens           the lexer of an AppleScript: a word is looked
        │                         up in the dictionaries
        ├─ sourceTokens           the lexer of a JavaScript
        ├─ HiddenCharacter.read   the characters that are not shown as they are
        └─ TemplateSyntax         the name and the value of a line of the tree
 ```

 Each reader cuts the text into parts. It promises that the parts, one
 after the other, are all of the text. A broken promise is a finding.
 So are a crash, a run that takes too long, and too much memory.
 */
@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzSourcesInput(_ start: UnsafePointer<UInt8>?, _ count: Int) -> CInt {
    let input: [UInt8] = if let start = unsafe start, count > 0 {
        unsafe Array(UnsafeBufferPointer(start: start, count: count))
    } else {
        []
    }
    // Bytes that are no UTF-8 become U+FFFD, as when a program reads a file as text.
    let text = String(decoding: input, as: UTF8.self)

    // Foundation frees its objects when a pool ends, and libFuzzer has none around its loop.
    autoreleasepool { readText(text) }
    return 0
}

/** Gives one text to every reader. */
private func readText(_ text: String) {
    let size = text.utf8.count
    for language in [ScriptLanguage.appleScript, .javaScript] {
        var end = 0
        for token in sourceTokens(text, language: language) {
            guard token.range.lowerBound == end else {
                fatalError("\(language.rawValue): a token starts at \(token.range.lowerBound), and the one before ends at \(end)")
            }
            end = token.range.upperBound
        }
        guard end == size else {
            fatalError("\(language.rawValue): the tokens end at \(end), and the text at \(size)")
        }
    }

    var read = 0
    HiddenCharacter.read(text, shown: { read += $0.utf8.count }, hidden: { read += UTF8.width($0.scalar) })
    guard read == size else {
        fatalError("the runs and the hidden characters are \(read) bytes, and the text \(size)")
    }

    // A line of the tree has a name and a value. Here the name is the
    // first line of the text, and the value is the text.
    let label = String(text.prefix { !$0.isNewline })
    for pieces in [TemplateSyntax.label(text), TemplateSyntax.value(text, label: label), TemplateSyntax.value(text, label: "Class")] {
        guard pieces.map(\.text).joined().utf8.elementsEqual(text.utf8) else {
            fatalError("the pieces of a line of the tree are not its text")
        }
    }
}
