import Extensions

/** The last bytes of a compiled script of any language. */
let trailerMagic: [UInt8] = [0xfa, 0xde, 0xde, 0xad]

/** The name of the AppleScript component in the trailer of a file. */
let appleScriptComponent = Array("ascr".utf8)

/** The name of the JavaScript component in the trailer of a file. */
let javaScriptComponent = Array("jscr".utf8)

/**
 The trailer that ends a compiled script, when the data has one: the
 component that it names, and its size with the padding before it.

 ```
 "jscr"          the scripting component that reads the file
 00 01           version of the trailer
 00 0d           size of the trailer, with the padding
 fa de de ad     magic of the trailer
 ```

 The system gives a file to the component that its trailer names
 (`AGenericManager::ScriptingComponentFromScriptData` calls
 `OSAGetStorageType`), whatever the first bytes of the file are. This
 was tried with `osadecompile`: a compiled AppleScript whose trailer
 names `jscr` is refused as JavaScript, and a JavaScript text whose
 trailer names `ascr` is refused as AppleScript.
 */
func scriptTrailer(_ data: ArraySlice<UInt8>) -> (component: [UInt8], size: Int)? {
    let fixed = 12
    guard data.count >= fixed, data.suffix(trailerMagic.count).elementsEqual(trailerMagic) else {
        return nil
    }
    let start = data.endIndex - fixed
    return (Array(data[start ..< start + 4]), Int(data[start + 6]) << 8 | Int(data[start + 7]))
}

/**
 Says what is wrong with the end of a file that is read as a compiled
 AppleScript, or nothing when the system reads it as one too.

 For the system, the trailer makes a file a compiled script, not its
 first bytes. A file that does not end with a trailer is plain text: the
 source of a script, which the system compiles as AppleScript, or in the
 language that its caller names (`osascript -l JavaScript`). So a file
 can be made for two readers:

 ```
 FasdUAS = 1
 (*  … the objects of a compiled AppleScript … *)
 … source text …
 ```

 The first bytes are a magic and two versions that the loader accepts,
 and they are also the start of a source text. A reader that trusts the
 first bytes prints the compiled script. The system compiles the text.

 This was tried with `osadecompile` on a compiled AppleScript whose end
 was changed:

 ```
 no trailer, another magic, bytes after the trailer    read as text (error -1753 for these bytes)
 the version of the trailer is not 1                   read as text
 a size that is odd                                    read as text
 a trailer that names another component                given to that component
 any size written in the trailer, and other bytes
 between the root object and the trailer               loaded
 ```

 The size counts from the first byte after a `#!` line. The component of
 AppleScript refuses data whose trailer does not name it (`ASLoad`).

 The check is for a whole file. A script that another script carries as
 data is not a file, and this function is not called for it.
 */
package func appleScriptTrailerProblem(_ input: [UInt8]) -> String? {
    guard let start = endOfHashbang(input) else {
        return nil
    }
    let data = input[start...]
    let asText = "the system reads such a file as source text, not as a compiled script"
    guard let trailer = scriptTrailer(data) else {
        return "the file does not end with the trailer of a compiled script: \(asText)"
    }
    let versionOffset = data.endIndex - 8
    let version = Int(data[versionOffset]) << 8 | Int(data[versionOffset + 1])
    if version != 1 {
        return "the trailer of the file has the version \(version), not 1: \(asText)"
    }
    if data.count % 2 != 0 {
        return "the size of the file is odd: \(asText)"
    }
    if trailer.component != appleScriptComponent {
        return "the trailer of the file names the component \(trailer.component.quoted), not \"ascr\": the system does not give the file to AppleScript"
    }
    return nil
}
