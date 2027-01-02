import AST
import Bytecode
import Extensions
import Model
import Terminology

/** The `global` and `local` lines of a script, of a script object and of a handler. */
extension Decompiler {
    /**
     Returns the `global` line that a script, or a script object, has
     outside its handlers, or `nil` when it needs none. The script
     objects inside get their own line here too, and the handlers lose
     the names that such a line gives them.

     ```
     global g                      script s
                                       on f() … end f
     script s                      end script
         on f() … end f
     end script                    on helper()
                                       global g
     on helper()                       return g
         return g                  end helper
     end helper
     ```

     `helper` reads `g` with the same instruction in both scripts. What
     differs is the table of `s`: on the left it keeps a link to the
     table around it. The compiler makes that link when something
     inside the script around finds a name there, or further out: a
     property, a script object, or a name declared `global` there. The
     compiler was asked with some fifty small scripts.

     A property or a script object is read with its own instruction
     (`PushParentVariable`), so that use is seen. The value of a
     property of a script object is made when the source is compiled:
     a name in it leaves no instruction, but it can leave what it
     names, and that use is seen too (`propertiesUse`). When a script
     object has the link and no such use explains it, a `global` line
     does.

     The line makes the link only when a handler finds the name
     through it. A handler with its own `global` line does not: on the
     left, `helper` with a line `global g` gives the file of the right.
     So a handler under the line does not get the name again.

     The search of a name goes from the handler to the line, one table
     after the other, and the script objects of each table on that way
     get the link:

     ```
     global g              -- the link of `s` says: here, or further out
     script s
         script u          -- the link of `u` says: in `s`, or further out
             on f()
                 return g
     ```

     So the line is as far out as the links go. `reaching` has the
     names of the lines further out that a handler of this level can
     find: every table between has the link in its script objects, and
     no name of its own for that word. A table whose script objects
     have no link stops them all: under it, a handler keeps its line.

     The names of a new line are globals used inside the script
     objects, or else at this level. A name that the statements of a
     script use as their own variable is left out: the line would turn
     it into the global. A handler keeps such a variable with a
     `local` line. Two kinds of names need none under the line. A
     parameter stays a parameter. The name of a script object that a
     statement makes, `script g` … `end script`, stays a variable of
     its handler, and the compiler refuses `local g` before it.

     - `members`: what was read at this level.
     - `table`: the stored table of this level.
     - `names`: the names of the table: properties, handlers and script
       objects, which are never globals.
     - `reaching`: the names of the `global` lines around, in lowercase.
     */
    func globalsLine(for members: [Member], of table: ScriptTable, names: [String], reaching: Set<String>) -> Member? {
        let objects = members.compactMap(\.object)
        guard table.scriptObjects.isEmpty || self.linksScriptObjects(table) else {
            // Nothing inside finds a name through this table.
            objects.forEach { self.putGlobalsLine(in: $0, reaching: []) }
            return nil
        }
        let own = Set(names.map { $0.lowercased() })
        var here = reaching.subtracting(own)
        var line: Member?
        let level = members.compactMap(\.handler).flatMap { self.globals(of: $0) }
        let inside = objects.flatMap { self.globalsThatReach($0) }
        if
            self.linksScriptObjects(table),
            !self.usesTable(members, distance: 1),
            !self.propertiesUse(table),
            !(level + inside).contains(where: { here.contains($0.lowercased()) })
        {
            // Under the line, a variable of a handler with a name of the line would become the global. A
            // handler keeps such a variable with a `local` line. The statements of a script have no line
            // that was measured: their names stay out of the line.
            let users = self.functions(in: members)
            let kept = users.filter(\.isRunHandler).flatMap { self.variables(of: $0) }
            var excluded = own.union(kept.map { $0.lowercased() })
            func free(_ names: [String]) -> [String] {
                names.filter { excluded.insert($0.lowercased()).inserted }
            }
            var found = free(inside)
            if found.isEmpty {
                found = free(level)
            }
            if !found.isEmpty {
                line = .globals(Declaration(names: found.map { Name($0) }, global: true))
                let declared = Set(found.map { $0.lowercased() })
                here.formUnion(declared)
                for handler in users where !handler.isRunHandler {
                    // A script object that a statement makes stays a variable of its handler under the line.
                    let made = Set(self.scriptStatementNames(in: handler.body).map { $0.lowercased() })
                    let names = self.variables(of: handler).filter { declared.contains($0.lowercased()) && !made.contains($0.lowercased()) }
                    self.declareLocal(names, in: handler)
                }
            }
        }
        if !here.isEmpty {
            for handler in members.compactMap(\.handler) {
                for case let declared as Declaration in handler.body where declared.global {
                    declared.names.removeAll { here.contains($0.text.lowercased()) }
                }
                handler.body.removeAll { ($0 as? Declaration)?.global == true && ($0 as? Declaration)?.names.isEmpty == true }
            }
        }
        objects.forEach { self.putGlobalsLine(in: $0, reaching: here) }
        return line
    }

