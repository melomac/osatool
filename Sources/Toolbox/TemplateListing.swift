import AST
import Extensions

/** The version of the JSON form of a tree. */
package let templateTreeSchemaVersion = 1

package extension TemplateTree {
    /**
     Returns the tree as text: one line for each line of the tree, and
     the lines of a section under it, two spaces to the right.

     ```
     00000000     4  Magic: Fasd
     00000008     4  Version: 1.10
     00000010  2547  Root: value block #0: class 15 (script)
     00000010     1    Kind: 14 (value block)
     00000017     8    References: 4
     00000017     2      [1] name: #-1
     00000a0b    28      Bytes: e0 e1 e2 e3 e4 e5 e6 76 45 b0 4f a0 …
                     Note: the size of the file is odd
     ```

     A line starts with the bytes of the file that it shows: the place
     of the first one, in hexadecimal, and how many they are. A line
     that shows no byte has spaces there. Then come the name of the
     line and what the template says of it. An entry that the template
     says nothing of has its first bytes (`previewCount`).

     A name or a value can be text of the file. It is written on one
     line, and no character of it reaches a terminal as it is: a
     character that is not shown as it is has a mark, `«U+000A»`.

     - `input`: the bytes that the tree was made of.
     */
    func text(of input: [UInt8]) -> String {
        self.listing(of: input).text
    }

    /**
     Returns the tree as JSON, indented with two spaces and ending with
     a line feed.

     ```json
     {
       "schema_version": 1,
       "tree": [
         { "label": "Magic", "value": "Fasd", "offset": 0, "size": 4 },
         {
           "label": "Root",
           "value": "value block #0: class 15 (script)",
           "offset": 16,
           "size": 2547,
           "children": [
             { "label": "Kind", "value": "14 (value block)", "offset": 16, "size": 1 }
           ]
         }
       ]
     }
     ```

     Keys come in a fixed order. A section has `children`, also when
     it holds no line; an entry has none, and is written on one line.
     A field that does not apply is left out: `value` for a line that
     the template says nothing of, `offset` and `size` for a line that
     shows no byte, `collapsed` for a section that the template does
     not ask to show closed.

     A text is as the template wrote it: a program reads it, and no
     mark is put in place of a character.
     */
    func json() -> String {
        // A value is made, and written, by a function that calls itself for each value inside it:
        // a tree can be more than 1,000 sections deep. The work throws nothing.
        let text = try? withLargeStack {
            JSONValue.object([
                ("schema_version", .number(templateTreeSchemaVersion)),
                ("tree", .array(self.nodes.map(\.json))),
            ]).text()
        }
        return text ?? ""
    }

    /**
     Returns the trees of several scripts as one JSON document: what
     `osatool tree --all --json` writes.

     ```json
     {
       "schema_version": 1,
       "scripts": [
         {
           "name": "Contents/Resources/Scripts/main.scpt",
           "tree": [
             { "label": "Magic", "value": "Fasd", "offset": 0, "size": 4 }
           ]
         }
       ]
     }
     ```

     A script has its name, then the tree that `json()` writes for one
     script. An offset counts from the start of its script.

     - `scripts`: each tree with the name of its script: see
       `ScriptContainer`.
     */
    static func json(of scripts: [(name: String, tree: TemplateTree)]) -> String {
        // See `json()` for the large stack.
        let text = try? withLargeStack {
            JSONValue.object([
                ("schema_version", .number(templateTreeSchemaVersion)),
                ("scripts", .array(scripts.map { .object([("name", .string($0.name)), ("tree", .array($0.tree.nodes.map(\.json)))]) })),
            ]).text()
        }
        return text ?? ""
    }

    /**
     Reads the text of the tree part by part, from its start to its
     end, and gives the text of each part with its kind. The range of
     a token counts bytes of UTF-8 in `text(of:)`.

     It is for a program of this package that draws the text: the
     command line prints it in colours.
     */
    func readTokens(of input: [UInt8], _ body: (SourceToken, Substring) -> Void) {
        let listing = self.listing(of: input)
        let utf8 = listing.text.utf8
        var index = utf8.startIndex
        var start = 0
        for piece in listing.pieces {
            let length = Int(piece.length)
            let end = utf8.index(index, offsetBy: length)
            body(SourceToken(kind: piece.kind.tokenKind, range: start ..< start + length), listing.text[index ..< end])
            index = end
            start += length
        }
    }
}

