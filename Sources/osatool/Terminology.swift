import ArgumentParser
import Extensions
import Foundation
import Terminology

/**
 The `terminology` subcommand: the words of the user's applications,
 which the tool learns and then reads scripts with.

 ```
 osatool terminology learn /Applications     reads the scripting definitions of applications (`Learn`)
 osatool terminology list                    prints the dictionaries that were learned
 osatool terminology delete Thing            takes dictionaries out of what was learned
 ```

 The three work on the user's terminology file (`Streams.standard`
 tells which file it is). The dictionaries inside the tool are not in
 that file: `list` does not print them, and `delete` cannot take one
 away.
 */
package struct TerminologyCommand: ParsableCommand {
    package static let configuration = CommandConfiguration(
        commandName: "terminology",
        abstract: "Learn the terms of applications, and list or delete what was learned.",
        discussion: copyright,
        subcommands: [
            Learn.self,
            ListTerminology.self,
            DeleteTerminology.self,
        ],
    )

    package init() {}
}

// MARK: - List

/**
 The `terminology list` subcommand: the dictionaries that were learned,
 one on each line, then their number and the file that has them.

 ```
 Keynote  com.apple.iWork.Keynote   42 commands   310 terms   95 enumerators  /Applications/Keynote.app
 Thing    -                          4 commands    31 terms    6 enumerators  /Users/me/Thing.sdef
 2 dictionaries in /Users/me/Library/Application Support/osatool/terminology.json
 ```

 A line has the name of the dictionary, the identifier of its
 application (`-` when the dictionary has none), how much it has, and
 where it was read from (`ScriptingDictionary.origin`). The name, the
 identifier and the place are what `terminology delete` takes.

 A file of dictionaries can be written by anyone. In a terminal, a
 character of a text that changes how the text around it is shown is
 printed as a mark. Written to a file or to another program, the text
 is kept as it is.
 */
package struct ListTerminology: StreamCommand {
    package static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "Print the dictionaries that 'terminology learn' saved.",
        discussion: copyright,
    )

    package init() {}

    package func run(_ streams: Streams) -> Int32 {
        do {
            let saved = try streams.savedTerminology()
            func shown(_ text: String) -> String {
                streams.outputIsTerminal ? text.marked() : text
            }
            let rows = saved.store.dictionaries.map { dictionary in
                [
                    shown(dictionary.name), dictionary.bundleID.isEmpty ? "-" : shown(dictionary.bundleID),
                    "\(dictionary.commands.count) commands", "\(dictionary.terms.count) terms", "\(dictionary.enums.count) enumerators",
                    shown(dictionary.origin),
                ]
            }
            let widths = (0 ..< 5).map { column in rows.map { $0[column].unicodeScalars.count }.max() ?? 0 }
            var out = ""
            for row in rows {
                var line = row[0].padded(to: widths[0]) + "  " + row[1].padded(to: widths[1])
                // The numbers are in line on their right side.
                for column in 2 ..< 5 {
                    line += "  " + String(repeating: " ", count: widths[column] - row[column].unicodeScalars.count) + row[column]
                }
                out += (row[5].isEmpty ? line : line + "  " + row[5]) + "\n"
            }
            out += "\(rows.count) dictionaries in \(shown(saved.file.path))\n"
            streams.writeOutput(out)
            return Status.success
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }
}

// MARK: - Delete

/**
 The `terminology delete` subcommand: takes dictionaries out of what
 was learned.

 ```
 osatool terminology delete Keynote                    by the name of the dictionary
 osatool terminology delete com.apple.iWork.Keynote    by the identifier of its application
 osatool terminology delete /Applications/Keynote.app  by where it was read from
 osatool terminology delete --all                      every dictionary
 ```

 A name or an identifier is taken whatever the case of its letters.
 The file can have two dictionaries of one name, for two applications
 of that name: the name deletes both, and the place of one application
 deletes that one alone.

 When a text names no dictionary, the command says so and deletes
 nothing, also not what the other texts name. When no dictionary is
 left, the file is deleted.

 ```
 Keynote: deleted (/Applications/Keynote.app)
 1 dictionaries saved in /Users/me/Library/Application Support/osatool/terminology.json
 ```
 */
