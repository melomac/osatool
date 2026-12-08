import Extensions
import Foundation
import Tcl
import Terminology

/**
 The template built into the program: the text of
 `Templates/AppleScript Compiled.tcl`, the template for Hex Fiend.

 It is in the program as the terminology is (`BundledTerminology`):
 the linker copies the file into a section, and the program reads its
 own section. So the tree that the tool prints is made by the file
 that Hex Fiend runs, and the two cannot differ.

 ```
 Templates/AppleScript Compiled.tcl
        │
        └─ ld -sectcreate __DATA_CONST __template ──▶ section (__DATA_CONST,__template)
 ```

 The linker flag is in `Package.swift`. It is used for every program
 that holds the library: the tool, and the test bundles.
 */
enum BundledTemplate {
    /** The name of the section, in the segment of the terminology. */
    static let section = "__template"

    /** The text of the template. It is `nil` in a program that was linked without the section. */
    static let text: String? = unsafe Data(machOSection: section, segment: BundledTerminology.segment).map { String(decoding: $0, as: UTF8.self) }
}

extension TemplateTree {
    /**
     Runs a template on the bytes of a file, and makes the tree that
     Hex Fiend would show (`TemplateRun`). The call waits for the run,
     which is on a thread with a large stack: a template calls itself
     for each object inside an object.

     A template that stops with an error gives a tree that ends with
     an `Error` entry.

     A template is a program, and Tcl lets it read and write files and
     start other programs. So only the template of the library is run:
     the tool has no way to give another one. A test gives a template
     of its own.

     - `seconds`, `maximumCount`: the limits of the run, see `TemplateRun`.
     - Throws: when the system has no Tcl.
     */
    init(running template: String, on bytes: [UInt8], seconds: Int = TemplateRun.seconds, maximumCount: Int = TemplateRun.maximumCount) throws {
        guard TemplateRun.isAvailable else {
            throw ScriptError("this system has no Tcl (/System/Library/Frameworks/Tcl.framework): the template of a compiled script cannot run")
        }
        self = try withLargeStack {
            TemplateRun(bytes, seconds: seconds, maximumCount: maximumCount).tree(of: template)
        }
    }
}

/**
 One run of a template of Hex Fiend on the bytes of a file.

 A template is a script of Tcl. Hex Fiend gives it commands that read
 the file and that add lines to the tree. Hex Fiend keeps these
 commands in its application, not in its framework, so they are
 written again here, on the Tcl of the system, which Hex Fiend uses
 too. They follow the source of Hex Fiend 2.18
 (`HFTclTemplateController.m`, `HFTemplateController.m`):

 ```
 uint8 uint16 uint32 uint64     ?-hex? ?label?                    reads a number; with a label, adds an entry
 int8 int16 int32 int64         ?label?
 float double                   ?label?
 byte                           ?-hex? ?label?                    the same as uint8
 bytes                          length ?label?                    reads bytes; the length `eof` is all that is left
 entry                          label value ?length ?offset??     adds an entry; the place of the next read stays
 section                        ?-collapsed? label ?body?
 endsection
 sectionname sectionvalue       text
 sectioncollapse
 pos len end
 goto move                      number
 big_endian little_endian
 hf_min_version_required        version
 ```

 These are the commands that the template of the library uses, and a
 few that are as simple. A template that uses another command stops
 with the error of Tcl for a command that is not known.

 Two things are not as in Hex Fiend. A section shows the bytes from
 the first to the last one of its lines; Hex Fiend counts from the
 place where the section started. An error that the template does not
 catch is the last entry of the tree; Hex Fiend shows it in place of
 the tree.

 The template is given the bytes only. Three limits keep a file that
 is made to do harm from holding the program: the time of a run, the
 number of lines of the tree, and the stack of the thread.

 The Tcl of the system is deprecated, and a system can come without
 it. So it is linked weakly (`-weak_framework Tcl`, in
 `Package.swift`): a program that holds the library starts without
 Tcl too, and only the tree is missing (`isAvailable`).
 */
