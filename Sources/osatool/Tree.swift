import ArgumentParser
import Extensions
import OSAToolbox

/**
 The `tree` subcommand: what each byte of a compiled script is, as the
 tree that the template for Hex Fiend makes of the file.

 ```
 00000000     4  Magic: Fasd
 00000004     4  Magic: UAS
 00000008     4  Version: 1.10
 0000000c     4  Second version: 1.10
 00000010  2547  Root: value block #0: class 15 (script)
 00000010     1    Kind: 14 (value block)
 00000011     2    Reference: 0
 ```

 A line has the place of its bytes in the file, how many they are,
 its name and what the template says of it. The lines of a section
 are under it, two spaces to the right: see `TemplateTree.text(of:)`.

 The template reads a file that is not a compiled script too, and
 says what it finds. When it cannot read a file to its end, the tree
 is printed with what was read, the error is written to standard
 error, and the status is 1.
 */
package struct Tree: StreamCommand {
    package static let configuration = CommandConfiguration(
        abstract: "Print each byte of a compiled script as a tree.",
        discussion: copyright,
    )

    @Flag(help: "Write versioned JSON.")
    var json = false

    @Option(name: .customLong("script"), help: ArgumentHelp("Read this script of a file or a folder that holds several: 'osatool list' prints the names.", valueName: "name"))
    var script: String?

    @Option(help: ArgumentHelp("Print the tree in colours: only in a terminal (auto), always or never.", valueName: "when"))
    var color = ColorChoice.auto

    @ArgumentParser.Argument(help: "The compiled script (.scpt, .scptd or .app), or - for standard input.", completion: .file())
    var file: String

    package init() {}

    /**
     Returns the text of the tree in colours: each part of it is drawn
     by `TerminalColors`, with the colours of the source.

     A character of the file that draws nothing is drawn as its mark,
     in reverse video, as in the source and in the listing.
     */
    func colored(_ tree: TemplateTree, of input: [UInt8]) -> String {
        var out = ""
        tree.readTokens(of: input) { token, text in
            if token.kind == .hidden, let scalar = text.unicodeScalars.first {
                TerminalColors.write(Substring(scalar.mark), .hidden, to: &out)
            } else {
                TerminalColors.write(text, token.kind, to: &out)
            }
        }
        return out
    }

    package func run(_ streams: Streams) -> Int32 {
        do {
            let input = try streams.input(at: self.file, script: self.script)
            let tree = try templateTree(input)
            if self.json {
                // JSON is for a program: it has no colours.
                streams.writeOutput(tree.json())
            } else {
                streams.writeOutput(self.color.isOn(streams) ? self.colored(tree, of: input) : tree.text(of: input))
            }
            if let error = tree.error {
                streams.writeError(error.marked() + "\n")
                return Status.failure
            }
            return Status.success
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }
}
