import AST
import Extensions
import FAS
import Model
import Terminology

extension Value {
    /**
     The expression that would produce the stored value.

     ```
     null, no value         missing value
     boolean, special       true / false
     integer, real          number
     bytes, unicodeText     "text"
     constant               a keyword, by its code
     pair chain             {a, b, c}
     binding chain          {k:v, …}
     descriptor             a date, an application, or «data …»
     vector                 depends on its runtime class (see `LiteralPath`)
     ```

     This is a conversion on its own, for a label or a name. The
     values of a script are converted by `Decompiler.literal`, which
     knows what the script has converted before (see `LiteralPath`).
     */
    var literal: any Expr {
        var path = LiteralPath()
        return path.literal(self)
    }

    /**
     Returns the identifier stored in the value, or `fallback`.

     - A byte string is used when it can be a name (see `String.isName`).
     - A code is used when it prints as a fixed word such as `name`.
     */
    func identifier(or fallback: String) -> String {
        switch self {
        case let .bytes(data):
            let text = String(name: data)
            if text.isName {
                return text
            }
        case let .object(.constant(code)):
            // Only a code can be a word: no other value is converted for a name.
            if let keyword = code.keywordCode.literal as? Keyword, keyword.fallback.isPlainIdentifier {
                return keyword.fallback
            }
        default:
            break
        }
        return fallback
    }
}

extension Value? {
    /** `Value.literal`, or `missing value` when there is no value. */
    var literal: any Expr {
        self?.literal ?? MissingLiteral()
    }

    /** `Value.identifier(or:)`, or `fallback` when there is no value. */
    func identifier(or fallback: String) -> String {
        self?.identifier(or: fallback) ?? fallback
    }
}

/** One step from the value of a property to a value inside it: see `LiteralPath.holders`. */
enum HeldStep {
    /** The item of a list, counted from 1. */
    case item(Int)
    /** The field of a record, by its stored label. */
    case field(Value)
}

/**
 Converts stored values into expressions, and remembers where it is
 inside the object graph: the containers it is inside of, and how deep.

 A damaged or hostile file can hold a value that contains itself:

 ```
 binding ── key ──▶ vector ── child ──▶ (the same binding)
 ```

 Without a guard the conversion never ends and the stack overflows.
 With this record,
 a container met a second time on the same path prints as
 `«cyclic reference»`, and a value nested deeper than `maxDepth`
 prints as `«nesting too deep»`.

 A file can also use one small container many times, with no loop:

 ```
 a = {b, b}     b = {c, c}     c = {d, d}     …
 ```

 Written in full, `a` doubles at each level: 40 levels are a million
 million items. And code can use one long text in every statement: a
 megabyte of text and a thousand statements are a gigabyte.

 So the conversion writes a value in full **once** (see `smallNodes`).
 The first time a list, a record, a text or a block of data is
 converted, it is written in full, whatever its size: all the first
 times together are not more than the file. A value that was
 converted before is written again only when it is small: a text
 that prints up to `smallBytes` bytes, a list or a record of up to
 `smallNodes` values whose texts print up to `smallBytes` bytes
 together. A larger one prints as `«value too large»`, and a long
 text as its first characters, like
 `«long text, 1000000 bytes: "curl -s https://…"»`.

 The size of a text is what it prints, and not what is stored. A
 control character is one byte of the file, and it prints as
 `(character id 17) & `: a text of 4 KB, pushed 276 times by 11 KB of
 code, printed 11 MB.

 A part of a value can be in two values: two lists can have the same
 vector of items, and a cell in the middle of a chain can be the
 start of another chain. Such a part is written again too: see
 `startsRepeat`.

 So nothing can be hidden behind a large value. Whatever a file does,
 a value is written in full its first time, and a short one every
 time.

 Code can convert a value and never print it: damaged code leaves
 values on its stack. A text that was written in full only there
 would be a mark in every line of the source. So the text is written
 in a line of its own, before the first statement that holds one of
 its marks (see `takeHidden`).

 Several conversions know what the others converted when they use the
 same path.
 */
struct LiteralPath {
    /** The deepest nesting of values that the conversion follows. */
    static let maxDepth = 128

    var visiting = Visited()
    var depth = 0
    /** The lists, records and vectors converted so far. */
    var converted = Visited()
    /** The texts and blocks of data converted so far, by the place of their bytes in memory. A place is kept as a number: it is compared, and never read. */
    var convertedBytes: Set<Int> = []
    /** More than 0 inside a value that was converted before. */
    var repeating = 0
    /** How many values the value that is written again can still have, and how many bytes its texts can still print: see `smallNodes`. */
    var allowance = 0
    var byteAllowance = 0
    /** How many values, texts and blocks of data were not written in full. */
    var cut = 0
    /** The marks that stand for a text or a block of data, with the place of its bytes: see `takeHidden`. */
    var marks: [ObjectIdentifier: (mark: any Expr, place: Int)] = [:]
    /** What these marks stand for, by the place of the bytes, until a statement shows it. */
    var hidden: [Int: any Expr] = [:]
    /** The places of the bytes that were written in a line of their own. */
    var shown: Set<Int> = []
    /** The script whose properties are converted: see `container`. */
    var owner: ScriptTable?
    /** More than 0 inside a stored reference, and inside `a reference to`: see `asksApplication`. */
    var referring = 0
    /**
     The functions that the tables of the script hold as handlers. As a
     value, one of them is the name of that handler.
     */
    var handlers: Set<ObjectIdentifier> = []
    /**
     The table that defines each handler and each script object of the
     script, by the stored function, or by the stored table of the
     script object, and how many tables are around that table: 0 for
     the table of the script. See `name`.
     */
    var definedIn: [ObjectIdentifier: (table: ScriptTable, depth: Int)] = [:]
    /**
     The first property that holds each list, record and text, among
     the properties converted so far: its table, how many tables are
     around that table, and its name. A list, a record or a text
     inside the value of that property has the steps from the value to
     it: `item 2`, then `x`, for `x of item 2 of a`. See `heldName`.
     */
    var holders: [ObjectIdentifier: (table: ScriptTable, depth: Int, name: Value, steps: [HeldStep])] = [:]
    /** The other functions met as values, not handled yet: see `Decompiler.printHeldHandlers`. */
    var heldFunctions: [Vector] = []
    /** Gives the name of a function: see `Value.functionName`. */
    var functionName: (Vector) -> String = { _ in "" }
    /** What was found about the values converted, not reported yet: see `Decompiler.literal`. */
    var notes: [String] = []

    /** True when the value being written again can have nothing more. */
    var isExhausted: Bool {
        self.repeating > 0 && self.allowance <= 0
    }

    /** The mark for what is not written, counted in `cut`. */
    mutating func tooLarge() -> any Expr {
        self.cut += 1
        return Keyword(fallback: "«value too large»")
    }

    /**
     The place in memory of the bytes of a text or of a block of data,
     as the file holds them, or 0 when there are none. The values of a
     file stay where they are while it is decompiled.
     */
    static func place(of storage: [UInt8]) -> Int {
        storage.withUnsafeBufferPointer { Int(bitPattern: $0.baseAddress) }
    }

    /**
     Keeps what a mark stands for, until a statement shows it.

     - `whole`: the text or the data in full. It is asked for the
       first mark of these bytes only.
     */
    mutating func keep(_ whole: @autoclosure () -> any Expr, behind mark: any Expr, at place: Int) {
        guard place != 0, !self.shown.contains(place) else {
            return
        }
        self.marks[ObjectIdentifier(mark)] = (mark, place)
        if self.hidden[place] == nil {
            self.hidden[place] = whole()
        }
    }