@safe
final class TemplateRun {
    private let data: [UInt8]
    /** The place of the next read. A template can move it out of the file: a read fails then. */
    private var position = 0
    private var isBigEndian = false
    /** The sections that are open, the last one inside the others. The first one is the top of the tree, and is no section. */
    private var open = [Section(label: "", isCollapsed: false)]
    private var count = 0
    /** The interpreter of the run: `init` makes it, and `deinit` deletes it. */
    private let interpreter: UnsafeMutablePointer<Tcl_Interp>
    /** What each command of Tcl calls: kept for the time of the run. */
    private var bindings: [Binding] = []

    /** A run stops after this time, in seconds. */
    static let seconds = 30
    /** A run stops when its tree has more lines than this. */
    static let maximumCount = 2_000_000
    private let seconds: Int
    private let maximumCount: Int

    /** True when the system has Tcl. `RTLD_DEFAULT` is -2: every library that the program loaded is searched. */
    static let isAvailable = unsafe dlsym(UnsafeMutableRawPointer(bitPattern: -2), "Tcl_CreateInterp") != nil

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

    fileprivate enum Command: String, CaseIterable {
        case uint8, int8, uint16, int16, uint32, int32, uint64, int64, float, double, byte
        case bytes, entry, section, endsection, sectionname, sectionvalue, sectioncollapse
        case pos, len, end, goto, move
        case bigEndian = "big_endian"
        case littleEndian = "little_endian"
        case minimumVersion = "hf_min_version_required"
    }

    /** What a command of Tcl is given, to find the run and the command. */
    fileprivate final class Binding {
        unowned let run: TemplateRun
        let command: Command

        init(run: TemplateRun, command: Command) {
            self.run = run
            self.command = command
        }
    }

    /**
     The parts of Tcl that are for the whole program are made ready
     once. Tcl then makes the program ignore the signal of a pipe whose
     reader went away (SIGPIPE). The program is given back what it had:
     the tool must end with no message when its reader stops reading,
     as in `osatool tree file | head`.
     */
    private static let isLibraryReady: Bool = {
        var before = sigaction()
        let isKnown = unsafe sigaction(SIGPIPE, nil, &before) == 0
        unsafe Tcl_FindExecutable(CommandLine.arguments.first ?? "")
        if isKnown {
            unsafe sigaction(SIGPIPE, &before, nil)
        }
        return true
    }()

    init(_ data: [UInt8], seconds: Int = TemplateRun.seconds, maximumCount: Int = TemplateRun.maximumCount) {
        _ = Self.isLibraryReady
        self.data = data
        self.seconds = seconds
        self.maximumCount = maximumCount
        unsafe self.interpreter = unsafe Tcl_CreateInterp()
        // The scripts of the library of Tcl: the template runs also when they are not found.
        _ = unsafe Tcl_Init(self.interpreter)
        for command in Command.allCases {
            let binding = Binding(run: self, command: command)
            self.bindings.append(binding)
            unsafe Tcl_CreateObjCommand(self.interpreter, command.rawValue, runCommand, Unmanaged.passUnretained(binding).toOpaque(), nil)
        }
    }

    deinit {
        unsafe Tcl_DeleteInterp(self.interpreter)
        Tcl_FinalizeThread()
    }

    /** Runs the template, and gives the tree that it made. */
    func tree(of script: String) -> TemplateTree {
        var limit = Tcl_Time()
        unsafe Tcl_GetTime(&limit)
        limit.sec += self.seconds
        unsafe Tcl_LimitSetTime(self.interpreter, &limit)
        unsafe Tcl_LimitTypeSet(self.interpreter, TCL_LIMIT_TIME)

        let status = unsafe Tcl_EvalEx(self.interpreter, script, Int32(script.utf8.count), 0)
        // The sections that the template left open are closed.
        while self.open.count > 1 {
            self.closeSection()
        }
        if status != TCL_OK {
            // The first line says what failed; the lines after it are the calls of Tcl around it.
            let message = unsafe String(cString: Tcl_GetStringResult(self.interpreter))
            self.open[0].children.append(TemplateNode(label: "Error", value: message, range: nil))
            self.count += 1
        }
        return TemplateTree(nodes: self.open[0].children, count: self.count)
    }

    // MARK: - The tree

