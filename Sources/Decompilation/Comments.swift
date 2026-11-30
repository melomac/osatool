import AST
import Extensions
import FAS
import Model

/**
 The comments and the empty lines of a script, read from its stored
 source.

 An editable script keeps a tree of records to print its text: the
 script, each script object and each handler have theirs. A run-only
 script has none, but for a script object that is defined in a handler:
 its tree is a value that the code of the handler uses, and it stays.

 The tool prints a script from its code, never from this tree. It only
 takes from it what the code does not have: the comments, the empty
 lines, and where a `using terms from` block ends. A few kinds of
 record are read, and the name of a declaration:

 ```
 block (107)     [3] a list of items: lines, statements, declarations
 line (108)      [3] what the line holds, or nothing
                 [4] the text of its comment      [5] the same text in UTF-16
 handler (105)   [3] its first line, with its name in [3]     [4] its statements
 script (104)    [3] its name                                 [4] its declarations
 property (106)  [3] its name
 use (120)       [3] the name that it gives to what it uses, or nothing
 using terms from (119)      only its two offsets are read
 if (90), tell (79), get (101)     its type and its two offsets: see `SourceForm`
 ```

 The type of a line record says what it adds to what it holds:

 ```
 0  (* … *)        3  -- …  after the first line of a block      5  parentheses
 1  -- …           4  (* … *)  after the first line of a block   9  a line that goes on (¬)
 2  nothing        7  # …  after the first line of a block
 6  # …
 ```

 A line record of type 2 that holds nothing is an empty line of the
 source.

 A list of one item is that item, with no block around it. So what a
 block statement holds for its statements is a block, one statement,
 one line record, or nothing.

 Each record has two offsets in the code of its handler: where its
 code starts, and where it ends. A comment on a line of its own, or an
 empty line, has the offset of the code that follows it.
 `Decompiler.placeComments` puts it there. Among the declarations of a
 script, such a line has no offset: it goes with the declaration that
 follows it.

 The tree is data of the file like any other, and a file can be made by
 hand: it can hold any text, at any offset. So a comment is only ever
 printed as a comment (see `SourceComment.printed`), and a tree that
 does not have this shape gives no comment, or a comment at another
 place, and nothing else.
 */
enum SourceTag {
    static let scriptObject: UInt8 = 104
    static let handler: UInt8 = 105
    static let property: UInt8 = 106
    static let block: UInt8 = 107
    static let line: UInt8 = 108
    static let usingTerms: UInt8 = 119
    static let use: UInt8 = 120
    static let ifStatement: UInt8 = 90
    static let tell: UInt8 = 79
    static let get: UInt8 = 101
}

/**
 A way to write a statement that compiles to the same code as another
 one. The code does not tell them apart, and the stored source does:

 ```
 if x then y           the record of the `if` has the type 1         if x then
                                                                         y
                                                                     end if
 tell x to y           the record of the `tell` has the type 1       tell x … end tell
 get x                 a record of its own around the expression     x
 to f() … end f        the record of the handler has the type 256    on f() … end f
 ```

 The compiler was asked for each one: the two forms compile to the
 same file, whatever the statement is. So a form is only another
 spelling. It is used where the code has the statement that the form
 needs, and left where it has another one.
 */
enum SourceForm {
    case oneLineIf
    case oneLineTell
    case get
}

extension Statement {
    /** True for a line record: see `SourceTag`. */
    var isLine: Bool {
        self.tag == SourceTag.line && self.children.count == 6
    }

    /**
     The comment of a line record, and whether it ends the first line
     of the block that the record holds. `nil` for another record, and
     for a line with no comment.
     */
    var comment: (comment: SourceComment, isHeader: Bool)? {
        guard self.isLine else {
            return nil
        }
        let kind: CommentKind
        var isHeader = false
        switch self.typeInfo & 0xff {
        case 0: kind = .block
        case 1: kind = .dashes
        case 6: kind = .hash
        case 3: (kind, isHeader) = (.dashes, true)
        case 4: (kind, isHeader) = (.block, true)
        case 7: (kind, isHeader) = (.hash, true)
        default: return nil
        }
        return (SourceComment(kind: kind, text: self.commentText), isHeader)
    }

