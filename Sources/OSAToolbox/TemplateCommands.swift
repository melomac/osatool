import Extensions
import Foundation

/**
 Why a template stops before its end: a command that fails, or the
 `error` of the template itself.
 */
struct TemplateStop: Error {
    var message: String
    /**
     True for the limit of time. A template catches any other stop,
     and says it in the tree with the place of the read. It cannot
     catch this one: nothing more is read.
     */
    var isLimit = false

    init(_ message: String, isLimit: Bool = false) {
        self.message = message
        self.isLimit = isLimit
    }
}

/**
 The commands that Hex Fiend gives a template: they read the bytes of
 a file, and add lines to a tree.

 A template for Hex Fiend is a script of Tcl. Hex Fiend runs it on
 the Tcl of the system, which is deprecated: a program for the App
 Store must not use it. So the template of the library is written a
 second time in Swift (`CompiledScriptTemplate`), on these commands.
 They follow the source of Hex Fiend 2.18
 (`HFTclTemplateController.m`, `HFTemplateController.m`):

 ```
 uint8 uint16 uint32            ?label?                           reads a number; with a label, adds an entry
 int16 int32                    ?label?
 double                         ?label?
 bytes                          length ?label?                    reads bytes
 entry                          label value ?length ?offset??     adds an entry; the place of the next read stays
 section                        ?-collapsed? label
 endsection
 sectionvalue                   text
 pos len
 goto                           number
 ```

 These are the commands that the template of the library uses, and no
 other: no other template is run. A number is read with its first
 byte the most significant, as after `big_endian`.

 Two things are not as in Hex Fiend. A section shows the bytes from
 the first to the last one of its lines; Hex Fiend counts from the
 place where the section started. An error that the template does not
 catch is the last entry of the tree; Hex Fiend shows it in place of
 the tree.

 Two limits keep a file that is made to do harm from holding the
 program: the number of lines of the tree, and the time of the work
 that grows faster than the file (`checkTime()`).
 */
class TemplateCommands {
    /** The bytes of the file. */
    let data: [UInt8]
    /** The place of the next read. */
    private var position = 0
    /** The sections that are open, the last one inside the others. The first one is the top of the tree, and is no section. */
    private var open = [Section(label: "", isCollapsed: false)]
    private var count = 0

    /** A template stops after this time, in seconds: see `checkTime()`. */
    static let seconds = 30
    /** A template stops when its tree has more lines than this. */
    static let maximumCount = 2_000_000
    private let maximumCount: Int
    private let limit: ContinuousClock.Instant

    /** A section that is not closed yet. */
    private final class Section {
        var label: String
        var value: String?
        var isCollapsed: Bool
        var children: [TemplateNode] = []

        init(label: String, isCollapsed: Bool) {
            self.label = label
            self.isCollapsed = isCollapsed
        }

        var node: TemplateNode {
            var range: Range<Int>?
            for child in self.children {
                if let bytes = child.range {
                    range = range.map { min($0.lowerBound, bytes.lowerBound) ..< max($0.upperBound, bytes.upperBound) } ?? bytes
                }
            }
            return TemplateNode(label: self.label, value: self.value, range: range, children: self.children, isSection: true, isCollapsed: self.isCollapsed)
        }
    }

    init(_ data: [UInt8], seconds: Int = TemplateCommands.seconds, maximumCount: Int = TemplateCommands.maximumCount) {
        self.data = data
        self.maximumCount = maximumCount
        self.limit = .now + .seconds(seconds)
    }

    /**
     The tree that the commands made. The sections that are still open
     are closed. With `error`, the tree ends with an `Error` entry that
     says it: a tree that is full has this entry too.
     */
    func tree(error: String? = nil) -> TemplateTree {
        while self.open.count > 1 {
            self.closeSection()
        }
        if let error {
            self.open[0].children.append(TemplateNode(label: "Error", value: error, range: nil))
            self.count += 1
        }
        return TemplateTree(nodes: self.open[0].children, count: self.count)
    }

    /**
     Stops the template when its time is over. Tcl has this limit for
     a whole script. Here it is asked for only where the work grows
     faster than the file: every other part reads the file once.
     */
    func checkTime() throws(TemplateStop) {
        if ContinuousClock.now >= self.limit {
            throw TemplateStop("time limit exceeded", isLimit: true)
        }
    }

    // MARK: - The tree

    /** Adds a line to the section that is open. */
    private func add(_ label: String, _ value: String?, bytes: Range<Int>? = nil) throws(TemplateStop) {
        guard self.count < self.maximumCount else {
            throw self.full
        }
        self.count += 1
        // A template can name bytes that are not in the file.
        var range = bytes.map { min(max($0.lowerBound, 0), self.data.count) ..< min(max($0.upperBound, 0), self.data.count) }
        if let bytes = range, bytes.isEmpty {
            range = nil
        }
        self.open[self.open.count - 1].children.append(TemplateNode(label: label, value: value, range: range))
    }

    private func closeSection() {
        let section = self.open.removeLast()
        self.open[self.open.count - 1].children.append(section.node)
    }

