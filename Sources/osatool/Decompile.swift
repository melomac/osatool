import ArgumentParser
import Extensions
import Foundation
import OSAToolbox

/**
 The `decompile` subcommand.

 A JavaScript for Automation (JXA) script holds its source text, which
 is printed as it is: the options do nothing for it.
 */
package struct Decompile: StreamCommand {
    package static let configuration = CommandConfiguration(
        abstract: "Print a compiled script as AppleScript source, or the JavaScript source a JXA script holds.",
        discussion: copyright,
    )

    @Flag(help: "Treat recovery diagnostics as fatal.")
    var strict = false

    @Flag(name: .customLong("no-unwrap"), help: "Do not unwrap embedded compiled scripts.")
    var noUnwrap = false

    @Flag(help: "Unwrap an embedded compiled script also when the script does more than run it.")
    var unwrap = false

    @Option(
        name: .customLong("pass"), parsing: .singleValue, help: "Apply an AST pass (repeatable: strings).",
        completion: .list(DecompilePass.allCases.map(\.rawValue)),
    )
    var passNames: [String] = []

    @Flag(name: .customLong("no-comments"), help: "Print the script from its code alone: without the comments and the empty lines that the file keeps.")
    var noComments = false

    @Flag(name: .customLong("builtin-terminology"), help: "Use only the built-in terminology, not what 'learn' saved.")
    var builtinTerminology = false

    @ArgumentParser.Argument(help: "The compiled script (.scpt, .scptd or .app), or - for standard input.", completion: .file())
    var file: String

    package init() {}

    package func validate() throws {
        for name in self.passNames where DecompilePass(rawValue: name) == nil {
            throw ValidationError("unknown pass \(name.quoted)")
        }
        if self.unwrap, self.noUnwrap {
            throw ValidationError("--unwrap and --no-unwrap cannot be used together")
        }
    }

    /**
     Returns the source text to write.

     The source of an AppleScript is made by the tool, which leaves no
     character in it that changes how a terminal shows the text around
     it (see `format`). The source of a JavaScript for Automation (JXA)
     script is the text that the file holds: an escape sequence in it
     can erase a line of what a terminal shows. Written to a file or to
     another program, that text is kept as it is stored. In a terminal,
     such a character is printed as a mark. Both are told.
     */
    func shown(_ result: DecompileResult, _ streams: Streams) -> String {
        guard result.language == .javaScript else {
            return result.source
        }
        let marked = result.source.markedSource()
        if marked == result.source {
            return marked
        }
        let found = "note: the source text has characters that a terminal does not show as they are"
        if streams.outputIsTerminal {
            streams.writeError("\(found): each one is printed as a mark, like «U+001B» (written to a file, the text is as it is stored)\n")
            return marked
        }
        streams.writeError("\(found): the text is written as it is stored\n")
        return result.source
    }

    package func run(_ streams: Streams) -> Int32 {
        do {
            let input = try streams.input(at: self.file)
            var options = DecompileOptions(strict: strict, disableEmbeddedUnwrap: noUnwrap, forceEmbeddedUnwrap: unwrap)
            options.terminology = try streams.terminology(builtInOnly: self.builtinTerminology)
            options.passes = self.passNames.compactMap { DecompilePass(rawValue: $0) }
            options.comments = !self.noComments
            let result = try decompile(input, options: options)
            for diagnostic in result.diagnostics {
                streams.writeError(diagnostic.description.marked() + "\n")
            }
            // A comment is text of the file. It is told, so that it is not taken for a line of the tool.
            if result.commentCount > 0 {
                let count = result.commentCount == 1 ? "1 comment is" : "\(result.commentCount) comments are"
                streams.writeError("note: \(count) printed as the file keeps them: they are text of its author, not checked against the code (--no-comments leaves them out)\n")
            }
            // Which script is printed is told, so that the other one is not taken for missing.
            if result.omitsOuterCode {
                streams.writeError("note: the script does more than run the compiled script that it carries: that one is printed, and the code of the script is not\n")
                if result.holdsUnopenedScript {
                    streams.writeError("note: more compiled scripts are carried as data: they are not opened\n")
                }
            } else {
                if result.embedded, result.inputIsDataAlone {
                    streams.writeError("note: the file is the data of a compiled script, with no script around it: that script is printed\n")
                } else if result.embedded {
                    streams.writeError("note: the script only runs a compiled script that it carries: that one is printed (--no-unwrap prints the loader)\n")
                }
                if result.holdsUnopenedScript {
                    streams.writeError("note: the script carries a compiled script as data and does more than run it: the data is printed as it is, not opened (--unwrap opens it)\n")
                }
            }
            streams.writeOutput(self.shown(result, streams))
            return Status.success
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }
}
