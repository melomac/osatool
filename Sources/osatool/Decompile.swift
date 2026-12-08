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

    @Flag(name: .customLong("code-only"), help: "Print the script from the code alone.")
    var codeOnly = false

    @Flag(name: .customLong("builtin-terminology"), help: "Use only the built-in terminology, not what 'terminology learn' saved.")
    var builtinTerminology = false

    @Option(help: ArgumentHelp("Print the source in colours: only in a terminal (auto), always or never.", valueName: "when"))
    var color = ColorChoice.auto

    @OptionGroup var from: ScriptInput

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
     can erase a line of what a terminal shows, and a character that
     draws nothing can make two words look like one. Written to a file
     or to another program, that text is kept as it is stored. In a
     terminal, each such character is printed as a mark (see
     `String.readSource`). Both are told, with the numbers of the
     characters: an escape is not a no-break space.

     In colours, the text is for a reader and not for a compiler: see
     `colored`.
     */
    func shown(_ result: DecompileResult, _ streams: Streams) -> String {
        if self.color.isOn(streams) {
            return self.colored(result, streams)
        }
        guard result.language == .javaScript else {
            return result.source
        }
        let inTerminal = streams.outputIsTerminal
        var marked = String.UnicodeScalarView()
        var found: Set<Unicode.Scalar> = []
        result.source.readSource(shown: { run in
            if inTerminal {
                marked.append(contentsOf: run.unicodeScalars)
            }
        }, hidden: { scalar in
            found.insert(scalar)
            if inTerminal {
                marked.append(contentsOf: scalar.mark.unicodeScalars)
            }
        })
        guard let told = self.told(found) else {
            return result.source
        }
        if inTerminal {
            streams.writeError("\(told.note): each one is printed as a mark, like \(told.mark) (written to a file, the text is as it is stored)\n")
            return String(marked)
        }
        streams.writeError("\(told.note): the text is written as it is stored\n")
        return result.source
    }

    /**
     Returns the source text in colours: each token of the result is
     drawn by `TerminalColors`.

     A hidden character is drawn as its mark, in reverse video, in the
     source of an AppleScript too: a no-break space in a text is seen.
     The text that is printed is then not the source: a mark does not
     compile to the character. This is told, with the option that
     prints the source itself.

     No character of the file is written between two control
     sequences: an escape of a JavaScript source is a mark here, in a
     terminal and in a file.
     */
    func colored(_ result: DecompileResult, _ streams: Streams) -> String {
        var out = ""
        var found: Set<Unicode.Scalar> = []
        result.readTokens { token, text in
            if token.kind == .hidden, let scalar = text.unicodeScalars.first {
                found.insert(scalar)
                TerminalColors.write(Substring(scalar.mark), .hidden, to: &out)
            } else {
                TerminalColors.write(text, token.kind, to: &out)
            }
        }
        if let told = self.told(found) {
            let other = if result.language == .appleScript {
                "--color never prints the characters themselves"
            } else if streams.outputIsTerminal {
                "written to a file, the text is as it is stored"
            } else {
                "--color never writes the text as it is stored"
            }
            streams.writeError("\(told.note): each one is printed as a mark, like \(told.mark) (\(other))\n")
        }
        return out
    }

    /**
     The start of the note that tells which hidden characters a source
     text has, and the mark of the first one. `nil` when there is none.

     The lowest numbers come first: the control characters are there.
     */
    func told(_ found: Set<Unicode.Scalar>) -> (note: String, mark: String)? {
        let sorted = found.sorted { $0.value < $1.value }
        guard let first = sorted.first else {
            return nil
        }
        var numbers = sorted.prefix(Self.namedCharacters).map(\.number).joined(separator: ", ")
        if sorted.count > Self.namedCharacters {
            numbers += " and \(sorted.count - Self.namedCharacters) more"
        }
        return ("note: the source text has characters that a terminal does not show as they are (\(numbers))", first.mark)
    }

    /** How many different characters the note of `told` names. The others are counted. */
    static let namedCharacters = 5

    /**
     The note that tells which codes are printed in hexadecimal. `nil`
     when there is none.

     A code with a control byte has no form that a reader sees and that
     the compiler reads: the compiler takes only the byte itself
     between the chevrons. The tool prints no control character, so the
     source that it prints for such a script does not compile.
     */
    static func told(codes: [String]) -> String? {
        guard !codes.isEmpty else {
            return nil
        }
        var names = codes.prefix(Self.namedCharacters).joined(separator: ", ")
        if codes.count > Self.namedCharacters {
            names += " and \(codes.count - Self.namedCharacters) more"
        }
        let subject = codes.count == 1 ? "1 code has a control byte (\(names)): it is" : "\(codes.count) codes have a control byte (\(names)): each one is"
        return "note: \(subject) printed in hexadecimal, a form that the compiler does not read, so the printed source does not compile"
    }

    /** The options of the library that the options of the command ask for. */
    func options(_ streams: Streams) throws -> DecompileOptions {
        var options = DecompileOptions(strict: strict, disableEmbeddedUnwrap: noUnwrap, forceEmbeddedUnwrap: unwrap)
        options.terminology = try streams.terminology(builtInOnly: self.builtinTerminology)
        options.passes = self.passNames.compactMap { DecompilePass(rawValue: $0) }
        options.comments = !self.codeOnly
        return options
    }

    /** Decompiles one script, and writes its source and what is to tell of it. */
    func write(_ input: [UInt8], _ options: DecompileOptions, _ streams: Streams) throws {
        let result = try decompile(input, options: options)
        for diagnostic in result.diagnostics {
            streams.writeError(diagnostic.description.marked() + "\n")
        }
        // A comment is text of the file. It is told, so that it is not taken for a line of the tool.
        if result.commentCount > 0 {
            let count = result.commentCount == 1 ? "1 comment is" : "\(result.commentCount) comments are"
            streams.writeError("note: \(count) printed as the file keeps them: they are text of its author, not checked against the code (--code-only leaves them out)\n")
        }
        // A code in hexadecimal is a mark of the tool. It is told, so that the text is not taken for a source that compiles.
        if let note = Self.told(codes: result.codesInHexadecimal) {
            streams.writeError(note + "\n")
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
    }

    package func run(_ streams: Streams) -> Int32 {
        do {
            if self.from.all {
                // The options are made one time: a file of learned terminology that cannot be read is told one time.
                let options = try self.options(streams)
                return try streams.readAll(at: self.from.file, headers: true, colors: self.color.isOn(streams)) { _, input, streams in
                    try self.write(input, options, streams)
                    return Status.success
                }
            }
            let input = try streams.input(at: self.from.file, script: self.from.script)
            try self.write(input, self.options(streams), streams)
            return Status.success
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }
}
