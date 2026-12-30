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
    /**
     Gives the place where `learn` saves, when the tool may have to
     make it first (see `TerminologyPlace`). It is asked by `learn`
     alone. `nil`, or a result of `nil`: `learn` saves in
     `learnedTerminology`.
     */
    package var terminologyPlace: (() -> TerminologyPlace?)?
    /** True when what `writeOutput` writes is shown in a terminal, not kept in a file or read by a program. */
    package var outputIsTerminal: Bool
    /** The variables of the environment. `NO_COLOR` and `TERM` are read: see `ColorChoice`. */
    package var environment: [String: String]

    package init(
        readInput: @escaping () -> [UInt8], writeOutput: @escaping (String) -> Void, writeError: @escaping (String) -> Void,
        learnedTerminology: URL? = nil, terminologyPlace: (() -> TerminologyPlace?)? = nil,
        outputIsTerminal: Bool = false, environment: [String: String] = [:],
    ) {
        self.readInput = readInput
        self.writeOutput = writeOutput
        self.writeError = writeError
        self.learnedTerminology = learnedTerminology
        self.terminologyPlace = terminologyPlace
        self.outputIsTerminal = outputIsTerminal
        self.environment = environment
    }

    /**
     The streams of the process, and the user's file of learned
     terminology:

     ```
     the file of the application group     when the tool can use a group (see `ApplicationGroup`):
                                           an application of the group reads the same file
     ~/Library/Application Support/osatool/terminology.json
                                           for any other tool
     ```

     It is one file or the other: a tool that uses the file of the
     group does not read its own.

     ```
     the folder of the group    `decompile`, `disassemble`    `learn`
     is not there               read the own file             the system makes the folder: the
                                                              dictionaries of the own file are
                                                              saved in it with the new ones
     is there                   read the file of the group    saves in the file of the group
     ```

     So the tool takes its own file along one time, when it makes the
     folder. The own file stays where it is, for a tool that has no
     group. When an application made the folder first, the own file is
     not taken: `osatool terminology learn` takes a file like an
     application, so the own file is learned into the other one with
     its path.
     */
    package static var standard: Streams {
        Streams(
            readInput: { [UInt8](FileHandle.standardInput.readDataToEndOfFile()) },
            writeOutput: { FileHandle.standardOutput.write(Data($0.utf8)) },
            writeError: { FileHandle.standardError.write(Data($0.utf8)) },
            learnedTerminology: ApplicationGroup.terminologyFile(making: false)?.file ?? self.ownTerminology,
            terminologyPlace: {
                ApplicationGroup.terminologyFile(making: true).map { TerminologyPlace(file: $0.file, earlier: $0.isNew ? self.ownTerminology : nil) }
            },
            outputIsTerminal: isatty(STDOUT_FILENO) != 0,
            environment: ProcessInfo.processInfo.environment,
        )
    }
}

/** Where `learn` saves what it learned. */
package struct TerminologyPlace {
    /** The file that `learn` writes. */
    package var file: URL
    /**
     A file that the tool saved before, somewhere else. When `file`
     is not there yet, its dictionaries are saved in `file` with the
     new ones. `nil`: there is none.
     */
    package var earlier: URL?

    package init(file: URL, earlier: URL? = nil) {
        self.file = file
        self.earlier = earlier
    }
}

extension Streams {
    /** The file of learned terminology of the tool alone. */
    static var ownTerminology: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("osatool").appendingPathComponent("terminology.json")
    }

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
    /**
     Does the work of the command, and returns the exit status.

     - Throws: what stops the command. `run(_:)` writes it to standard
       error, and the status is then 1.
     */
    func work(_ streams: Streams) throws -> Int32
}

package extension StreamCommand {
    /** Runs the command and returns the exit status. */
    func run(_ streams: Streams) -> Int32 {
        do {
            return try self.work(streams)
        } catch {
            streams.writeError(error.message.marked() + "\n")
            return Status.failure
        }
    }

    func run() throws {
        let status = self.run(.standard)
        if status != Status.success {
            throw ExitCode(status)
        }
    }
}