    /** The variables of a handler, without its parameters: a parameter stays a parameter under a `global` line. */
    func variables(of handler: Handler) -> [String] {
        let parameters = Set(handler.parameters.flatMap(\.names))
        return (self.handlerUse[ObjectIdentifier(handler)]?.locals ?? []).filter { !parameters.contains($0) }
    }

    /**
     The names of the script objects that the statements define:
     `script s` … `end script`. Such a statement makes a variable of
     the handler, also under a line `global s` outside the handlers,
     and the compiler refuses `local s` before it.
     */
    func scriptStatementNames(in statements: [any Stmt]) -> [String] {
        statements.flatMap { statement -> [String] in
            let name = ((statement as? Expression)?.value as? ScriptObject).map { [$0.name.text] } ?? []
            return name + statement.bodies.flatMap { self.scriptStatementNames(in: $0) }
        }
    }

    /**
     Gives a handler a `local` line for `names`, or adds them to the
     one it has. Under a `global` line outside the handlers, this keeps
     a variable of the handler that has a name of that line:

     ```
     global g

     on helper()
         local g
         set g to 1
     end helper
     ```

     A handler that is written before the `global` line needs no
     `local` line, and it compiles to the same code. The file does not
     tell the two sources apart.
     */
    func declareLocal(_ names: [String], in handler: Handler) {
        guard !names.isEmpty else {
            return
        }
        if let line = handler.body.first as? Declaration, !line.global {
            line.names += names.filter { name in !line.names.contains { $0.text.lowercased() == name.lowercased() } }.map { Name($0) }
        } else {
            handler.body.insert(Declaration(names: names.map { Name($0) }, global: false), at: 0)
        }
    }

    /** Puts the `global` line of a script object before its members, when it needs one: see `globalsLine`. */
    func putGlobalsLine(in object: ScriptObject, reaching: Set<String>) {
        guard let (table, names) = self.tableOfObject[ObjectIdentifier(object)] else {
            return
        }
        if let line = self.globalsLine(for: object.members, of: table, names: names, reaching: reaching) {
            object.members.insert(line, at: 0)
            object.keepsLayout = self.keepsLayout(object.members)
        }
    }

    /** True when the script objects of a table have the link to that table. They all have it, or none has. */
    func linksScriptObjects(_ table: ScriptTable) -> Bool {
        table.scriptObjects.contains { $0.raw.children.first?.vector != nil }
    }

    /**
     The names that a handler reads or sets as globals: those of its
     code, and those of its `global` line, which also has the names of
     the script objects that its code defines.
     */
    func globals(of handler: Handler) -> [String] {
        var found = self.handlerUse[ObjectIdentifier(handler)]?.globals ?? []
        for case let line as Declaration in handler.body where line.global {
            // A word is a global only by the line of its handler: it has no part in a line outside.
            found += line.names.map(\.text).filter { line.codes[$0] == nil && !found.contains($0) }
        }
        return found
    }

    /**
     The globals that the handlers of a script object use, and those of
     the script objects inside it, when a line around the object can
     give them the name: see `globalsLine`. A name of a table on the
     way is not one of them: there, the word is that name.
     */
    func globalsThatReach(_ object: ScriptObject) -> [String] {
        guard
            let (table, names) = self.tableOfObject[ObjectIdentifier(object)],
            table.scriptObjects.isEmpty || self.linksScriptObjects(table)
        else {
            return []
        }
        let own = Set(names.map { $0.lowercased() })
        return object.members.flatMap { member -> [String] in
            switch member {
            case let .handler(handler): self.globals(of: handler)
            case let .object(inner): self.globalsThatReach(inner)
            default: []
            }
        }.filter { !own.contains($0.lowercased()) }
    }

