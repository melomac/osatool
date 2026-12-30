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

    @Option(help: ArgumentHelp("Print the tree in colours: only in a terminal (auto), always or never.", valueName: "when"))
    var color = ColorChoice.auto

    @OptionGroup var from: ScriptInput

    package init() {}

    /** Writes the error of a tree that is not whole, and returns the status of the tree. */
    func status(of tree: TemplateTree, _ streams: Streams) -> Int32 {
        guard let error = tree.error else {
            return Status.success
        }
        streams.writeError(error.marked() + "\n")
        return Status.failure
    }

    package func work(_ streams: Streams) throws -> Int32 {
        let colors = self.color.isOn(streams)
        // With `--all`, one JSON document has every tree: a program reads one value.
        var trees: [(name: String, tree: TemplateTree)] = []
        let status = try streams.read(self.from, headers: !self.json, colors: colors, options: {}) { name, input, _, streams in
            let tree = templateTree(input)
            if !self.json {
                streams.writeOutput(colors ? TerminalColors.text(of: { tree.readTokens(of: input, $0) }) : tree.text(of: input))
            } else if let name {
                trees.append((name, tree))
            } else {
                // JSON is for a program: it has no colours.
                streams.writeOutput(tree.json())
            }
            // The error of the template comes after the tree with what was read.
            return self.status(of: tree, streams)
        }
        if self.json, self.from.all {
            streams.writeOutput(TemplateTree.json(of: trees))
        }
        return status
    }
}
