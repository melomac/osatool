import AST
import Extensions
import FAS
import Model

/**
 The entries of a script table: the `use` lines, the properties and the
 script objects of a script.
 */
extension Decompiler {
    /**
     Rebuilds the functions that were met as values, to print them
     after the handler, or the property, that holds them.

     A handler is a value: the code can keep it, pass it and call it.
     The compiler names a handler of the script for that
     (`set f to helper`). A file changed by hand can hold the function
     itself as a literal, in no table of the script. Only its name was
     printed, as a text, and its code was nowhere:

     ```
     PushLiteral 3      literal 3 is a function named "helper"
     ```

     So it is printed as a handler, the value is printed as
     `«handler helper»`, and that is reported.

     - `slot`: the entry or the function that holds the value.
     */
    func printHeldHandlers(in slot: Int) {
        let held = self.literalPath.heldFunctions
        self.literalPath.heldFunctions = []
        for vector in held {
            // A function that is held in two places is printed once.
            guard
                self.rebuiltAtRunTime.insert(ObjectIdentifier(vector)).inserted,
                let procedure = Function(offset: slot, vector: vector)
            else {
                continue
            }
            let name = procedure.name.functionName(self.options.terms).name
            let message = "the handler \(name.quoted) is held as a value, and no table of the script has it"
            guard
                self.runTimeDefinitionDepth < maximumScriptObjectDepth,
                self.rebuiltAtRunTime.count <= maximumScriptObjectsInHandlers
            else {
                self.report(slot, "\(message); too many handlers are held this way, and this one is not printed")
                continue
            }
            self.report(slot, "\(message): it is printed after what holds it")
            self.runTimeDefinitionDepth += 1
            defer { self.runTimeDefinitionDepth -= 1 }
            do {
                let handler = try self.function(procedure, [])
                handler.body.insert(Comment(text: "held as a value, printed as «handler \(name.marked())»: no table of the script has this handler"), at: 0)
                self.handlersDefinedAtRunTime.append(handler)
            } catch {
                self.report(slot, error.message)
            }
        }
    }

    /**
     Reads one entry of the script table that is a plain value.

     The name of the entry tells what it is:

     - a plain identifier: a property, or `use Alias : script "Name"` when
       the value is a script library;
     - the code `pimr`: the list of `use` imports (read before, by `run`);
     - the code `pare`: `property parent : …`;
     - any other code: a property named with a word of the language or
       of an application, such as `property size : 3`.
     */
    func rootValue(_ entry: Entry, _ comments: DeclarationComments) {
        guard
            let nameValue = entry.name,
            !nameValue.isConstant("pimr"),
            var property = self.property(entry, of: self.script.table)
        else {
            return
        }
        if property.keyword == nil, !nameValue.isConstant("pare"), let library = property.value as? ScriptLibrary {
            // The line was read from the list of imports, where it has its place among the other
            // lines and its version. The entry gives the name: both hold the same block for the
            // name of the library.
            if
                let descriptor = entry.value.vector.flatMap({ $0.children.count > 1 ? $0.children[1].vector : nil }),
                descriptor.children.count > 3,
                let block = descriptor.children[3].node,
                let index = self.libraryLines[ObjectIdentifier(block)],
                case var .use(line) = self.output.members[index],
                line.alias.isEmpty
            {
                line.alias = property.name
                // The line is stored in two places: its item of the list of imports, and this entry.
                line.stored += property.stored
                // The lines of the list come first. A line whose entry is after a property is printed
                // after it, as the source has it: the entries are in the order of the source.
                if self.output.members[(index + 1)...].contains(where: { $0.use == nil }) {
                    self.output.members.remove(at: index)
                    self.output.members.append(.use(line))
                    self.libraryLines = self.libraryLines.mapValues { $0 > index ? $0 - 1 : $0 }
                    self.libraryLines[ObjectIdentifier(block)] = self.output.members.count - 1
                } else {
                    self.output.members[index] = .use(line)
                }
                return
            }
            var line = Use(name: library.name, alias: property.name)
            line.stored = property.stored
            self.output.members.append(.use(line))
            return
        }
        self.give(comments.take(SourceTag.property, DeclarationName(nameValue)), to: &property, in: entry.offset)
        self.output.members.append(.property(property))
    }

