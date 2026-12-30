import ArgumentParser
import Extensions
import Foundation
import Terminology

/**
 The `terminology learn` subcommand: reads the scripting definitions of
 applications and saves their terms for later runs of `decompile`.

 ```
 osatool terminology learn /Applications          every application in the folder
 osatool terminology learn ~/Apps/Thing.app       one application
 osatool terminology learn Thing.sdef             one definition file
 osatool terminology learn "Thing 2.1.bin"        one application of the classic Mac OS,
                                                  as a MacBinary file
 ```

 What is learned goes to the user's terminology file
 (`Streams.standard` tells which file it is). An application that
 was learned before is replaced by its new scan; the others stay.

 When the tool makes the place of that file, it takes along the
 dictionaries of the file that it saved before
 (`TerminologyPlace.earlier`), and says so:

 ```
 Thing: 4 commands, 31 terms, 6 enumerators
 12 dictionaries copied from /Users/me/Library/Application Support/osatool/terminology.json
 13 dictionaries saved in /Users/me/Library/Group Containers/…/terminology.json
 ```

 With `--output`, the terms go to that file only and the user's file is
 not changed. The built-in terminology of the tool is made this way.

 A file written before can be given like an application: its
 dictionaries are taken as they are. So a file can be written again in
 another form:

 ```
 osatool terminology learn --compact --compress --output small.bin terminology.json
 ```
 */
package struct Learn: StreamCommand {
    package static let configuration = CommandConfiguration(
        abstract: "Read the scripting definitions of applications and remember their terms.",
        discussion: """
        Folders are searched to any depth for .sdef files and for pairs of \
        .scriptSuite and .scriptTerminology files. The terms are saved, and \
        'decompile' then uses them for the codes it does not know.

        An application of the classic Mac OS has its terms in 'aete' \
        resources. They are read from the resource fork of a file, from a \
        resource file (.rsrc), from a MacBinary file (.bin), and from an \
        AppleDouble file (._Name).
        """,
    )

    @Option(
        name: .shortAndLong, help: "Write the terms to this file, and leave the saved terminology as it is.",
        completion: .file(),
    )
    var output: String?

    @Flag(help: "Write the JSON on one line, without spaces.")
    var compact = false

    @Flag(help: "Compress the file (a zlib stream). The tool reads it like any other.")
    var compress = false

    @ArgumentParser.Argument(
        help: "Applications, folders, definition files, or files written by this command.",
        completion: .file(),
    )
    var paths: [String]

    package init() {}

    package func work(_ streams: Streams) -> Int32 {
        let scan = scanTerminology(paths: self.paths)
        for problem in scan.problems {
            streams.writeError(problem + "\n")
        }
        if scan.dictionaries.isEmpty {
            streams.writeError("no scripting definition found\n")
            return Status.failure
        }
        do {
            var store = TerminologyStore()
            let destination: URL
            /** What was taken from the file that the tool saved before: how many dictionaries, and the file. */
            var copied: (count: Int, file: URL)?
            if let output {
                destination = URL(fileURLWithPath: output)
            } else if let place = streams.terminologyPlace?() ?? streams.learnedTerminology.map({ TerminologyPlace(file: $0) }) {
                destination = place.file
                if let saved = try? Data(contentsOf: place.file) {
                    store = try TerminologyStore(data: saved)
                } else if let earlier = place.earlier, let saved = try? Data(contentsOf: earlier) {
                    // An earlier file that cannot be read is told, and left out: what is learned now is saved.
                    do {
                        store = try TerminologyStore(data: saved)
                        copied = (store.dictionaries.count, earlier)
                    } catch {
                        streams.writeError("\(earlier.path): \(error.message); its dictionaries are not copied\n")
                    }
                }
            } else {
                throw ScriptError("there is no place to save the terminology; use --output")
            }
            store.system = ProcessInfo.processInfo.operatingSystemVersionString
            store.replace(with: scan.dictionaries)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let text = store.data(compact: self.compact)
            try (self.compress ? text.zlibCompressed() : text).write(to: destination, options: .atomic)
            for dictionary in scan.dictionaries {
                streams.writeOutput(
                    "\(dictionary.name): \(dictionary.commands.count) commands, \(dictionary.terms.count) terms, "
                        + "\(dictionary.enums.count) enumerators\n",
                )
            }
            if let copied {
                streams.writeOutput("\(copied.count) dictionaries copied from \(copied.file.path)\n")
            }
            streams.writeOutput("\(store.dictionaries.count) dictionaries saved in \(destination.path)\n")
            return Status.success
        } catch {
            streams.writeError(error.message + "\n")
            return Status.failure
        }
    }
}