    /** True for a line record that holds nothing and adds nothing: an empty line of the source. */
    var isEmptyLine: Bool {
        self.isLine && self.typeInfo & 0xff == 2 && self.children[3].isNull
    }

    /**
     The text of the comment of a line record. It is stored twice: the
     UTF-16 form has every character, so it is the one that is read.
     An empty comment has neither.
     */
    private var commentText: String {
        if let wide = self.children[5].vector, wide.hasType, wide.type == 177, wide.children.count == 2, let bytes = wide.children[1].bytes {
            return String(utf16BigEndian: bytes)
        }
        switch self.children[4] {
        case let .unicodeText(text), let .object(.unicodeText(text)):
            return text.string
        default:
            return ""
        }
    }
}

extension Value {
    /**
     Takes the comment of the first line from what a block holds for
     its statements: `on f() -- …`, `script s -- …`.

     - Returns: the comment, or nothing, and what is left.
     */
    var takingOpening: (comment: SourceComment?, body: Value) {
        guard
            case let .statement(record) = self,
            let found = record.comment,
            found.isHeader
        else {
            return (nil, self)
        }
        return (found.comment, record.children[3])
    }

    /**
     The items of what a block holds for its statements, in order: the
     items of a block record, or the one item that is there with no
     block around it.
     */
    var sourceItems: [Value] {
        guard
            case let .statement(record) = self,
            record.tag == SourceTag.block,
            record.children.count == 4
        else {
            return self.isNull ? [] : [self]
        }
        var items: [Value] = []
        var seen = Visited()
        var next = record.children[3].pair
        while let cell = next, !cell.empty, seen.enter(cell) {
            items.append(cell.head)
            next = cell.tail.pair
        }
        return items
    }
}

/**
 A comment or an empty line of the stored source of a handler, with the
 offsets of its line record in the code of the handler. The place of a
 comment says what the offsets are those of:

 ```
 ownLine      the code that follows the comment: `start`
 endOfLine    the statement that the comment ends: from `start` to `end`
 header       the statements of the block whose first line the comment ends
 ```

 An empty line has no comment. Like a comment on a line of its own, it
 has the offset of the code that follows it.
 */
struct PlacedLine {
    var comment: SourceComment?
    var start: Int
    var end: Int
}

/**
 What the tool takes from the stored source of one handler: its
 comments, its empty lines, and its `using terms from` blocks.
 */
struct HandlerSource {
    /** The comment at the end of the first line of the handler. */
    var opening: SourceComment?
    /** The lines among its statements, in the order of the source. */
    var placed: [PlacedLine] = []
    /**
     The two offsets of each `using terms from` block that has code:
     where the code of its first line starts, and where the block
     ends (see `State.endUsingTerms`). The code says only the first.
     */
    var usingTerms: [(start: Int, end: Int)] = []
    /** The statements that are written in a form of their own, each with the two offsets of its code: see `SourceForm`. */
    var forms: [(form: SourceForm, start: Int, end: Int)] = []

    /** How many comments there are, without the empty lines. */
    var commentCount: Int {
        self.placed.count { $0.comment != nil } + (self.opening == nil ? 0 : 1)
    }
}