    /**
     True for a run handler that can be printed as statements among
     the declarations of its script, with no `on run` line.

     The two ways to write it compile to the same code when the handler
     is the last declaration: the compiler puts the statements of a
     script after everything else. The compiler was asked, for a script
     and for a script object. A run handler with parameters has its
     line. So has one that defines a script object by a statement:
     among declarations, `script s` … `end script` is an object of the
     script itself, which no statement makes.

     Nothing in the code says which way the source has. The statements
     of the script itself are printed as statements, and those of a
     script object in `on run` … `end run`. The stored source of an
     editable script says what was written (`DeclarationComments`).

     The statements are printed last, like the handler. So a `global`
     line that the tool adds for them stays their own: among the
     declarations of a script object, such a line counts for what
     follows it, and nothing follows these statements. The compiler was
     asked for that too.

     One more case has its line: a `using terms from` block that is a
     statement of the handler itself. Among the statements of a script
     such a block leaves nothing in the code, and in `on run` it leaves
     its mark (see `State.usingTerms`). So the mark there says that the
     source has the line.

     The same holds for an empty last line. Before `end run` it is the
     last line of a block, and the compiler writes code for it. After
     the statements of a script it is no line of a block, and it has no
     code. The compiler was asked:

     ```
     on run                       f()
         f()
                                                  an empty line in both
     end run

     …, StoreResult, GetResult, Return            …, Return
     ```
     */
    func canBeStatements(_ handler: Handler, at entry: Entry, of table: ScriptTable) -> Bool {
        let definesObject = handler.body.contains { ($0 as? Expression)?.value is ScriptObject }
        let hasBlock = handler.body.contains { $0 is UsingTerms }
        let endsWithEmptyLine = (handler.body.last as? Blank)?.hasCode == true
        // `global name` makes the word a global only inside a handler: see `declarations`.
        let hasWordGlobal = handler.body.contains { ($0 as? Declaration).map { $0.global && !$0.codes.isEmpty } == true }
        return handler.isRunHandler && handler.parameters.isEmpty && entry.offset == table.entries.last?.offset && !definesObject && !hasBlock
            && !endsWithEmptyLine && !hasWordGlobal
    }

    /**
     Rebuilds a script object found by `Model.normalize`, with the script
     objects defined inside it.

     An entry of the table is one of:

     ```
     a function                 → a handler
     script objects             → script objects inside this one
     named with the code 'pare' → property parent : …
     named with another code    → a property named with a keyword
     anything else              → a property
     ```

     `parentScopes` holds the names of the tables around this one, the
     nearest first. A handler reaches them with `PushParentVariable`.

     A problem in a handler is recorded as a diagnostic and the handler
     is left out.

     The object keeps where the file stores it: its block, and the slot
     of its name when an entry of the table around holds it alone
     (`ScriptObject.block`).
     */
    func scriptObject(_ table: ScriptTable, _ parentScopes: [NameScope]) -> ScriptObject {
        let object = ScriptObject(name: table.name.identifier(or: unnamedScriptObject))
        object.block = table.wrapper?.place
        let scope = NameScope(table.names.enumerated().map { $0.element.identifier(or: "var_\($0.offset)") })
        let scopes = [scope] + parentScopes
        let comments = self.declarationComments(of: table)
        object.comments.opening = comments.opening
        self.tableOfObject[ObjectIdentifier(object)] = (table, scope.names)
        defer {
            object.comments.inside = self.rest(of: comments)
            self.keep(object.comments, in: table.entryOffset)
            object.keepsLayout = self.keepsLayout(object.members)
        }
        for child in table.parentObjects {
            object.members.append(.object(self.scriptObject(child, scopes)))
        }
        for entry in table.entries {
            switch entry.kind {
            case .value:
                if var property = self.property(entry, of: table) {
                    self.give(comments.take(SourceTag.property, DeclarationName(entry.name)), to: &property, in: entry.offset)
                    object.members.append(.property(property))
                }
                object.members.append(contentsOf: self.takeHandlersDefinedAtRunTime())
            case let .scriptObjects(tables):
                for child in tables {
                    let node = self.scriptObject(child, scopes)
                    // The name of an entry that holds a list of objects is the name of no one of them.
                    if tables.count == 1, let slot = self.nameSlot(of: entry, in: table) {
                        node.stored = [slot]
                    }
                    self.give(comments.take(SourceTag.scriptObject, DeclarationName(child.name)), to: node, in: child.entryOffset)
                    object.members.append(.object(node))
                }
            case let .function(function):
                do {
                    let note = self.takeNote(of: function, from: comments)
                    let handler = try self.function(function, scopes)
                    self.give(note, to: handler, in: function.offset)
                    self.nameAfterEntry(handler, entry, function)
                    // In a script object the run handler is printed as `on run` … `end run`, but when
                    // the source of the object is kept and writes it as statements.
                    if self.canBeStatements(handler, at: entry, of: table), note == nil, comments.hasStatements {
                        self.makeStatements(handler, comments)
                    }
                    object.members.append(.handler(handler))
                    object.members.append(contentsOf: self.takeHandlersDefinedAtRunTime())
                } catch {
                    self.report(function.offset, "\(table.path): \(error.message)")
                }
            }
        }
        return object
    }

