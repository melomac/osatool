# osatool

`osatool` reads a compiled AppleScript file (`.scpt`) and prints it as
AppleScript source, or as a bytecode listing.

* It never runs the script.
* It reads run-only scripts, which Script Editor and `osadecompile`
  cannot open.
* It reads the script of a script bundle (`.scptd`) and of an applet
  (`.app`).
* It finds every script of a bundle, a script in a resource fork, in an
  AppleDouble file or in a MacBinary file, and a script inside a file
  of another kind.
* It reads a script of AppleScript 1.0, which the system refuses today.
* It prints the source text that a JavaScript for Automation (JXA)
  script holds.
* It prints a source that compiles back to the same script: the tests
  check this with Apple's compiler.
* It reports a file that was changed by hand to mislead its reader.

[What makes this project better?][] gives the details.

This file explains how to install and how to use the tool.
[INTERNALS.md][] explains the file format, the bytecode, and how the
tool works.

The project is hosted on [Codeberg][] and mirrored on [GitHub][].

## Origins

This tool is built on the work of Pepe Berba. As far as we know, his
[applescript-decompiler][] is the first open tool that turns a run-only
AppleScript back into source. He showed that it is possible and how:

* run the bytecode on a stack of expressions, not on a stack of values;
* rebuild the `if`, `repeat`, `try` and `tell` blocks from the jumps;
* take the words of the commands from the scripting definition (`.sdef`)
  files of the applications;
* join text that was split into pieces. This is the idea behind
  `--pass strings` in this tool.

Every later tool, including this one, started from these ideas. His
decompiler is itself built on [applescript-disassembler][] by Jinmo, who
released the first disassembler.

Pepe's project is under the MIT license, and he kindly agreed to this
reuse #mahalo 🙏. Read his [write-up][Pepe's write-up].

**Why a new tool?** Pepe's and Jinmo's tools gave errors on samples from
the XCSSET malware. So we ported an existing fork to Swift, and quickly
addressed the errors.

**The name:** We released `osatool` 1.0.0 on 25 November 2026. Since
its version 3.0.0 of 1 December 2026, Pepe's project is named
`applescript-tools`, and its command is also named `osatool`. We were
not asked, but we take it as a homage.

## What makes this project better?

`osatool` started as a Swift package port. Then it rapidly evolved into
a full study of AppleScript: its rules come from the system itself and
from the compiler.

* **The framework:** We reverse-engineered AppleScript.framework using
  [IDA Pro][] and [ida-mcp][], to learn how the system loads a file and
  how it runs each instruction.
* **The language:** We asked the compiler. A small script is compiled
  with `osacompile`, one line is changed, and the two compiled files
  are compared. The project keeps hundreds of these small scripts: one
  for each operator, block, kind of handler, object specifier and common
  command.
* **The tests:** Apple's own tools check the result. The source that
  `osatool` prints must compile back to the same data, and
  `osadecompile` must print this source unchanged. Five fuzz targets
  then look for an input that makes the tool crash.

This work was done with Claude Mythos, an AI model of Anthropic, used to
its full capacity. The model read the framework, wrote the small
scripts, compared the answers of the compiler, and wrote the tests. This
is how a project of one person could test every form of the language.

What this gives:

* **An exact source:** The tests give hundreds of scripts to Apple's
  compiler. From the source that `osatool` prints, the compiler makes
  the same data again. [INTERNALS.md][] lists the few known
  differences. The test scripts of Pepe's project also compile back to
  the same code.
* **The code, not the claims of the file:** A file that was changed by
  hand can run differently from how it reads. `osatool` checks that
  every handler has the form that a compiler writes, and it reports
  each place that has another form. As far as we know, no other tool
  does this. Apple's tools print the source that an editable script
  stores, which can be the source of another script. `osatool` prints
  the code.
* **A reader for hostile files:** The time and the memory that the tool
  uses stay in proportion to the size of the file. A large value cannot
  hide the command that follows it, and no character can hide text in a
  terminal.
* **The words of your applications:** 45 dictionaries of Apple software
  are built in, and `osatool terminology learn` reads the dictionaries
  of the applications that you have: see [Terminology][].
