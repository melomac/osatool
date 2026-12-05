import ArgumentParser
import Extensions
import OSAToolbox

/** The `disassemble` subcommand. */
package struct Disassemble: StreamCommand {
    package static let configuration = CommandConfiguration(
        abstract: "Print the bytecode of a compiled script.",
        discussion: copyright,
    )

    @Flag(help: "Treat recovery diagnostics as fatal.")
    var strict = false

    @Flag(help: "Write versioned JSON.")
    var json = false

    @Flag(name: .customLong("builtin-terminology"), help: "Use only the built-in terminology, not what 'learn' saved.")
    var builtinTerminology = false

    @Option(name: .customLong("script"), help: ArgumentHelp("Read this script of a file or a folder that holds several: 'osatool list' prints the names.", valueName: "name"))
    var script: String?

    @Option(help: ArgumentHelp("Print the listing in colours: only in a terminal (auto), always or never.", valueName: "when"))
    var color = ColorChoice.auto

    @ArgumentParser.Argument(help: "The compiled script (.scpt, .scptd or .app), or - for standard input.", completion: .file())
    var file: String

    package init() {}

    /**
     Returns the text listing in colours: each part of it is drawn by
     `TerminalColors`, with the colours of the source.

     An annotation in quotes has an escape for each character of the
     file that is not printable, but a character that draws nothing is
     printable: a braille blank (U+2800) is written as it is. Here it
     is drawn as its mark, in reverse video, as in the source. The
     listing is not text for a compiler, so no note tells it.
     */
    func colored(_ listing: Disassembly) -> String {
        var out = ""
        listing.readTokens { token, text in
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
            var options = DisassembleOptions(strict: strict)
            options.terminology = try streams.terminology(builtInOnly: self.builtinTerminology)
            let result = try disassemble(input, options: options)
            for diagnostic in result.diagnostics {
                streams.writeError(diagnostic.description.marked() + "\n")
            }
            if self.strict, !result.diagnostics.isEmpty {
                return Status.failure
            }
            if self.json {
                // JSON is for a program: it has no colours.
                streams.writeOutput(result.json())
            } else {
                streams.writeOutput(self.color.isOn(streams) ? self.colored(result) : result.text())
            }
            return Status.success
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }
}