    private var full: TemplateStop {
        TemplateStop("the tree has more than \(self.maximumCount) lines")
    }

    // MARK: - The bytes

    /** Reads bytes at the place of the next read, and moves it. `nil` when the file has not all of them. */
    private func take(_ count: Int) -> ArraySlice<UInt8>? {
        guard self.position >= 0, count >= 0, self.position <= self.data.count, count <= self.data.count - self.position else {
            return nil
        }
        let bytes = self.data[self.position ..< self.position + count]
        self.position += count
        return bytes
    }

    /** Reads a number of `size` bytes, the first one the most significant. With a label, adds an entry: `shown` gives its value. */
    private func number(_ name: String, _ label: String?, size: Int, shown: (UInt64) -> String) throws(TemplateStop) -> UInt64 {
        let start = self.position
        guard let bytes = self.take(size) else {
            throw TemplateStop("Failed to read \(name) bytes")
        }
        var bits: UInt64 = 0
        for byte in bytes {
            bits = bits << 8 | UInt64(byte)
        }
        if let label {
            try self.add(label, shown(bits), bytes: start ..< start + size)
        }
        return bits
    }

    // MARK: - The commands

    @discardableResult
    func uint8(_ label: String? = nil) throws(TemplateStop) -> Int {
        try Int(self.number("uint8", label, size: 1) { String($0) })
    }

    @discardableResult
    func uint16(_ label: String? = nil) throws(TemplateStop) -> Int {
        try Int(self.number("uint16", label, size: 2) { String($0) })
    }

    @discardableResult
    func uint32(_ label: String? = nil) throws(TemplateStop) -> Int {
        try Int(self.number("uint32", label, size: 4) { String($0) })
    }

    @discardableResult
    func int16(_ label: String? = nil) throws(TemplateStop) -> Int {
        try Int(Int16(bitPattern: UInt16(self.number("int16", label, size: 2) { String(Int16(bitPattern: UInt16($0))) })))
    }

    @discardableResult
    func int32(_ label: String? = nil) throws(TemplateStop) -> Int {
        try Int(Int32(bitPattern: UInt32(self.number("int32", label, size: 4) { String(Int32(bitPattern: UInt32($0))) })))
    }

    /** A real number of 8 bytes. An entry shows it with 17 digits, and no digit that is not needed, as Hex Fiend does. */
    @discardableResult
    func double(_ label: String? = nil) throws(TemplateStop) -> Double {
        try Double(bitPattern: self.number("double", label, size: 8) { unsafe String(format: "%.17g", Double(bitPattern: $0)) })
    }

    /** Reads `count` bytes. With a label, adds an entry that shows them, and says nothing of them. */
    @discardableResult
    func bytes(_ count: Int, _ label: String? = nil) throws(TemplateStop) -> [UInt8] {
        guard count > 0 else {
            throw TemplateStop("Length must be greater than 0, but was \(count).")
        }
        let start = self.position
        guard let bytes = self.take(count) else {
            throw TemplateStop("Failed to read \(count) bytes")
        }
        if let label {
            try self.add(label, nil, bytes: start ..< start + count)
        }
        return Array(bytes)
    }

    /**
     Adds an entry. With a length, the entry shows bytes of the file:
     the ones at the place of the next read, or at `offset`. The place
     of the next read stays.
     */
    func entry(_ label: String, _ value: String, _ length: Int? = nil, _ offset: Int? = nil) throws(TemplateStop) {
        var bytes: Range<Int>?
        if let length {
            guard length > 0 else {
                throw TemplateStop("Length must be greater than 0, but was \(length).")
            }
            if let offset, offset < 0 {
                throw TemplateStop("Offset must be >= 0, but was \(offset)")
            }
            let start = offset ?? self.position
            let end = start.addingReportingOverflow(length)
            bytes = start ..< (end.overflow || end.partialValue < start ? start : end.partialValue)
        }
        try self.add(label, value, bytes: bytes)
    }

    /** Opens a section. `collapsed`: the section asks to be shown closed. */
    func section(_ label: String, collapsed: Bool = false) throws(TemplateStop) {
        guard self.count < self.maximumCount else {
            throw self.full
        }
        self.count += 1
        self.open.append(Section(label: label, isCollapsed: collapsed))
    }

    func endSection() throws(TemplateStop) {
        guard self.open.count > 1 else {
            throw TemplateStop("No active section.")
        }
        self.closeSection()
    }

    /** What the section that is open says of itself. */
    func sectionValue(_ value: String) throws(TemplateStop) {
        guard self.open.count > 1 else {
            throw TemplateStop("No active section.")
        }
        self.open[self.open.count - 1].value = value
    }

    /** The place of the next read. */
    var pos: Int {
        self.position
    }

    /** The size of the file. */
    var len: Int {
        self.data.count
    }

    /** Moves the place of the next read. A place under zero is counted from the end of the file. */
    func goto(_ place: Int) {
        self.position = place < 0 ? self.data.count.addingReportingOverflow(place).partialValue : place
    }
}