* **One program:** A signed and notarized binary for Intel and Apple
  silicon, with nothing else to install, and a Swift library: see
  [Use it in another program][].

## Install

A signed and notarized binary is available from Homebrew:

```sh
brew tap melomac/tap https://codeberg.org/melomac/homebrew-tap
brew trust melomac/tap
brew install melomac/tap/osatool
```

The tap is mirrored on [GitHub][melomac/tap] so one command is enough:

```sh
brew install melomac/tap/osatool
```

The formula also installs the completion scripts for bash, fish and zsh.

## Build and use

Building the tool needs Swift 6.4 or newer. The tool runs on macOS 13 or
newer.

```sh
git clone https://codeberg.org/melomac/osatool
cd osatool
swift build -c release
```

The build writes the tool to `.build/release/osatool`.

The tool has five commands:

* `decompile` prints a compiled script as AppleScript source;
* `disassemble` prints the bytecode listing of a compiled script, as
  text or as JSON;
* `tree` prints what each byte of a compiled script is, as text or as
  JSON: see [Hex Fiend template][];
* `list` prints the name of each compiled script that a file or a
  folder holds, as soon as it finds it;
* `terminology` reads the dictionaries of your applications, and
  lists or deletes what it read: see [Terminology][].

```sh
osatool decompile example.scpt                 # the source
osatool decompile --pass strings example.scpt  # recover text from fragments and character codes
osatool decompile --strict example.scpt        # a diagnostic is an error
osatool decompile --code-only example.scpt     # from the code alone
osatool decompile --no-unwrap loader.scpt      # the loader, not its script
osatool decompile Example.scptd                # a script bundle, or an applet
osatool decompile - < example.scpt             # standard input

osatool list Example.app                       # every script that it holds
osatool list --sort Example.app                # the same lines, in the order of the names
osatool decompile --script 'Contents/Resources/Script Libraries/Tools.scpt' Example.app
osatool decompile --all Example.app            # each script, after a line with its name

osatool disassemble example.scpt               # the bytecode listing
osatool disassemble --json example.scpt        # the same listing, as JSON

osatool tree example.scpt                      # what each byte of the file is
osatool tree --json example.scpt               # the same tree, as JSON

osatool terminology learn /Applications        # the words of your applications
```

The source, the listing or the tree goes to standard output. The
diagnostics go to standard error. In a terminal, the source, the
listing and the tree are in colours. In a file, or for another program,
they are the text alone.

* `osatool help decompile` lists the options of a command.
* `Tests/testdata/showcase.scpt` is a script made to try the tool. It
  has most forms of the language, and the comments of
  [its source][showcase] say what to look at.
* `osatool --version` prints the version of the tool.
* [INTERNALS.md][] explains what the tool prints in each case, its
  limits, and what a file that was changed by hand can do.

Try `osatool decompile --pass strings Tests/testdata/poc/string-helpers.scpt`.
The run handler ends with `return "osatool works!"`. The pass recognizes
the helpers that join a list of pieces or shift character codes. It
leaves their definitions in the source so you can check the result.
See [how the pass works][] for the forms it accepts.

### With make

The Makefile has one target for each common task:

```sh
make debug     # swift build
make test      # swift test
make           # the release build, made by Xcode
make install   # copy to /usr/local/bin or to INSTALL_PATH=…
```

`xcodebuild` makes the release build with the settings of
`osatool.xcconfig`. The result is one binary for x86_64, arm64 and
arm64e. It runs on macOS 13 or newer, and it uses the hardened runtime.
The binary is written to `/tmp/osatool.dst/usr/local/bin/osatool`.

The signing identity is not stored in git. Xcode reads it from the file
`local.xcconfig`, when this file exists:

```
CODE_SIGN_IDENTITY = Developer ID Application
CODE_SIGN_STYLE = Manual
DEVELOPMENT_TEAM = …
```

A signed build has the entitlements of `osatool.entitlements`: the
application group of the team, `<team>.com.melomac.osatool`. A build
that is not signed has none.

`make brew` installs the Homebrew packages that the Makefile needs. The
`Brewfile` lists them.

### Completion

The tool writes its own completion script for bash, fish and zsh. The
script completes the commands, the options, the names of the passes, and
the file names where a file is expected.