    /**
     Takes what the marks of an expression stand for, when no
     statement has shown it: a text, or a block of data. Each one is
     given once, with its first mark. `State.emit` writes it in a line
     of its own before the statement.

     So a text is in full in the source once, also when the code that
     converted it the first time printed nothing.

     A mark is not replaced where it is. The code can use the
     expression around it many times, and each use would then print
     the text: 1.8 KB of code that used one expression 32 times in a
     statement, with two marks in it, printed 2.5 MB.
     */
    mutating func takeHidden(in node: any Expr, into found: inout [(mark: any Expr, whole: any Expr)]) {
        guard !self.hidden.isEmpty else {
            return
        }
        if let entry = self.marks[ObjectIdentifier(node)], let whole = self.hidden.removeValue(forKey: entry.place) {
            self.shown.insert(entry.place)
            found.append((entry.mark, whole))
        }
        for child in node.children {
            self.takeHidden(in: child, into: &found)
        }
    }

    /**
     Tells whether a text, or a block of data, can be written in full.

     - `place`: where its bytes are in memory (see `place(of:)`). It
       tells whether they were converted before.
     - `printed`: the number of bytes it prints as. It is asked only
       for bytes that are written again.
     */
    mutating func takeBytes(_ place: Int, printed: @autoclosure () -> Int) -> Bool {
        let isFirst = place == 0 || self.convertedBytes.insert(place).inserted
        if isFirst, self.repeating == 0 {
            return true
        }
        let printed = printed()
        guard self.repeating > 0 else {
            return printed <= smallBytes
        }
        // Inside a value that is written again, all its texts together are small.
        guard printed <= self.byteAllowance else {
            return false
        }
        self.byteAllowance -= printed
        return true
    }

    /** A text: in full, or its first characters when it is long and was converted before. */
    mutating func text(_ storage: [UInt8], _ value: @autoclosure () -> String) -> any Expr {
        let value = value()
        let place = Self.place(of: storage)
        if self.takeBytes(place, printed: value.printedByteCount) {
            return StringLiteral(value: value)
        }
        self.cut += 1
        // The start of the text, on one line: 64 characters, and fewer when they print as more than 128 bytes.
        var start = ""
        for character in value.prefix(64) {
            let next = String(character.isNewline || character == "\t" ? " " : character).marked()
            if start.utf8.count + next.utf8.count > 128 {
                break
            }
            start += next
        }
        let mark = Keyword(fallback: "«long text, \(storage.count) bytes: \"\(start)…\"»")
        self.keep(StringLiteral(value: value), behind: mark, at: place)
        return mark
    }

    /** A block of data: in full, or a mark with its size when it is long and was converted before. */
    mutating func data(_ storage: [UInt8], _ value: @autoclosure () -> any Expr) -> any Expr {
        let place = Self.place(of: storage)
        if self.takeBytes(place, printed: 2 * storage.count) {
            return value()
        }
        self.cut += 1
        let mark = Keyword(fallback: "«long data, \(storage.count) bytes»")
        self.keep(value(), behind: mark, at: place)
        return mark
    }

    /**
     Notes a container, or a part of one that another value can hold
     too: the vector of the items of a list, a cell in the middle of a
     chain. Returns true when it was converted before and starts a
     part that is written again: the caller ends the part, with
     `repeating`.

     Without it, 2,000 lists of 16 bytes each that have the same 8,000
     items are 16 million items, all written for the first time.
     */
    private mutating func startsRepeat(at node: AnyObject) -> Bool {
        guard !self.converted.enter(node), self.repeating == 0 else {
            return false
        }
        self.repeating += 1
        self.allowance = smallNodes
        self.byteAllowance = smallBytes
        return true
    }

    /** Converts one value: see `Value.literal`. */
    mutating func literal(_ value: Value?) -> any Expr {
        if self.depth >= Self.maxDepth {
            return Keyword(fallback: "«nesting too deep»")
        }
        guard let value else {
            return MissingLiteral()
        }
        // The value of a property that comes before: its name.
        if !self.holders.isEmpty, let held = self.heldName(value) {
            return held
        }
        // A container that was converted before starts a part that is written again.
        let startsRepeat = value.node.map { self.startsRepeat(at: $0) } ?? false
        defer {
            if startsRepeat {
                self.repeating -= 1
            }
        }
        if self.repeating > 0 {
            guard self.allowance > 0 else {
                return self.tooLarge()
            }
            self.allowance -= 1
        }
        guard self.visiting.enter(value) else {
            return Keyword(fallback: "«cyclic reference»")
        }
        self.depth += 1
        defer {
            self.depth -= 1
            self.visiting.leave(value)
        }
        switch value {
        case .null:
            return MissingLiteral()
        case let .boolean(flag):
            return BooleanLiteral(value: flag)
        case let .integer(integer):
            return NumberLiteral(integer: integer)
        case let .real(number):
            return NumberLiteral(real: number, isReal: true)
        case let .special(code):
            switch code {
            case Special.true:
                return BooleanLiteral(value: true)
            case Special.false:
                return BooleanLiteral(value: false)
            default:
                return MissingLiteral()
            }
        case let .constant(code):
            return code.keywordCode.literal
        case let .bytes(data):
            return self.text(data, String(decoding: data, as: UTF8.self))
        case let .unicodeText(text):
            return self.text(text.text, text.string)
        case let .object(content):
            return self.literal(content)
        case let .rawData(data):
            return self.data(data.bytes, data.bytes.rawDataLiteral)
        case let .typedData(opaque):
            return self.data(opaque.data, OpaqueLiteral(runtimeType: opaque.type, data: opaque.data))
        case let .descriptor(descriptor):
            if descriptor.type == "ldt ", let date = descriptor.content.longDateLiteral {
                return date
            }
            if let found = descriptor.application {
                let name = found.name
                if !found.otherNames.isEmpty {
                    let list = found.otherNames.map(\.quoted).joined(separator: " and ")
                    self.notes.append("the alias of the application \(name.quoted) also names \(list): the system can open another application than the one printed")
                }
                if let owner = found.creatorOwner {
                    self.notes.append(
                        "the application \(name.quoted) is stored with the creator code \(descriptor.creator.bytes.quoted), which is the one of \(owner): "
                            + "when \(name.quoted) is not running, the system sends to the application that has this code",
                    )
                }
                return Application(name: name, machine: found.machine)
            }
            return self.data(descriptor.content, RawDataLiteral(type: descriptor.type, data: descriptor.content))
        case let .pair(first):
            return self.chain(first)
        case let .binding(first):
            return self.record(first)
        case let .vector(vector):
            return self.literal(vector)
        case let .eventIdentifier(event):
            // The word of a command: it can name a target (see `State.propertySpecifier`).
            let word = Keyword(fallback: "«unsupported \(value.typeName)»")
            word.event = event.code
            return word
        case .statement, .secondActor:
            return Keyword(fallback: "«unsupported \(value.typeName)»")
        }
    }