extension Value {
    /**
     Reads the comments, the empty lines and the `using terms from`
     blocks of a handler from what its record holds for its statements.

     Every record under it is visited once, in the order of the source.
     A script object defined in the handler is not entered: its
     comments are those of its own declarations (see
     `DeclarationComments`). The values still to visit wait in a list,
     so that a deep tree does not use the stack.
     */
    var handlerSource: HandlerSource {
        enum Work {
            case visit(Value)
            case add(PlacedLine)
        }
        var result = HandlerSource()
        let (opening, body) = self.takingOpening
        result.opening = opening
        var seen = Visited()
        var waiting: [Work] = [.visit(body)]
        // The last one added is the first one taken: the children are added from the last to the first.
        while let work = waiting.popLast() {
            guard case let .visit(value) = work else {
                if case let .add(placed) = work {
                    result.placed.append(placed)
                }
                continue
            }
            guard seen.enter(value) else {
                continue
            }
            switch value {
            case let .statement(record):
                if record.tag == SourceTag.handler || record.tag == SourceTag.scriptObject {
                    continue
                }
                guard record.isLine else {
                    let (start, end) = (Int(record.start), Int(record.end))
                    switch record.tag {
                    case SourceTag.usingTerms where start < end:
                        // Outside the handlers such a block has no code, and its offsets are both 0.
                        result.usingTerms.append((start, end))
                    case SourceTag.ifStatement where record.typeInfo & 0xff == 1:
                        result.forms.append((.oneLineIf, start, end))
                    case SourceTag.tell where record.typeInfo & 0xff == 1:
                        result.forms.append((.oneLineTell, start, end))
                    case SourceTag.get:
                        result.forms.append((.get, start, end))
                    default:
                        break
                    }
                    for child in record.children.reversed() where child.hasChildren {
                        waiting.append(.visit(child))
                    }
                    continue
                }
                let held = record.children[3]
                let found = record.comment
                let placed = PlacedLine(comment: found?.comment, start: Int(record.start), end: Int(record.end))
                guard let found else {
                    // An empty line, or a line that only holds something.
                    if record.isEmptyLine {
                        result.placed.append(placed)
                    } else {
                        waiting.append(.visit(held))
                    }
                    continue
                }
                if found.isHeader {
                    found.comment.place = .header
                    result.placed.append(placed)
                    waiting.append(.visit(held))
                } else if held.isNull {
                    result.placed.append(placed)
                } else {
                    // The comment ends the last line of what the record holds: it comes after the comments inside.
                    found.comment.place = .endOfLine
                    waiting.append(.add(placed))
                    waiting.append(.visit(held))
                }
            case let .pair(pair):
                waiting.append(.visit(pair.tail))
                waiting.append(.visit(pair.head))
            case let .binding(binding):
                waiting.append(.visit(binding.next))
                waiting.append(.visit(binding.extra))
                waiting.append(.visit(binding.value))
                waiting.append(.visit(binding.key))
            case let .vector(vector):
                for child in vector.children.reversed() where child.hasChildren {
                    waiting.append(.visit(child))
                }
            case let .object(inner):
                waiting.append(.visit(inner))
            default:
                break
            }
        }
        return result
    }
}

/**
 The name of a declaration, as the stored source and the tables of the
 script both have it: a word of the user, a word of the language given
 by its code, or the event that a handler answers.
 */
enum DeclarationName: Hashable {
    case word([UInt8])
    case code(UInt64)
    case event(UInt32, UInt32)
    /**
     A `use` line. It has no name of its own, so the lines are told
     apart by their place alone, in two groups: those that give a name
     to what they use (`use tools : script "Tools"`), which the script
     keeps as properties, and the others.
     */
    case use(hasName: Bool)

    init?(_ value: Value?) {
        guard let value else {
            return nil
        }
        switch value {
        case let .bytes(bytes):
            self = .word(bytes)
        case let .constant(code), let .object(.constant(code)):
            self = .code(code)
        case let .eventIdentifier(event), let .object(.eventIdentifier(event)):
            self = .event(event.fields[0].rawValue, event.fields[1].rawValue)
        default:
            return nil
        }
    }

    /** The name of a declaration whose name is a word of the user. */
    init(word: String) {
        self = .word(Array(word.utf8))
    }
}

