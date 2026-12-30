import Extensions

/**
 The template for Hex Fiend, `Templates/AppleScript Compiled.tcl`,
 written a second time in Swift.

 The file of Tcl is what Hex Fiend runs. A program cannot run it: it
 would need the Tcl of the system, which the App Store refuses. So
 the library has the template in two languages:

 ```
 Templates/AppleScript Compiled.tcl      Hex Fiend runs it
 CompiledScriptTemplate                  the library runs it: `templateTree`, `osatool tree`
 ```

 The two must show the same tree of any file. Each function here is
 one `proc` of the file of Tcl, with the same name, in the same
 order, and its lines follow the lines of the `proc`. A change of one
 text is made in the other too. The tests keep the two together: they
 run the file of Tcl with `tclsh`, and compare the two trees line by
 line (`TemplateTreeTests`).

 What Tcl alone does with a value is in `TclText`. A text is counted
 in characters of Unicode, as Tcl counts it: the template gives no
 character above U+FFFF.

 The template reads the objects in the order and with the rules of
 the loader of the system. The end of the file says what the file is,
 as for the system: a file whose trailer names "jscr" is shown as
 JavaScript, whatever its first bytes are, and a file with no trailer
 is source text for the system.
 */
final class CompiledScriptTemplate: TemplateCommands {
    /** The loader stops at this number of references that do not match. */
    private static let referenceErrorLimit = 6

    /** An object can be inside another object to this depth: the limit of osatool. */
    private static let maximumNesting = 1024

    private static let kinds = [
        1: "nil", 2: "list", 3: "short integer",
        4: "value block", 6: "record", 7: "long integer",
        8: "real", 9: "boolean", 10: "code identifier",
        11: "user identifier", 12: "text", 13: "statement",
        14: "value block", 15: "data block", 16: "pointer block",
        17: "byte string", 18: "long data block", 19: "long byte string",
    ]

    /**
     The classes of a value block. Classes 21 to 32 are stored references.
     A `use` line is stored with them: 22 for the scripting additions, 24
     for a library or a framework, 25 for an application.
     */
    private static let valueClasses = [
        4: "list", 15: "script",
        16: "function", 17: "function",
        19: "it", 20: "a reference to",
        21: "reference: property", 22: "reference: every",
        23: "reference: some", 24: "reference: index or name",
        25: "reference: key form", 27: "reference: range",
        32: "reference: middle", 123: "parameter",
        177: "Unicode text",
    ]

    private static let dataClasses = [
        0: "byte string", 2: "special value", 6: "integer", 8: "descriptor",
        11: "constant", 13: "raw data", 177: "Unicode text",
    ]

    /** The special values that AppleScript 1.0 wrote as they were in memory, by their number. */
    private static let oldSpecialValues = [
        58: "run handler", 123: "no value",
    ]

    private static let statements = [
        79: "tell", 90: "if", 101: "get", 104: "script object",
        105: "handler", 106: "property", 107: "block", 108: "line",
        119: "using terms from", 120: "use",
    ]

    /** The names of the slots of a value block, by its class. */
    private static let slots: [Int: [Int: String]] = [
        4: [1: "count", 2: "items"],
        15: [1: "name", 2: "source", 3: "parent", 4: "table"],
        16: [1: "name", 2: "source", 3: "positional parameters", 4: "labeled parameters", 5: "variables", 6: "literals", 7: "code"],
        17: [1: "name", 2: "source", 3: "positional parameters", 4: "labeled parameters", 5: "variables", 6: "literals", 7: "code"],
        20: [1: "reference"],
        21: [1: "container", 2: "property"],
        22: [1: "container", 2: "class"],
        23: [1: "container", 2: "class"],
        24: [1: "container", 2: "class", 3: "index or name"],
        25: [2: "class", 3: "text", 4: "key form"],
        27: [1: "container", 2: "class", 3: "from", 4: "to"],
        32: [1: "container", 2: "class"],
        123: [1: "pattern", 2: "type", 3: "default value"],
        177: [1: "text"],
    ]

    /** The names of the slots of a statement of the stored source, by its tag. */
    private static let statementSlots: [Int: [Int: String]] = [
        104: [3: "name", 4: "content"],
        105: [3: "first line", 4: "statements"],
        106: [3: "name", 4: "value"],
        107: [3: "items"],
        108: [3: "content", 4: "comment as bytes", 5: "comment as UTF-16"],
        119: [3: "statements", 4: "application"],
        120: [3: "name"],
    ]

    /** The five bytes in front of an object, and where they are. */
    private struct Header {
        var kind: Int
        var ref: Int
        var size: Int
        var offset: Int
    }

