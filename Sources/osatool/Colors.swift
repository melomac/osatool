import ArgumentParser
import Extensions
import OSAToolbox

/**
 When `decompile` prints the source in colours, `disassemble` the
 listing, and `tree` the tree: the value of `--color`.

 ```
 auto     in a terminal, and not in a file or for another program
 always   everywhere: `osatool decompile --color always a.scpt | less -R`
 never    nowhere
 ```

 With `auto`, two variables of the environment stop the colours also in
 a terminal: `NO_COLOR` with any value that is not empty (see
 <https://no-color.org>), and `TERM` with the value `dumb`.
 */
enum ColorChoice: String, ExpressibleByArgument, CaseIterable {
    case auto
    case always
    case never

    /** True when the source, the listing or the tree is printed in colours on these streams. */
    func isOn(_ streams: Streams) -> Bool {
        switch self {
        case .always:
            true
        case .never:
            false
        case .auto:
            streams.outputIsTerminal && (streams.environment["NO_COLOR"] ?? "").isEmpty && streams.environment["TERM"] != "dumb"
        }
    }
}

/**
 Draws the tokens of a source text for a terminal. Each token is put
 between two control sequences (SGR): one that sets a colour or a
 weight, and one that sets the terminal back.

 ```
 ESC [ 3 4 m   display dialog   ESC [ 0 m
 ```

 The colours are eight of the colours of the terminal, not fixed ones:
 they follow the theme that the user chose, light or dark. Plain text,
 an operator and a variable have none, so that what matters is seen
 first: a command, a text, a raw code, a note of the tool, a hidden
 character.

 ```
 keyword     bold                 type        bright magenta
 comment     faint                property    magenta
 note        yellow               function    bold blue
 string      green                raw         red
 number      cyan                 mark        reverse video
 constant    cyan                 hidden      reverse video
 command     blue
 parameter   bright blue          plain, operator, variable: no colour
 ```

 A token of several lines is closed at the end of each line and opened
 again on the next one: a pager that shows the text (`less -R`) starts
 each line without a colour.

 The text between two sequences must have no control character of its
 own. The source of an AppleScript has none, and a hidden character is
 drawn as its mark (see `text(of:hidden:)`).

 The parts of a listing have the same kinds, so the same colours: see
 `Disassembly.listing`. So have the parts of a tree: see
 `TemplateTree.listing`.
 */
enum TerminalColors {
    /** Sets the terminal back to its own colours. */
    static let reset = "\u{1b}[0m"

    /** The parameters of the sequence that starts a token of a kind: `1;34`. `nil` for a kind that has no colour. */
    static func parameters(for kind: SourceToken.Kind) -> String? {
        switch kind {
        case .plain, .operator, .variable: nil
        case .keyword: "1"
        case .comment: "2"
        case .note: "33"
        case .string: "32"
        case .number, .constant: "36"
        case .command: "34"
        case .parameter: "94"
        case .type: "95"
        case .property: "35"
        case .function: "1;34"
        case .raw: "31"
        case .mark, .hidden: "7"
        }
    }

    /**
     Returns a text in colours: each token is drawn in the colour of
     its kind. `read` gives the tokens of a source, of a listing or of
     a tree, one after the other.

     A hidden character is drawn as its mark, in reverse video, and
     `hidden` is told which one it is. A listing and a tree have an
     escape for each character of the file that is not printable, but
     a character that draws nothing is printable: they write a braille
     blank (U+2800) as it is. In colours, the reader sees its mark.
     */
    static func text(of read: ((SourceToken, Substring) -> Void) -> Void, hidden: (Unicode.Scalar) -> Void = { _ in }) -> String {
        var out = ""
        // Swift refuses a closure that does not escape inside a closure given to another one: this call allows it.
        withoutActuallyEscaping(hidden) { hidden in
            read { token, text in
                if token.kind == .hidden, let scalar = text.unicodeScalars.first {
                    hidden(scalar)
                    self.write(Substring(scalar.mark), .hidden, to: &out)
                } else {
                    self.write(text, token.kind, to: &out)
                }
            }
        }
        return out
    }

    /** Adds `text` to `out`, in the colour of `kind`. */
    static func write(_ text: Substring, _ kind: SourceToken.Kind, to out: inout String) {
        guard let parameters = self.parameters(for: kind) else {
            out += text
            return
        }
        let start = "\u{1b}[\(parameters)m"
        // Most tokens are on one line.
        guard text.utf8.contains(0x0a) else {
            out += start
            out += text
            out += self.reset
            return
        }
        var isFirst = true
        // The lines are cut at the line feed, also in front of a carriage return: `\r\n` is one character.
        for line in text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            if !isFirst {
                out += "\n"
            }
            isFirst = false
            if !line.isEmpty {
                out += start
                out.unicodeScalars.append(contentsOf: line)
                out += self.reset
            }
        }
    }
}