/**
 The comments and the empty lines around the declarations of a script,
 or of a script object, read from its stored source.

 Among declarations a line has no offset, so it goes by its place in
 the list:

 ```
 -- about p               before the property `p`
 property p : 1 -- one    at the end of the line of `p`
 -- about f               before the handler `f`
 on f() … end f -- f      at the end of the last line of `f`
 -- about the start       before the statement that follows, in the run handler
 f()
 -- the end               after everything
 ```

 Each declaration also gets its place among the others
 (`Comments.order`), and the empty lines before it: when the tool
 prints the declarations in that order, it prints them with the layout
 of the source (`Decompiler.keepsLayout`).

 A declaration is found again by its kind and its name (`take`). The
 comments of a line that is no such declaration, like a `use` line, go
 with what follows.
 */
final class DeclarationComments {
    /** The comments of one handler, script object or property. */
    struct Note {
        var comments = Comments()
        /** What the record of a handler or of a script object holds for its content. */
        var body = Value.null
        /** True for a handler that the source starts with `to`: see `SourceForm`. */
        var startsWithTo = false
    }

    /** The comment at the end of the first line of the script object. */
    var opening: SourceComment?
    /** The comments and the empty lines before a statement of the run handler, with the offset of that statement. */
    var beforeStatements: [PlacedLine] = []
    /** The function of that run handler, when it was given these comments: see `Decompiler.declarationComments`. */
    var run: ObjectIdentifier?
    /**
     True when the source has statements among its declarations: the
     run handler is written as these statements, with no `on run` line.
     */
    var hasStatements = false
    /** The place of the first of these statements among the declarations: see `Comments.order`. */
    var firstStatementOrder: Int?
    /** How many empty lines the source has between the declaration before the first statement and that statement. */
    var emptyLinesBeforeStatements = 0
    private var notes: [Note?] = []
    /** For each kind and name, the notes that no declaration has taken yet, in order. */
    private var waiting: [Key: [Int]] = [:]
    /** The lines after the last declaration and the last statement. */
    private var after: [SourceLine] = []

    private struct Key: Hashable {
        var tag: UInt8
        var name: DeclarationName
    }

    /** No comment at all. */
    init() {}

    /**
     Reads the comments of the declarations of a script, or of a script
     object.

     - `source`: what the record of the script holds for its content
       (`ScriptTable.source`).
     - `runItems`: the items of the stored source of the run handler.
       An item of the script that is one of them is a statement.
     */
    init(_ source: Value, runItems: Set<ObjectIdentifier> = []) {
        /** What is still to read: an item of the source, or a comment that comes after the items of a block. */
        enum Work {
            case item(Value)
            case comment(SourceComment)
        }
        let (opening, body) = source.takingOpening
        self.opening = opening
        var pending: [SourceLine] = []
        // True when the item before the lines of `pending` is a statement of the run handler.
        var afterStatement = false
        // The place of the next declaration or statement: see `Comments.order`.
        var order = 0
        var seen = Visited()
        // The last one added is the first one read.
        var waiting: [Work] = body.sourceItems.reversed().map(Work.item)
        while let work = waiting.popLast() {
            guard
                case let .item(item) = work,
                case let .statement(record) = item
            else {
                if case let .comment(comment) = work {
                    pending.append(.comment(comment))
                }
                continue
            }
            var held = item
            var ending: SourceComment?
            if record.isLine {
                held = record.children[3]
                ending = record.comment?.comment
                if held.isNull {
                    // A comment on a line of its own, or an empty line.
                    if let ending {
                        pending.append(.comment(ending))
                    } else if record.isEmptyLine {
                        pending.append(.empty)
                    }
                    continue
                }
            }
            guard case let .statement(declaration) = held else {
                continue
            }
            switch declaration.tag {
            case SourceTag.handler, SourceTag.scriptObject, SourceTag.property, SourceTag.use:
                guard declaration.children.count >= 5 else {
                    continue
                }
                var name = DeclarationName(declaration.children[3])
                if declaration.tag == SourceTag.handler, case let .statement(header) = declaration.children[3], header.children.count > 3 {
                    name = DeclarationName(header.children[3])
                } else if declaration.tag == SourceTag.use {
                    name = .use(hasName: !declaration.children[3].isNull)
                }
                var note = Note(body: declaration.children[4])
                note.startsWithTo = declaration.tag == SourceTag.handler && declaration.typeInfo & 0x100 != 0
                note.comments.before = pending
                note.comments.closing = ending
                note.comments.order = order
                order += 1
                pending = []
                afterStatement = false
                if let name {
                    self.waiting[Key(tag: declaration.tag, name: name), default: []].append(self.notes.count)
                }
                self.notes.append(note)
            case SourceTag.usingTerms where !runItems.contains(ObjectIdentifier(record)) && !runItems.contains(ObjectIdentifier(declaration)):
                // Among declarations such a block has no code, and the tool does not print it: what
                // it holds is read as if the block were not there, so that no comment in it is lost.
                guard
                    seen.enter(declaration),
                    declaration.children.count > 3
                else {
                    continue
                }
                let (first, inside) = declaration.children[3].takingOpening
                if let first {
                    pending.append(.comment(first))
                }
                if let ending {
                    waiting.append(.comment(ending))
                }
                waiting += inside.sourceItems.reversed().map(Work.item)
            default:
                if runItems.contains(ObjectIdentifier(record)) || runItems.contains(ObjectIdentifier(declaration)) {
                    // The comment that ends its line is read with the run handler. The empty lines between
                    // a declaration and the first statement after it are not lines of the statements: they
                    // are counted, for a script that is printed with the layout of its source.
                    let start = Int(declaration.start)
                    let empty = afterStatement ? 0 : pending.prefix { $0.comment == nil }.count
                    if self.firstStatementOrder == nil {
                        self.firstStatementOrder = order
                        self.emptyLinesBeforeStatements = empty
                    }
                    order += 1
                    self.beforeStatements += pending.dropFirst(empty).map { PlacedLine(comment: $0.comment, start: start, end: start) }
                    pending = []
                    afterStatement = true
                    self.hasStatements = true
                } else if let ending {
                    pending.append(.comment(ending))
                }
            }
        }
        self.after = pending
    }