extension TemplateTree {
    /** How many bytes are written for an entry that the template says nothing of. */
    static let previewCount = 12

    /**
     The text of the tree, with the kind of each part of it. The kinds
     are those of a source text, so that one table of colours draws
     the source, the listing and the tree:

     ```
     comment     the place and the number of the bytes of a line, and the bytes of an entry
     mark        «U+000A», written in place of a character
     hidden      a character that draws nothing, in a text of the file
     plain       the spaces, and the `:` after a name
     ```

     A name and a value have the kinds that `TemplateSyntax` reads in
     them.

     The lines are not written by a function that calls itself for
     each section: a tree can be more than 1,000 sections deep.
     */
    func listing(of input: [UInt8]) -> SourceText {
        var out = SourceText()
        let offsetWidth = max(8, String(input.count, radix: 16).count)
        let sizeWidth = String(input.count).count
        // The lines that are left to write, the next one last, each with how many sections it is in.
        var rest = self.nodes.reversed().map { (node: $0, depth: 0) }
        while let (node, depth) = rest.popLast() {
            if let range = node.range {
                let size = String(range.count)
                out.append(range.lowerBound.hex(width: offsetWidth), .comment)
                out.append(String(repeating: " ", count: 2 + max(sizeWidth - size.count, 0)), .plain)
                out.append(size, .comment)
            } else {
                out.append(String(repeating: " ", count: offsetWidth + 2 + sizeWidth), .plain)
            }
            out.append(String(repeating: " ", count: 2 + 2 * depth), .plain)
            for piece in TemplateSyntax.label(node.label) {
                out.append(line: piece.text, piece.kind.pieceKind)
            }
            if let value = node.value {
                out.append(value.isEmpty ? ":" : ": ", .plain)
                for piece in TemplateSyntax.value(value, label: node.label) {
                    out.append(line: piece.text, piece.kind.pieceKind)
                }
            } else if !node.isSection, let range = node.range {
                out.append(": ", .plain)
                out.append(Self.preview(of: range, in: input), .comment)
            }
            out.append("\n", .plain)
            rest.append(contentsOf: node.children.reversed().map { (node: $0, depth: depth + 1) })
        }
        // No character of the file reaches a terminal as it is.
        return out.marked()
    }

    /**
     The first bytes of an entry: `fa de de ad`, and `…` when there are
     more. It is public on the branch `app` only: the app writes the
     same bytes in its tree.
     */
    public static func preview(of range: Range<Int>, in input: [UInt8]) -> String {
        let shown = input[range.clamped(to: 0 ..< input.count)]
        let text = shown.prefix(self.previewCount).map { $0.hex(width: 2) }.joined(separator: " ")
        return shown.count > self.previewCount ? text + " …" : text
    }
}

private extension TemplateNode {
    /** The line in the JSON form of the tree, with the lines inside it. */
    var json: JSONValue {
        var fields: [(String, JSONValue)] = [("label", .string(self.label))]
        if let value = self.value {
            fields.append(("value", .string(value)))
        }
        if let range = self.range {
            fields.append(("offset", .number(range.lowerBound)))
            fields.append(("size", .number(range.count)))
        }
        guard self.isSection else {
            return .line(.object(fields))
        }
        if self.isCollapsed {
            fields.append(("collapsed", .boolean(true)))
        }
        fields.append(("children", .array(self.children.map(\.json))))
        return .object(fields)
    }
}

private extension SourceText {
    /** Adds a text of the file that must stay on one line: a line feed is written as its mark. */
    mutating func append(line text: String, _ kind: PieceKind) {
        var isFirst = true
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if !isFirst {
                self.append(("\n" as Unicode.Scalar).mark, .mark)
            }
            isFirst = false
            if !part.isEmpty {
                self.append(String(part), kind)
            }
        }
    }
}

private extension SourceToken.Kind {
    /** The kind of the piece of the printer that a token is. */
    var pieceKind: PieceKind {
        switch self {
        case .plain: .plain
        case .keyword: .keyword
        case .operator: .operator
        case .comment: .comment
        case .note: .note
        case .string: .string
        case .number: .number
        case .constant: .constant
        case .command: .command
        case .parameter: .parameter
        case .type: .type
        case .property: .property
        case .function: .function
        case .variable: .variable
        case .raw: .raw
        case .mark: .mark
        case .hidden: .hidden
        }
    }
}
