import Extensions

/** Upper bounds that protect the tool against damaged or hostile files. */
package struct Limits: Sendable {
    package var maxInputBytes: Int
    package var maxObjects: Int
    package var maxReferences: Int
    package var maxDepth: Int
    package var maxBlobBytes: Int

    /** A value of zero (or less) means "use the default". */
    package init(maxInputBytes: Int = 0, maxObjects: Int = 0, maxReferences: Int = 0, maxDepth: Int = 0, maxBlobBytes: Int = 0) {
        self.maxInputBytes = maxInputBytes
        self.maxObjects = maxObjects
        self.maxReferences = maxReferences
        self.maxDepth = maxDepth
        self.maxBlobBytes = maxBlobBytes
    }

    package static func defaults() -> Limits {
        Limits(
            maxInputBytes: 64 << 20,
            maxObjects: 1 << 20,
            maxReferences: 1 << 20,
            maxDepth: 1024,
            maxBlobBytes: 64 << 20,
        )
    }
}

/** How `parse` reads a file. */
package struct ParseOptions {
    /** When true, a problem the parser could recover from is an error. */
    package var strict: Bool
    package var limits: Limits

    package init(strict: Bool = false, limits: Limits = Limits()) {
        self.strict = strict
        self.limits = limits
    }
}

package final class Document {
    /** The four version bytes, for example `1.10`. */
    package var version: [UInt8]
    package var root: Value
    package var diagnostics: [Diagnostic]
    /**
     Where the file holds a compiled script as raw data: the bytes of
     each block that starts with `scptFasd`, as offsets in the data
     that was parsed, in the order of the file.
     */
    package var scriptPlaces: [Range<Int>] = []
    /**
     The names that the source has between bars because of a capital
     letter, as the tree has them: `Foo` for `|Foo|`.

     The compiler writes the key of a name without bars in lower case,
     and the key of a name between bars as it is typed:

     ```
     Foo        key "foo", value "Foo"
     |Foo|      key "Foo", no value
     ```

     The system knows an identifier by its key, so these are two
     names: `my |Foo|()` does not reach `on Foo()` (error -1708). A
     name that is shown by its key is in this set when the key has a
     capital letter A to Z. The printer writes such a name between
     bars in every place, and the compiler then makes the same key
     again.

     A file can hold the two identifiers above. Both would be shown as
     `Foo`, and nothing after the parser could tell one from the other.
     So the parser reads such a file a second time, and shows the first
     one by its key: `foo`, and `Foo` for the second one. Each name of
     this set is then the name of one key only.
     */
    package var barredNames: Set<String> = []
    /** The containers of the graph that can be part of a loop: see `takeApart`. */
    var containers = StoredContainers()

    package init(version: [UInt8] = [0, 0, 0, 0], root: Value = .null, diagnostics: [Diagnostic] = []) {
        self.version = version
        self.root = root
        self.diagnostics = diagnostics
    }

    /**
     Takes the graph of the document apart, so that Swift can free it.
     The code that parsed a file calls it when its work on the graph
     is done:

     ```swift
     let document = try parse(input, options: options)
     defer { document.takeApart() }
     ```

     The graph of a script can have loops, and Swift never frees a
     loop: see `StoredContainers`. A document that goes away without
     this call leaves its graph in memory until the program ends.

     After the call the document has no root, and a container that was
     taken from the graph before is empty. The other properties stay as
     they are.

     The call is not made when the document goes away (in a `deinit`).
     Swift can free a document right after its last use, when a value
     taken from it is still read: `document.root.vector` would then be
     an empty container, and only in an optimized build.
     */
    package func takeApart() {
        self.root = .null
        self.containers.takeApart()
    }
}