    /**
     The handlers of some members and of the script objects in them, at
     any depth, with the handlers of the script objects that their code
     defines.
     */
    func functions(in members: [Member]) -> [Handler] {
        var found: [Handler] = []
        func read(_ members: [Member]) {
            for member in members {
                switch member {
                case let .handler(handler):
                    found.append(handler)
                    search(handler.body)
                case let .object(object):
                    read(object.members)
                default:
                    break
                }
            }
        }
        func search(_ statements: [any Stmt]) {
            for statement in statements {
                if let object = (statement as? Expression)?.value as? ScriptObject {
                    read(object.members)
                }
                statement.bodies.forEach(search)
            }
        }
        read(members)
        return found
    }

    /**
     True when a handler reads or sets a name of the table that is
     `distance` tables up from it: 1 for the handlers of `members`, 2
     for the handlers of the script objects in them, and so on.
     */
    func usesTable(_ members: [Member], distance: Int) -> Bool {
        members.contains { member in
            switch member {
            case let .handler(handler): (self.handlerUse[ObjectIdentifier(handler)]?.parentDepth ?? 0) >= distance
            case let .object(object): self.usesTable(object.members, distance: distance + 1)
            default: false
            }
        }
    }

    /**
     Returns the `global` and `local` lines a handler needs.

     The source says where a name lives, and the compiler picks the
     instruction from that:

     ```
     in a handler                         in the run handler of the script
     x          local   (PushVariable)    x          global  (PushGlobal)
     global x   global  (PushGlobal)      local x    local   (PushVariable)
     ```

     So a name read with the other instruction was declared. Without
     the line, the source would compile to different code.

     In a handler, a local with the name of a property of the script, or
     of a variable of a handler around it, was declared too: without
     `local x`, the name is the property.

     A parameter, the variable of a `repeat` and the variables of
     `on error` are local everywhere, with no line. So is the name of a
     script object made by a statement, `script s` … `end script`: with
     a `local s` line the compiler refuses the script.

     A word that names a property is one more case. Alone, it is the
     property of `it`, in a handler and in the run handler:

     ```
     set name to x            PushIt, PushLiteral 'pnam', MakeObjectAlias, SetData
     local name               PopVariable
     set name to x
     global name              PopGlobal 'pnam'
     set name to x
     ```

     So a variable named by a code that is no parameter and no variable
     of a `repeat` or of `on error` was in a `local` line. A code read
     as a global was in a `global` line of this handler, but for the
     thirteen globals of the language (see `languageGlobals`). A
     `global` line outside the handlers does not do it: the name stays
     the property. So the run handler that has such a line is printed
     as `on run` (see `canBeStatements`).

     The variable of a `repeat` or of `on error` that a word names can
     be in a `local` line too. Before its statement the word is still
     the property, so a variable that the code sets or reads before was
     declared:

     ```
     local name
     set name to 1               PopVariable 1
     repeat with name in x       RepeatInCollection 1
     ```

     The `global` line also has the globals of the script objects
     defined in the handler, when their line was written here or
     further out (`State.liftedGlobals`): see `globalLine`.

     The `local` line also gives the variables their places. The
     function keeps its variables in a table: the parameters, then each
     other name at the place the compiler gave it. A `local` line
     gives places to its names where it stands, in its order. Without
     a line, a name gets the next place at its first use, in the order
     of the code (see `firstUses`):

     ```
     on f()                 table        on f()                 table
         set x to 1         x, a             local a, b         a, b, x
         set a to 2                          set x to 1
     end f                               end f
     ```

     So a name that no instruction uses, or one that is not at the
     place of its first use, was in a `local` line. One line at the
     start of the handler, with the names of the table in their order,
     makes the same table: the compiler was asked. It stops before the
     last names that are at the place of their first use. The line of
     the source can be in another place, and can have fewer names: the
     code does not say.

     - `firstUses`: the variables in the order of their first use, or
       `nil` when the places are not looked at.
     - `usedFirst`: the variables that the code sets or reads before
       the statement that names them, if one does (see `usedFirst`).
     */
    func declarations(of handler: Handler, _ state: State, isTopLevelRun: Bool, firstUses: [Int]? = nil, usedFirst: Set<Int> = []) -> [any Stmt] {
        let parameters = Set(handler.parameters.flatMap(\.names))
        var bound = parameters
        var objects: Set<String> = []
        func collect(_ statements: [any Stmt]) {
            for statement in statements {
                if let node = statement as? Repeat {
                    bound.insert(node.variable.text)
                }
                if let node = statement as? Try {
                    bound.formUnion(node.names)
                }
                if let object = (statement as? Expression)?.value as? ScriptObject {
                    bound.insert(object.name.text)
                    objects.insert(object.name.text)
                }
                statement.bodies.forEach(collect)
            }
        }
        collect(handler.body)
        // The variables that a word names, under the name that the tool gives them.
        var codes: [String: Code4] = [:]
        var declared: Set<String> = []
        for index in state.function.variables.indices {
            codes[state.variable(index)] = state.variableCode(index)
            if usedFirst.contains(index) {
                declared.insert(state.variable(index))
            }
        }
        /** True for a name that is a local only with a line. */
        func needsLine(_ name: String) -> Bool {
            if let code = codes[name] {
                // In the code that makes a script object, such a variable is a property of the object.
                if state.isInitializer || languageGlobals.contains(code) || parameters.contains(name) || objects.contains(name) {
                    return false
                }
                return !bound.contains(name) || declared.contains(name)
            }
            return !bound.contains(name) && (isTopLevelRun || state.parentScopes.contains { $0.contains(name) })
        }
        var locals = state.localNames.filter(needsLine)
        if let firstUses, let ordered = self.localLine(of: state, firstUses: firstUses, with: locals, needsLine: needsLine, objects: objects) {
            locals = ordered
        }
        // In the run handler of the script, a name of this code is a global by itself, but not yet for a script
        // object defined before the code uses it: the globals of such objects have their line.
        var globals = isTopLevelRun ? state.liftedGlobals : state.globalNames + state.liftedGlobals.filter { !state.globalNames.contains($0) }
        for code in state.wordGlobals {
            let name = Variable.key(for: code)
            globals.append(name)
            codes[name] = code
        }
        func line(_ names: [String], global: Bool) -> [any Stmt] {
            let line = Declaration(names: names.map { Name($0) }, global: global)
            line.codes = codes.filter { names.contains($0.key) }
            return names.isEmpty ? [] : [line]
        }
        return line(locals, global: false) + line(globals, global: true)
    }