    /**
     Converts a chain of cells, the linked list of the source: `[a, b]`.
     A list in braces is a block of class 4.

     A cell in the middle can be the start of another chain: what comes
     after it is then written again (see `startsRepeat`).

     This is a function of its own, and so is `record`: `literal` calls
     itself for each level of a value, and must use little of the stack.
     */
    private mutating func chain(_ first: Pair) -> any Expr {
        var elements: [any Expr?] = []
        var seen = Visited()
        var current: Pair? = first
        var again = false
        while let cell = current, !cell.empty, seen.enter(cell) {
            if cell !== first, self.startsRepeat(at: cell) {
                again = true
            }
            // One mark for all the items that are left, not one for each.
            if self.isExhausted {
                elements.append(self.tooLarge())
                break
            }
            elements.append(self.literal(cell.head))
            current = cell.tail.pair
        }
        if again {
            self.repeating -= 1
        }
        return List(elements: elements, isLinked: true)
    }

    /** Converts a chain of fields, a record: `{k:v, …}`. A field in the middle can be the start of another record, as in `chain`. */
    private mutating func record(_ first: Binding) -> any Expr {
        var fields: [RecordField] = []
        var seen = Visited()
        var current: Binding? = first
        var again = false
        while let cell = current, !cell.empty, seen.enter(cell) {
            if cell !== first, self.startsRepeat(at: cell) {
                again = true
            }
            if self.isExhausted {
                fields.append(RecordField(label: self.tooLarge(), value: MissingLiteral()))
                break
            }
            let label = self.literal(cell.key)
            fields.append(RecordField(label: label, value: self.literal(cell.value)))
            current = cell.next.binding
        }
        if again {
            self.repeating -= 1
        }
        return Record(fields: fields)
    }

    /**
     Converts a vector. What it is depends on its runtime class:

     ```
     class 19     the "it" object
     class 177    UTF-16 text, at child 1
     class 4      a list: its items are in the vector at child 2
     class 21…    a stored reference (see `reference`), with
                  `a reference to` in the value of a property when an
                  application has the object (see `asksApplication`)
     class 20     `a reference to …`, around a stored reference
     other class  the value at child 1
     no class     its only child, or a list of its children
     ```
     */
    private mutating func literal(_ vector: Vector) -> any Expr {
        if vector.hasType, vector.type == 19 {
            return It(isTested: true)
        }
        // A handler or a script object as a value. It is converted apart: this function calls itself
        // for each level of a value, and must use little of the stack.
        if let named = self.named(vector) {
            return named
        }
        if vector.hasType, vector.children.count > 1 {
            if vector.type == 177 {
                switch vector.children[1] {
                case let .bytes(data):
                    return self.text(data, String(storedUTF16: data))
                case let .unicodeText(text):
                    return self.text(text.text, text.string)
                default:
                    break
                }
            }
            // A damaged list may have no child 2: it is then read like any
            // other typed vector, below.
            if let items = vector.listItems {
                // Two lists can have the same vector of items: the second list writes them again.
                let again = vector.children[2].vector.map { self.startsRepeat(at: $0) } ?? false
                defer {
                    if again {
                        self.repeating -= 1
                    }
                }
                return List(elements: self.literals(items))
            }
            // The empty list has a count of 0 and no vector of items.
            if vector.type == 4, vector.children.count > 2, vector.children[2].isNull, vector.children[1] == .integer(0) {
                return List()
            }
            if let reference = self.reference(vector) {
                return self.asksApplication(vector) ? Reference(value: reference) : reference
            }
            if vector.type == 20, let inner = vector.children[1].vector, inner.hasType, Self.referenceKinds[inner.type] != nil {
                self.referring += 1
                defer { self.referring -= 1 }
                return Reference(value: self.literal(vector.children[1]))
            }
            return self.literal(vector.children[1])
        }
        if vector.children.count == 1 {
            return self.literal(vector.children[0])
        }
        return List(elements: self.literals(vector.children[...]))
    }

    /** The classes of the stored references, each with its form and the number of its children. */
    static let referenceKinds: [UInt8: (kind: SpecifierKind, count: Int)] = [
        21: (.property, 3), 22: (.every, 3), 23: (.some, 3), 24: (.index, 4), 25: (.key, 5), 27: (.range, 5), 32: (.middle, 3),
    ]

    /**
     Converts a stored reference, or returns `nil` for any other vector.
     The container is at child 1, and what is asked of it comes after:

     ```
     class 21   name of x              child 2: the property
     class 22   every item of x        child 2: the class
     class 23   some item of x
     class 24   item 3 of x            child 3: the index, or a name
     class 25   window id 7 of x       child 3: the key, child 4: the key form
     class 27   items 1 thru 2 of x    children 3 and 4: the two ends
     class 32   middle item of x
     ```

     The compiler stores one, in place of code, in the value of a
     property (`a reference to item 1 of x`) and for the class of a
     value it knows:

     ```
     class of "x"       class of 5       class of current application
     ```

     A property named with a word of the user is stored as text:
     `alpha of x`.

     The script that the reference is in is a container with no name
     (see `container`). An application given by a plain name is the
     exception: `application "Finder"` alone is one value, so a
     reference to it has `me` in the source:

     ```
     a reference to application "Finder" of me       class 24, with the script as its container
     a reference to application id "com.apple.x"     class 25, with the script as its container
     a reference to application "Finder"             the application itself: no reference
     ```
     */
    private mutating func reference(_ vector: Vector) -> any Expr? {
        guard let form = Self.referenceKinds[vector.type], vector.children.count >= form.count else {
            return nil
        }
        self.referring += 1
        defer { self.referring -= 1 }
        var container = self.container(vector.children[1])
        var object = self.literal(vector.children[2])
        if form.kind == .property, let text = object as? StringLiteral, text.value.isShortName {
            object = Variable(name: text.value)
        }
        if container == nil, !vector.children[1].isNull, (object as? Keyword)?.code == .four("capp") {
            container = Me()
        }
        let stored = Specifier(kind: form.kind, object: object, container: container, from: form.count > 3 ? self.literal(vector.children[3]) : nil)
        if form.kind == .key {
            stored.keyName = State.keyName(of: self.literal(vector.children[4]))
        } else if form.count > 4 {
            stored.to = self.literal(vector.children[4])
        }
        stored.isStored = true
        return stored
    }

    /**
     True for a stored reference that the compiler would ask an
     application for, when it reads the printed source: one in the
     value of a property, with no `a reference to` around it, to an
     object that an application has.

     The compiler works out the value of a property when it compiles
     the source. For a reference to an object of an application, it
     sends an event to the application, which starts if it does not
     run, and it stores the answer:

     ```
     property a : a reference to window 1 of application "Finder"    stored as it is
     property b : window 1 of application "Finder"                   asks the Finder
     ```

     So no source gives the file of `b` again: the compiler itself
     never stores this form from the source, and a script that ran can
     hold it. The tool prints `a reference to` before it. The printed
     source then compiles with no event, to the same reference inside
     the object that `a reference to` makes.

     The code of a handler is not concerned: there a stored reference
     is read when the handler runs, and the compiler stores it as it
     is (`class of current application`).
     */
    private func asksApplication(_ stored: Vector) -> Bool {
        guard self.owner != nil, self.referring == 0 else {
            return false
        }
        // The stored containers are read, not the printed ones: a container can print as the name of a property.
        var container = stored.children[1]
        for _ in 0 ... Self.maxDepth {
            if case let .object(inner) = container {
                container = inner
            }
            switch container {
            case let .descriptor(descriptor):
                return descriptor.application != nil
            case let .vector(vector) where vector.hasType && Self.referenceKinds[vector.type] != nil && vector.children.count > 2:
                // `application id "com.apple.finder"` is stored as a reference too.
                if vector.children[2].isConstant("capp") {
                    return true
                }
                container = vector.children[1]
            default:
                return false
            }
        }
        return false
    }