    /** How many declarations of this kind and name have their comments still to give. */
    func count(_ tag: UInt8, _ name: DeclarationName) -> Int {
        self.waiting[Key(tag: tag, name: name)]?.count ?? 0
    }

    /**
     Gives the comments of a declaration, once: the first one of this
     kind and name that was not given yet.
     */
    func take(_ tag: UInt8, _ name: DeclarationName?) -> Note? {
        guard
            let name,
            let index = self.waiting[Key(tag: tag, name: name)]?.first
        else {
            return nil
        }
        self.waiting[Key(tag: tag, name: name)]?.removeFirst()
        let note = self.notes[index]
        self.notes[index] = nil
        return note
    }

    /**
     The lines that are left when every declaration has taken its own:
     those of the declarations that were not found, in order, then
     those after the last line of code. No comment of the file is
     dropped.
     */
    var rest: [SourceLine] {
        var rest: [SourceLine] = []
        for note in self.notes.compactMap(\.self) {
            rest += note.comments.before
            if let ending = note.comments.closing {
                rest.append(.comment(ending))
            }
        }
        return rest + self.after
    }
}

extension Function {
    /** The stored source of the statements of the function: slot 2 of its vector. A run-only script has nothing there. */
    var source: Value {
        self.raw.children.count > 2 ? self.raw.children[2] : .null
    }

    /** The items of the stored source of the function: see `DeclarationComments.init`. */
    var sourceItems: Set<ObjectIdentifier> {
        var items: Set<ObjectIdentifier> = []
        for item in self.source.takingOpening.body.sourceItems {
            if case let .statement(record) = item {
                items.insert(ObjectIdentifier(record))
            }
        }
        return items
    }
}

/**
 One list of statements of a handler while its comments are placed:
 the statements of the handler, or one part of a block.
 */
