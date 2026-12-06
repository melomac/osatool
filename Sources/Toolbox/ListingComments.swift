import AST
import Bytecode
import Decompilation
import Extensions
import FAS
import Model
import Terminology

/**
 What the listing says after `;` about an instruction: the things the
 tool knows and the bytes do not show.

 ```
 PushLiteral       literal-index=0   ; constant(0x636f626a) 'cobj' item
 MessageSend       literal-index=33  ; event("syso","exec",…) do shell script
 PushLiteral       literal-index=4   ; vector(type=4,len=2) list
 PushLiteral       literal-index=0   ; descriptor("alis",0000…) application "Finder"
 PushVariable      variable-index=1  ; "plistContent"
 MakeObjectAlias                     ; index
 MakeComp                            ; Equal
 ```

 A word of a dictionary is a hint, not source: the code alone does not
 tell whether the script means a class, a property, an enumerator or a
 parameter, so every word the code has is given.

 Each comment is a text with kinds (`SourceText`), for a program that
 draws the listing. A kind is given only where the code tells it:

 ```
 "hello"            string      a text of the script
 "plistContent"     variable    a name of the author: a variable, a global, a property
 "logMessage"       function    the name of a handler that is called
 12, 1.5            number
 do shell script    command     the word of an event
 ask, true          constant    the word of an enumerator
 with prompt        parameter   the word of a parameter
 name, length       property    a word that a dictionary declares as a property
 text, item         type        a word that a dictionary declares as a class
 button returned    plain       a word of Standard Additions that is no class of it, where
                                the next instruction does not tell what it is
 ```

 A text in quotes is a text of the script only when the file stores it
 as a text. A name is stored as bytes, and the instruction tells what
 it names: see `nameKind`.

 One table of a dictionary has the classes and the properties. The
 dictionaries tell which one a code is for every word of the language
 and for the classes of Standard Additions: such a word has the same
 kind as in the source (`Registry.isClass`). Any other word of that table
 has a kind only where the instruction that follows takes the code and
 tells what it is: see `termKind`.
 */
struct ListingComments {
    /** The dictionaries that give words to codes. `nil`: no word is given. */
    var registry: Registry?
    /** The names of the parameters of the commands of Standard Additions. */
    private var additionParameters: [Code4: [String]] = [:]

    init(registry: Registry?) {
        self.registry = registry
        let commands = registry?.dictionary(standardAdditionsName)?.commands.values.sorted { $0.name < $1.name } ?? []
        for command in commands {
            for (code, parameter) in command.parameters where !self.additionParameters[code, default: []].contains(parameter.name) {
                self.additionParameters[code, default: []].append(parameter.name)
            }
        }
    }

    /**
     The comments of one instruction, in this order: what the opcode
     byte selects, then one comment for each operand that has one.

     - `next`: the instruction that follows in the code, when it is
       known. It takes what this one pushes: see `termKind`.
     - `scopes`: the names of the script tables around the function,
       the nearest first. `PushParentVariable` reads them.
     */
    func comments(for instruction: Instruction, before next: Instruction? = nil, in function: Function, scopes: [[Value]]) -> [SourceText] {
        var out: [SourceText] = []
        if let selected = Self.selection(of: instruction.opcode) {
            out.append(.plain(selected))
        }
        let name = Self.nameKind(of: instruction.opcode)
        let term = Self.termKind(of: instruction.opcode, before: next?.opcode)
        var depth = 0
        for operand in instruction.operands {
            switch operand.kind {
            case .literalIndex:
                // An index that the function does not have is told by the tool.
                out.append(function.literal(operand.value).map { self.literal($0, name: name, term: term) } ?? SourceText("literal[\(operand.value)] out of range", .note))
            case .parentDepth:
                depth = operand.value
            case .variableIndex:
                let names = depth == 0 ? function.variables : (scopes.indices.contains(depth - 1) ? scopes[depth - 1] : [])
                // A script that is run-only has no names.
                if names.indices.contains(operand.value), names[operand.value].bytes != nil {
                    out.append(SourceText(names[operand.value].summary, Self.kind(of: names[operand.value], name: .variable)))
                }
            case .signedWord, .branchTarget:
                break
            }
        }
        return out
    }