    /**
     The variables of a function in the order the compiler gives them
     their places when no `local` line does: the order of their first
     use in the code.

     ```
     set b to a & c              a, c, b      PushVariable a, PushVariable c, Concatenate, PopVariable b
     error a number b            b, a
     repeat with i from a to b   a, b, i
     on error e number n         e, n         at `HandleError`, which names them
     ```
     */
    func firstUses(of function: Function, _ instructions: [Instruction]) -> [Int] {
        var order: [Int] = []
        var seen: Set<Int> = []
        func use(_ index: Int) {
            if seen.insert(index).inserted {
                order.append(index)
            }
        }
        let stored = function.variables.map { $0.variableName?.text.lowercased() }
        for instruction in instructions {
            switch instruction.opcode {
            case let .pushVariable(index), let .popVariable(index), let .repeatInCollection(index), let .repeatInRange(index):
                use(index)
            case .handleError:
                // The names of the line get their places together: the order among them is not looked at.
                self.errorNames(instruction, of: function).compactMap { stored.firstIndex(of: $0.lowercased()) }.sorted().forEach(use)
            default:
                break
            }
        }
        return order
    }

    /**
     The variables of a function that the code sets or reads before
     the instruction of a `repeat` or of `on error` that names them, or
     with no such instruction at all.
     */
    func usedFirst(of function: Function, _ instructions: [Instruction]) -> Set<Int> {
        var plain: Set<Int> = []
        var seen: Set<Int> = []
        let stored = function.variables.map { $0.variableName?.text.lowercased() }
        for instruction in instructions {
            switch instruction.opcode {
            case let .pushVariable(index), let .popVariable(index):
                if seen.insert(index).inserted {
                    plain.insert(index)
                }
            case let .repeatInCollection(index), let .repeatInRange(index):
                seen.insert(index)
            case .handleError:
                seen.formUnion(self.errorNames(instruction, of: function).compactMap { stored.firstIndex(of: $0.lowercased()) })
            default:
                break
            }
        }
        return plain
    }

