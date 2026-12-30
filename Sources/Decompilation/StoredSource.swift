import AST
import Model

/**
 What the stored source of a script gives to what is rebuilt from its
 code: the comments of the declarations and of the handlers, their
 layout, and the forms of the expressions.
 */
extension Decompiler {
    /**
     Reads the comments around the declarations of a script, or of a
     script object, from its stored source.

     The statements of a script are those of its run handler, and the
     compiler puts that handler last. A comment before one of these
     statements is kept for the function of that handler, which places
     it among its statements (`addComments`).
     */
    func declarationComments(of table: ScriptTable) -> DeclarationComments {
        guard self.options.comments else {
            return DeclarationComments()
        }
        let run = table.functions.last { $0.name.eventCode == "aevtoapp" }
        let comments = DeclarationComments(table.source, runItems: run?.sourceItems ?? [])
        if let run, !comments.beforeStatements.isEmpty {
            comments.run = ObjectIdentifier(run.raw)
            self.statementComments[ObjectIdentifier(run.raw)] = comments.beforeStatements
        }
        return comments
    }

    /**
     The comments that no declaration has taken, once they all have
     taken theirs: those that the run handler did not place, then
     `DeclarationComments.rest`.
     */
    func rest(of comments: DeclarationComments) -> [SourceLine] {
        let unplaced = comments.run.flatMap { self.statementComments.removeValue(forKey: $0) } ?? []
        return unplaced.map { $0.comment.map(SourceLine.comment) ?? .empty } + comments.rest
    }

    /**
     Takes the comments of a handler from those of the declarations
     around it. When the function does not hold the stored source of
     its statements, the one of the declaration is kept for it.
     */
    func takeNote(of function: Function, from comments: DeclarationComments) -> DeclarationComments.Note? {
        let note = comments.take(SourceTag.handler, DeclarationName(function.name))
        if let note, function.source.isNull, !note.body.isNull {
            self.storedBodies[ObjectIdentifier(function.raw)] = note.body
        }
        return note
    }

    /** Gives a handler the comments before it and at the end of its last line, and the word that starts it. */
    func give(_ note: DeclarationComments.Note?, to handler: Handler, in slot: Int) {
        guard let note else {
            return
        }
        handler.comments.before = note.comments.before
        handler.comments.closing = note.comments.closing
        handler.comments.order = note.comments.order
        handler.startsWithTo = note.startsWithTo
        self.keep(note.comments, in: slot)
    }

    /** Gives a script object the comments before it and at the end of its last line. */
    func give(_ note: DeclarationComments.Note?, to object: ScriptObject, in slot: Int) {
        guard let note else {
            return
        }
        object.comments.before = note.comments.before
        object.comments.closing = note.comments.closing
        object.comments.order = note.comments.order
        self.keep(note.comments, in: slot)
    }

    /** Gives a property the comments before it and at the end of its line. */
    func give(_ note: DeclarationComments.Note?, to property: inout Property, in slot: Int) {
        guard let note else {
            return
        }
        property.comments.before = note.comments.before
        property.comments.opening = note.comments.closing
        property.comments.order = note.comments.order
        self.keep(note.comments, in: slot)
    }

    /**
     Gives the `use` lines of a script their comments.

     A `use` line has no name to find it by, so the lines are taken in
     order, in two groups: those that the script keeps as a property
     (`use tools : script "Tools"`), and the others. A group is given
     its comments only when the source has as many lines as the script:
     if not, each comment could go to another line than its own, and
     they are left for the end of the script (`DeclarationComments.rest`).
     */
    func giveUseComments(_ comments: DeclarationComments, to members: inout [Member]) {
        for hasName in [false, true] {
            let name = DeclarationName.use(hasName: hasName)
            let lines = members.indices.filter { members[$0].use.map { !$0.alias.isEmpty == hasName } ?? false }
            guard
                !lines.isEmpty,
                comments.count(SourceTag.use, name) == lines.count
            else {
                continue
            }
            for index in lines {
                guard
                    var use = members[index].use,
                    let note = comments.take(SourceTag.use, name)
                else {
                    continue
                }
                use.comments.before = note.comments.before
                use.comments.opening = note.comments.closing
                use.comments.order = note.comments.order
                self.keep(note.comments, in: 0)
                members[index] = .use(use)
            }
        }
    }

    /**
     Makes a run handler the statements of its script, with no `on run`
     line. It gets the place of the first of these statements in the
     source, and the empty lines before it.
     */
    func makeStatements(_ handler: Handler, _ comments: DeclarationComments) {
        handler.isImplicit = true
        handler.comments.order = comments.firstStatementOrder
        handler.comments.before = Array(repeating: .empty, count: comments.emptyLinesBeforeStatements)
    }

    /**
     True when the declarations of a script, or of a script object, are
     printed with the layout of the source: the empty lines that the
     source has between them, and no other.

     It needs each declaration to have its place in the source, and the
     places to grow from one declaration to the next. So it is false
     without a stored source. It is false too when the tool prints the
     declarations in another order than the source has them:

     ```
     set x to f()            the tool prints the handler first: the statements
                             of a script are its run handler, which comes last
     on f() … end f
     ```

     and when it prints a declaration that the source does not have,
     like the `global` line that it adds. The tool then puts one empty
     line between two declarations, as it does for a run-only script.
     */
    func keepsLayout(_ members: [Member]) -> Bool {
        var last = -1
        var count = 0
        for member in members {
            // A run handler with no statement prints nothing.
            if let handler = member.handler, handler.isImplicit, handler.body.isEmpty {
                continue
            }
            guard
                let order = member.comments.order,
                order > last
            else {
                return false
            }
            last = order
            count += 1
        }
        return count > 0
    }

