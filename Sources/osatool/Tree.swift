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

    @Option(name: .customLong("script"), help: ArgumentHelp("Read the script with this name, when <file> holds several scripts: 'osatool list <file>' prints their names.", valueName: "name"))
    var script: String?

    @Flag(help: "Read every script that <file> holds, not one: each comes with its name.")
    var all = false

    @Option(help: ArgumentHelp("Print the tree in colours: only in a terminal (auto), always or never.", valueName: "when"))
    var color = ColorChoice.auto

    @ArgumentParser.Argument(help: "The compiled script (.scpt, .scptd or .app), or - for standard input.", completion: .file())
    var file: String

    package init() {}

    package func validate() throws {
        if self.all, self.script != nil {
            throw ValidationError("--all and --script cannot be used together")
        }
    }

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

    /**
     Writes the tree of one script as text, then the error of the
     template when it could not read the script to its end.
     */
    func write(_ tree: TemplateTree, of input: [UInt8], _ streams: Streams) -> Int32 {
        streams.writeOutput(self.color.isOn(streams) ? self.colored(tree, of: input) : tree.text(of: input))
        return self.status(of: tree, streams)
    }

    /** Writes the error of a tree that is not whole, and returns the status of the tree. */
    func status(of tree: TemplateTree, _ streams: Streams) -> Int32 {
        guard let error = tree.error else {
            return Status.success
        }
        streams.writeError(error.marked() + "\n")
        return Status.failure
    }

    package func run(_ streams: Streams) -> Int32 {
        do {
            if self.all {
                var trees: [(name: String, tree: TemplateTree)] = []
                let status = try streams.readAll(at: self.file, headers: !self.json, colors: self.color.isOn(streams)) { name, input, streams in
                    let tree = try templateTree(input)
                    guard self.json else {
                        return self.write(tree, of: input, streams)
                    }
                    trees.append((name, tree))
                    return self.status(of: tree, streams)
                }
                if self.json {
                    // One document has every tree: a program reads one value.
                    streams.writeOutput(TemplateTree.json(of: trees))
                }
                return status
            }
            let input = try streams.input(at: self.file, script: self.script)
            let tree = try templateTree(input)
            guard self.json else {
                return self.write(tree, of: input, streams)
            }
            // JSON is for a program: it has no colours.
            streams.writeOutput(tree.json())
            return self.status(of: tree, streams)
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }
}