    /** The objects that the loader remembers, each with a short description. */
    private var known: [Int: String] = [:]
    /** The characters of the texts that were read. */
    private var textOf: [Int: String] = [:]
    /** A header that had not the expected reference: the next object uses it. */
    private var pending: Header?
    private var referenceErrors = 0
    /** Not zero for a version below "1.01": a nil object can hold a special value. 2 when the note of it is in the tree. */
    private var oldSpecials = 0
    /** The bytes that the last text read as UTF-8 had, and that are not UTF-8. */
    private var utf8Invalid = 0
    private var depth = 0
    private var nesting = 0

    /**
     Reads the file, and gives the tree.

     A stop of the template is the last entry of the tree, with the
     place of the read: the lines before it show what was read. The
     limit of time, and a tree that is full, are said with no place.
     */
    func run() -> TemplateTree {
        do {
            try self.main()
        } catch {
            guard !error.isLimit else {
                return self.tree(error: error.message)
            }
            do {
                while self.depth > 0 {
                    try self.secClose()
                }
                try self.entry("Error", "\(error.message), near offset \(self.pos)")
            } catch {
                return self.tree(error: error.message)
            }
        }
        return self.tree()
    }

    private func secOpen(_ label: String, collapsed: Bool = false) throws(TemplateStop) {
        try self.section(label, collapsed: collapsed)
        self.depth += 1
    }

    private func secClose() throws(TemplateStop) {
        try self.endSection()
        self.depth -= 1
    }

    /** A number with its name in a table: "15 (script)", or "15" with no name. */
    private func named(_ names: [Int: String], _ key: Int) -> String {
        names[key].map { "\(key) (\($0))" } ?? "\(key)"
    }

    /** Makes a text short enough for one line. */
    private func brief(_ text: String) -> String {
        let characters = text.unicodeScalars
        guard characters.count > 60 else {
            return text
        }
        return String(characters.prefix(60)) + "..."
    }

    /** Bytes as characters: printable ASCII as it is, any other byte as \xNN. */
    private func printable(_ data: [UInt8]) -> String {
        var out = ""
        for code in data {
            if code >= 0x20, code <= 0x7e {
                out.unicodeScalars.append(Unicode.Scalar(code))
            } else {
                out += "\\x" + code.hex(width: 2)
            }
        }
        return out
    }

    /**
     One character of a text, added to `out`. A character that hides
     text is shown as a placeholder, the one of osatool: «U+000A» with
     the two angle quotes. So is a character above U+FFFF, and a NUL:
     the Tcl of Hex Fiend (8.5) gives them in a form that is not UTF-8,
     and Hex Fiend then shows nothing.
     */
    private func showChar(_ code: Int, in out: inout String) {
        if code < 0x20 || (code >= 0x7f && code <= 0x9f)
            || (code >= 0x202a && code <= 0x202e) || (code >= 0x2066 && code <= 0x2069)
            || code == 0x2028 || code == 0x2029
            || code == 0x200b || code == 0x2060 || code == 0xfeff
            || (code >= 0xd800 && code <= 0xdfff) || code > 0xffff
        {
            out += "\u{ab}U+" + String(code, radix: 16, uppercase: true).leftPadded(to: 4) + "\u{bb}"
        } else if let character = Unicode.Scalar(UInt32(code)) {
            out.unicodeScalars.append(character)
        }
    }