    /**
     Reads what the file keeps of the source of a handler: see
     `HandlerSource`.

     The function holds the stored source of its statements. For a
     handler of a script object defined in a handler, in a run-only
     script, the source of the object has it (`storedBodies`). A run
     handler also gets the comments before the statements of its
     script (`statementComments`).
     */
    func storedSource(of function: Function) -> HandlerSource {
        let source = function.source.isNull ? self.storedBodies.removeValue(forKey: ObjectIdentifier(function.raw)) ?? .null : function.source
        var found = source.handlerSource
        found.placed += self.statementComments.removeValue(forKey: ObjectIdentifier(function.raw)) ?? []
        return found
    }

    /**
     Puts the comments and the empty lines of the stored source of a
     handler among its statements (see `placeComments`).
     */
    func addComments(_ stored: HandlerSource, to handler: Handler, of function: Function, _ places: inout CodePlaces) {
        if let opening = stored.opening {
            handler.comments.opening = opening
            self.keep(opening, in: function.offset)
        }
        for comment in stored.placed.compactMap(\.comment) {
            self.keep(comment, in: function.offset)
        }
        self.placeComments(stored.placed, forms: stored.forms, in: handler, &places)
    }

    /**
     Gives to the expressions of a handler the form that the stored
     source has for each one (see `ExpressionForm`).

     A record of the stored source has the offsets of its code, and
     its second offset is the one after the instruction that makes the
     expression:

     ```
     0001  PushLiteral 'cobj'        first item of x
     0002  Push1                     record 52, type 1, offsets 1 to 4
     0003  MakeObjectAlias index
     0004  …
     ```

     The value of a `return` statement is different: the record of
     the whole value ends after the `GetData` that reads it, and the
     records inside it end where their code ends.

     ```
     0000  PushVariable x            return x's first item
     0001  PushLiteral 'cobj'        record 110 (`x's …`), type 3, offsets 0 to 5
     0002  Push1                     record 52 (`first item`), type 1, offsets 1 to 4
     0003  MakeObjectAlias index
     0004  GetData
     0005  Return
     ```

     `GetData` makes no expression. So an expression that it reads
     also takes the forms that end after it, when no expression ends
     there.

     One instruction makes one expression, so the offset names the
     expression. Two records of one kind with one offset that say two
     forms are not what a compiler writes: neither is used. Two that
     say the same form are one: `the x's the name` has two records for
     `the` that end at one offset. A form goes only to an expression of
     the kind that it needs, and the printer then uses it only where
     it changes nothing of the code.
     */
    func addForms(_ forms: [(form: ExpressionForm, end: Int)], to made: [(node: any Expr, end: Int, isRead: Bool)]) {
        guard !forms.isEmpty, !made.isEmpty else {
            return
        }
        // The form of each kind at each offset, without the kinds that have two forms there.
        var found: [Int: [Int: ExpressionForm]] = [:]
        var refused: [(end: Int, kind: Int)] = []
        for (form, end) in forms {
            if let other = found[end]?[form.kind], other != form {
                refused.append((end, form.kind))
            }
            found[end, default: [:]][form.kind] = form
        }
        for (end, kind) in refused {
            found[end]?[kind] = nil
        }
        let ends = Set(made.map(\.end))
        for (node, end, isRead) in made {
            var here = found[end] ?? [:]
            if isRead, !ends.contains(end + 1), let after = found[end + 1] {
                here.merge(after) { first, _ in first }
            }
            for form in here.values {
                Self.apply(form, to: node)
            }
        }
    }

    /** For the tests: gives the word `the` to the target of every `set` and `copy`, as `SourceForm.targetArticle` does for one. */
    static func addTargetArticles(_ statements: [any Stmt]) {
        for statement in statements {
            (statement as? SetStmt)?.target?.hasArticle = true
            (statement as? Copy)?.target?.hasArticle = true
            for body in statement.bodies {
                self.addTargetArticles(body)
            }
        }
    }

    /** Notes a form on an expression, when the expression is of the kind that the form needs. */
    static func apply(_ form: ExpressionForm, to node: any Expr) {
        switch form {
        case let .index(spelling):
            if let part = node as? Specifier, part.kind == .index {
                part.indexSpelling = spelling
            }
        case let .every(isPlural):
            if let part = node as? Specifier, part.kind == .every {
                part.isPlural = isPlural
            }
        case let .container(form):
            (node as? Specifier)?.containerForm = form
        case .possessive:
            (node as? Me)?.isPossessive = true
            (node as? It)?.isPossessive = true
        case let .comparison(wording):
            (node as? Binary)?.wording = wording
        case .joinedNot:
            if let test = node as? Unary, test.op == .not {
                test.isJoined = true
            }
        case .article:
            node.hasArticle = true
        }
    }
}
