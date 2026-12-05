import ArgumentParser
import Extensions
import Foundation
import OSAToolbox

/**
 What one run of the tool works with: its input and output streams, and
 the file where learned terminology is kept.

 The real tool connects them to the process streams and to a file in the
 user's Library. Tests connect them to memory and to a temporary file, so
 a run can be checked without starting a process.
 */
package struct Streams {
    /** Returns all the bytes of standard input. */
    package var readInput: () -> [UInt8]
    package var writeOutput: (String) -> Void
    package var writeError: (String) -> Void
    /** The file `learn` writes and `decompile` reads. `nil`: there is none. */
    package var learnedTerminology: URL?
    /** True when what `writeOutput` writes is shown in a terminal, not kept in a file or read by a program. */
    package var outputIsTerminal: Bool
    /** The variables of the environment. `NO_COLOR` and `TERM` are read: see `ColorChoice`. */
    package var environment: [String: String]

    package init(
        readInput: @escaping () -> [UInt8], writeOutput: @escaping (String) -> Void, writeError: @escaping (String) -> Void,
        learnedTerminology: URL? = nil, outputIsTerminal: Bool = false, environment: [String: String] = [:],
    ) {
        self.readInput = readInput
        self.writeOutput = writeOutput
        self.writeError = writeError
        self.learnedTerminology = learnedTerminology
        self.outputIsTerminal = outputIsTerminal
        self.environment = environment
    }

    /**
     The streams of the process, and the user's file of learned
     terminology: `~/Library/Application Support/osatool/terminology.json`.
     */
    package static var standard: Streams {
        Streams(
            readInput: { [UInt8](FileHandle.standardInput.readDataToEndOfFile()) },
            writeOutput: { FileHandle.standardOutput.write(Data($0.utf8)) },
            writeError: { FileHandle.standardError.write(Data($0.utf8)) },
            learnedTerminology: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("osatool").appendingPathComponent("terminology.json"),
            outputIsTerminal: isatty(STDOUT_FILENO) != 0,
            environment: ProcessInfo.processInfo.environment,
        )
    }
}

extension Streams {
    /**
     Returns the terms to use: the built-in ones, then the ones saved by
     `learn`. A learned term never replaces a built-in one.

     A saved file that cannot be read is reported and left out.

     - `builtInOnly`: when true, what `learn` saved is not used.
     */
    func terminology(builtInOnly: Bool) throws -> ScriptingTerminology {
        var terminology = try ScriptingTerminology.builtIn()
        guard
            !builtInOnly,
            let url = self.learnedTerminology,
            let data = try? Data(contentsOf: url)
        else {
            return terminology
        }
        do {
            try terminology.add(data)
        } catch {
            self.writeError("\(url.path): \(error.message); learned terminology is not used\n")
        }
        return terminology
    }
}

/** The exit status of the tool. */
enum Status {
    static let success: Int32 = EXIT_SUCCESS
    /** The input could not be read or processed. */
    static let failure: Int32 = EXIT_FAILURE
}

/**
 A subcommand that does its work on the given streams.

 ArgumentParser calls `run()`, which uses the streams of the process. A
 test calls `run(_:)` with streams kept in memory.
 */
package protocol StreamCommand: ParsableCommand {
    /** Runs the command and returns the exit status. */
    func run(_ streams: Streams) -> Int32
}

package extension StreamCommand {
    func run() throws {
        let status = self.run(.standard)
        if status != Status.success {
            throw ExitCode(status)
        }
    }
}

