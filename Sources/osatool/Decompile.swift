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

    package func run(_ streams: Streams) -> Int32 {
        do {
            let input = try streams.input(at: self.file)
            var options = DecompileOptions(strict: strict, disableEmbeddedUnwrap: noUnwrap, forceEmbeddedUnwrap: unwrap)
            options.terminology = try streams.terminology(builtInOnly: self.builtinTerminology)
            options.passes = self.passNames.compactMap { DecompilePass(rawValue: $0) }
            let result = try decompile(input, options: options)
            for diagnostic in result.diagnostics {
                streams.writeError(diagnostic.description + "\n")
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
            streams.writeOutput(result.source)
            return Status.success
        } catch {
            streams.writeError(error.message + "\n")
            return Status.failure
        }
    }
}
