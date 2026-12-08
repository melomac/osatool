import Extensions
import Foundation

/** The first bytes of a compiled JavaScript for Automation (JXA) script. */
let javaScriptMagic = Array("JsOsaDAS".utf8)

/** The first bytes of a property list in the binary form. */
let binaryPropertyListMagic = Array("bplist00".utf8)

/** The first bytes of a compiled AppleScript. */
let appleScriptMagic = Array("FasdUAS ".utf8)

/**
 True when the data is a compiled JXA script, after an optional `#!`
 line:

 - its trailer names the JavaScript component, which is how the system
   decides;
 - or it starts with `JsOsaDAS`. The tool also reads such a file when
   its trailer is damaged, or names another component.
 */
package func isJavaScript(_ input: [UInt8]) -> Bool {
    guard let start = endOfHashbang(input) else {
        return false
    }
    let data = input[start...]
    return scriptTrailer(data)?.component == javaScriptComponent || data.starts(with: javaScriptMagic)
}

/**
 True when the data starts as a compiled AppleScript does, and its
 trailer names the JavaScript component.

 The system reads such a file as JavaScript: the trailer decides. A file
 can be made to be both. Its first bytes are `FasdUAS =1; `, then the
 two characters that open a block comment of JavaScript, then two
 spaces. For the loader of AppleScript, the eight bytes after the magic
 are two versions that it accepts. For JavaScript, they are a statement
 and the start of a comment, which hides the objects that follow. A
 reader that trusts the first bytes prints an AppleScript that never
 runs.
 */
package func javaScriptStartsAsAppleScript(_ input: [UInt8]) -> Bool {
    guard let start = endOfHashbang(input) else {
        return false
    }
    let data = input[start...]
    return scriptTrailer(data)?.component == javaScriptComponent && data.starts(with: appleScriptMagic)
}

/**
 Returns the source text of a compiled JXA script.

 Such a file has no bytecode. It holds the source text in a property
 list, and a run-only file holds it too: `osacompile -x` writes the same
 bytes as `osacompile`.

 ```
 [#!… line]      optional, skipped
 "JsOsaDAS"      magic
 "1.001.00"      version
 property list   { script = "the source text"; }
 [00 …]          padding: the size of the file is even
 "jscr"          the scripting component that reads the file
 00 01           version of the trailer
 00 0d           size of the trailer, with the padding
 fa de de ad     magic of the trailer
 ```

 The size of the trailer says where the property list ends. The source
 is the text under the key `script`. The other keys are not read.

 The system removes the trailer, and it reads what is before it in one
 of three ways (`-[JSStorage loadScriptData:modeFlags:resultingScriptID:]`
 in JavaScriptOSA.framework). This function does the same for a file
 whose trailer names the JavaScript component:

 ```
 more than 16 bytes that start with "JsOsaDAS"    a property list follows the 16 bytes
 bytes that start with "bplist00"                 the bytes are the property list
 any other bytes                                  the bytes are the source text, in UTF-8
 ```

 So the magic `JsOsaDAS` is not needed, and a file that starts as a
 compiled AppleScript is JavaScript text when its trailer says so (see
 `javaScriptStartsAsAppleScript`).

 The system reads the property list with Foundation, and so does this
 function. A compiler writes the binary form, but the system also loads
 a file with the XML form or the old text form after the magic. A reader
 made for the binary form alone would refuse a file that the system
 runs.

 Foundation can be given a hostile property list. This was tried on
 macOS 27:

 - it refuses more than 512 arrays or dictionaries one inside the other,
   in the three forms, so the stack does not overflow;
 - an object of the binary form that is used many times is made once,
   so memory follows the size of the file;
 - it refuses an object that holds itself, and a size that goes past the
   end of the data.

 The limit on nesting is in the system since 2021 (iOS 14.4), so every
 macOS the package runs on has it. The size of the file has the limit
 `maxInputBytes`.

 The tool does not read exactly the files that the system loads. The
 system checks the two versions after the magic (the first one must be
 `1.00` or more, the second one `1.00` or less, each read as a number
 whose last byte is the most significant), and it needs a file of even
 size. The tool checks neither. It also reads a file that starts with
 the magic when the trailer names another component. The text is what
 the file holds in any case.

 - Throws: `ScriptError` when the data is not a JXA script, is over the
   limit, has no trailer, or has no source text.
 */