extension Streams {
    /**
     Reads the input: standard input for `-`, a file or a folder for
     any other path.

     What is given can hold several compiled scripts: a bundle, a file
     with a resource fork, a resource file, a program with a script
     inside (see `ScriptContainer`). One of them is read:

     ```
     the script named by `name`             when a name is given
     the main script                        the data of a file, or the main script of a bundle:
                                            Demo.scptd  →  Demo.scptd/Contents/Resources/Scripts/main.scpt
                                            Demo.app    →  Demo.app/Contents/Resources/Scripts/main.scpt
     the only script                        when there is no main script
     ```

     With no main script and several scripts, nothing is read: the
     error names them. A note tells each script that is not read, so
     that a script beside the one that is printed is not missed.

     A file that holds no script at all is given back as it is: the
     command then says what is wrong with its bytes.

     - Throws: `ScriptError`, for example
       `open missing.scpt: no such file or directory`.
     */
    func input(at path: String, script name: String? = nil) throws -> [UInt8] {
        let container = try path == "-" ? ScriptContainer(data: self.readInput()) : ScriptContainer(at: path)
        let label = path == "-" ? "standard input" : path
        let what = container.kind == .folder ? "the folder" : container.kind == .file ? "the file" : "the input"
        func note(_ text: String) {
            self.writeError("note: \(text)".marked() + "\n")
        }
        if container.isCut {
            note("the search for compiled scripts stopped at a limit: \(what) can hold more of them")
        }
        if container.unreadFiles > 0 {
            let files = container.unreadFiles == 1 ? "1 file" : "\(container.unreadFiles) files"
            note("\(files) of the folder could not be opened: they are not searched for a compiled script")
        }
        if let name {
            guard let script = container.scripts.first(where: { $0.name == name }) else {
                throw ScriptError("\(label) holds no compiled script named \(name.quoted) ('osatool list' prints the names)")
            }
            return try script.bytes()
        }
        let reason = switch (container.kind, container.form) {
        case (.folder, _): "the folder has no main script (\(bundleScriptPath))"
        case (_, .resourceFile): "the file is a resource file"
        case (_, .appleDouble): "the file is an AppleDouble file"
        case (_, .appleSingle): "the file is an AppleSingle file"
        case (.file, _): "the data of the file is not a compiled script"
        default: "the input is not a compiled script"
        }
        if let script = container.defaultScript {
            let others = container.scripts.dropFirst()
            if !script.isMain {
                note("\(reason): the only compiled script that \(what) holds is read: \(script.name)")
            } else if !others.isEmpty {
                let scripts = others.count == 1 ? "1 compiled script that is not read" : "\(others.count) compiled scripts that are not read"
                let how = others.count == 1 ? "--script <name> reads it" : "--script <name> reads one of them"
                note("\(what) also holds \(scripts): \(Self.names(of: others)) (\(how))")
            }
            return try script.bytes()
        }
        if let file = container.mainFile {
            // The main script is a file that is not a script: the command says what is wrong with it.
            if !container.scripts.isEmpty {
                let scripts = container.scripts.count == 1 ? "1 compiled script that is not read" : "\(container.scripts.count) compiled scripts that are not read"
                note("the folder also holds \(scripts): \(Self.names(of: container.scripts[...])) (--script <name> reads one)")
            }
            return try readFile(file)
        }
        if !container.scripts.isEmpty {
            throw ScriptError(
                "\(label): \(reason), and it holds \(container.scripts.count) compiled scripts: choose one with --script <name>: "
                    + Self.names(of: container.scripts[...]),
            )
        }
        if container.kind == .folder {
            throw ScriptError("open \((path as NSString).appendingPathComponent(bundleScriptPath)): no such file or directory")
        }
        if container.form != .other {
            throw ScriptError("\(label): \(reason) that holds no compiled script")
        }
        // The bytes are not a script: the command says what is wrong with them.
        return container.data ?? []
    }

    /** How many names a note or an error gives. `osatool list` prints every name. */
    static let namedScripts = 5

    /** The names of scripts for a note: the first ones, then how many are left. */
    static func names(of scripts: ArraySlice<ContainedScript>) -> String {
        let names = scripts.prefix(self.namedScripts).map(\.name).joined(separator: ", ")
        if scripts.count > self.namedScripts {
            return names + " and \(scripts.count - self.namedScripts) more ('osatool list' prints every name)"
        }
        return names
    }
}