    /**
     What the name is that an instruction has as its literal. A call
     has the name of a handler. Every other instruction that has a name
     reads or writes a variable: a global, the variable of `on error`.

     ```
     PositionalMessageSend   literal-index=3     ; "logMessage"      function
     PushGlobal              literal-index=1     ; "saved_value"     variable
     ```

     A name that `PushLiteral` pushes is a name of the author too: a
     property of a script, the label of a record, the label of a
     parameter. It is a variable, as in the source, also where the
     instruction that follows reads it as a property:

     ```
     PushLiteral             literal-index=2     ; "hostName"        variable
     MakeObjectAlias                             ; property
     ```
     */
    static func nameKind(of opcode: Opcode) -> PieceKind {
        switch opcode {
        case .messageSend, .positionalMessageSend, .continue, .positionalContinue:
            .function
        default:
            .variable
        }
    }

    /**
     What the word of a class or of a property is when the dictionaries
     do not declare it as one of the two, where the instruction that
     follows takes the code and tells it:

     ```
     PushLiteral             literal-index=1     ; constant(0x706e616d) 'pnam' name    property
     MakeObjectAlias                             ; property

     PushLiteral             literal-index=3     ; constant(0x63747874) 'ctxt' text    type
     Coerce
     ```

     Everywhere else the word has no kind: the class of `item 1 of x`
     is pushed before the index, not next to the instruction that makes
     the specifier.
     */
    static func termKind(of opcode: Opcode, before next: Opcode? = nil) -> PieceKind {
        guard case .pushLiteral = opcode else {
            return .plain
        }
        return switch next {
        case .makeObjectAlias(form: .property): .property
        case .coerce: .type
        default: .plain
        }
    }

    /**
     The kind of the summary of a stored value. `name` is the kind of a
     name: see `nameKind`.

     A text of a script is a text object, or Unicode text. A string of
     bytes that can be printed is a name. Both are written in quotes.
     */
    static func kind(of value: Value, name: PieceKind) -> PieceKind {
        switch value {
        case .integer, .real:
            .number
        case .boolean:
            .constant
        case .unicodeText:
            .string
        case let .vector(vector) where vector.storedText != nil:
            .string
        case let .bytes(data) where data.isPrintableASCII:
            name
        case let .object(content):
            self.kind(of: content, name: name)
        default:
            .plain
        }
    }

    /**
     What the opcode byte selects, for the two mnemonics that stand for
     several bytes with different meanings:

     ```
     MakeObjectAlias   the form of the specifier: see `SpecifierForm`
     MakeComp          the comparison, named like the opcode of the same number
     ```
     */
    static func selection(of opcode: Opcode) -> String? {
        switch opcode {
        case let .makeObjectAlias(form):
            String(describing: form)
        case let .makeComp(index) where index <= 11:
            Opcode.names[Int(index)]
        default:
            nil
        }
    }

    /**
     The summary of a literal, then what it means when the tool knows.
     `name` is the kind of a name, and `term` the kind of the word of a
     class or of a property.
     */
    func literal(_ value: Value, name: PieceKind = .variable, term: PieceKind = .plain) -> SourceText {
        var out = SourceText(value.summary, Self.kind(of: value, name: name))
        if let meaning = self.meaning(of: value, term: term) {
            out.append(" ", .plain)
            out.append(meaning)
        }
        return out
    }