    /**
     Gives a handler the name of its entry, when that is not the name
     the handler has for itself.

     The compiler stores the same name twice, in the table and in the
     handler. A call finds a handler by the name of the table. A file in
     which the two names differ was changed after it was compiled, so
     the handler is printed under the name that calls use, and the other
     name is reported.
     */
    func nameAfterEntry(_ handler: Handler, _ entry: Entry, _ function: Function) {
        guard
            let stored = entry.name?.bytes,
            let own = function.name.bytes,
            stored != own
        else {
            return
        }
        let name = String(decoding: stored, as: UTF8.self)
        self.report(function.offset, "the handler stored as \(name.quoted) names itself \(String(decoding: own, as: UTF8.self).quoted)")
        if name.isName {
            handler.name = name
        }
    }

    /**
     True when a property of a script object inside `table`, at any
     depth, holds a script object, a handler, a list, a record or a
     text that `table`, or a table around it, has under a name.

     ```
     script Shape … end script          on helper() … end helper

     script Square                      script Holder
         property parent : Shape            property action : helper
     end script                         end script
     ```

     The compiler makes the value of such a property when it compiles
     the source. No instruction reads the name. But the file stores
     what the name gave once, and both places hold that one stored
     object. So the same object in the two places says that one was
     written with the name of the other.

     The order tells which one. A value can only name what is declared
     before it, so the property of the script object used the name
     when the other place comes first: before the script object in
     `table`, or before the entry that leads to `table` in a table
     around it. In the other order, the script around named something
     of the script object, and that makes no link.

     A list, a record or a text of a property is counted in the same
     way: `property sides : base`, where `base` is `{3, 4}`, holds the
     stored list of `base`, and the tool prints the name there (see
     `LiteralPath.heldName`). So is what a list or a record holds, on
     both sides: `property sides : {base, 1}` uses the name `base`, and
     `property side : item 1 of base` uses it too. A number leaves
     nothing at all: the tool prints the value, and only the `global`
     line then makes the link again.
     */
    func propertiesUse(_ table: ScriptTable) -> Bool {
        // A script object, a handler, a list, a record or a text: what the tool prints by a name as the value of a property.
        func named(_ value: Value) -> ObjectIdentifier? {
            guard let vector = value.vector, value.isTypedFunctionVector || (vector.hasType && vector.type == 15) else {
                return LiteralPath.sharedObject(value)
            }
            return ObjectIdentifier(vector)
        }
        // The value, and what is inside a list or a record, at any depth: `{base, 1}` holds `base`.
        func inside(_ value: Value) -> [ObjectIdentifier] {
            var found: [ObjectIdentifier] = []
            var seen: Set<ObjectIdentifier> = []
            var pending = [value]
            while let next = pending.popLast() {
                guard let object = named(next), seen.insert(object).inserted else {
                    continue
                }
                found.append(object)
                pending.append(contentsOf: LiteralPath.parts(of: next).map(\.part))
            }
            return found
        }
        // What an entry gives under its name. For a list, a record or a text, the tool writes the name
        // alone only when it is a word of the author, and the parts are named from it: see
        // `LiteralPath.heldName`.
        func given(_ entry: Entry) -> [ObjectIdentifier] {
            if LiteralPath.sharedObject(entry.value) == nil {
                return named(entry.value).map { [$0] } ?? []
            }
            return entry.name?.propertyKeyword == nil && self.holdable(entry) != nil ? inside(entry.value) : []
        }
        // What the tables around this one have under a name, before the entry that leads to this table.
        var around: Set<ObjectIdentifier> = []
        var entered: Set<ObjectIdentifier> = [ObjectIdentifier(table)]
        var inner = table
        while let outer = self.tableAround[ObjectIdentifier(inner)], entered.insert(ObjectIdentifier(outer)).inserted {
            around.formUnion(outer.entries.filter { $0.offset < inner.entryOffset }.flatMap(given))
            inner = outer
        }
        // What this table has under a name, and the first entry that holds it.
        var first: [ObjectIdentifier: Int] = [:]
        for entry in table.entries {
            for value in given(entry) where first[value] == nil {
                first[value] = entry.offset
            }
        }
        for child in table.scriptObjects {
            // The script object, and the script objects inside it at any depth.
            var pending = [child]
            while let object = pending.popLast() {
                guard entered.insert(ObjectIdentifier(object)).inserted else {
                    continue
                }
                let hasParent = object.names.contains { $0.isConstant("pare") }
                let held = object.entries.filter(\.kind.isValue).map(\.value) + (hasParent ? [object.parent ?? .null] : [])
                for value in held.flatMap(inside) where around.contains(value) || first[value].map({ $0 < child.entryOffset }) == true {
                    return true
                }
                pending.append(contentsOf: object.scriptObjects)
            }
        }
        return false
    }

