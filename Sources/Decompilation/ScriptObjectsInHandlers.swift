import AST
import Extensions
import FAS
import Model

/** The script objects defined inside a handler. */
extension Decompiler {
    /**
     Rebuilds a script object defined inside a handler (`DefineActor`).

     `raw` is the initializer of the object, a function that answers the
     event `ascr` `init`:

     ```
     its variables    the properties of the object, by name or by code
     its code         gives each property its value, and the parent
     its literals     the handlers of the object
     ```

     A problem in one of them is recorded as a diagnostic.

     The initializer is a value of the file like any other, so a
     damaged file can make it hold itself, or hold the same one many
     times at each level:

     ```
     initializer ── literal ──▶ the same initializer
     ```

     One that is being rebuilt already is not entered again, and no
     more than `maximumScriptObjectsInHandlers` are rebuilt for one
     script. The object is then printed empty, with a diagnostic.

     Code can also make one object many times. Its code is read and
     printed the first time only: see `takeCode`. After it, the
     object is printed with one line, which says that its code is
     printed above.
     */
    func actor(_ raw: Vector, _ name: Name?, _ parentScopes: [NameScope], in enclosing: State? = nil, source: Value = .null) -> ScriptObject {
        // Without a name from the handler, the name of the initializer is used.
        // A script object can have no name at all: `script … end script`.
        guard let initializer = Function(offset: 2, vector: raw) else {
            return ScriptObject(name: name ?? "")
        }
        let object = ScriptObject(name: name ?? initializer.name.identifier(or: ""))
        guard self.actorsBeingRebuilt.insert(ObjectIdentifier(raw)).inserted else {
            self.report(initializer.offset, "a script object is defined inside itself: it is printed empty")
            return object
        }
        defer { self.actorsBeingRebuilt.remove(ObjectIdentifier(raw)) }
        guard
            self.actorBudget > 0,
            self.actorsBeingRebuilt.count <= maximumScriptObjectDepth
        else {
            if !self.reportedActorLimit {
                self.reportedActorLimit = true
                self.report(
                    initializer.offset,
                    "more than \(maximumScriptObjectsInHandlers) script objects are defined in handlers, or more than "
                        + "\(maximumScriptObjectDepth) inside one another: the others are printed empty",
                )
            }
            return object
        }
        self.actorBudget -= 1
        // An object whose code was read before: the code is in the source already.
        if self.wasRead(initializer.code) {
            self.reportRepeatedCode(at: initializer.offset)
            let note = Handler(name: "", isRunHandler: true)
            note.isImplicit = true
            note.body = [Comment(text: printedAboveObjectNote)]
            object.members.append(.handler(note))
            return object
        }
        let comments = self.options.comments ? DeclarationComments(source) : DeclarationComments()
        object.comments.opening = comments.opening
        defer {
            object.comments.inside = comments.rest
            self.keep(object.comments, in: initializer.offset)
            object.keepsLayout = self.keepsLayout(object.members)
        }
        var names = initializer.variables.enumerated().map { $0.element.variableIdentifier(or: "var_\($0.offset)").text }
        // The literals that the initializer defines as handlers, or `nil` when it could not be read to its end.
        var defined: [Int]?
        // The names of the `global` lines to place: see `globalLine`.
        var globals: [String] = []
        // Where the initializer defines each handler, by its literal: see `MemberCode`.
        var definitions: [Int: Range<Int>] = [:]
        do {
            let handler = try function(initializer, parentScopes, isInitializer: true)
            // The names that the statements were made with: two variables of one name are printed as two (see `distinctNames`).
            names = self.handlerUse[ObjectIdentifier(handler)]?.locals ?? names
            // All of the code of the initializer is the object: see `SourceFormatter.notingInitializer`.
            if let code = handler.code, code.size > 0 {
                object.initializer = MemberCode(offset: code.offset, range: 0 ..< code.size)
            }
            definitions = self.initializerDefinitionCode.removeValue(forKey: ObjectIdentifier(raw)) ?? [:]
            globals = self.addMembers(handler, to: object, of: initializer, names: names)
            // The properties and the script objects of the object take their comments, by their names.
            object.members = object.members.map { member in
                switch member {
                case var .property(property) where property.keyword == nil:
                    self.give(comments.take(SourceTag.property, DeclarationName(word: property.name.text)), to: &property, in: initializer.offset)
                    return .property(property)
                case let .object(inner):
                    self.give(comments.take(SourceTag.scriptObject, DeclarationName(word: inner.name.text)), to: inner, in: initializer.offset)
                    return member
                default:
                    return member
                }
            }
            defined = self.initializerDefinitions.removeValue(forKey: ObjectIdentifier(raw))
        } catch {
            self.report(initializer.offset, error.message)
        }
        let scopes = [NameScope(names, codes: zip(names, initializer.variables).map { $1.printedCode(as: $0) })] + parentScopes
        // Every function among the literals, when the initializer could not be read.
        let indexes = defined ?? initializer.literals.indices.filter { index in
            initializer.literals[index].vector.flatMap { Function(offset: index, vector: $0) }.map { $0.name.eventCode != "ascrinit" } ?? false
        }
        var printed: [String: Handler] = [:]
        var seen: Set<Int> = []
        for index in indexes where seen.insert(index).inserted {
            guard
                let procedureRaw = initializer.literal(index)?.vector,
                let procedure = Function(offset: index, vector: procedureRaw)
            else {
                continue
            }
            do {
                let note = self.takeNote(of: procedure, from: comments)
                let handler = try self.function(procedure, scopes)
                self.give(note, to: handler, in: index)
                // The system keeps one handler for a name: the one defined last.
                let key = handler.name.text.lowercased()
                if let earlier = printed[key] {
                    earlier.body.insert(Comment(text: "replaced when the script object is made: the handler of this name printed after it is defined later"), at: 0)
                    self.report(initializer.offset, "a script object defines the handler \(handler.name.text.quoted) twice: the system keeps the one defined last")
                }
                printed[key] = handler
                // The instruction of the initializer that defines the handler.
                if let offset = initializer.codeOffset, let range = definitions[index] {
                    handler.definition = MemberCode(offset: offset, range: range)
                }
                // The line of a handler is in the object, or further out, when the function that makes the object says so.
                if initializer.holdsGlobalLinesOfInnerFunctions {
                    globals += self.takeGlobalLines(of: handler, keeping: names).filter { !globals.contains($0) }
                }
                object.members.append(.handler(handler))
                object.members.append(contentsOf: self.takeHandlersDefinedAtRunTime())
            } catch {
                self.report(index, error.message)
            }
        }
        self.globalLine(of: object, globals, in: enclosing)
        return object
    }