    /**
     What a stored value means, or `nil` when its summary says it all.

     ```
     special(0x7a)                  true
     constant(0x636f626a)           'cobj' item
     event("syso","exec",…)         do shell script
     vector(type=4,len=2)           list
     descriptor("alis",0000…)       application "Finder"
     ```
     */
    func meaning(of value: Value, term: PieceKind = .plain) -> SourceText? {
        switch value {
        case let .object(content):
            return self.meaning(of: content, term: term)
        case let .special(code):
            return Self.specials[code].map { SourceText($0, .constant) }
        case let .constant(packed):
            let code = KeywordCode(packed: packed)
            guard code.bytes.isPrintableASCII else {
                return nil
            }
            var out = SourceText.plain("'" + String(decoding: code.bytes, as: UTF8.self) + "'")
            for (index, word) in self.words(for: code, term: term).enumerated() {
                out.append(index == 0 ? " " : " / ", .plain)
                out.append(word.text, word.kind)
            }
            return out
        case let .eventIdentifier(event):
            if event.code == "aevtoapp" {
                return SourceText("run", .command)
            }
            return (self.registry?.commandAnywhere(event.code)?.name).map { SourceText($0, .command) }
        case let .vector(vector) where vector.hasType && vector.storedText == nil:
            return Self.classes[vector.type].map { .plain($0) }
        case let .descriptor(descriptor):
            return Self.application(descriptor)
        default:
            return nil
        }
    }

    /**
     The application that a descriptor names, as the source writes it,
     or `nil` for another descriptor. The summary of such a descriptor
     is bytes in hexadecimal, and the name is in them:

     ```
     descriptor("alis",0000…)    application "Finder"
     descriptor("aprl",6570…)    application "My App" of machine "eppc://example.com"
     ```

     The record of an alias names its target in several places, and it
     has a creator code. In a file changed by hand they can be several
     applications, and the system can open another one than the first.
     `decompile` reports them (see `Descriptor.application`). The
     listing gives each one, like every word of a code:

     ```
     application "Finder" / "Terminal"            the path of the record leads to Terminal
     application "Calculator" / 'MACS' finder     the creator code is the one of the Finder
     ```
     */
    static func application(_ descriptor: Descriptor) -> SourceText? {
        guard let found = descriptor.application else {
            return nil
        }
        var out = SourceText("application", .type)
        out.append(" ", .plain)
        out.append(found.name.quoted, .string)
        if let machine = found.machine {
            out.append(" of ", .plain)
            out.append("machine", .type)
            out.append(" ", .plain)
            out.append(machine.quoted, .string)
        }
        for other in found.otherNames {
            out.append(" / ", .plain)
            out.append(other.quoted, .string)
        }
        if let owner = found.creatorOwner {
            out.append(" / '" + String(decoding: descriptor.creator.bytes, as: UTF8.self) + "' " + owner, .plain)
        }
        return out
    }

    /**
     Every word the dictionaries have for a code: see the type. The
     kind of a word tells in which table it was found. The table of
     classes and properties is one table: a word of it is a `type` or a
     `property` where the dictionaries declare the code as one
     (`Registry.isClass`), as in the source. If they do not, it has the
     kind `term`, which the code around gives or does not give.
     */
    private func words(for code: KeywordCode, term: PieceKind) -> [(text: String, kind: PieceKind)] {
        guard let registry else {
            return []
        }
        var words: [(text: String, kind: PieceKind)] = []
        func add(_ word: String?, _ kind: PieceKind) {
            if let word, !word.isEmpty, !words.contains(where: { $0.text == word }) {
                words.append((word, kind))
            }
        }
        switch code {
        case .eight("misccura"):
            add("current application", .constant)
        case let .eight(eight):
            add(registry.constant(eight), .constant)
        case let .four(four):
            // The dictionaries tell a class from a property for a word of the language and for a
            // class of Standard Additions. For any other word, the code around tells or does not tell.
            add(registry.term(four), registry.isClass(four).map { $0 ? .type : .property } ?? term)
            add(registry.enumeration(four), .constant)
            add(registry.parameter(four), .parameter)
            self.additionParameters[four]?.forEach { add($0, .parameter) }
        case .other:
            break
        }
        return words
    }

    /** The runtime special values that have a name. */
    static let specials: [UInt64: String] = [
        Special.nil: "nil", Special.false: "false", Special.true: "true", Special.run: "run", Special.noValue: "no value",
    ]

    /** The runtime classes of typed vectors that the tool knows. */
    static let classes: [UInt8: String] = [4: "list", 15: "script object", 16: "handler", 17: "handler", 19: "it"]
}