    /**
     The list, the record or the text of a property that another
     property can take by the name of this one, or `nil`: see
     `LiteralPath.sharedObject`. An entry that the tool does not print
     as a property gives none.
     */
    func holdable(_ entry: Entry) -> ObjectIdentifier? {
        guard
            entry.kind.isValue,
            let name = entry.name,
            !name.isConstant("pare"),
            !name.isConstant("pimr"),
            name.propertyKeyword != nil || !name.identifier(or: "").isEmpty
        else {
            return nil
        }
        return LiteralPath.sharedObject(entry.value)
    }

    /**
     Returns the property that an entry of a table is, or `nil` when it
     is none. The name of the entry tells what it is:

     - the code `pare`: `property parent : …`;
     - any other code: a property named with a word of the language or
       of an application, such as `property size : 3`;
     - a plain identifier: a property with that name.

     The property keeps where the file stores it (`slots`).
     */
    func property(_ entry: Entry, of table: ScriptTable) -> Property? {
        guard let nameValue = entry.name else {
            return nil
        }
        var property: Property
        if nameValue.isConstant("pare") {
            guard let value = self.parentInitializer(table.parent, of: table, in: entry.offset) else {
                return nil
            }
            property = Property(keyword: Keyword(code: .four("pare"), fallback: "parent"), value: value)
        } else {
            self.literalPath.owner = table
            defer { self.literalPath.owner = nil }
            let value = self.rootInitializer(entry.value, in: entry.offset)
            // A property after this one can take its list, its record or its text by this name, and what
            // is inside: see `LiteralPath.heldName`.
            if self.holdable(entry) != nil {
                self.literalPath.hold(entry.value, of: nameValue, in: table)
            }
            if let keyword = nameValue.propertyKeyword {
                property = Property(keyword: keyword, value: value)
            } else {
                let name = nameValue.identifier(or: "")
                if name.isEmpty {
                    return nil
                }
                property = Property(name: name, value: value)
            }
        }
        property.stored = self.slots(of: entry, in: table)
        return property
    }