    /**
     Converts the container of a stored reference. A script object
     (class 15) is named, and not written as a value. So is the value
     of a property of the script the reference is in (see `owner`): the
     reference holds that same object, not a copy.

     ```
     a reference to p              the script the reference is in
     a reference to p of inner     another script object, by its name
     a reference to item 1 of p    the value of the property `p`
     ```
     */
    private mutating func container(_ value: Value) -> any Expr? {
        if value.isNull {
            return nil
        }
        if let script = value.vector, script.hasType, script.type == 15 {
            if let owner = self.owner, script.children.count > 4, script.children[4].vector === owner.raw {
                return nil
            }
            let name = script.children.count > 1 ? script.children[1].identifier(or: "") : ""
            return name.isEmpty ? nil : Variable(name: name)
        }
        if let node = value.node, let entry = self.owner?.entries.first(where: { $0.value.node === node }), let raw = entry.name?.bytes {
            let name = String(name: raw)
            if name.isName {
                return Variable(name: name)
            }
        }
        return self.literal(value)
    }

    /**
     Converts a handler, or a script object of the script, that is a
     value. Returns `nil` for any other vector.

     A handler is a value: the code can keep it and call it. One that a
     table of the script defines is written by its name, and so is a
     script object of the script: `{helper, inner}`. A function that no
     table has is kept for `Decompiler.printHeldHandlers`.
     */
    private mutating func named(_ vector: Vector) -> any Expr? {
        if Value.vector(vector).isTypedFunctionVector {
            let name = self.functionName(vector)
            if self.handlers.contains(ObjectIdentifier(vector)) {
                return self.name(name, of: vector, from: self.owner)
            }
            self.heldFunctions.append(vector)
            return Keyword(fallback: "«handler \(name.marked())»")
        }
        if vector.hasType, vector.type == 15, vector.children.count == 5, let table = vector.children[4].vector, self.definedIn[ObjectIdentifier(table)] != nil {
            return self.name(vector.children[1].identifier(or: unnamedScriptObject), of: table, from: self.owner)
        }
        return nil
    }

    /**
     The name of a handler, or of a script object, as the value of a
     property of `table` names it.

     The file stores the object itself, not the words of the source.
     When another table defines it, its name alone is not found, or is
     another object. So the script objects on the way to it are named
     too, from the first table that is around both:

     ```
     script O
         script P
             on f() … end f
         end script
         script Q
             property a : f of P
         end script
     end script

     property h : f of P of O
     ```

     ```
     the table of the property    the table of `f`    written
     the script                   P, in O             f of P of O
     Q, in O                      P, in O             f of P
     P                            P                   f
     ```

     A name of the table of the property, or of a table around it,
     needs no more: the compiler looks for it there.

     Each script object of the way is a word that is written again. A
     file can nest script objects some hundred deep, and name the
     innermost one in each of its properties. So a way is written when
     its words print up to `smallBytes` bytes, and a longer one is the
     mark of `tooLarge`.

     - `object`: the stored function, or the stored table of the script
       object.
     - `table`: the table of the property. Without one, and for an
       object that no table of the script defines, the name is alone.
     */
    mutating func name(_ name: String, of object: Vector?, from table: ScriptTable?) -> any Expr {
        self.name(Variable(name: name), in: object.flatMap { self.definedIn[ObjectIdentifier($0)] }, from: table)
    }

    /**
     The stored object of a list, of a record or of a text, and `nil`
     for any other value.

     A property can take one of these from another property by its
     name: `property b : a`. The compiler makes no copy then, and the
     two entries hold one stored object. A value that the source writes
     in two properties is stored two times, so one object in two places
     shows the name. A number is not an object, and leaves nothing.
     */
    static func sharedObject(_ value: Value) -> ObjectIdentifier? {
        switch value {
        case let .vector(vector) where vector.hasType && (vector.type == 4 || vector.type == 177):
            ObjectIdentifier(vector)
        case let .binding(first):
            ObjectIdentifier(first)
        case let .rawData(block):
            ObjectIdentifier(block)
        default:
            nil
        }
    }

    /**
     Returns the name of the property that holds this list, record or
     text, when a property that comes before the one being converted
     holds it. The value is then written once, at that property:

     ```
     property a : {1, 2}
     property b : a                 the same stored list
     property c : {a, 3}            the same list, as an item

     script O
         property d : a             from a script object: the name alone
     end script
     ```

     From another script object, the name is written with the way to
     it, like the name of a handler: `m of O` (see `name`).

     The compiler finds a name alone through the tables around the
     property, and each script object on that way gets the link to the
     table around it. A property of the script can also be taken as a
     property of the script object, which has the script as its
     parent. That search leaves no link:

     ```
     property a : {1, 2}

     script O
         property d : a             `O` has the link to the script
         property e : a of me       `O` has no link
     end script
     ```

     So the name is written `a of me` when a script object on the way
     has no link.

     A property named with a word of the language is another case. The
     compiler reads the word alone as a property of `it`, and that
     search leaves no link either. The word is written alone, or with
     `its` when the word alone is something else:

     ```
     property name : {3}
     property class : {4}
     property b : name
     property c : its class         `class` alone is the class
     ```

     A list, a record or a text inside the value of a property is one
     stored object too. A property takes it with the item or with the
     label that leads to it:

     ```
     property a : {{1}, {x:"s"}}
     property b : item 1 of a
     property c : x of item 2 of a
     ```

     The properties are converted in the order of the source, and a
     value can only name what is declared before it. So a holder is
     known when its property was converted: see `hold`.
     */
    private mutating func heldName(_ value: Value) -> any Expr? {
        guard
            let owner = self.owner,
            let holder = Self.sharedObject(value).flatMap({ self.holders[$0] })
        else {
            return nil
        }
        guard let keyword = holder.name.propertyKeyword else {
            let name = holder.name.identifier(or: "")
            if holder.depth == 0, !self.isLinked(owner, to: holder.table), !owner.names.contains(where: { $0.identifier(or: "").lowercased() == name.lowercased() }) {
                return self.part(holder.steps, of: Specifier(kind: .property, object: Variable(name: name), container: Me()))
            }
            return self.part(holder.steps, of: self.name(Variable(name: name), in: (holder.table, holder.depth), from: owner))
        }
        // After `of`, the word is the property: `name of O`. Alone, it is a property of `it`
        // (see `SourceFormatter.needsIts`).
        let written = self.name(keyword, in: (holder.table, holder.depth), from: owner)
        return self.part(holder.steps, of: written is Keyword ? Specifier(kind: .property, object: written, container: It()) : written)
    }

    /**
     The values that a list or a record holds, each with the step that
     leads to it, and nothing for any other value.
     */
    static func parts(of value: Value) -> [(step: HeldStep, part: Value)] {
        switch value {
        case let .vector(vector):
            return vector.listItems?.enumerated().map { (.item($0.offset + 1), $0.element) } ?? []
        case let .binding(first):
            var found: [(step: HeldStep, part: Value)] = []
            var seen = Visited()
            var current: Binding? = first
            while let cell = current, !cell.empty, seen.enter(cell) {
                found.append((.field(cell.key), cell.value))
                current = cell.next.binding
            }
            return found
        default:
            return []
        }
    }