    /** Adds a line to the section that is open. False when the tree has too many lines. */
    private func add(_ label: String, _ value: String?, bytes: Range<Int>? = nil) -> Bool {
        guard self.count < self.maximumCount else {
            return false
        }
        self.count += 1
        // A template can name bytes that are not in the file.
        var range = bytes.map { min(max($0.lowerBound, 0), self.data.count) ..< min(max($0.upperBound, 0), self.data.count) }
        if let bytes = range, bytes.isEmpty {
            range = nil
        }
        self.open[self.open.count - 1].children.append(TemplateNode(label: label, value: value, range: range))
        return true
    }

    private func closeSection() {
        let section = self.open.removeLast()
        self.open[self.open.count - 1].children.append(section.node)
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

    // MARK: - The values of Tcl

    private typealias Value = UnsafeMutablePointer<Tcl_Obj>?

    private func text(_ value: Value) -> String {
        var length: Int32 = 0
        guard let start = unsafe Tcl_GetStringFromObj(value, &length) else {
            return ""
        }
        return unsafe String(decoding: UnsafeRawBufferPointer(start: start, count: Int(length)), as: UTF8.self)
    }

    /** A whole number, or `nil` with the error of Tcl. */
    private func number(_ value: Value) -> Int? {
        var number = 0
        return unsafe Tcl_GetLongFromObj(self.interpreter, value, &number) == TCL_OK ? number : nil
    }

    private func fail(_ message: String) -> Int32 {
        unsafe Tcl_SetObjResult(self.interpreter, Tcl_NewStringObj(message, -1))
        return TCL_ERROR
    }

    private func failArguments(_ command: Command, _ usage: String) -> Int32 {
        self.fail("wrong # args: should be \"\(command.rawValue)\(usage.isEmpty ? "" : " ")\(usage)\"")
    }

    private func failTree() -> Int32 {
        self.fail("the tree has more than \(self.maximumCount) lines")
    }

    // MARK: - The commands

    fileprivate func perform(_ command: Command, _ arguments: [UnsafeMutablePointer<Tcl_Obj>?]) -> Int32 {
        switch command {
        case .uint8, .byte: return unsafe self.readNumber(command, arguments, size: 1, isSigned: false)
        case .int8: return unsafe self.readNumber(command, arguments, size: 1, isSigned: true)
        case .uint16: return unsafe self.readNumber(command, arguments, size: 2, isSigned: false)
        case .int16: return unsafe self.readNumber(command, arguments, size: 2, isSigned: true)
        case .uint32: return unsafe self.readNumber(command, arguments, size: 4, isSigned: false)
        case .int32: return unsafe self.readNumber(command, arguments, size: 4, isSigned: true)
        case .uint64: return unsafe self.readNumber(command, arguments, size: 8, isSigned: false)
        case .int64: return unsafe self.readNumber(command, arguments, size: 8, isSigned: true)
        case .float: return unsafe self.readNumber(command, arguments, size: 4, isSigned: true, isReal: true)
        case .double: return unsafe self.readNumber(command, arguments, size: 8, isSigned: true, isReal: true)
        case .bytes: return unsafe self.readBytes(command, arguments)
        case .entry: return unsafe self.addEntry(command, arguments)
        case .section: return unsafe self.openSection(command, arguments)
        case .endsection:
            guard unsafe arguments.count == 1 else {
                return self.failArguments(command, "")
            }
            guard self.open.count > 1 else {
                return self.fail("No active section.")
            }
            self.closeSection()
        case .sectionname, .sectionvalue:
            guard unsafe arguments.count == 2 else {
                return self.failArguments(command, "value")
            }
            guard self.open.count > 1 else {
                return self.fail("No active section.")
            }
            if command == .sectionname {
                self.open[self.open.count - 1].label = unsafe self.text(arguments[1])
            } else {
                self.open[self.open.count - 1].value = unsafe self.text(arguments[1])
            }
        case .sectioncollapse:
            guard unsafe arguments.count == 1 else {
                return self.failArguments(command, "")
            }
            guard self.open.count > 1 else {
                return self.fail("No active section.")
            }
            self.open[self.open.count - 1].isCollapsed = true
        case .pos, .len:
            guard unsafe arguments.count == 1 else {
                return self.failArguments(command, "")
            }
            unsafe Tcl_SetObjResult(self.interpreter, Tcl_NewWideIntObj(Tcl_WideInt(command == .pos ? self.position : self.data.count)))
        case .end:
            guard unsafe arguments.count == 1 else {
                return self.failArguments(command, "")
            }
            unsafe Tcl_SetObjResult(self.interpreter, Tcl_NewBooleanObj(self.position >= self.data.count ? 1 : 0))
        case .goto, .move:
            guard unsafe arguments.count == 2 else {
                return self.failArguments(command, command == .goto ? "offset" : "len")
            }
            guard let number = unsafe self.number(arguments[1]) else {
                return TCL_ERROR
            }
            if command == .move {
                self.position = self.position.addingReportingOverflow(number).partialValue
            } else {
                // A place under zero is counted from the end of the file.
                self.position = number < 0 ? self.data.count.addingReportingOverflow(number).partialValue : number
            }
        case .bigEndian, .littleEndian:
            guard unsafe arguments.count == 1 else {
                return self.failArguments(command, "")
            }
            self.isBigEndian = command == .bigEndian
        case .minimumVersion:
            // The commands are those of Hex Fiend 2.18: a template that asks for a version is not refused.
            guard unsafe arguments.count == 2 else {
                return self.failArguments(command, "major[.minor[.patch]]")
            }
        }
        return TCL_OK
    }

    /** A number of 1, 2, 4 or 8 bytes, in the order of bytes that the template chose. */
    private func readNumber(_ command: Command, _ arguments: [UnsafeMutablePointer<Tcl_Obj>?], size: Int, isSigned: Bool, isReal: Bool = false) -> Int32 {
        var label: String?
        var isHexadecimal = false
        for unsafe argument in unsafe arguments.dropFirst() {
            let text = unsafe self.text(argument)
            if text == "-hex", !isSigned {
                isHexadecimal = true
            } else if text.hasPrefix("-") {
                return self.fail("Unknown option \(text)")
            } else if label == nil {
                label = text
            } else {
                return self.failArguments(command, isSigned ? "?label?" : "?-hex? ?label?")
            }
        }
        let start = self.position
        guard let bytes = self.take(size) else {
            return self.fail("Failed to read \(command.rawValue) bytes")
        }
        var bits: UInt64 = 0
        for (index, byte) in bytes.enumerated() {
            bits |= UInt64(byte) << UInt64(8 * (self.isBigEndian ? size - 1 - index : index))
        }
        let shown: String
        let result: Value
        if isReal {
            let real = size == 4 ? Double(Float(bitPattern: UInt32(bits))) : Double(bitPattern: bits)
            shown = unsafe String(format: size == 4 ? "%.9g" : "%.17g", real)
            unsafe result = unsafe Tcl_NewDoubleObj(real)
        } else if isSigned {
            let empty = UInt64(64 - 8 * size)
            let signed = Int64(bitPattern: bits << empty) >> Int64(empty)
            shown = String(signed)
            unsafe result = unsafe Tcl_NewWideIntObj(Tcl_WideInt(signed))
        } else {
            shown = isHexadecimal ? "0x" + String(bits, radix: 16, uppercase: true) : String(bits)
            // A number of 64 bits without a sign can be more than what Tcl keeps in 64 bits: Tcl is given its digits, as Hex Fiend gives them.
            unsafe result = unsafe size == 8 ? Tcl_NewStringObj(String(bits), -1) : Tcl_NewWideIntObj(Tcl_WideInt(Int64(bitPattern: bits)))
        }
        // The interpreter is given the value first: it then frees the value when the tree is full.
        unsafe Tcl_SetObjResult(self.interpreter, result)
        if let label, !self.add(label, shown, bytes: start ..< start + size) {
            return self.failTree()
        }
        return TCL_OK
    }

    private func readBytes(_ command: Command, _ arguments: [UnsafeMutablePointer<Tcl_Obj>?]) -> Int32 {
        guard unsafe arguments.count == 2 || arguments.count == 3 else {
            return self.failArguments(command, "len ?label?")
        }
        // A template can move the place far in front of the file: the count is then more than a number holds.
        let left = self.data.count.subtractingReportingOverflow(self.position)
        var count = left.overflow ? Int.max : max(left.partialValue, 0)
        if unsafe self.text(arguments[1]) != "eof" {
            guard let number = unsafe self.number(arguments[1]) else {
                return TCL_ERROR
            }
            guard number > 0 else {
                return self.fail("Length must be greater than 0, but was \(number).")
            }
            count = number
        }
        let start = self.position
        guard let bytes = self.take(count), bytes.count <= Int(Int32.max) else {
            return self.fail("Failed to read \(count) bytes")
        }
        if unsafe arguments.count == 3, unsafe !self.add(self.text(arguments[2]), nil, bytes: start ..< start + count) {
            return self.failTree()
        }
        bytes.withUnsafeBufferPointer { buffer in
            unsafe Tcl_SetObjResult(self.interpreter, Tcl_NewByteArrayObj(buffer.baseAddress, Int32(buffer.count)))
        }
        return TCL_OK
    }

    private func addEntry(_ command: Command, _ arguments: [UnsafeMutablePointer<Tcl_Obj>?]) -> Int32 {
        guard unsafe (3 ... 5).contains(arguments.count) else {
            return self.failArguments(command, "label value ?length ?offset??")
        }
        var bytes: Range<Int>?
        if unsafe arguments.count >= 4 {
            guard let length = unsafe self.number(arguments[3]) else {
                return TCL_ERROR
            }
            guard length > 0 else {
                return self.fail("Length must be greater than 0, but was \(length).")
            }
            var start = self.position
            if unsafe arguments.count == 5 {
                guard let offset = unsafe self.number(arguments[4]) else {
                    return TCL_ERROR
                }
                guard offset >= 0 else {
                    return self.fail("Offset must be >= 0, but was \(offset)")
                }
                start = offset
            }
            let end = start.addingReportingOverflow(length)
            bytes = start ..< (end.overflow || end.partialValue < start ? start : end.partialValue)
        }
        return unsafe self.add(self.text(arguments[1]), self.text(arguments[2]), bytes: bytes) ? TCL_OK : self.failTree()
    }

    private func openSection(_ command: Command, _ arguments: [UnsafeMutablePointer<Tcl_Obj>?]) -> Int32 {
        var rest = unsafe arguments.dropFirst()
        var isCollapsed = false
        if let first = unsafe rest.first, unsafe self.text(first) == "-collapsed" {
            isCollapsed = true
            unsafe rest = unsafe rest.dropFirst()
        }
        guard unsafe rest.count == 1 || rest.count == 2 else {
            return self.failArguments(command, "?-collapsed? label ?body?")
        }
        guard self.count < self.maximumCount else {
            return self.failTree()
        }
        self.count += 1
        unsafe self.open.append(Section(label: self.text(rest[rest.startIndex]), isCollapsed: isCollapsed))
        guard unsafe rest.count == 2 else {
            return TCL_OK
        }
        // With a body, the section is closed when the body ends, also when it fails.
        let depth = self.open.count
        let status = unsafe Tcl_EvalObjEx(self.interpreter, rest[rest.startIndex + 1], 0)
        if self.open.count >= depth {
            while self.open.count > depth {
                self.closeSection()
            }
            self.closeSection()
        } else if status == TCL_OK {
            return self.fail("No active section.")
        }
        return status
    }
}

/** What Tcl calls for each command of a template: the command of the run that its data names. */
private let runCommand: @convention(c) (ClientData?, UnsafeMutablePointer<Tcl_Interp>?, Int32, UnsafePointer<UnsafeMutablePointer<Tcl_Obj>?>?) -> Int32 = { data, _, count, values in
    guard let data = unsafe data, let values = unsafe values, count > 0 else {
        return TCL_ERROR
    }
    let binding = unsafe Unmanaged<TemplateRun.Binding>.fromOpaque(data).takeUnretainedValue()
    return unsafe binding.run.perform(binding.command, Array(UnsafeBufferPointer(start: values, count: Int(count))))
}