    /**
     Where the file stores an entry of a table, for the line of the
     source that is printed from it:

     ```
     the table     [1] ──▶ the names     [1] greeting     the name of the entry
                   [3] "Hello"                            its value
     the wrapper   [3] the parent                         for `property parent`: the value is there
     ```

     The names are a block of their own: the entry at `offset` has the
     name `offset - 2`. None for a table that was not read from a file.
     */
    func slots(of entry: Entry, in table: ScriptTable) -> [StoredSlot] {
        var slots = self.nameSlot(of: entry, in: table).map { [$0] } ?? []
        if let place = table.raw.place {
            slots.append(StoredSlot(block: place, index: entry.offset))
        }
        if entry.name?.isConstant("pare") == true, let wrapper = table.wrapper, let place = wrapper.place, wrapper.children.count > 3 {
            slots.append(StoredSlot(block: place, index: 3))
        }
        return slots
    }

    /** Where the file stores the name of an entry of a table: its slot in the names of the table. `nil` for a table that was not read from a file. */
    func nameSlot(of entry: Entry, in table: ScriptTable) -> StoredSlot? {
        let index = entry.offset - 2
        guard table.raw.children.count > 1, let names = table.raw.children[1].vector, let place = names.place, index >= 0, index < names.itemCount else {
            return nil
        }
        return StoredSlot(block: place, index: index + (names.hasType ? 1 : 0))
    }

    /**
     Returns the value of `property parent`, or `nil` when the script
     object has none.

     When the parent is another script object, the stored value is the
     wrapper of that object, and its name is printed:
     `property parent : base`. When it is the value of a `use` line
     that has a name, that name is printed:

     ```
     use tools : script "Tools"
     property parent : tools
     ```

     Any other value is printed like the initial value of a property,
     for example `application "Finder"`.

     - `table`: the table that has the property. A parent that another
       script object defines is named from there: `base of library`
       (see `LiteralPath.name`).
     */
    func parentInitializer(_ parent: Value?, of table: ScriptTable, in slot: Int) -> any Expr? {
        guard let parent else {
            return nil
        }
        if let wrapper = parent.vector, wrapper.hasType, wrapper.type == 15, wrapper.children.count > 1 {
            let stored = wrapper.children.count == 5 ? wrapper.children[4].vector : nil
            return self.name(wrapper.children[1].identifier(or: unnamedScriptObject), of: stored, from: table, in: slot)
        }
        // The value of a `use` line that has a name: the source names it. With `script "Tools"`
        // in its place, the compiler stores a copy of the library, which is another value.
        if
            let wrapper = parent.vector,
            let line = self.script.table.entries.first(where: { $0.kind.isValue && $0.value.vector === wrapper }),
            let name = line.name?.identifier(or: ""), self.libraryNames[name] != nil
        {
            return Variable(name: name)
        }
        return self.rootInitializer(parent, in: slot)
    }

    /**
     Returns the initial value of a property.

     One wrapped form is recognised here (runtime class 20 around a
     descriptor vector):

     ```
     class 24   script "<library name>"      (when its kind is 'scpt')
                class "<Objective-C class>"  (when its kind is 'pcls')
     ```

     Anything else is a plain literal: `a reference to <property> of
     <target>` (class 20 around a stored reference) is one, see
     `LiteralPath`.
     */
    func rootInitializer(_ entry: Value, in slot: Int) -> any Expr {
        // `property h : helper`, `property s : inner`: the value is a
        // handler or a script object, which has a name of its own.
        // `property h : helper of inner`: another script object defines it.
        let owner = self.literalPath.owner
        if entry.isTypedFunctionVector, let function = entry.vector.flatMap({ Function(offset: slot, vector: $0) }) {
            let name = function.name.identifier(or: "")
            if !name.isEmpty {
                return self.name(name, of: function.raw, from: owner, in: slot)
            }
        }
        if let wrapper = entry.vector, wrapper.hasType, wrapper.type == 15, wrapper.children.count == 5, let stored = wrapper.children[4].vector {
            return self.name(wrapper.children[1].identifier(or: unnamedScriptObject), of: stored, from: owner, in: slot)
        }
        guard
            let outer = entry.vector,
            outer.type == 20,
            outer.children.count > 1,
            let descriptor = outer.children[1].vector
        else {
            return self.literal(entry, in: slot)
        }
        if descriptor.type == 24, descriptor.children.count > 3, descriptor.children[2].isConstant("scpt"), let name = self.literal(descriptor.children[3], in: slot) as? StringLiteral {
            return ScriptLibrary(name: name.value)
        }
        // `class "NSObject"`: an Objective-C class, by its name.
        if descriptor.type == 24, descriptor.children.count > 3, descriptor.children[2].isConstant("pcls"), let name = self.literal(descriptor.children[3], in: slot) as? StringLiteral {
            return Specifier(kind: .index, object: Keyword(code: .four("pcls"), fallback: "class"), from: name)
        }
        return self.literal(entry, in: slot)
    }