    /**
     Notes the value of a property that was converted, and the lists,
     the records and the texts inside it, at any depth. A property
     after this one can take each of them by a name:

     ```
     property a : {{1}, 3}
     property b : a                 the stored list of `a`
     property c : item 1 of a       the stored list that is item 1 of `a`
     ```

     The first property that holds an object is the one that wrote it,
     so an object that is known keeps its holder. One case changes it:
     an object that was known as a part gets the name with fewer steps.
     After the three lines above, `{b, c}` is shorter than
     `{a, item 1 of a}`, and it compiles to the same file.
     */
    mutating func hold(_ value: Value, of name: Value, in table: ScriptTable) {
        guard let whole = Self.sharedObject(value), self.holders[whole]?.steps.isEmpty != true else {
            return
        }
        let depth = self.definedIn[ObjectIdentifier(table.raw)].map { $0.depth + 1 } ?? 0
        self.holders[whole] = (table, depth, name, [])
        var pending: [(value: Value, steps: [HeldStep])] = [(value, [])]
        while let next = pending.popLast() {
            for (step, part) in Self.parts(of: next.value) {
                // A part that is known with more steps is named from here: the steps get fewer each time, so this ends.
                guard let stored = Self.sharedObject(part), self.holders[stored].map({ $0.steps.count > next.steps.count + 1 }) ?? true else {
                    continue
                }
                self.holders[stored] = (table, depth, name, next.steps + [step])
                pending.append((part, next.steps + [step]))
            }
        }
    }

    /** Writes the steps from the value of a property to a part of it: `x of item 2 of a`. */
    private mutating func part(_ steps: [HeldStep], of whole: any Expr) -> any Expr {
        var written = whole
        for step in steps {
            switch step {
            case let .item(index):
                written = Specifier(kind: .index, object: Keyword(code: .four("cobj")), container: written, from: NumberLiteral(integer: Int64(index)))
            case let .field(key):
                var label = self.literal(key)
                if let text = label as? StringLiteral, text.value.isShortName {
                    label = Variable(name: text.value)
                }
                written = Specifier(kind: .property, object: label, container: written)
            }
        }
        return written
    }

    /**
     True when every script object from `table` out to `outer` has the
     link to the table around it: slot 0 of its table. A name of `outer`
     that is written alone in `table` needs these links.
     */
    private func isLinked(_ table: ScriptTable, to outer: ScriptTable) -> Bool {
        var inner = table
        var steps = 0
        while inner !== outer {
            guard
                inner.raw.children.first?.vector != nil,
                let around = self.definedIn[ObjectIdentifier(inner.raw)],
                steps < self.definedIn.count
            else {
                return false
            }
            inner = around.table
            steps += 1
        }
        return true
    }

    /** `name(_:of:from:)`, for the word `plain` of what the table `place` defines. */
    mutating func name(_ plain: any Expr, in place: (table: ScriptTable, depth: Int)?, from table: ScriptTable?) -> any Expr {
        guard
            let table,
            var outer = place
        else {
            return plain
        }
        // The table of the property, and how many tables are around it.
        var inner = (table: table, depth: self.definedIn[ObjectIdentifier(table.raw)].map { $0.depth + 1 } ?? 0)
        // The script objects from the object out to the first table that is around the property too.
        var way: [ScriptTable] = []
        while outer.table !== inner.table {
            // The deeper one of the two goes one table out. With no table around both, the file was changed by hand.
            let leaves = outer.depth >= inner.depth ? outer.table : inner.table
            guard let around = self.definedIn[ObjectIdentifier(leaves.raw)] else {
                return plain
            }
            if leaves === outer.table {
                way.append(leaves)
                outer = around
            } else {
                inner = around
            }
        }
        // The words of the way are written again, each with ` of `.
        let words = way.map { $0.name.identifier(or: unnamedScriptObject) }
        if words.reduce(0, { $0 + $1.utf8.count + 4 }) > smallBytes {
            return self.tooLarge()
        }
        // `f of P of O`: the script object that is the farthest out is the last word.
        var container: any Expr?
        for name in words.reversed() {
            let word = Variable(name: name)
            if let outside = container {
                container = Specifier(kind: .property, object: word, container: outside)
            } else {
                container = word
            }
        }
        guard let container else {
            return plain
        }
        return Specifier(kind: .property, object: plain, container: container)
    }

    /** Converts the items of a list. When nothing more can be written, one mark stands for the items that are left. */
    private mutating func literals(_ values: ArraySlice<Value>) -> [any Expr?] {
        var elements: [any Expr?] = []
        for value in values {
            if self.isExhausted {
                elements.append(self.tooLarge())
                break
            }
            elements.append(self.literal(value))
        }
        return elements
    }
}

extension KeywordCode {
    /** The four-character codes that always print as the same word. */
    static let fixedWords: [Code4: String] = [
        "FTPc": "path", "lnfd": "linefeed", "prun": "running", "rslt": "result",
        "spac": "space", "strq": "quoted form", "pnam": "name", "vers": "version",
    ]

    /**
     The keyword for the code.

     A few codes print as a fixed word with no dictionary, and one code
     is `current application`. Inside a `tell` block, an application can
     read such a word as another code: `running` is `'runn'` in System
     Events. The printer then keeps the code (`SourceFormatter.word`).
     */
    var literal: any Expr {
        switch self {
        case .eight("misccura"):
            CurrentApplication()
        case let .four(four):
            Keyword(code: self, fallback: Self.fixedWords[four] ?? "")
        default:
            Keyword(code: self)
        }
    }
}

/**
 The application that a stored descriptor names, with all that the
 record says about which application it is. `decompile` prints the
 name and reports the rest. The listing gives all of it.
 */
package struct StoredApplication {
    /** The name that the tool prints: see `aliasTargetName` and `remoteApplication`. */
    package var name: String
    /**
     The other names that an alias record has for its target, each one
     once: see `aliasOtherNames`. A record that the system wrote has
     none.
     */
    package var otherNames: [String] = []
    /**
     The application that has the creator code of the record, when the
     tool knows this code and it is not the code of the named
     application: see `Code4.knownApplication`.
     */
    package var creatorOwner: String?
    /**
     The creator code that the system looks for, or zero: the code
     kept before the descriptor, and the one of the alias record when
     none is kept (see `Value.storedApplications`).
     */
    package var creator = Code4()
    /** The address of the other computer, for an application of a machine. */
    package var machine: String?
}

package extension Descriptor {
    /**
     The application that the descriptor names, or `nil` for another
     descriptor:

     ```
     'alis'   an alias record              application "Finder"
     'aprl'   an address, `/` and a name   application "Finder" of machine "eppc://example.com"
     ```
     */
    var application: StoredApplication? {
        if self.type == "alis", let name = self.content.aliasTargetName {
            // The names of a file are stored with their accents apart, or not: they are compared as one form.
            // Each other name once: the name in Unicode and the path most often agree.
            var others: [String] = []
            for other in self.content.aliasOtherNames where other != name.precomposedStringWithCanonicalMapping && !others.contains(other) {
                others.append(other)
            }
            let creator = self.creator.isCreator ? self.creator : self.content.aliasTargetCreator ?? Code4()
            return StoredApplication(name: name, otherNames: others, creatorOwner: self.creator.knownApplication(otherThan: name), creator: creator)
        }
        if self.type == "aprl", let remote = self.content.remoteApplication {
            return StoredApplication(name: remote.name, machine: remote.machine)
        }
        return nil
    }
}

