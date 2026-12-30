import ArgumentParser
import Foundation

/**
 The entry point of the tool.

 ```
 osatool decompile   [--strict] [--no-unwrap | --unwrap] [--pass <pass>] [--script <name> | --all] [--color <when>] <file>
 osatool disassemble [--strict] [--json] [--script <name> | --all] [--color <when>] <file>
 osatool tree        [--json] [--script <name> | --all] [--color <when>] <file>
 osatool list        [--sort] <file>
 osatool terminology learn  [--output <file>] <path> ...
 osatool terminology list
 osatool terminology delete (<name> ... | --all)
 ```

 ArgumentParser reads the command line and runs the subcommand. The exit
 status is 0 for success, 1 when the input could not be processed, and
 64 when the command line is wrong.

 `<file>` is a compiled script, the folder of a script bundle (`.scptd`)
 or of an applet (`.app`), or `-` for standard input. It can also be
 what holds a script in another way: a file with a resource fork, a
 resource file, any folder, a file with a script inside its data.
 `list` names the scripts that it holds, `--script` chooses one, and
 `--all` reads each of them.

 ArgumentParser also gives two options of its own: `--version` prints
 the version, and `--generate-completion-script <shell>` prints the
 completion script for bash, fish or zsh. An argument that is a file
 declares `completion: .file()`, or the script offers nothing for it.
 */
@main
struct OSATool: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "osatool",
        abstract: "Decompiler and disassembler for compiled AppleScript (.scpt), including run-only scripts.",
        discussion: copyright,
        version: "1.3.2",
        subcommands: [
            Decompile.self,
            Disassemble.self,
            Tree.self,
            ListScripts.self,
            TerminologyCommand.self,
        ],
    )
}

// MARK: - Copyright

extension ParsableCommand {
    /**
     The years of the copyright line when the year is `year`: "2026" in
     the year the tool was first published, "2026-2027" from the next.
     */
    static func copyrightYears(in year: Int) -> String {
        let first = 2026
        return year > first ? "\(first)-\(year)" : "\(first)"
    }

    /**
     The copyright and the license: the `discussion` of the help of the
     tool. The help of a subcommand does not show it.
     */
    static var copyright: String {
        """
        Copyright (c) Melomac \(self.copyrightYears(in: Calendar(identifier: .gregorian).component(.year, from: .now)))

        License GPLv3: GNU General Public License version 3
        <https://codeberg.org/melomac/osatool/src/LICENSE>

        The binary includes third-party code, see NOTICE for copyright notices and license terms
        <https://codeberg.org/melomac/osatool/src/NOTICE>
        """
    }
}