/**
 What `decompile`, `disassemble` and `tree` read: a file or a folder,
 and which of its scripts. See `Streams.input(at:script:)` for one
 script, and `Streams.readAll` for all of them.
 */
struct ScriptInput: ParsableArguments {
    @Option(name: .customLong("script"), help: ArgumentHelp("Read the script with this name, when <file> holds several scripts: 'osatool list <file>' prints their names.", valueName: "name"))
    var script: String?

    @Flag(help: "Read every script that <file> holds, not one: each comes with its name.")
    var all = false

    @ArgumentParser.Argument(help: "A compiled script, or what holds one (.scpt, .scptd, .app, a file with a resource fork, a folder, ...), or - for standard input.", completion: .file())
    var file: String

    func validate() throws {
        if self.all, self.script != nil {
            throw ValidationError("--all and --script cannot be used together")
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
        try self.input(from: self.container(at: path), at: path, script: name)
    }

    /**
     Runs a command on what `from` asks for: one script of the input
     (see `input(at:script:)`), or each of its scripts with `--all`
     (see `readAll`, which also tells `headers` and `colors`).

     - `options`: makes what the command needs for every script. It is
       called one time, with these streams: a file of learned
       terminology that cannot be read is told one time.
     - `body`: the work of the command on one script. It is given the
       name of the script, which is `nil` when one script was asked
       for, its bytes, the options, and the streams to write to. It
       returns the status for this script.
     */
    func read<Options>(
        _ from: ScriptInput, headers: Bool, colors: Bool, options: () throws -> Options,
        _ body: (_ name: String?, _ input: [UInt8], _ options: Options, _ streams: Streams) throws -> Int32,
    ) throws -> Int32 {
        guard from.all else {
            let input = try self.input(at: from.file, script: from.script)
            return try body(nil, input, options(), self)
        }
        let options = try options()
        return try self.readAll(at: from.file, headers: headers, colors: colors) { name, input, streams in
            try body(name, input, options, streams)
        }
    }

    /**
     Finds the compiled scripts of the input: standard input for `-`,
     a file or a folder for any other path. A note tells when the
     search could not look at all of it.
     */
    func container(at path: String) throws -> ScriptContainer {
        try self.container(at: path, sorted: false) { _ in }
    }

    /**
     Finds the compiled scripts of the input as `container(at:)` does,
     and gives each script to `found` as soon as it is known: see
     `ScriptContainer.init(at:maximumFiles:sorted:found:)`. The notes
     come after the last script.
     */
    func container(at path: String, sorted: Bool, found: (ContainedScript) -> Void) throws -> ScriptContainer {
        let container: ScriptContainer
        if path == "-" {
            container = ScriptContainer(data: self.readInput())
            container.scripts.forEach(found)
        } else {
            container = try ScriptContainer(at: path, sorted: sorted, found: found)
        }
        if container.isCut {
            self.note("the search for compiled scripts stopped at a limit: \(Self.name(of: container)) can hold more of them")
        }
        if container.unreadFiles > 0 {
            let files = container.unreadFiles == 1 ? "1 file" : "\(container.unreadFiles) files"
            self.note("\(files) of the folder could not be opened: they are not searched for a compiled script")
        }
        return container
    }

    private func note(_ text: String) {
        self.writeError("note: \(text)".marked() + "\n")
    }

    /** What was given, for a note. */
    private static func name(of container: ScriptContainer) -> String {
        container.kind == .folder ? "the folder" : container.kind == .file ? "the file" : "the input"
    }

    /** Reads one script of the input: see `input(at:script:)`. */
    private func input(from container: ScriptContainer, at path: String, script name: String?) throws -> [UInt8] {
        let label = path == "-" ? "standard input" : path
        let what = Self.name(of: container)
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
        case (_, .macBinary): "the file is a MacBinary file"
        case (.file, _): "the data of the file is not a compiled script"
        default: "the input is not a compiled script"
        }
        if let script = container.defaultScript {
            let others = container.scripts.dropFirst()
            if !script.isMain {
                self.note("\(reason): the only compiled script that \(what) holds is read: \(script.name)")
            } else if !others.isEmpty {
                let scripts = others.count == 1 ? "1 compiled script that is not read" : "\(others.count) compiled scripts that are not read"
                let how = others.count == 1 ? "--script <name> reads it" : "--script <name> reads one of them"
                self.note("\(what) also holds \(scripts): \(Self.names(of: others)) (\(how))")
            }
            return try script.bytes()
        }
        if let file = container.mainFile {
            // The main script is a file that is not a script: the command says what is wrong with it.
            if !container.scripts.isEmpty {
                let scripts = container.scripts.count == 1 ? "1 compiled script that is not read" : "\(container.scripts.count) compiled scripts that are not read"
                self.note("the folder also holds \(scripts): \(Self.names(of: container.scripts[...])) (--script <name> reads one)")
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

    /**
     Runs a command on each compiled script of the input, one after the
     other: the option `--all`.

     The scripts are the ones that `osatool list` prints, in the same
     order. Two more things are read as a script, so that `--all`
     leaves out nothing of what the command reads without it:

     ```
     the main script of a folder     when this file is there and is not a compiled script
     the data of a file, named `.`   when nothing holds a compiled script
     ```

     The command then says what is wrong with them.

     With `headers`, a line with the name of a script comes before
     what the command prints for it, and an empty line is between two
     scripts:

     ```
     ==> Contents/Resources/Scripts/main.scpt <==
     on run
         beep
     end run

     ==> Contents/Resources/Script Libraries/Tools.scpt <==
     on greet(who)
     ```

     In a terminal, a character of a name that changes how the text
     around it is shown is printed as a mark, as `list` does.

     What the command writes to standard error for a script starts
     with the name of the script, so that a note is not taken for a
     note of another script:

     ```
     Contents/Resources/Scripts/main.scpt: note: 1 comment is printed as the file keeps them
     ```

     A script that cannot be read or processed does not stop the next
     ones: its error is written, and the status is then 1.

     - `headers`: false for an output that has its own place for the
       names, like one JSON document. `body` is given each name.
     - `colors`: write the lines with the names in colours.
     - `body`: the work of the command on one script. It is given the
       name and the bytes of the script, and the streams to write to.
       It returns the status for this script.
     - Throws: `ScriptError` when the input cannot be read (see
       `input(at:script:)`), and when a folder holds no compiled script.
     */
    func readAll(
        at path: String, headers: Bool, colors: Bool = false,
        _ body: (_ name: String, _ input: [UInt8], _ streams: Streams) throws -> Int32,
    ) throws -> Int32 {
        let container = try self.container(at: path)
        var inputs: [(name: String, bytes: () throws -> [UInt8])] = []
        if let file = container.mainFile {
            inputs.append((bundleScriptPath, { try readFile(file) }))
        }
        for script in container.scripts {
            inputs.append((script.name, script.bytes))
        }
        if inputs.isEmpty {
            // A folder has no data of its own: there is nothing to read.
            guard container.kind != .folder else {
                throw ScriptError("\(path) holds no compiled script")
            }
            // No script is found: the bytes are the ones that the command reads without the option.
            let bytes = try self.input(from: container, at: path, script: nil)
            inputs.append((".", { bytes }))
        }
        var status = Status.success
        // False when the last text of a script does not end its line: the next name then starts a new one.
        var endsLine = true
        for (index, input) in inputs.enumerated() {
            let prefix = input.name.marked() + ": "
            var named = self
            named.writeError = { text in
                self.writeError(text.split(separator: "\n").map { prefix + $0 + "\n" }.joined())
            }
            if headers {
                named.writeOutput = { text in
                    self.writeOutput(text)
                    endsLine = text.utf8.last.map { $0 == 0x0a } ?? endsLine
                }
                var header = index == 0 ? "" : endsLine ? "\n" : "\n\n"
                let line = "==> \(self.outputIsTerminal ? input.name.marked() : input.name) <=="
                if colors {
                    TerminalColors.write(line[...], .comment, to: &header)
                } else {
                    header += line
                }
                self.writeOutput(header + "\n")
                endsLine = true
            }
            do {
                if try body(input.name, input.bytes(), named) != Status.success {
                    status = Status.failure
                }
            } catch {
                named.writeError(error.message.marked() + "\n")
                status = Status.failure
            }
        }
        return status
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