extension [UInt8] {
    /**
     A raw data block as `«data TYPE…»`, or as a date.

     The first four bytes are the type, whatever they are: the compiler
     reads each character after `«data ` as one byte of the type (see
     `[UInt8].rawCode`).

     ```
     63 61 66 8e 00 ce   «data café00CE»
     ```

     No compiler writes a block of fewer than four bytes, and no source
     compiles to one. Such a block is printed with the type `****` and
     all its bytes as content.
     */
    var rawDataLiteral: any Expr {
        guard self.count >= 4 else {
            return RawDataLiteral(type: "****", data: self)
        }
        let code = Array(self[..<4])
        let content = Array(self[4...])
        if code.elementsEqual("ldt ".utf8), let date = content.longDateLiteral {
            return date
        }
        return RawDataLiteral(type: Code4(bytes: code), data: content)
    }

    /**
     A stored long date as an expression: its text when it has one, and
     raw data when it has none (see `DateLiteral.textRange`).

     The compiler keeps the bytes of `«data ldt …»` as a date, in the
     opposite order. So the 8 bytes are written last byte first, and the
     source compiles back to the same date:

     ```
     stored    FF FF FF CE 9E E6 62 4B     (seconds since 1904, big-endian)
     written   «data ldt 4B62E69ECEFFFFFF»
     ```

     The value is `nil` when the data is not exactly 8 bytes.
     */
    var longDateLiteral: any Expr? {
        if self.count != 8 {
            return nil
        }
        return DateLiteral(longDate: self) ?? RawDataLiteral(type: "ldt ", data: self.reversed())
    }

    /**
     The target name of an alias record.

     ```
     offset  6..7   record version, must be 0 2
     offset  50     name length n (1…63)
     offset  51     n bytes: the name
     ```

     A trailing `.app` is removed, so the result can be used as
     `application "Name"`.

     These bytes hold 31 bytes of the encoding of the system, which is
     MacRoman for most. For a name that is longer, or that the encoding
     cannot write, the system stores another form there (see
     `isAliasNameField`), and the name is whole in the other parts of
     the record (`aliasOtherNames`): it is then taken from them.

     ```
     Café.app                              43 61 66 8e 2e 61 70 70       MacRoman
     An Application With A Long Name.app   An Application Wi#FFFFFFFF.app
     ```

     The value is `nil` when the record is too short or looks damaged.
     */
    /**
     The other names that an alias record has for its target, each with
     `.app` removed like `aliasTargetName`:

     ```
     tag 14     the name of the file, in Unicode
     tag 18     its path: the last part is the name
     ```

     The record is 150 bytes, then parts of this form, up to the tag -1:
     a tag and a length of two bytes each, the data, and one byte more
     when the length is odd.

     The system finds the application with all of these. In the 460
     records of the scripts used for the tests they are one name. In a
     file changed by hand they can be several: the first one is
     printed, and the application that the system opens can be the one
     of the path.
     */
    var aliasOtherNames: [String] {
        self.aliasPartNames.map(\.withoutApplicationSuffix).filter { !$0.isEmpty }
    }

    /** The names of `aliasOtherNames` as they are stored, with their extension. */
    private var aliasPartNames: [String] {
        var names: [String] = []
        func add(_ name: String) {
            if !name.isEmpty {
                names.append(name.precomposedStringWithCanonicalMapping)
            }
        }
        var position = 150
        // A record has a dozen parts: a longer one was not made by the system.
        var parts = 0
        while position + 4 <= self.count, parts < 64 {
            parts += 1
            let tag = Int(self[position]) << 8 | Int(self[position + 1])
            let length = Int(self[position + 2]) << 8 | Int(self[position + 3])
            let start = position + 4
            guard
                tag != 0xffff,
                start + length <= self.count
            else {
                break
            }
            let body = self[start ..< start + length]
            if tag == 14, body.count >= 2 {
                // A count of characters, then the characters in UTF-16.
                let bytes = Array(body.dropFirst(2))
                add(String(utf16BigEndian: bytes))
            } else if tag == 18 {
                let path = String(decoding: body, as: UTF8.self)
                add(String(path.split(separator: "/").last ?? ""))
            }
            position = start + length + (length & 1)
        }
        return names
    }

    /**
     Reads the data of an application on another computer (`aprl`):
     the address of the machine, a `/`, and the name of the application.

     ```
     application "My App" of machine "eppc://example.com"      eppc://example.com/My%20App
     ```

     The compiler writes the name in UTF-8 with `%` and two digits for
     a byte that an address cannot have. It takes a last `/` away from
     the address of the machine, and it makes `eppc://name.local` of an
     address that does not start with `eppc://`. So the data is cut at
     its last `/`: the compiler was asked, and the two texts give the
     same data again.

     - Returns: `nil` for data that these two texts would not give
       again. It is then printed as data.
     */
    var remoteApplication: (name: String, machine: String)? {
        let scheme = Array("eppc://".utf8)
        guard
            self.starts(with: scheme),
            let cut = self.lastIndex(of: UInt8(ascii: "/")),
            cut > scheme.count,
            self[cut - 1] != UInt8(ascii: "/"),
            // An address is plain text: no control character.
            self.allSatisfy({ $0 >= 0x20 && $0 != 0x7f }),
            let machine = String(validUTF8: Array(self[..<cut]))
        else {
            return nil
        }
        var name: [UInt8] = []
        var index = cut + 1
        while index < self.count {
            let byte = self[index]
            if byte == UInt8(ascii: "%") {
                guard
                    index + 2 < self.count,
                    let high = Character(UnicodeScalar(self[index + 1])).hexDigitValue,
                    let low = Character(UnicodeScalar(self[index + 2])).hexDigitValue
                else {
                    return nil
                }
                name.append(UInt8(high << 4 | low))
                index += 3
            } else {
                name.append(byte)
                index += 1
            }
        }
        guard let text = String(validUTF8: name), !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else {
            return nil
        }
        return (text, machine)
    }

    /**
     The creator code that an alias record has for its target, when
     the target is a file. An application of today is a folder, and the
     record of a folder has other data at that place.

     ```
     offset 8      2 bytes    0 for a file, 1 for a folder
     offset 122    4 bytes    the type of the file       APPL
     offset 126    4 bytes    its creator                CWIE
     ```
     */
    var aliasTargetCreator: Code4? {
        guard self.count >= 130, self[6] == 0, self[7] == 2, self[8] == 0, self[9] == 0 else {
            return nil
        }
        return Code4(bytes: self[126 ..< 130])
    }

    var aliasTargetName: String? {
        if self.count < 51 || self[6] != 0 || self[7] != 2 {
            return nil
        }
        let count = Int(self[50])
        if count == 0 || count > 63 || 51 + count > self.count {
            return nil
        }
        var name = Array(self[51 ..< 51 + count])
        // A name that these bytes cannot hold is whole in the other parts of the record.
        if let whole = self.aliasPartNames.first(where: { name.isAliasNameField(of: $0) })?.withoutApplicationSuffix, !whole.isEmpty {
            return whole
        }
        let suffix = Array(".app".utf8)
        if name.count >= suffix.count, name.suffix(suffix.count).elementsEqual(suffix) {
            name.removeLast(suffix.count)
        }
        if name.isEmpty || name.contains(0) {
            return nil
        }
        return String(decoding: name, as: UTF8.self)
    }

