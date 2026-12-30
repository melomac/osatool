import ArgumentParser
import Extensions
import OSAToolbox

/**
 The `list` subcommand: the compiled scripts that a file or a folder
 holds, one on each line.

 ```
 * AppleScript       766  Contents/Resources/Scripts/main.scpt
   AppleScript      1204  Contents/Resources/Script Libraries/Lib.scpt
   JavaScript        124  Contents/Resources/Scripts/helper.scpt
 ```

 A line has the language of the script, its size in bytes, and its
 name. The name is what `--script` takes. The star marks the script
 that `decompile` and `disassemble` read when no name is given.

 **A line is printed when its script is found:** The search of a large
 folder is long, and the command does not wait for its end. So the
 lines of a folder come in the order in which the scripts are found,
 which can change from one run to the next. With `--sort`, they come in
 the order of the names, byte by byte, and still before the end of the
 search. It is the order in which `--all` reads the scripts. The main
 script is the first line in the two cases.

 So nothing in a line depends on the lines after it. The size has a
 column of `sizeWidth` characters, and a larger size makes its line
 longer.

 A name comes from the file system or from a resource map: anyone can
 write it. In a terminal, a character of a name that changes how the
 text around it is shown is printed as a mark. Written to a file or to
 another program, the name is kept as it is.
 */
package struct ListScripts: StreamCommand {
    package static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "Print the name of each compiled script that a file or a folder holds.",
    )

    @Flag(name: [.customShort("S"), .long], inversion: .prefixedNo, help: "Print the scripts of a folder in the order of their names, not as they are found.")
    var sort = false

    @ArgumentParser.Argument(help: "A file or a folder (.scpt, .scptd, .app, a file with a resource fork, ...), or - for standard input.", completion: .file())
    var file: String

    package init() {}

    /** The width of the column of the sizes: a script of 99 MB fits. */
    static let sizeWidth = 8

    package func work(_ streams: Streams) throws -> Int32 {
        /** Prints the line of a script. */
        func write(_ script: ContainedScript, isRead: Bool) {
            let size = String(script.size)
            streams.writeOutput(
                (isRead ? "* " : "  ") + script.language.rawValue.padded(to: "AppleScript".count)
                    + "  " + String(repeating: " ", count: max(Self.sizeWidth - size.count, 0)) + size
                    + "  " + (streams.outputIsTerminal ? script.name.marked() : script.name) + "\n",
            )
        }
        // A first script that is not the main one is the script that is read when it is the only script. So its
        // line waits for a second script, or for the end of the search.
        var only: ContainedScript?
        var count = 0
        let container = try streams.container(at: self.file, sorted: self.sort) { script in
            count += 1
            if count == 1, !script.isMain {
                only = script
                return
            }
            if let first = only {
                write(first, isRead: false)
                only = nil
            }
            write(script, isRead: script.isMain)
        }
        if let only {
            write(only, isRead: container.defaultScript != nil)
        }
        guard !container.scripts.isEmpty else {
            throw ScriptError("\(self.file == "-" ? "standard input" : self.file) holds no compiled script")
        }
        return Status.success
    }
}