private final class StatementList {
    /** The block that holds the list, and which of its parts the list is. `nil` for the statements of the handler. */
    let owner: (statement: any Stmt, part: Int)?
    /** The instructions of the list: those after `after`, up to `last` (see `CodePlaces.Part`). */
    let after: Int
    let last: Int
    var statements: [any Stmt]
    /** The statements that have a place in the code, in order: the offset noted for each one, and its index. */
    var made: [(offset: Int, index: Int)] = []
    /** The lists of the blocks among the statements, in order. */
    var inner: [StatementList] = []
    /** What is added, a comment or an empty line: before the statement `position`, in the order of `rank` then of `order`. */
    var added: [(position: Int, rank: Int, order: Int, line: any Stmt)] = []

    init(_ statements: [any Stmt], owner: (statement: any Stmt, part: Int)? = nil, after: Int = -1, last: Int = .max) {
        self.statements = statements
        self.owner = owner
        self.after = after
        self.last = last
    }

    /** The list, inside this one or this one itself, that holds the instruction at `offset`: the innermost one. */
    func holding(_ offset: Int) -> StatementList {
        var list = self
        while true {
            // The last inner list that starts before the offset.
            var low = 0
            var high = list.inner.count
            while low < high {
                let middle = (low + high) / 2
                if list.inner[middle].after < offset {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            guard
                low > 0,
                offset <= list.inner[low - 1].last
            else {
                return list
            }
            list = list.inner[low - 1]
        }
    }

    /**
     The first statement made at `offset` or after it, as an index
     into `made`. The count of `made` when there is none.
     */
    func firstMade(from offset: Int) -> Int {
        var low = 0
        var high = self.made.count
        while low < high {
            let middle = (low + high) / 2
            if self.made[middle].offset < offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /** The index of the statement `rank` of `made`, or the end of the list. */
    func position(_ rank: Int) -> Int {
        rank < self.made.count ? self.made[rank].index : self.statements.count
    }

    /**
     Gives the statements with what was added, the lists inside first.

     The empty line that ends a block is in the code (see `Blank`), and
     the source has it too, or a comment where the compiler writes the
     same code. So the lines that are added right before it take its
     place:

     ```
     log 1                  log 1                    log 1
                            -- last                  -- last
     end if                 end if
                                                     end if
     the line of the code   the comment alone        the comment, then the line of the code
     ```
     */
    func finished() -> [any Stmt] {
        var parts: [ObjectIdentifier: [[any Stmt]]] = [:]
        for list in self.inner {
            if let owner = list.owner {
                parts[ObjectIdentifier(owner.statement), default: []].append(list.finished())
            }
        }
        let added = self.added.sorted { ($0.position, $0.rank, $0.order) < ($1.position, $1.rank, $1.order) }
        var out: [any Stmt] = []
        var next = 0
        for (index, statement) in self.statements.enumerated() {
            // True when the line added last, right before the statement, is a line of its own.
            var lineBefore = false
            while next < added.count, added[next].position <= index {
                let line = added[next].line
                out.append(line)
                lineBefore = (line as? SourceComment).map { $0.place == .ownLine } ?? true
                next += 1
            }
            if let bodies = parts[ObjectIdentifier(statement)] {
                statement.setBodies(bodies)
            }
            if let blank = statement as? Blank, blank.hasCode, lineBefore {
                // An empty line of the source there is this one. A comment there has taken its place.
                if (out.last as? Blank)?.hasCode == false {
                    out[out.count - 1] = statement
                }
                continue
            }
            out.append(statement)
        }
        out += added[next...].map(\.line)
        return out
    }
}

extension Decompiler {
    /**
     Puts the comments and the empty lines of the stored source of a
     handler among its statements, each one where its offset says (see
     `CodePlaces`).

     ```
     on a line of its own,       in the innermost list of statements that holds its
     or an empty line            offset, before the first statement made at that
                                 offset or after it; at the end without one
     at the end of a line        after the statement made between its two offsets
     at the end of the first     the first statement of the list that holds its
     line of a block             offset, when no statement of the list is before it
     ```

     A comment whose statement is not found is put on a line of its
     own, where its first offset says. So every comment is printed, and
     a tree that does not go with the code only moves them.

     It is done before `nestUsingTerms`: a `using terms from` block has
     no statements yet, and the comment of its first line is put right
     after it.

     The statements that the source writes in a form of their own
     (`SourceForm`) are found the same way, and noted.

     - `handler`: the handler, with its statements as the code gave them.
     - `places`: where these statements are in the code. Each line that
       is added is noted there too, at its first offset.
     */
    func placeComments(
        _ comments: [PlacedLine], forms: [(form: SourceForm, start: Int, end: Int)] = [], in handler: Handler, _ places: inout CodePlaces,
    ) {
        guard !comments.isEmpty || !forms.isEmpty else {
            return
        }
        /** Builds the list of some statements, with the lists of the blocks among them. */
        func list(_ statements: [any Stmt], _ owner: (statement: any Stmt, part: Int)?, _ after: Int, _ last: Int) -> StatementList {
            let made = StatementList(statements, owner: owner, after: after, last: last)
            for (index, statement) in statements.enumerated() {
                let key = ObjectIdentifier(statement)
                if let offset = places.made[key] {
                    made.made.append((offset, index))
                }
                let bodies = statement.bodies
                if let parts = places.parts[key], parts.count == bodies.count {
                    for (part, body) in bodies.enumerated() {
                        made.inner.append(list(body, (statement, part), parts[part].after, parts[part].last))
                    }
                }
            }
            return made
        }
        let root = list(handler.body, nil, -1, .max)
        // A form goes to the statement made between its two offsets, when it is of the kind that the form needs.
        for form in forms {
            let target = root.holding(form.start)
            let rank = target.firstMade(from: form.start)
            guard
                rank < target.made.count,
                target.made[rank].offset <= form.end
            else {
                continue
            }
            let statement = target.statements[target.made[rank].index]
            switch form.form {
            case .oneLineIf: (statement as? If)?.isOnOneLine = true
            case .oneLineTell: (statement as? Tell)?.isOnOneLine = true
            case .get: (statement as? Expression)?.hasGet = true
            }
        }
        for (order, placed) in comments.enumerated() {
            let target = root.holding(placed.start)
            let rank = target.firstMade(from: placed.start)
            let position = target.position(rank)
            guard let comment = placed.comment else {
                // An empty line goes where a comment on a line of its own would.
                let empty = Blank(hasCode: false)
                places.noteStart(empty, at: placed.start)
                target.added.append((position, 2, order, empty))
                continue
            }
            // Where the line is in the code: `nestUsingTerms` asks whether it is inside a block.
            places.noteStart(comment, at: placed.start)
            switch comment.place {
            case .ownLine:
                target.added.append((position, 2, order, comment))
            case .endOfLine:
                if rank < target.made.count, target.made[rank].offset <= placed.end {
                    target.added.append((position + 1, 0, order, comment))
                } else {
                    comment.place = .ownLine
                    target.added.append((position, 2, order, comment))
                }
            case .header:
                if target.owner != nil, rank == 0 {
                    target.added.append((0, 1, order, comment))
                } else if position > 0, target.statements[position - 1] is UsingTerms {
                    target.added.append((position, 1, order, comment))
                } else {
                    comment.place = .ownLine
                    target.added.append((position, 2, order, comment))
                }
            }
        }
        handler.body = root.finished()
    }

    /**
     Notes a comment of the file that is printed, and reports one that
     no compiler stores: see `SourceComment.isAsCompiled`.

     - `slot`: the function whose stored source has the comment.
     */
    func keep(_ comment: SourceComment, in slot: Int) {
        self.commentCount += 1
        if !comment.isAsCompiled {
            self.report(slot, "a comment of the stored source is not one that a compiler stores, and its text could be read as code: it is printed on one line")
        }
    }

    /** Notes each comment of the comments around a declaration: see `keep`. */
    func keep(_ comments: Comments, in slot: Int) {
        for comment in comments.all {
            self.keep(comment, in: slot)
        }
    }
}