    /**
     True when these bytes are what the system writes at offset 51 of
     an alias record for a file named `name`:

     ```
     the name in MacRoman                      when it has 31 bytes at most
     a start, `#`, a number in hexadecimal,    when it is longer, or has a character
     and the extension of the name             that MacRoman has not
     bytes of another encoding                 for such a character, on a system
                                               whose encoding is not MacRoman
     ```

     A name that fits is compared byte for byte: these bytes are then
     the name itself, and another name there is one more name of the
     record.
     */
    func isAliasNameField(of name: String) -> Bool {
        var encoded: [UInt8] = []
        var isWhole = true
        for scalar in name.precomposedStringWithCanonicalMapping.unicodeScalars {
            if let byte = scalar.macRomanByte {
                encoded.append(byte)
            } else {
                isWhole = false
            }
        }
        if isWhole, encoded.count <= 31 {
            return self == encoded
        }
        if !isWhole, self.contains(where: { $0 >= 0x80 }) {
            return true
        }
        // The number of the file, then the extension, which is kept whole.
        guard let mark = self.lastIndex(of: UInt8(ascii: "#")) else {
            return false
        }
        let end = self[(mark + 1)...]
        let digits = end.prefix { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x46) }
        let nameExtension = encoded.lastIndex(of: UInt8(ascii: ".")).map { Array(encoded[$0...]) } ?? []
        return !digits.isEmpty && end.dropFirst(digits.count).elementsEqual(nameExtension)
    }
}

private extension String {
    /** The text of bytes that are UTF-8 with no fault, or `nil`. */
    init?(validUTF8 bytes: [UInt8]) {
        let text = String(decoding: bytes, as: UTF8.self)
        guard Array(text.utf8) == bytes else {
            return nil
        }
        self = text
    }

    /** The name of an application without the `.app` of its file. */
    var withoutApplicationSuffix: String {
        self.hasSuffix(".app") ? String(self.dropLast(4)) : self
    }
}

extension DateLiteral {
    /**
     Decodes a long date: a signed 64-bit count of seconds since
     1 January 1904, 00:00.

     A date has no text that every Mac reads the same way: the compiler
     reads the text of a date with the formats of the user's settings,
     and `2/3/1970` is 3 February in one country and 2 March in another.
     The tool writes what Apple's tools print with the settings of the
     United States (the locale `en_US_POSIX`):

     ```
     date "Tuesday, February 3, 1970 at 12:00:00 AM"
     ```

     A Mac with other settings does not read the month as the day: it
     refuses this text. The character before `AM` is a narrow no-break
     space (U+202F), as Apple prints it.

     - Returns: `nil` when the data is not exactly 8 bytes, or when the
       date has no text (see `textRange`).
     */
    convenience init?(longDate data: [UInt8]) {
        if data.count != 8 {
            return nil
        }
        let seconds = Int64(bitPattern: data.reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
        if !Self.textRange.contains(seconds) {
            return nil
        }
        var days = seconds / 86400
        var secondOfDay = seconds % 86400
        if secondOfDay < 0 {
            secondOfDay += 86400
            days -= 1
        }
        // Days from 1904-01-01 to 1970-01-01 = 24107.
        days -= 24107
        let (year, month, day) = days.civilDate
        let hour24 = Int(secondOfDay / 3600)
        let minute = Int(secondOfDay % 3600 / 60)
        let second = Int(secondOfDay % 60)
        let hour = hour24 % 12 == 0 ? 12 : hour24 % 12
        func twoDigits(_ value: Int) -> String {
            value < 10 ? "0\(value)" : "\(value)"
        }
        // 1 January 1970 was a Thursday.
        let weekday = Self.weekdays[Int(((days % 7) + 11) % 7)]
        let monthName = Self.months[Int(month - 1)]
        self.init(
            value: "\(weekday), \(monthName) \(day), \(year) at \(hour):\(twoDigits(minute)):\(twoDigits(second))\u{202F}"
                + (hour24 >= 12 ? "PM" : "AM"),
        )
    }

    /**
     The long dates that have a text the compiler reads back as the same
     date.

     ```
     first   Saturday, January 1, 1 at 12:00:00 AM            -60052924800
     last    Monday, December 19, 5828963 at 2:00:00 PM    183884251730400
     ```

     Before the first, Apple's tools print the year with no era: a day of
     4713 BC is printed with the year `4713`, which the compiler reads as
     a day of 4713 AD. After the last, and for a date some 5.8 million
     years before year 1, they print `date ""`.
     */
    static let textRange: ClosedRange<Int64> = -60_052_924_800 ... 183_884_251_730_400

    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    private static let months = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]
}

extension Int64 {
    /**
     The calendar date of a day count (0 = 1 January 1970).

     AppleScript changes calendar where history did: a day before
     15 October 1582 is a date of the Julian calendar, and a later day
     is a date of the Gregorian calendar.

     ```
     day count   -141428            -141427
     date        4 October 1582     15 October 1582
     ```
     */
    var civilDate: (year: Int64, month: Int64, day: Int64) {
        if self < -141_427 {
            return self.julianDate
        }
        // The well-known "civil from days" algorithm.
        let shifted = self + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return (year, month, day)
    }

    /**
     The date of a day count in the Julian calendar, where every fourth
     year is a leap year. The count goes through the Julian day number:
     day 0 (1 January 1970) has the number 2440588.

     The year is the one of astronomers: year 0 is 1 BC, and year -4712
     is 4713 BC.
     */
    private var julianDate: (year: Int64, month: Int64, day: Int64) {
        let shifted = 4 * (self + 2_440_588 + 1401) + 3
        // The division must round down, and Swift rounds toward zero: a
        // day far in the past gave a month below 1 without this.
        var cycle = shifted / 1461
        var rest = shifted % 1461
        if rest < 0 {
            rest += 1461
            cycle -= 1
        }
        let dayOfYear = 5 * (rest / 4) + 2
        let day = (dayOfYear % 153) / 5 + 1
        let month = (dayOfYear / 153 + 2) % 12 + 1
        let year = cycle - 4716 + (14 - month) / 12
        return (year, month, day)
    }
}

extension UnicodeText {
    /** The text: MacRoman for styled text, UTF-16 for any other (see `UnicodeText`). */
    var string: String {
        self.style.isEmpty ? String(storedUTF16: self.text) : String(macRoman: self.text)
    }
}

extension String {
    /**
     The name of a variable, of a handler or of a label that stored
     bytes hold.

     Such a name has `maximumNameBytes` at most. But a file changed by
     hand can have a text where a name is expected, and a text can be
     long: the system defines a handler under what its name slot
     holds, whatever that is (`BCDefineProcedure`). Each instruction
     that uses the name then prints all of it: a name of 4 KB in a
     file of 14 KB printed 124 MB.

     So a longer name is read as a short one, which says its size and
     shows its first 64 characters:

     ```
     «long name d712b75b, 4369 bytes: "exercisecontrols…"»
     ```

     The number is a sum of all the bytes (FNV-1a), with the letters A
     to Z counted as a to z. So two long names with the same start are
     still two names, and one name in two letter cases is still one.
     */
    init(name bytes: [UInt8]) {
        guard bytes.count > maximumNameBytes else {
            self.init(decoding: bytes, as: UTF8.self)
            return
        }
        var sum: UInt32 = 2_166_136_261
        for byte in bytes {
            let letter = byte >= 0x41 && byte <= 0x5a ? byte | 0x20 : byte
            sum = (sum ^ UInt32(letter)) &* 16_777_619
        }
        // A character is 4 bytes at most.
        let start = String(String(decoding: bytes.prefix(256), as: UTF8.self).unicodeScalars.prefix(64))
        self = "«long name \(Int(sum).hex(width: 8)), \(bytes.count) bytes: \"\(start)…\"»"
    }