    /**
     Reads the statements of the initializer of a script object into
     its properties and its script objects:

     ```
     script inner … end script     a script object defined inside this one
     set parent to x               property parent : x     (see `State.defineProperty`)
     set q to 2                    property q : 2
     set name to "n"               property name : "n"     (the variable is named by a code)
     ```

     `names` holds the names of the variables of the initializer, as
     the statements use them. `handler` is the initializer as
     `function` rebuilt it.

     The compiler writes nothing else in an initializer. A file changed
     by hand can: the system runs the initializer like any function,
     when the script object is defined. Such statements are not
     properties, and the script object has no place for them in its
     source. They are printed in it under a comment, and reported:

     ```
     script helper
         property x : 1

         -- what follows runs when the script object is defined: …
         do shell script "…"
     end script
     ```

     The `local` and `global` lines that `function` made for the
     initializer are printed with such statements. With none of them,
     the lines are nothing to report. A property needs no `local` line
     (`property v : v` takes the `v` of the handler around), so that
     one is left out. A `global` line is kept: without it, the name in
     the value of a property would be a variable of the handler
     around, and the source would compile to other code. Its names are
     returned, and `globalLine` puts the line where the source had it.

     - Returns: the names of the `global` lines that are not printed
       with statements.
     */
    private func addMembers(_ handler: Handler, to object: ScriptObject, of initializer: Function, names: [String]) -> [String] {
        // A property named with a word of the language, like `size`, is a
        // variable whose name is stored as a code.
        var keywords: [String: Keyword] = [:]
        for (name, value) in zip(names, initializer.variables) {
            keywords[name] = value.propertyKeyword
        }
        // What is not the value of a property: see above.
        var others: [any Stmt] = []
        /** The instructions of a statement of the initializer: see `MemberCode`. */
        func code(of statement: any Stmt) -> MemberCode? {
            handler.code.flatMap { code in code.range(of: statement).map { MemberCode(offset: code.offset, range: $0) } }
        }
        /** Adds a property, which a statement of the initializer gives its value. */
        func add(_ property: Property, from statement: any Stmt) {
            var property = property
            property.code = code(of: statement)
            object.members.append(.property(property))
        }
        for statement in handler.body {
            if let nested = (statement as? Expression)?.value as? ScriptObject {
                nested.definition = code(of: statement)
                object.members.append(.object(nested))
                continue
            }
            if statement is Blank {
                continue
            }
            guard let set = statement as? SetStmt else {
                others.append(statement)
                continue
            }
            if let keyword = set.target as? Keyword {
                add(Property(keyword: keyword, value: set.value), from: statement)
                continue
            }
            // A property is a variable of the initializer. Another name is a variable from outside.
            guard
                let variable = set.target as? Variable,
                names.contains(variable.name.text)
            else {
                others.append(statement)
                continue
            }
            if let keyword = keywords[variable.name.text] {
                add(Property(keyword: keyword, value: set.value), from: statement)
                continue
            }
            add(Property(name: variable.name, value: set.value), from: statement)
        }
        // The lines `local` and `global` go with statements that run: see above.
        let runs = others.contains { !($0 is Comment) && !($0 is Declaration) }
        var globals: [String] = []
        if !runs {
            let lines = others.compactMap { $0 as? Declaration }.filter(\.global)
            let codes = lines.reduce(into: [String: Code4]()) { $0.merge($1.codes) { first, _ in first } }
            globals = lines.flatMap(\.names).map(\.text).filter { codes[$0] == nil }
            // A word is a global for the values of the properties only under a line of the object
            // itself (see `declarations`): the place of that line is not looked for.
            let words = lines.flatMap(\.names).filter { codes[$0.text] != nil }
            if !words.isEmpty {
                let line = Declaration(names: words, global: true)
                line.codes = codes
                object.members.insert(.globals(line), at: 0)
            }
            others.removeAll { $0 is Declaration }
        }
        // A comment alone is a mark of the tool: it is kept, and it is nothing to report.
        guard !others.isEmpty else {
            return globals
        }
        let code = Handler(name: "", isRunHandler: true)
        code.isImplicit = true
        // What a pass must not take for known in the initializer, it must not take for known here.
        code.isUnstructured = handler.isUnstructured
        code.body = others
        if runs {
            code.body.insert(Comment(text: definitionCodeMark), at: 0)
            self.report(initializer.offset, "the code that makes the script object \(object.name.text.quoted) does more than give its properties their values: it is printed in the object, under a comment")
        }
        object.members.append(.handler(code))
        return globals
    }
}