    /**
     Reads the `use` lines kept in the list of imports, in the order of
     the source: the version of AppleScript, scripting additions,
     frameworks, applications and script libraries.

     ```
     the list     an item for each line, with one key or two
       vers         use AppleScript version "2.4"
       cobj         what the line names: an alias (an application by its name), or a block
                    for `application id`, `framework`, `script` or `scripting additions`
       cobj, vers   use script "Tools" version "1.2", use application "Finder" version "16"
     no item      use AppleScript
     ```

     A library with a name (`use tools : script "Tools"`) also has an
     entry of the table: see `rootValue`.

     Each line keeps where the file stores it (`Use.stored`): its item
     of the list, or the entry of the list for `use AppleScript`.
     */
    func extractUses(_ entry: Entry) {
        guard let outer = entry.value.vector else {
            return
        }
        /** Adds a line, which the file stores in `slots`. */
        func add(_ use: Use, _ slots: [StoredSlot]) {
            var use = use
            use.stored = slots
            self.output.members.append(.use(use))
        }
        guard outer.children.count > 2, let list = outer.children[2].vector else {
            // `use AppleScript` asks for nothing: the entry is there, and its list has no item.
            if outer.hasType, outer.type == 4 {
                add(Use(version: true), self.slots(of: entry, in: self.script.table))
            }
            return
        }
        let start = list.hasType ? 1 : 0
        for (index, child) in list.children.enumerated().dropFirst(start) {
            guard let binding = child.binding else {
                continue
            }
            let slots = list.place.map { [StoredSlot(block: $0, index: index)] } ?? []
            if binding.key.isConstant("vers") {
                if let version = self.literal(binding.value, in: entry.offset) as? StringLiteral {
                    add(Use(name: version.value, version: true), slots)
                }
                continue
            }
            // The version that a line asks of a library or of an application is a second key of its item.
            var asked = ""
            if let next = binding.next.binding, next.key.isConstant("vers"), let version = self.literal(next.value, in: entry.offset) as? StringLiteral {
                asked = version.value
            }
            if case .descriptor = binding.value {
                if let application = self.literal(binding.value, in: entry.offset) as? Application {
                    add(Use(name: application.name, application: true, versionText: asked), slots)
                }
                continue
            }
            guard
                let wrapper = binding.value.vector,
                wrapper.children.count > 1,
                let descriptor = wrapper.children[1].vector
            else {
                continue
            }
            if descriptor.type == 25, descriptor.children.count > 4, descriptor.children[2].isConstant("capp") {
                // `use application id "com.apple.finder"`: the class, the text, and the key form.
                if let name = self.literal(descriptor.children[3], in: entry.offset) as? StringLiteral {
                    let isIdentifier = descriptor.children[4].isConstant("ID  ")
                    add(Use(name: name.value, application: true, isIdentifier: isIdentifier, versionText: asked), slots)
                }
            } else if descriptor.type == 24, descriptor.children.count > 3, descriptor.children[2].isConstant("frmk") {
                if let name = self.literal(descriptor.children[3], in: entry.offset) as? StringLiteral {
                    add(Use(name: name.value, framework: true), slots)
                }
            } else if descriptor.type == 24, descriptor.children.count > 3, descriptor.children[2].isConstant("scpt") {
                // `use script "Tools"`, with a name or not. A line with a name also has an entry of
                // the table, which gives the name: see `rootValue`.
                if let name = self.literal(descriptor.children[3], in: entry.offset) as? StringLiteral {
                    if let block = descriptor.children[3].node {
                        self.libraryLines[ObjectIdentifier(block)] = self.output.members.count
                    }
                    add(Use(name: name.value, versionText: asked), slots)
                }
            } else if descriptor.isScriptingAdditionsImport {
                add(Use(scriptingAdditions: true), slots)
            }
        }
    }
}