    /**
     Decodes stored UTF-16 big-endian text.

     A payload with an odd number of bytes cannot be UTF-16: it comes from
     a damaged file, and is kept as the bytes it has.

     A payload of printable ASCII bytes is read as UTF-16 like any other:
     `20 26` is "…", and `20 22` is "•", not a space and a quote.
     */
    init(storedUTF16 data: [UInt8]) {
        if data.count % 2 != 0 {
            self.init(decoding: data, as: UTF8.self)
        } else {
            self.init(utf16BigEndian: data)
        }
    }

    /**
     True for text that can be the name of a variable or of a property.
     Any text can, when it is written between bars: `|my name|`. Only an
     empty text and a text with a control character cannot.
     */
    var isName: Bool {
        !self.isEmpty && self.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7f }
    }

    /**
     True for a text that is read as the name of a property: one that
     can be a name (see `isName`) and is not longer than a name can be.
     A longer text stays a text: `"aaa…" of x`. As a name, it would be
     printed in full by each expression that holds it, and the text
     that is printed again would not count it.
     */
    var isShortName: Bool {
        self.utf8.count <= maximumNameBytes && self.isName
    }

    /**
     The text as the name of a handler or of a script object: itself,
     or the short form of a text that is longer than a name can be
     (see `init(name:)`). The name of a call is not a stored name: it
     is a value of the code, and damaged code can give any text there.
     */
    var asName: String {
        self.utf8.count > maximumNameBytes ? String(name: Array(self.utf8)) : self
    }

    /** True for `[A-Za-z_][A-Za-z0-9_]*` (ASCII only). */
    var isPlainIdentifier: Bool {
        if self.isEmpty {
            return false
        }
        for (index, scalar) in self.unicodeScalars.enumerated() {
            let isLetter = (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z")
            let isDigit = index > 0 && scalar >= "0" && scalar <= "9"
            if !(isLetter || scalar == "_" || isDigit) {
                return false
            }
        }
        return true
    }
}

package extension Value {
    /**
     The applications that a script keeps, each name once, with the
     creator code that the system looks for: see `Registry.naming`.

     A script keeps its application in two fields, and the system reads
     them in this order (asked to `osadecompile`, with the fields of
     one script changed):

     ```
     the code before the descriptor    the code of the alias record    the system finds
     MACS                              R*ch                            the Finder
     zero                              MACS                            the Finder
     XXXX                              MACS                            nothing: it prints the name
     ```

     The values of the script are walked from this one. An application
     of another computer is left out: its words are on that computer.
     */
    var storedApplications: [(name: String, creator: Code4)] {
        var found: [(name: String, creator: Code4)] = []
        self.forEachStoredValue { value in
            guard
                case let .descriptor(descriptor) = value, let application = descriptor.application, application.machine == nil,
                application.creator.isCreator, !found.contains(where: { $0.name == application.name })
            else {
                return
            }
            found.append((application.name, application.creator))
        }
        return found
    }

    /**
     The codes that a script uses: the codes of its classes,
     properties and enumerators, and of its commands. They are of all
     its applications together: a value does not tell which `tell`
     block it is in.

     The dictionary of an application is chosen with them, when
     several have its creator code: see `Registry.naming`.
     */
    var storedCodes: ScriptCodes {
        var found = ScriptCodes()
        self.forEachStoredValue { value in
            switch value {
            case let .constant(code) where code.count == 4:
                found.codes.insert(Code4(rawValue: UInt32(truncatingIfNeeded: code.value)))
            case let .constant(code) where code.count == 8:
                found.pairs.insert(EventCode(rawValue: code.value))
            case let .eventIdentifier(event):
                found.pairs.insert(event.code)
            default:
                break
            }
        }
        return found
    }

    /**
     Calls `note` with each value of the script, from this one. A
     value can come more than once. A container that holds itself
     does not make the walk loop.
     */
    private func forEachStoredValue(_ note: (Value) -> Void) {
        // The values still to visit wait in a list: a long list does not use the stack.
        var seen = Visited()
        var waiting = [self]
        while let value = waiting.popLast() {
            note(value)
            guard seen.enter(value) else {
                continue
            }
            // A vector and a statement give only their containers to the list: their other values are read here.
            switch value {
            case let .vector(vector): vector.children.forEach(note)
            case let .statement(statement): statement.children.forEach(note)
            default: break
            }
            value.appendChildren(to: &waiting)
        }
    }
}

extension Code4 {
    /**
     The creator codes of applications of the system that scripts name
     often, each with the names the application has had, in lower case.
     They are the ones found in the scripts used for the tests, and a
     few that have been the same for decades.
     */
    static let knownCreators: [Code4: [String]] = [
        "MACS": ["finder"], "sevs": ["system events"], "ToyS": ["script editor", "applescript editor"],
        "hbwr": ["help viewer"], "imev": ["image events"], "emal": ["mail"], "sfri": ["safari"],
        "sprf": ["system preferences", "system settings"], "aspx": ["system profiler", "system information"],
        "trmx": ["terminal"], "ttxt": ["textedit"], "hook": ["itunes", "music"], "wrbt": ["ical", "calendar"],
        "adrb": ["address book", "contacts"], "dbev": ["database events"],
    ]

    /**
     Returns the name of the application that this creator code is
     known to be the one of, when it is not `name`.

     An application is stored with its name and with its creator code.
     The system looks for a running application of that name, then for
     a running one that has the code, and only then for an application
     of that name that is not running
     (`CFURLCreateFromApplicationNameAndContainer`). So the code decides
     when the named application is not running:

     ```
     name "Calculator", code MACS      `tell application "Calculator"` is sent to the
                                       Finder, which always runs
     ```

     The tool knows a few codes. A code that it does not know says
     nothing: `nil`.
     */
    func knownApplication(otherThan name: String) -> String? {
        guard let names = Self.knownCreators[self] else {
            return nil
        }
        var plain = name.lowercased()
        if plain.hasSuffix(".app") {
            plain.removeLast(4)
        }
        return names.contains(plain) ? nil : names[0]
    }
}

extension Vector {
    /**
     The items of a stored list, or `nil` for another block. A list is
     a block of class 4: its count at child 1, and a block with one
     place for each item at child 2.

     ```
     {1, 2}      class 4:  count 2,  items [1, 2]
     ```

     The compiler makes as many places as items. A script that runs
     makes more places than it needs when a list grows, and a script
     saved after a run keeps them: `set end of x to 1`, eight times,
     leaves a count of 8 and 16 places. The places after the count are
     not items of the list.

     A damaged list may have no count that can be read: every place is
     then taken.
     */
    var listItems: ArraySlice<Value>? {
        guard self.hasType, self.type == 4, self.children.count > 2, let places = self.children[2].vector else {
            return nil
        }
        let items = places.children.dropFirst(places.hasType ? 1 : 0)
        guard case let .integer(count) = self.children[1], count >= 0, count < Int64(items.count) else {
            return items
        }
        return items.prefix(Int(count))
    }
}

package extension StoredCode {
    /** The code as the printer takes it, with the count of bytes that the file gives it: see `KeywordCode.init(packed:count:)`. */
    var keywordCode: KeywordCode {
        KeywordCode(packed: self.value, count: self.count)
    }
}