    /** UTF-16 big-endian text. An odd number of bytes cannot be UTF-16. */
    private func utf16be(_ data: [UInt8]) -> String {
        if data.count % 2 != 0 {
            return self.printable(data)
        }
        let count = data.count / 2
        func unit(_ index: Int) -> Int {
            Int(data[2 * index]) << 8 | Int(data[2 * index + 1])
        }
        var out = ""
        var index = 0
        while index < count {
            var code = unit(index)
            if code >= 0xd800, code <= 0xdbff, index + 1 < count {
                let low = unit(index + 1)
                if low >= 0xdc00, low <= 0xdfff {
                    // Two units for one character above U+FFFF.
                    code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00)
                    index += 1
                }
            }
            self.showChar(code, in: &out)
            index += 1
        }
        return out
    }

    /** MacRoman text, with a placeholder for each character that hides text. Every byte is a character of MacRoman. */
    private func macroman(_ data: [UInt8]) -> String {
        var out = ""
        for byte in data {
            self.showChar(Int(Unicode.Scalar(macRoman: byte).value), in: &out)
        }
        return out
    }

    /** UTF-8 text. The Tcl of Hex Fiend does not read a character of four bytes. */
    private func utf8(_ data: [UInt8]) -> String {
        self.utf8Invalid = 0
        let count = data.count
        var out = ""
        var index = 0
        while index < count {
            let lead = Int(data[index])
            var more = -1
            var code = 0
            if lead < 0x80 {
                more = 0
                code = lead
            } else if lead >= 0xc2, lead <= 0xdf {
                more = 1
                code = lead & 0x1f
            } else if lead >= 0xe0, lead <= 0xef {
                more = 2
                code = lead & 0x0f
            } else if lead >= 0xf0, lead <= 0xf4 {
                more = 3
                code = lead & 0x07
            }
            var valid = more >= 0 && index + more < count
            var next = 1
            while valid, next <= more {
                let byte = Int(data[index + next])
                if byte & 0xc0 != 0x80 {
                    valid = false
                } else {
                    code = (code << 6) | (byte & 0x3f)
                }
                next += 1
            }
            if !valid {
                // A byte that is not UTF-8.
                self.utf8Invalid += 1
                out += "\\x" + lead.hex(width: 2)
                index += 1
                continue
            }
            self.showChar(code, in: &out)
            index += more + 1
        }
        return out
    }

    /** A four-character code as text: 'pnam', or a number when a byte is not printable. */
    private func codeText(_ number: Int) -> String {
        var text = ""
        for shift in [24, 16, 8, 0] {
            let char = (number >> shift) & 0xff
            if char < 0x20 || char > 0x7e {
                return "0x" + number.hex(width: 8)
            }
            text.unicodeScalars.append(Unicode.Scalar(UInt8(char)))
        }
        return "'\(text)'"
    }

    /** Reads `count` bytes with an entry. Returns the bytes. */
    @discardableResult
    private func blob(_ count: Int, _ label: String) throws(TemplateStop) -> [UInt8] {
        if count == 0 {
            try self.entry(label, "(empty)")
            return []
        }
        return try self.bytes(count, label)
    }

    /**
     Reads `count` bytes with an entry that shows them as characters. Returns the bytes.
     The `ascii` command of Hex Fiend fails on a byte that is not ASCII.
     */
    @discardableResult
    private func chars(_ count: Int, _ label: String) throws(TemplateStop) -> [UInt8] {
        let offset = self.pos
        let data = try self.bytes(count)
        try self.entry(label, self.printable(data), count, offset)
        return data
    }

    /** Reads a four-character code with an entry. Returns it as text. */
    @discardableResult
    private func code4(_ label: String) throws(TemplateStop) -> String {
        let offset = self.pos
        let text = try self.codeText(self.uint32())
        try self.entry(label, text, 4, offset)
        return text
    }

    /** Reads a reference with an entry. Returns the reference. */
    private func readRef(_ label: String) throws(TemplateStop) -> Int {
        let offset = self.pos
        let ref = try self.int16()
        var value = "#\(ref)"
        if ref >= 0, let description = self.known[ref] {
            value += " (already loaded: \(description))"
        }
        try self.entry(label, value, 2, offset)
        return ref
    }

    private func register(_ ref: Int, _ description: String) {
        if ref >= 0 {
            self.known[ref] = description
        }
    }

    /** Keeps the characters of a text, for the block that holds it. */
    private func rememberText(_ ref: Int, _ text: String) {
        if ref >= 0 {
            self.textOf[ref] = text
        }
    }

    /** Reads the five bytes in front of an object, with no entry. */
    private func readHeader() throws(TemplateStop) -> Header {
        let offset = self.pos
        let kind = try self.uint8()
        let ref = try self.int16()
        let size = try self.uint16()
        return Header(kind: kind, ref: ref, size: size, offset: offset)
    }

    private func showHeader(_ header: Header) throws(TemplateStop) {
        try self.entry("Kind", self.named(Self.kinds, header.kind), 1, header.offset)
        try self.entry("Reference", "\(header.ref)", 2, header.offset + 1)
        // A short integer and a boolean have their value in place of a size.
        try self.entry(header.kind == 3 || header.kind == 9 ? "Value" : "Size", "\(header.size)", 2, header.offset + 3)
    }

    /**
     Loads the object that has the reference `ref`, when the loader does not remember it.
     `utf16` is true for a byte string that holds a text.
     */
    private func find(_ ref: Int, _ role: String, utf16: Bool = false) throws(TemplateStop) {
        if ref >= 0, self.known[ref] != nil {
            return
        }
        try self.loadObject(ref, role, utf16: utf16)
    }

    /** Loads the next object of the file, which must have the reference `expected`. */
    private func loadObject(_ expected: Int, _ role: String, utf16: Bool = false) throws(TemplateStop) {
        let header: Header
        if let pending = self.pending {
            header = pending
            self.pending = nil
        } else {
            header = try self.readHeader()
        }
        if header.ref != expected {
            try self.entry(role, "nil: the next object has the reference \(header.ref), not \(expected)", 5, header.offset)
            self.pending = header
            self.referenceErrors += 1
            if self.referenceErrors >= Self.referenceErrorLimit {
                throw TemplateStop("mismatch of reference number \(self.referenceErrors): the loader stops")
            }
            return
        }
        try self.loadBody(header, role, utf16: utf16)
    }

    /**
     Reads the references of a block, then loads the objects that are new.
     `names` gives a name to some slots. Returns the references.
     */
    @discardableResult
    private func loadRefs(_ count: Int, _ first: Int, _ names: [Int: String], textSlot: Int = -1) throws(TemplateStop) -> [Int] {
        var labels: [String] = []
        var refs: [Int] = []
        var hints: [Bool] = []
        if count > 0 {
            try self.secOpen("References", collapsed: true)
            try self.sectionValue("\(count)")
            for index in 0 ..< count {
                let slot = first + index
                var label = "[\(slot)]"
                if let name = names[slot] {
                    label += " \(name)"
                }
                labels.append(label)
                hints.append(slot == textSlot)
                try refs.append(self.readRef(label))
            }
            try self.secClose()
        }
        for index in refs.indices {
            try self.find(refs[index], labels[index], utf16: hints[index])
        }
        return refs
    }

    /**
     The system counts the slots of a block in 16 bits, with a sign.
     Returns 0 for a block that the system reads as empty.
     */
    private func referenceCount(_ size: Int, _ extra: Int) throws(TemplateStop) -> Int {
        if size + extra > 32767 {
            try self.entry("Note", "the system reads this block as empty")
            return 0
        }
        return size
    }

    private func loadBody(_ header: Header, _ role: String, utf16: Bool = false) throws(TemplateStop) {
        let (kind, ref, size) = (header.kind, header.ref, header.size)
        self.nesting += 1
        if self.nesting > Self.maximumNesting {
            throw TemplateStop("the objects are nested more than \(Self.maximumNesting) deep")
        }
        try self.secOpen(role)
        try self.showHeader(header)
        let title = Self.kinds[kind].map { "\($0) #\(ref)" } ?? "kind \(kind) #\(ref)"
        var detail = ""
        switch kind {
        case 1:
            // AppleScript 1.0 wrote some values of its runtime as they were in memory, in four
            // bytes: the number of the value, three bits to the left, and the tag 1. A later
            // compiler writes the name of the run handler as an event, and no value as an empty
            // script. The system no longer reads this form.
            if size == 4, self.oldSpecials != 0 {
                let word = try self.uint32()
                if word & 7 != 1 {
                    throw TemplateStop("the special value has an unknown tag")
                }
                try self.entry("Special value", self.named(Self.oldSpecialValues, word >> 3), 4, self.pos - 4)
                detail = "special value \(self.named(Self.oldSpecialValues, word >> 3))"
                if self.oldSpecials == 1 {
                    try self.entry("Note", "the system refuses this file: it no longer reads a special value of AppleScript 1.0")
                    self.oldSpecials = 2
                }
            } else if size != 0 {
                throw TemplateStop("the size of nil must be zero")
            }
        case 2:
            detail = try self.loadList(header)
        case 3:
            detail = "\(size > 32767 ? size - 65536 : size)"
        case 4, 14:
            let valueClass = try self.uint8()
            try self.entry("Class", self.named(Self.valueClasses, valueClass), 1, self.pos - 1)
            detail = "class \(self.named(Self.valueClasses, valueClass))"
            try self.sectionValue("\(title): \(detail)")
            self.register(ref, "\(title), \(detail)")
            let names = Self.slots[valueClass] ?? [:]
            let refs = try self.loadRefs(self.referenceCount(size, 1), 1, names, textSlot: valueClass == 177 ? 1 : -1)
            // A text of the script: the characters are in the object of slot 1.
            if valueClass == 177, let first = refs.first, let text = self.textOf[first] {
                detail += ": \"\(self.brief(text))\""
            }
        case 6:
            detail = try self.loadRecord(header)
        case 7:
            if size != 4 {
                throw TemplateStop("the size of a long integer must be 4")
            }
            detail = try "\(self.int32("Value"))"
        case 8:
            if size != 8 {
                throw TemplateStop("the size of a real must be 8")
            }
            detail = try TclText.real(self.double("Value"))
            self.register(ref, "\(title): \(detail)")
        case 9:
            // The system reads the low byte only.
            detail = size & 0xff != 0 ? "true" : "false"
        case 10:
            detail = try self.loadCodeIdentifier(size)
        case 11:
            detail = try self.loadUserIdentifier(size)
        case 12:
            let text = try self.loadText(size)
            self.rememberText(ref, text)
            detail = "\"\(self.brief(text))\""
            self.register(ref, "\(title): \(detail)")
        case 13:
            let tag = try self.uint8()
            try self.entry("Tag", self.named(Self.statements, tag), 1, self.pos - 1)
            let type = try self.uint16("Type")
            let start = try self.uint16("Start")
            let end = try self.uint16("End")
            detail = "tag \(self.named(Self.statements, tag)), type \(type), code \(start) to \(end)"
            try self.sectionValue("\(title): \(detail)")
            self.register(ref, "\(title), tag \(self.named(Self.statements, tag))")
            let names = Self.statementSlots[tag] ?? [:]
            try self.loadRefs(self.referenceCount(size, 3), 3, names)
        case 15:
            detail = try self.loadData(ref, size, long: false)
            self.register(ref, "\(title): \(detail)")
        case 16:
            detail = "\(size) references"
            try self.sectionValue("\(title): \(detail)")
            self.register(ref, title)
            try self.loadRefs(self.referenceCount(size, 0), 0, [:])
        case 17:
            detail = try self.byteString(ref, size, utf16: utf16)
            self.register(ref, "\(title): \(detail)")
        case 18:
            detail = try self.loadData(ref, 0, long: true)
            self.register(ref, "\(title): \(detail)")
        case 19:
            detail = try self.byteString(ref, self.uint32("Long size"), utf16: utf16)
            self.register(ref, "\(title): \(detail)")
        default:
            throw TemplateStop("unknown kind of object \(kind)")
        }
        if detail != "" {
            try self.sectionValue("\(title): \(detail)")
        } else {
            try self.sectionValue(title)
        }
        try self.secClose()
        self.nesting -= 1
    }

    /** True for bytes that are all printable ASCII, and that are not empty. */
    private func isPrintable(_ data: [UInt8]) -> Bool {
        !data.isEmpty && data.allSatisfy { $0 >= 0x20 && $0 <= 0x7e }
    }

    /** A byte string: a name, an old text, bytecode, or the UTF-16 bytes of a text. */
    private func byteString(_ ref: Int, _ count: Int, utf16: Bool) throws(TemplateStop) -> String {
        let data = try self.blob(count, "Bytes")
        if utf16 {
            let text = self.utf16be(data)
            self.rememberText(ref, text)
            try self.entry("Bytes as UTF-16", text)
            return "\"\(self.brief(text))\""
        }
        if count > 0, self.isPrintable(data) {
            return "\"\(self.brief(self.printable(data)))\""
        }
        return "\(count) bytes"
    }

    /** A list is a chain of cells. Each cell is an object: [head][tail]. */
    private func loadList(_ first: Header) throws(TemplateStop) -> String {
        var header = first
        if header.size == 0 {
            return "empty"
        }
        if header.size != 2 {
            throw TemplateStop("unknown type of list \(header.size)")
        }
        var count = 0
        while true {
            self.register(header.ref, "list #\(header.ref)")
            try self.secOpen("cell \(count)")
            if count > 0 {
                try self.showHeader(header)
            }
            count += 1
            let head = try self.readRef("Head")
            let tail = try self.readRef("Tail")
            try self.find(head, "head")
            if tail >= 0, self.known[tail] != nil {
                try self.secClose()
                break
            }
            header = try self.readHeader()
            if header.kind != 2 {
                try self.loadBody(header, "tail")
                try self.secClose()
                break
            }
            if header.size != 2 {
                if header.size != 0 {
                    throw TemplateStop("the size of the tail of a list must be zero")
                }
                try self.entry("tail", "list #\(header.ref): empty", 5, header.offset)
                try self.secClose()
                break
            }
            try self.secClose()
        }
        return "\(count) \(count == 1 ? "cell" : "cells")"
    }

    /** A record is a chain of bindings. Each binding is an object: [key][value][next]. */
    private func loadRecord(_ first: Header) throws(TemplateStop) -> String {
        var header = first
        if header.size == 0 {
            return "empty"
        }
        if header.size != 3 {
            throw TemplateStop("unknown type of record \(header.size)")
        }
        var count = 0
        while true {
            self.register(header.ref, "record #\(header.ref)")
            try self.secOpen("binding \(count)")
            if count > 0 {
                try self.showHeader(header)
            }
            count += 1
            let key = try self.readRef("Key")
            let value = try self.readRef("Value")
            let next = try self.readRef("Next")
            try self.find(key, "key")
            try self.find(value, "value")
            if next >= 0, self.known[next] != nil {
                try self.secClose()
                break
            }
            header = try self.readHeader()
            if header.kind != 6 {
                try self.loadBody(header, "next")
                try self.secClose()
                break
            }
            if header.size != 3 {
                if header.size != 0 {
                    throw TemplateStop("the size of the end of a record must be zero")
                }
                try self.entry("next", "record #\(header.ref): empty", 5, header.offset)
                try self.secClose()
                break
            }
            try self.secClose()
        }
        return "\(count) \(count == 1 ? "binding" : "bindings")"
    }

    /** A word of a dictionary: one code, two codes, or the six codes of an event. */
    private func loadCodeIdentifier(_ size: Int) throws(TemplateStop) -> String {
        let form = try self.uint8("Form")
        switch form {
        case 11:
            if size != 8 {
                throw TemplateStop("the size of a code identifier is \(size), not 8")
            }
            let codeClass = try self.code4("Class")
            return try "\(codeClass) \(self.code4("Member"))"
        case 10, 47:
            if size != 4 {
                throw TemplateStop("the size of a code identifier is \(size), not 4")
            }
            return try self.code4("Code")
        case 46:
            if size != 24 {
                throw TemplateStop("the size of an event identifier is \(size), not 24")
            }
            let eventClass = try self.code4("Event class")
            let id = try self.code4("Event identifier")
            // The file stores the six fields in the order 1 2 3 4 6 5.
            for field in [3, 4, 6, 5] {
                try self.code4("Field \(field)")
            }
            return "event \(eventClass) \(id)"
        default:
            throw TemplateStop("unknown form of code identifier \(form)")
        }
    }

    /**
     A name of the script: [48][length][key][length][value].
     The key is the name in lower case. The system knows the name by its key.
     */
    private func loadUserIdentifier(_ size: Int) throws(TemplateStop) -> String {
        let marker = try self.uint8("Marker")
        if marker != 48 {
            throw TemplateStop("the marker of a user identifier is \(marker), not 48")
        }
        let keyLength = try self.uint16("Key length")
        if keyLength >= 0x100 {
            throw TemplateStop("the key of a user identifier is too long")
        }
        let keyBytes = try self.blob(keyLength, "Key")
        let key = self.utf8(keyBytes)
        let valueLength = try self.uint16("Value length")
        if valueLength >= 0x100 {
            throw TemplateStop("the value of a user identifier is too long")
        }
        let valueBytes = try self.blob(valueLength, "Value")
        let value = self.utf8(valueBytes)
        if keyLength + valueLength + 4 != size {
            throw TemplateStop("the size of a user identifier is \(size), not \(keyLength + valueLength + 4)")
        }
        if valueLength == 0 {
            return self.brief(key)
        }
        // The system changes the ASCII letters only. A full change of case is accepted too.
        let asciiLower = valueBytes.map { $0 >= UInt8(ascii: "A") && $0 <= UInt8(ascii: "Z") ? $0 + 0x20 : $0 }
        let fullLower = TclText.lowercased(TclText.units(utf8: valueBytes))
        if keyBytes != asciiLower, TclText.units(utf8: keyBytes) != fullLower {
            try self.entry("Note", "the name that is shown is not the name that the system uses")
            return "\(self.brief(value)), known to the system as \(self.brief(key))"
        }
        return self.brief(value)
    }

    /**
     A text as bytes: [length][text][length][style table].
     The bytes are MacRoman. The style table is a count, then 20 bytes for each style.
     A text of the script in UTF-16 is not stored here: it is a value block of class 177.
     */
    private func loadText(_ size: Int) throws(TemplateStop) -> String {
        let textLength = try self.uint16("Text length")
        let data = try self.blob(textLength, "Text")
        let styleLength = try self.uint16("Style length")
        if textLength + styleLength + 4 != size {
            throw TemplateStop("the size of a text is \(size), not \(textLength + styleLength + 4)")
        }
        if styleLength < 2 {
            throw TemplateStop("the style table of a text is cut short")
        }
        let styles = try self.uint16("Style count")
        // The system also takes the count with its two bytes the other way round.
        let swapped = ((styles & 0xff) << 8) | (styles >> 8)
        if styleLength != 2 + 20 * styles, styleLength != 2 + 20 * swapped {
            throw TemplateStop("the style table of a text has \(styleLength) bytes, not \(2 + 20 * styles)")
        }
        try self.blob(styleLength - 2, "Styles")
        let text = self.macroman(data)
        try self.entry("Text as characters", text)
        return text
    }

    /** A data block: one byte for the class, then bytes. */
    private func loadData(_ ref: Int, _ shortSize: Int, long: Bool) throws(TemplateStop) -> String {
        var size = shortSize
        let dataClass = try self.uint8()
        try self.entry("Class", self.named(Self.dataClasses, dataClass), 1, self.pos - 1)
        if long {
            size = try self.uint32("Long size")
        } else if dataClass == 8 {
            // An Apple event descriptor: an application, an alias, a date.
            if size < 94 {
                throw TemplateStop("the size of a descriptor is \(size), less than its 94 bytes")
            }
            try self.blob(82, "Start")
            let creator = try self.code4("Creator")
            try self.blob(4, "Bytes")
            let type = try self.code4("Type")
            try self.blob(size - 94, "Content")
            return "descriptor \(type), creator \(creator)"
        }
        let data = try self.blob(size, "Bytes")
        var detail = "\(size) bytes"
        switch dataClass {
        case 0:
            if size > 0, self.isPrintable(data) {
                detail = "\"\(self.brief(self.printable(data)))\""
            }
        case 2, 6:
            // The bytes are one number, of any size: the first byte is the most significant.
            let digits = data.drop { $0 == 0 }
            let low = data.suffix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            if dataClass == 6 {
                if digits.count > 8 {
                    // Not under 2^64: Tcl takes 2^64 from it, and it stays above zero.
                    var rest = Array(digits)
                    var index = rest.count - 9
                    while rest[index] == 0 {
                        rest[index] = 0xff
                        index -= 1
                    }
                    rest[index] -= 1
                    detail = try TclText.decimal(of: rest, check: self.checkTime)
                } else {
                    detail = size >= 8 ? "\(Int64(bitPattern: low))" : "\(low)"
                }
            } else if digits.isEmpty {
                detail = "nil"
            } else if digits.count == 1, low == 0x79 {
                detail = "false"
            } else if digits.count == 1, low == 0x7a {
                detail = "true"
            } else {
                // Tcl writes the last 64 bits of a number in base 16.
                detail = "0x" + low.hex
            }
        case 11:
            if size == 4 {
                detail = self.codeText(Int(low32(data, 0)))
            } else if size == 8 {
                detail = "\(self.codeText(Int(low32(data, 0)))) \(self.codeText(Int(low32(data, 4))))"
            }
        case 177:
            let text = self.utf16be(data)
            self.rememberText(ref, text)
            detail = "\"\(self.brief(text))\""
        default:
            break
        }
        try self.entry("Value", detail)
        return "class \(self.named(Self.dataClasses, dataClass)): \(detail)"
    }

    /** What the system does with a file that does not end as a compiled script. */
    private static let asText = "the system reads such a file as source text, not as a compiled script"

    /**
     The component that the trailer names, or no byte when the file does not end
     with the magic of a trailer. The system looks at the end of a file,
     not at its start, to know which component reads it.
     */
    private func trailerComponent(_ start: Int) throws(TemplateStop) -> [UInt8] {
        if self.len - start < 12 {
            return []
        }
        let here = self.pos
        self.goto(self.len - 12)
        let component = try self.bytes(4)
        self.goto(self.len - 4)
        let magic = try self.uint32()
        self.goto(here)
        if magic != 0xfade_dead {
            return []
        }
        return component
    }

    /**
     The last bytes of the file: the component, then the trailer.
     `start` is the first byte after the line for the shell. `wanted` is
     the component of the language that the file is shown as.

     The system reads a file as a compiled script only when the file ends
     with the magic of a trailer, the version of the trailer is 1, and the
     size of the file is even. It does not use the size that the trailer
     gives for an AppleScript, and the loader does not read what follows
     the root object.
     */
    private func trailer(_ start: Int, _ wanted: String) throws(TemplateStop) {
        let rest = self.len - self.pos
        if rest < 12 {
            if rest > 0 {
                try self.blob(rest, "Bytes that are not an object")
            }
            try self.entry("Note", "the file does not end with the trailer of a compiled script: \(Self.asText)")
            return
        }
        if rest == 13 {
            try self.blob(1, "Padding")
        } else if rest > 13 {
            try self.blob(rest - 12, "Bytes that are not an object")
        }
        try self.secOpen("Trailer")
        let component = try self.chars(4, "Component")
        let version = try self.uint16("Trailer version")
        let size = try self.uint16("Trailer size")
        let offset = self.pos
        let magic = try self.uint32()
        try self.entry("Trailer magic", magic.hex(width: 8), 4, offset)
        if size != rest {
            try self.entry("Note", "the trailer says \(size) bytes, and \(rest) bytes follow the last object")
        }
        if magic != 0xfade_dead {
            try self.entry("Note", "the magic of the trailer is not fa de de ad")
            try self.entry("Note", "the file does not end with the trailer of a compiled script: \(Self.asText)")
        } else if version != 1 {
            try self.entry("Note", "the trailer of the file has the version \(version), not 1: \(Self.asText)")
        } else if (self.len - start) % 2 != 0 {
            try self.entry("Note", "the size of the file is odd: \(Self.asText)")
        } else if component != Array(wanted.utf8) {
            try self.entry("Note", "the trailer of the file names the component \(self.printable(component)), not \(wanted): the system gives the file to that component")
        }
        try self.secClose()
    }

    /**
     The magic and the two versions of a JavaScript for Automation script.
     The system reads each version as one number, whose last byte is the
     most significant: "1.00" is 0x30302e31. The first version must not be
     less, and the second version must not be more.
     */
    private func javascriptHeader() throws(TemplateStop) {
        try self.chars(8, "Magic")
        let first = try Int(Int32(bitPattern: low32(self.chars(4, "Version").reversed(), 0)))
        let second = try Int(Int32(bitPattern: low32(self.chars(4, "Second version").reversed(), 0)))
        if first >= 0, first < 0x3030_2e31 {
            try self.entry("Note", "the system refuses this file: the version is less than 1.00")
        }
        if second > 0x3030_2e31 {
            try self.entry("Note", "the system refuses this file: the second version is more than 1.00")
        }
    }

    /**
     The source text of a JavaScript for Automation script that has no
     property list: the bytes are the text itself, in UTF-8.
     */
    private func sourceText(_ count: Int) throws(TemplateStop) {
        if count == 0 {
            try self.entry("Source text", "(empty)")
            return
        }
        let offset = self.pos
        let data = try self.bytes(count)
        // A long text is not read to its end: the entry shows its start.
        let whole = count <= 65536
        let text = whole ? self.utf8(data) : self.utf8(Array(data.prefix(256)))
        let invalid = self.utf8Invalid
        try self.entry("Source text", self.brief(text), count, offset)
        if whole, invalid > 0 {
            try self.entry("Note", "the system refuses this file: the bytes are not text in UTF-8")
        }
    }

    /**
     A file whose trailer names the JavaScript component, as the system
     reads it. The system removes the trailer, with the size that the
     trailer gives. Then it reads what is left in one of three ways:

     ```
     more than 16 bytes that start with "JsOsaDAS"    a property list follows the versions
     bytes that start with "bplist00"                 the bytes are the property list
     any other bytes                                  the bytes are the source text
     ```

     `head` holds the first 8 bytes of the file, when it has that many.
     */
    private func javascript(_ start: Int, _ head: [UInt8]) throws(TemplateStop) {
        self.goto(self.len - 6)
        let size = try self.uint16()
        self.goto(start)
        let rest = self.len - start
        if size < 12 || size > rest {
            throw TemplateStop("the trailer says \(size) bytes, and the file has \(rest) bytes")
        }
        let body = rest - size
        if body > 16, head == Array("JsOsaDAS".utf8) {
            try self.javascriptHeader()
            try self.blob(body - 16, "Property list")
        } else if body >= 8, head == Array("bplist00".utf8) {
            try self.entry("Note", "the file has no magic JsOsaDAS: the system reads the property list that it starts with")
            try self.blob(body, "Property list")
        } else {
            try self.sourceText(body)
            if body >= 8, head == Array("FasdUAS ".utf8) {
                try self.entry("Note", "the file starts as a compiled AppleScript, but its trailer names the JavaScript component: the system reads the file as JavaScript source text")
            }
        }
        try self.trailer(start, "jscr")
    }

    /** Reads a version of four characters. Returns it as the signed number that the system compares. */
    private func version(_ label: String) throws(TemplateStop) -> Int {
        try Int(Int32(bitPattern: low32(self.chars(4, label), 0)))
    }

    private func main() throws(TemplateStop) {
        // A file can start with a line for the shell.
        if self.len >= 2, try self.uint16() == 0x2321 {
            var count = 2
            while try self.uint8() != 0x0a {
                count += 1
            }
            self.goto(0)
            try self.chars(count + 1, "Shell line")
        } else {
            self.goto(0)
        }
        let start = self.pos
        var head: [UInt8] = []
        if self.len - start >= 8 {
            head = try self.bytes(8)
            self.goto(start)
        }
        if try self.trailerComponent(start) == Array("jscr".utf8) {
            // JavaScript for Automation: no bytecode. The trailer decides, not the first bytes.
            try self.javascript(start, head)
            return
        }
        if self.len - start >= 28, head == Array("JsOsaDAS".utf8) {
            // The magic of JavaScript for Automation, and a trailer for another
            // component: the system does not read the file as JavaScript, and
            // osatool still prints the source that the property list holds.
            self.goto(self.len - 6)
            let size = try self.uint16()
            self.goto(start)
            try self.javascriptHeader()
            let rest = self.len - self.pos
            if size < 12 || size > rest {
                throw TemplateStop("the trailer says \(size) bytes, and \(rest) bytes follow the version")
            }
            try self.blob(rest - size, "Property list")
            try self.trailer(start, "jscr")
            return
        }
        if try self.chars(4, "Magic") != Array("Fasd".utf8) {
            throw TemplateStop("the magic is not Fasd")
        }
        if try self.chars(4, "Magic") != Array("UAS ".utf8) {
            throw TemplateStop("the second magic is not UAS")
        }
        // "1.10" is 0x312e3130, and "0.97" is 0x302e3937.
        let first = try self.version("Version")
        var second = first
        if first >= 0x312e_3130 {
            second = try self.version("Second version")
        }
        if first <= 0x302e_3937 {
            try self.entry("Note", "the system refuses this file: the version is not more than 0.97")
        }
        if second > 0x312e_3130 {
            try self.entry("Note", "the system refuses this file: the version is more than 1.10")
        }
        // "1.01" is 0x312e3031.
        self.oldSpecials = first < 0x312e_3031 ? 1 : 0
        try self.loadObject(0, "Root")
        if let pending = self.pending {
            try self.entry("Note", "the loader read one more header, which no object uses", 5, pending.offset)
        }
        try self.trailer(start, "ascr")
    }
}

/** Four bytes of `data` from `offset` as one number, the first byte the most significant. */
private func low32(_ data: [UInt8], _ offset: Int) -> UInt32 {
    data[offset ..< offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
}

private extension String {
    /** The text with zeros in front, up to `count` characters. */
    func leftPadded(to count: Int) -> String {
        String(repeating: "0", count: max(count - self.count, 0)) + self
    }
}
