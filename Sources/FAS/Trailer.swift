/** The last bytes of a compiled script of any language. */
let trailerMagic: [UInt8] = [0xfa, 0xde, 0xde, 0xad]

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
