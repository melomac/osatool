import Extensions
import Foundation

/**
 One line of the tree that the template makes of a file: a section,
 which holds other lines, or an entry.

 ```
 ▾ Root           value block #0: class 15 (script)    a section, and its value
     Kind         14 (value block)                     an entry: a label and a value
     Bytes        6b d0 00 01 …                        an entry that shows bytes, and says nothing of them
     Note         the system refuses this file         an entry that shows no byte
 ```

 A line is made once, with the lines inside it, and is not changed
 after that.
 */
package final class TemplateNode: @unchecked Sendable {
    package let label: String
    /** What the template says of the line. `nil` for an entry that only shows bytes. */
    package let value: String?
    /** The bytes of the file that the line shows. A section shows the bytes from the first to the last one of its lines. */
    package let range: Range<Int>?
    /** The lines inside a section. They change only when the line is freed (`deinit`): no other code holds the line then. */
    package private(set) var children: [TemplateNode]
    package let isSection: Bool
    /** True for a section that the template asks to show closed. */
    package let isCollapsed: Bool

    package init(label: String, value: String?, range: Range<Int>?, children: [TemplateNode] = [], isSection: Bool = false, isCollapsed: Bool = false) {
        self.label = label
        self.value = value
        self.range = range
        self.children = children
        self.isSection = isSection
        self.isCollapsed = isCollapsed
    }

    /**
     Frees the lines inside the line one after the other, and not one
     inside the other. A tree can be more than 1,000 sections deep, and
     the thread that frees it can have a small stack.
     */
    deinit {
        var rest = self.children
        self.children = []
        while var node = rest.popLast() {
            // A line that another tree holds too is left as it is.
            if isKnownUniquelyReferenced(&node) {
                rest.append(contentsOf: node.children)
                node.children = []
            }
        }
    }
}

/**
 What the template of the library shows of a file: the tree of its
 sections and entries. The template is the one for Hex Fiend,
 `Templates/AppleScript Compiled.tcl`. It reads a compiled script
 object after object, as the loader of the system does, and it shows
 every byte of the file.

 ```swift
 let tree = try templateTree(script)

 // The lines around some bytes of the file.
 let path = tree.path(to: 16 ..< 17)

 // The tree as text, or as JSON.
 print(tree.text(of: script))
 print(tree.json())
 ```

 The command line prints the tree (`osatool tree`). The tree has the
 access level `package`: it is not part of the library yet.
 */
package struct TemplateTree: Sendable {
    /** The lines at the top of the tree. */
    package var nodes: [TemplateNode]
    /** How many lines the tree has, with the lines inside the sections. */
    package var count: Int

    package init(nodes: [TemplateNode] = [], count: Int = 0) {
        self.nodes = nodes
        self.count = count
    }

    /**
     What the template could not read. It ends the tree with an
     `Error` entry when it stops before the end of the file: the lines
     before it show what was read. `nil` when all of the file was read.
     */
    package var error: String? {
        guard let last = self.nodes.last, !last.isSection, last.label == "Error" else {
            return nil
        }
        return last.value ?? ""
    }

    /**
     The lines around some bytes of the file, from the top of the tree
     down to the smallest line that shows all of them. No line when no
     line of the top shows them.

     Two lines of a section can show the same bytes: the one that
     shows the fewest bytes is taken, and the first of two that show
     as many.
     */
    package func path(to bytes: Range<Int>) -> [TemplateNode] {
        var path: [TemplateNode] = []
        var nodes = self.nodes
        while true {
            var found: TemplateNode?
            var size = Int.max
            for node in nodes {
                if let range = node.range, range.count < size, range.lowerBound <= bytes.lowerBound, range.upperBound >= bytes.upperBound {
                    found = node
                    size = range.count
                }
            }
            guard let found else {
                return path
            }
            path.append(found)
            nodes = found.children
        }
    }
}

/**
 Makes the tree of a file: runs the template of the library on its
 bytes (`TemplateRun`). The call waits for the run.

 The bytes can be those of any file. The template says what it finds:
 a file that is not a compiled script gives a tree that ends with an
 `Error` entry (`TemplateTree.error`), and nothing is thrown for it.
 The file is only read, never run.

 - Throws: when the program was linked without the template, or when
   the system has no Tcl to run it.
 */
package func templateTree(_ input: [UInt8]) throws -> TemplateTree {
    guard let template = BundledTemplate.text else {
        throw ScriptError("this program was linked without the template of a compiled script")
    }
    return try TemplateTree(running: template, on: input)
}

/** Makes the tree of a file held as `Data`: see `templateTree(_:)` for bytes. */
package func templateTree(_ input: Data) throws -> TemplateTree {
    try templateTree([UInt8](input))
}