```sh
osatool --generate-completion-script fish
```

With fish, one line is enough. This line saves the command, not the
output of the command. So fish asks the tool for the completions each
time it loads them, and you have nothing to update when the tool
changes:

```sh
echo "osatool --generate-completion-script fish | source" > ~/.config/fish/completions/osatool.fish
```

## Terminology

A compiled script stores four-character codes, not words: `'pnam'`, not
`name`. The tool uses dictionaries to turn the codes back into words.
There are two kinds of dictionaries:

* **Built in:** the AppleScript language, and the scripting definitions
  of well-known Apple software.
* **Learned:** `osatool terminology learn <path> ...` reads the
  scripting definitions of your own applications.

```sh
osatool terminology learn /Applications ~/Applications
osatool terminology list                    # the dictionaries that were learned
osatool terminology delete Keynote          # forget one of them
osatool terminology delete --all            # forget all of them
```

The tool saves what it learns in
`~/Library/Application Support/osatool/terminology.json`. From then on,
`decompile` and `disassemble` use this file.

* A learned word never replaces a built-in word.
* `terminology learn` also reads the dictionaries of the classic Mac OS
  and of Carbon applications, the `aete` resources: from the resource
  fork of a file, from a resource file (`.rsrc`), from a MacBinary file
  (`.bin`) and from an AppleDouble file (`._Name`).
* A script that names another version of an application
  (`CodeWarrior IDE 1.7.4`) finds its dictionary by the creator code of
  the application.
* `--builtin-terminology` makes both commands ignore the saved file.
* `terminology list` prints a line for each dictionary of the file: its
  name, the identifier of its application, and where it was read from.
  `terminology delete` takes any of the three.
* A tool signed with an application group saves the file in the folder
  of the group, so Script Decompiler app and its QuickLook extension
  share the same file. `terminology learn` and `terminology list` print
  the path of the file.

[INTERNALS.md][] explains what `terminology learn` reads and writes,
where the tool prints a word and where it prints a raw code, and how
the built-in terminology is made.

## Templates

### Hex Fiend template

[Hex Fiend][] is a hex editor for macOS. The [AppleScript Compiled.tcl][]
file is a binary template for Hex Fiend 2.15 or newer: it shows every
object of a compiled script, byte by byte. To use the template, copy or
link the file to the templates folder of Hex Fiend:

```sh
mkdir -p ~/Library/Application\ Support/com.ridiculousfish.HexFiend/Templates
ln -s "$PWD/Templates/AppleScript Compiled.tcl" ~/Library/Application\ Support/com.ridiculousfish.HexFiend/Templates/
```

`osatool tree` prints the tree of the template without Hex Fiend. The
tool has the template a second time, in Swift, and needs no Tcl:

```
00000000      4  Magic: Fasd
00000004      4  Magic: UAS
00000008      4  Version: 1.10
0000000c      4  Second version: 1.10
00000010  12693  Root: value block #0: class 15 (script)
00000010      1    Kind: 14 (value block)
00000011      2    Reference: 0
```

A line has the place of its bytes in the file, how many they are, its
name and what the template says of it. [INTERNALS.md][] explains the
tree and its limits.

### Kaitai Struct description

[Kaitai Struct][] is a language that describes binary formats. The
[applescript_compiled.ksy][] file is a description for Kaitai Struct
0.11 or newer: it lists every object of a compiled script, in the order
of the file. From this description, the compiler of Kaitai Struct
generates a parser in Python, JavaScript and other languages.

To see a script, give the description and the script to the
[Kaitai Web IDE][]. To make a parser, use the compiler, which Homebrew
has as `kaitai-struct-compiler`:

```sh
kaitai-struct-compiler -t python Templates/applescript_compiled.ksy
```

A description cannot follow the references as the system does. So it
does not show which object holds which: the Hex Fiend template does.
[INTERNALS.md][] compares the two files.

## Use it in another program

The package also has a library, `OSAToolbox`. The library reads a
compiled script and never runs it. So you can use it on a file from any
origin.

```swift
import OSAToolbox

let script = try Data(contentsOf: url)
let result = try decompile(script, options: DecompileOptions(passes: [.strings]))
print(result.source)
for diagnostic in result.diagnostics {
    print(diagnostic)
}
```