    /**
     The names of the `local` line that gives the variables of a
     handler the places they have in the table of its function, or
     `nil` when the line with the names of `locals` does it already.
     See `declarations`.

     - `locals`: the names that are local only with a line, in the
       order of their first use.
     - `objects`: the names of the script objects that the handler
       defines by a statement. No line can have them.
     */
    func localLine(of state: State, firstUses: [Int], with locals: [String], needsLine: (String) -> Bool, objects: Set<String>) -> [String]? {
        let function = state.function
        let count = function.variables.count
        let first = min(StoredParameters(function).nameCount, count)
        guard first < count, state.variables.count == count else {
            return nil
        }
        let table = Array(first ..< count)
        let uses = firstUses.filter { $0 >= first && $0 < count }
        // The places that a line at the start of the handler gives: its names, then the others at their first use.
        func places(with line: [Int]) -> [Int] {
            line + uses.filter { !line.contains($0) }
        }
        let known = locals.compactMap { name in table.first { state.variables[$0] == name } }
        if known.count == locals.count, places(with: known) == table {
            return nil
        }
        // The last names that need no line: each one is used, after the one before it.
        var rank: [Int: Int] = [:]
        for (position, index) in uses.enumerated() {
            rank[index] = position
        }
        var end = count
        while end > first, let position = rank[end - 1], !needsLine(state.variables[end - 1]) {
            if end < count, let next = rank[end], position > next {
                break
            }
            end -= 1
        }
        let line = Array(first ..< end)
        // A name that the tool made is in no line, and neither is a global of the language (a parameter
        // can have its name: `on f(quote)`), nor the name of a script object.
        func canBeInLine(_ index: Int) -> Bool {
            if let code = state.variableCode(index) {
                return !languageGlobals.contains(code)
            }
            return function.variables[index].bytes != nil
        }
        guard
            !line.isEmpty,
            line.allSatisfy({ canBeInLine($0) && !objects.contains(state.variables[$0]) }),
            places(with: line) == table
        else {
            return nil
        }
        return line.map { state.variables[$0] }
    }

    /**
     Puts the `global` line of the names that a script object defined
     in a handler uses where the source had it.

     A name is the same global wherever its line is, so the code does
     not tell. The class of the functions does. The compiler stores a
     function with the class 17, not 16, when a function inside it uses
     a name of its scope, or of a scope further out: one of its
     variables, or a global whose line is there. For a global:

     ```
     on t()                   17       on t()                    16
         global g                          script s              16, the function that makes `s`
         script s             16               global g
             property c : g                    property c : g
     ```

     The compiler was asked with some twenty small scripts. So the
     line of the names that a function uses is in the farthest of the
     functions around it that have the class 17, one after the other,
     and in the function itself when the one around it has the class
     16. For the function that makes a script object, the line is in
     the object, before its properties.

     A function can have the class 17 for a variable that is used
     inside it, and not for the global. The line is then not moved
     into a function that has a variable of that name: there it would
     make the variable a global. Where the line is printed, the source
     compiles to the same file in both cases.

     - `object`: the script object, with its members.
     - `globals`: the names of the lines of the function that makes it
       and, when that one has the class 17, of the handlers of the
       object.
     - `enclosing`: the state of the code that defines the object.
     */
    func globalLine(of object: ScriptObject, _ globals: [String], in enclosing: State?) {
        guard !globals.isEmpty else {
            return
        }
        var here = globals
        if let enclosing, enclosing.function.holdsGlobalLinesOfInnerFunctions {
            // A name that is a variable of the code around is no global there: its line stays in the object.
            let own = Set(enclosing.variables.map { $0.lowercased() })
            here = globals.filter { own.contains($0.lowercased()) }
            for name in globals where !own.contains(name.lowercased()) && !enclosing.liftedGlobals.contains(name) {
                enclosing.liftedGlobals.append(name)
            }
        }
        guard !here.isEmpty else {
            return
        }
        let lines = Handler(name: "", isRunHandler: true)
        lines.isImplicit = true
        lines.body = [Declaration(names: here.map { Name($0) }, global: true)]
        object.members.insert(.handler(lines), at: 0)
    }

    /**
     Removes the names of the `global` lines of a handler, and returns
     them. A name of `kept` stays in the handler: it is a variable of
     the function around, where the line would make it a global.
     */
    func takeGlobalLines(of handler: Handler, keeping kept: [String]) -> [String] {
        let own = Set(kept.map { $0.lowercased() })
        var taken: [String] = []
        for case let line as Declaration in handler.body where line.global {
            taken += line.names.filter { !own.contains($0.text.lowercased()) }.map(\.text)
            line.names.removeAll { !own.contains($0.text.lowercased()) }
        }
        handler.body.removeAll { ($0 as? Declaration)?.global == true && ($0 as? Declaration)?.names.isEmpty == true }
        return taken
    }
}