package struct DeleteTerminology: StreamCommand {
    package static let configuration = CommandConfiguration(
        commandName: "delete",
        abstract: "Delete dictionaries that 'terminology learn' saved.",
        discussion: """
        A dictionary is named as 'terminology list' prints it: by its name, by \
        the identifier of its application, or by the place it was read from.

        \(copyright)
        """,
    )

    @Flag(help: "Delete every dictionary that was learned.")
    var all = false

    @ArgumentParser.Argument(help: ArgumentHelp("The name of a dictionary, the identifier of its application, or the place it was read from.", valueName: "name"))
    var names: [String] = []

    package init() {}

    package func validate() throws {
        if self.all, !self.names.isEmpty {
            throw ValidationError("--all and the name of a dictionary cannot be used together")
        }
        if !self.all, self.names.isEmpty {
            throw ValidationError("give the name of a dictionary, or --all")
        }
    }

    package func run(_ streams: Streams) -> Int32 {
        do {
            var saved = try streams.savedTerminology()
            for name in self.names where !saved.store.dictionaries.contains(where: { $0.isNamed(name) }) {
                throw ScriptError("no dictionary named \(name.quoted) in \(saved.file.path)")
            }
            let deleted = saved.store.dictionaries.filter { dictionary in self.all || self.names.contains { dictionary.isNamed($0) } }
            saved.store.dictionaries.removeAll { dictionary in self.all || self.names.contains { dictionary.isNamed($0) } }
            if saved.store.dictionaries.isEmpty {
                if FileManager.default.fileExists(atPath: saved.file.path) {
                    try FileManager.default.removeItem(at: saved.file)
                }
            } else if !deleted.isEmpty {
                try saved.store.data().write(to: saved.file, options: .atomic)
            }
            func shown(_ text: String) -> String {
                streams.outputIsTerminal ? text.marked() : text
            }
            var out = ""
            for dictionary in deleted {
                out += "\(shown(dictionary.name)): deleted" + (dictionary.origin.isEmpty ? "" : " (\(shown(dictionary.origin)))") + "\n"
            }
            out += saved.store.dictionaries.isEmpty
                ? "no dictionaries left in \(shown(saved.file.path))\n"
                : "\(saved.store.dictionaries.count) dictionaries saved in \(shown(saved.file.path))\n"
            streams.writeOutput(out)
            return Status.success
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }
}

// MARK: - The saved file

extension Streams {
    /**
     The user's file of learned terminology, and its dictionaries. A
     file that is not there has none.

     - Throws: when the tool has no place for the file, or when the
       file cannot be read.
     */
    func savedTerminology() throws -> (file: URL, store: TerminologyStore) {
        guard let file = self.learnedTerminology else {
            throw ScriptError("there is no place for the saved terminology")
        }
        guard FileManager.default.fileExists(atPath: file.path) else {
            return (file, TerminologyStore())
        }
        guard let data = try? Data(contentsOf: file) else {
            throw ScriptError("\(file.path): the file cannot be read")
        }
        do {
            return try (file, TerminologyStore(data: data))
        } catch {
            throw ScriptError("\(file.path): \(error.message)")
        }
    }
}

extension ScriptingDictionary {
    /**
     Where the words were read from, for a reader: the application
     that the first file of the dictionary is in, or else that file.
     Empty for a dictionary that tells no file.

     ```
     /Applications/Keynote.app/Contents/Resources/Keynote.sdef    /Applications/Keynote.app
     /Users/me/Thing.sdef                                         /Users/me/Thing.sdef
     ```
     */
    var origin: String {
        guard let source = self.sources.first else {
            return ""
        }
        var parts = (source as NSString).pathComponents
        while let last = parts.last, parts.count > 1 {
            if (last as NSString).pathExtension == "app" {
                return NSString.path(withComponents: parts)
            }
            parts.removeLast()
        }
        return source
    }

    /**
     True when a text of the command line names the dictionary: its
     name or the identifier of its application, whatever the case of
     the letters, or the place it was read from (`origin`, or one of
     its files).
     */
    func isNamed(_ text: String) -> Bool {
        let wanted = text.lowercased()
        if self.name.lowercased() == wanted || (!self.bundleID.isEmpty && self.bundleID.lowercased() == wanted) {
            return true
        }
        guard text.contains("/") else {
            return false
        }
        let path = URL(fileURLWithPath: text).standardizedFileURL.path
        return self.origin == path || self.sources.contains(path)
    }
}