`disassemble(_:options:)` gives the listing in the same way, as text or
as JSON. `result.tokens()` says what each word of the source is, for a
program that shows the source in colours.

To add the package to another project, put it in a folder of that
project (a git submodule, for example) and give the path of that folder:

```swift
dependencies: [
    .package(name: "osatool", path: "osatool"),
],
targets: [
    .target(name: "Client", dependencies: [.product(name: "OSAToolbox", package: "osatool")]),
]
```

Give the package by its path, as above. SwiftPM refuses the linker flags
of the package when the package is given by a version.

[INTERNALS.md][] lists the public names of the library, and explains how
to use it in an Xcode project.

## Tests

```sh
swift test

OSATOOL_APPLE_TOOLS=1 swift test
```

The tests never run a script. By default, they call no Apple tool. With
`OSATOOL_APPLE_TOOLS=1`, Apple's tools also check the source that the
tool prints: `osacompile` can then start an application to read its
dictionary.

[INTERNALS.md][] describes the tests: the fixtures, the snapshots, the
probes, the comparison with Apple's tools, and fuzzing. It also
describes the layout of the sources.

## References

Each project is built on the project before it:

* [applescript-disassembler][] by Jinmo (MIT license): the file format
  and the instructions of a compiled script.
* [applescript-decompiler][] by Pepe Berba (MIT license): the first
  decompiler, built on Jinmo's disassembler. Its name is
  `applescript-tools` since its version 3.0.0.
* [applescript-tools][] by ViRb3: a new version of both, written in Go.
  `osatool` started as a Swift port of version 1.0.2 of that project.

## License

`osatool` is licensed under the
[GNU General Public License version 3][LICENSE].

[NOTICE][] holds the copyright notices and the license terms of the work
that `osatool` is built on:

* [applescript-disassembler][] by Jinmo, under its MIT license;
* [applescript-decompiler][] by Pepe Berba, under its MIT license;
* [swift-argument-parser][], under the Apache-2.0 license with the
  Runtime Library Exception. The binary includes this library.

[Codeberg]: https://codeberg.org/melomac/osatool "Codeberg: melomac/osatool"
[GitHub]: https://github.com/melomac/osatool "GitHub: melomac/osatool"
[melomac/tap]: https://github.com/melomac/homebrew-tap "GitHub: melomac/homebrew-tap"

[Terminology]: #terminology
[Hex Fiend template]: #hex-fiend-template
[Use it in another program]: #use-it-in-another-program
[What makes this project better?]: #what-makes-this-project-better
[INTERNALS.md]: INTERNALS.md
[how the pass works]: INTERNALS.md#104-how-the-strings-pass-works
[LICENSE]: LICENSE
[NOTICE]: NOTICE
[AppleScript Compiled.tcl]: Templates/AppleScript%20Compiled.tcl
[applescript_compiled.ksy]: Templates/applescript_compiled.ksy
[showcase]: Tests/testdata/showcase.applescript

[applescript-disassembler]: https://github.com/Jinmo/applescript-disassembler "GitHub: Jinmo/applescript-disassembler"
[applescript-decompiler]: https://github.com/pberba/applescript-decompiler "GitHub: pberba/applescript-decompiler"
[applescript-tools]: https://github.com/ViRb3/applescript-tools "GitHub: ViRb3/applescript-tools"
[Pepe's write-up]: https://pberba.github.io/security/2025/12/14/decompiling-run-only-applescripts/ "Decompiling run-only AppleScripts"
[swift-argument-parser]: https://github.com/apple/swift-argument-parser "GitHub: apple/swift-argument-parser"
[Hex Fiend]: https://hexfiend.com/ "A fast and clever open source hex editor for macOS"
[Kaitai Struct]: https://kaitai.io/ "Kaitai Struct: declarative binary format parsing language"
[Kaitai Web IDE]: https://ide.kaitai.io/ "Kaitai Web IDE"
[IDA Pro]: https://hex-rays.com/ida-pro "IDA turns any binary into readable code you can explore, debug and automate"
[ida-mcp]: https://docs.hex-rays.com/add-ons/mcp "The official IDA MCP Server connects humans and AI agents to work on IDA databases simultaneously"