package func javaScriptSource(_ input: [UInt8], limits: Limits = Limits()) throws -> String {
    let maximum = limits.maxInputBytes > 0 ? limits.maxInputBytes : Limits.defaults().maxInputBytes
    if input.count > maximum {
        throw ScriptError("JXA stream exceeds \(maximum)-byte limit")
    }
    guard let start = endOfHashbang(input) else {
        throw ScriptError("unterminated hashbang")
    }
    // Offsets are counted from the first byte after the `#!` line.
    let data = input[start...]
    // The magic and the version at the start, the fixed part of the trailer at the end.
    let headerSize = 16
    let trailerSize = 12

    if let trailer = scriptTrailer(data), trailer.component == javaScriptComponent {
        if trailer.size < trailerSize || trailer.size > data.count {
            throw ScriptError("invalid JXA trailer size \(trailer.size) at 0x\((data.count - 6).hex)")
        }
        let body = data[data.startIndex ..< data.endIndex - trailer.size]
        // The system looks for the magic only in data of more than 16 bytes.
        if body.count > headerSize, body.starts(with: javaScriptMagic) {
            return try javaScriptSource(inPropertyList: body.dropFirst(headerSize), at: headerSize)
        }
        if body.starts(with: binaryPropertyListMagic) {
            return try javaScriptSource(inPropertyList: body, at: 0)
        }
        // The system makes the text with the UTF-8 encoding, and refuses bytes that are not UTF-8.
        let text = String(decoding: body, as: UTF8.self)
        guard text.utf8.elementsEqual(body) else {
            throw ScriptError("the trailer names the JavaScript component, but the data is not a property list, and it is not text in UTF-8")
        }
        return text
    }

    // No trailer names the JavaScript component: the tool still reads a file that starts with the magic.
    let magic = Array(data.prefix(javaScriptMagic.count))
    if magic != javaScriptMagic {
        throw ScriptError("invalid JXA magic \(magic.quoted)")
    }
    if data.count < headerSize + trailerSize {
        throw ScriptError("read JXA trailer at 0x\(data.count.hex): unexpected end of data")
    }
    let found = Array(data.suffix(trailerMagic.count))
    if found != trailerMagic {
        throw ScriptError("invalid JXA trailer magic \(found.quoted) at 0x\((data.count - trailerMagic.count).hex)")
    }
    let sizeOffset = data.endIndex - 6
    let size = Int(data[sizeOffset]) << 8 | Int(data[sizeOffset + 1])
    if size < trailerSize || size > data.count - headerSize {
        throw ScriptError("invalid JXA trailer size \(size) at 0x\((data.count - 6).hex)")
    }
    let propertyList = data[(data.startIndex + headerSize) ..< (data.endIndex - size)]
    return try javaScriptSource(inPropertyList: propertyList, at: headerSize)
}

/**
 Returns the text under the key `script` of a property list.

 - `offset`: where the property list starts in the file, for the message
   of an error.
 */
private func javaScriptSource(inPropertyList propertyList: ArraySlice<UInt8>, at offset: Int) throws -> String {
    // Foundation says what is wrong with words of the file: its text is not printed.
    // `options: []` asks for values that cannot change: an object used many times is made once.
    guard let value = try? unsafe PropertyListSerialization.propertyList(from: Data(propertyList), options: [], format: nil) else {
        throw ScriptError("read JXA property list at 0x\(offset.hex): damaged property list")
    }
    // A dictionary of the binary form can have keys that are not text.
    guard let dictionary = value as? NSDictionary else {
        throw ScriptError("JXA property list is not a dictionary")
    }
    guard let script = dictionary["script"] else {
        throw ScriptError("JXA property list has no \"script\" key")
    }
    guard let source = script as? String else {
        throw ScriptError("JXA \"script\" value is not text")
    }
    return source
}
