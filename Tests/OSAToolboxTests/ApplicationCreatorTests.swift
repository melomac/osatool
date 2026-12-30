import Extensions
import Foundation
import OSAToolbox
import Terminology
import Testing
import TestSupport

/**
 A compiled script keeps the name that its application had on the Mac
 of its author, and the creator code of the application. The name
 changes with each version, so the code finds the dictionary:

 ```
 the script       application "Finder"        MACS
 the dictionary   "Finder 8.1"                MACS
 ```

 The text still names the application as the script does.
 */
@Test func `a script finds the words of its application by the creator code`() throws {
    let script = try TestData.bytes("compiled/application_target.scpt")
    /** The dictionaries of the tool, where the one of the Finder has the name of another version. */
    func terminology(creator: Code4) throws -> ScriptingTerminology {
        var dictionaries = try TerminologyStore(data: #require(BundledTerminology.store)).dictionaries
        let finder = try #require(dictionaries.firstIndex { $0.name == "Finder" })
        dictionaries[finder].name = "Finder 8.1"
        dictionaries[finder].bundleID = ""
        dictionaries[finder].creator = creator
        return ScriptingTerminology(Registry(dictionaries: dictionaries))
    }
    var options = try DecompileOptions(strict: true, terminology: terminology(creator: "MACS"))
    let found = try decompile(script, options: options)
    #expect(try found.source == TestData.text("compiled/application_target.expected.applescript"))
    #expect(found.diagnostics.isEmpty)

    // Without the code, the name finds nothing, and a word of the Finder stays a code.
    options.terminology = try terminology(creator: Code4())
    let lost = try decompile(script, options: options)
    #expect(lost.source.contains(#"tell application "Finder""#) && lost.source.contains("desk»"))
    // The code of another application finds nothing either.
    options.terminology = try terminology(creator: "CWIE")
    #expect(try decompile(script, options: options).source == lost.source)
}

/**
 Several dictionaries can have the creator code: the versions of the
 application. The script gets the one that names the most of its
 codes, wherever that one is in the list:

 ```
 the script uses      Finder 10        Finder 8.1
 'desk'               -                desktop
 'pnam'               -                name
 ```
 */
@Test func `a script chooses between the dictionaries of its application by its codes`() throws {
    let script = try TestData.bytes("compiled/application_target.scpt")
    var dictionaries = try TerminologyStore(data: #require(BundledTerminology.store)).dictionaries
    let finder = try #require(dictionaries.firstIndex { $0.name == "Finder" })
    // No dictionary has the name of the script: two versions have the creator code.
    var old = dictionaries.remove(at: finder)
    old.name = "Finder 8.1"
    old.bundleID = ""
    /** The text with these two versions after the dictionaries of the tool, in this order. */
    func source(_ versions: [ScriptingDictionary]) throws -> String {
        let options = DecompileOptions(strict: true, terminology: ScriptingTerminology(Registry(dictionaries: dictionaries + versions)))
        return try decompile(script, options: options).source
    }
    let expected = try TestData.text("compiled/application_target.expected.applescript")
    var new = ScriptingDictionary(name: "Finder 10", terms: ["brow": "browser window"])
    new.creator = "MACS"
    #expect(try source([new, old]) == expected)
    #expect(try source([old, new]) == expected)

    // A version that names as many codes of the script, with another word for one: the first one of the list.
    var other = old
    other.name = "Finder 10"
    other.terms["desk"] = "desk top"
    #expect(try source([other, old]) == expected.replacingOccurrences(of: "desktop", with: "desk top"))
    #expect(try source([old, other]) == expected)
}
