import ArgumentParser
import Extensions
import OSAToolbox

/**
 The `list` subcommand: the compiled scripts that a file or a folder
 holds, one on each line.

 ```
 * AppleScript   766  Contents/Resources/Scripts/main.scpt
   AppleScript  1204  Contents/Resources/Script Libraries/Lib.scpt
   JavaScript    124  Contents/Resources/Scripts/helper.scpt
 ```

 A line has the language of the script, its size in bytes, and its
 name. The name is what `--script` takes. The star marks the script
 that `decompile` and `disassemble` read when no name is given.

 A name comes from the file system or from a resource map: anyone can
 write it. In a terminal, a character of a name that changes how the
 text around it is shown is printed as a mark. Written to a file or to
 another program, the name is kept as it is.
 */
package struct ListScripts: StreamCommand {
    package static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "Print the name of each compiled script that a file or a folder holds.",
        discussion: copyright,
    )

    @ArgumentParser.Argument(help: "A file or a folder (.scpt, .scptd, .app, a file with a resource fork, ...), or - for standard input.", completion: .file())
    var file: String

    package init() {}

    package func run(_ streams: Streams) -> Int32 {
        do {
            let container = try self.file == "-" ? ScriptContainer(data: streams.readInput()) : ScriptContainer(at: self.file)
            if container.isCut {
                streams.writeError("note: the search for compiled scripts stopped at a limit: there can be more of them\n")
            }
            if container.unreadFiles > 0 {
                let files = container.unreadFiles == 1 ? "1 file" : "\(container.unreadFiles) files"
                streams.writeError("note: \(files) of the folder could not be opened: they are not searched for a compiled script\n")
            }
            guard !container.scripts.isEmpty else {
                throw ScriptError("\(self.file == "-" ? "standard input" : self.file) holds no compiled script")
            }
            let width = container.scripts.map { String($0.size).count }.max() ?? 0
            var out = ""
            let read = container.defaultScript?.name
            for script in container.scripts {
                let size = String(script.size)
                out += script.name == read ? "* " : "  "
                out += script.language.rawValue.padded(to: "AppleScript".count)
                out += "  " + String(repeating: " ", count: width - size.count) + size
                out += "  " + (streams.outputIsTerminal ? script.name.marked() : script.name) + "\n"
            }
            streams.writeOutput(out)
            return Status.success
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }
}
