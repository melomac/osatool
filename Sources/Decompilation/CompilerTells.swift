import AST
import Bytecode
import FAS
import Model
import Terminology

/**
 The targets of the `tell` blocks that the compiler adds by itself.

 A `use` line gives the words of what it names to the whole script.
 Where the source uses such a word, the compiler sends the command to
 what the line names, with a `tell` block that the source does not
 have:

 ```
 use scripting additions        display dialog "x"      tell current application
 use application "Finder"       reveal x                tell application "Finder"
 use script "Tools"             frobnicate 3            tell script "Tools"
 ```

 The block holds one command and nothing else. It can be in the middle
 of an expression, and its value is then one of the statement:

 ```
 set r to (reveal x) & 1        PushLiteral «application "Finder"», Tell,
                                …, MessageSend, EndTell, Push1, Concatenate
 ```

 A `tell` of the source is a statement, with any target. So the stack
 check, the listing and the statements all ask the same question here:
 can the compiler have added this block?
 */
package struct CompilerTells: Sendable {
    /** True for a script with `use scripting additions`: the target is `current application`. */
    package var scriptingAdditions = false
    /** The applications of the `use application` lines. */
    package var applications: Set<ApplicationName> = []
    /** The names of the script libraries of the `use script` lines. */
    package var libraries: Set<String> = []

    package init() {}

    package init(_ uses: [Use]) {
        for use in uses {
            if use.scriptingAdditions {
                self.scriptingAdditions = true
            } else if let application = use.applicationName {
                self.applications.insert(application)
            } else if use.isLibrary {
                self.libraries.insert(use.name)
            }
        }
    }

    /** True when the script has no line that makes the compiler add a block. */
    package var isEmpty: Bool {
        !self.scriptingAdditions && self.applications.isEmpty && self.libraries.isEmpty
    }

    /** What the lines name, as the dictionaries are named: an application, or a script library by its name. */
    package var names: [ApplicationName] {
        Array(self.applications) + self.libraries.map(ApplicationName.name)
    }

    /** How a diagnostic names a target. */
    func text(of target: any Expr?) -> String {
        if let library = target?.libraryName {
            return "the script library \(library.quoted)"
        }
        return switch target?.applicationName {
        case let .name(name)?: "the application \(name.quoted)"
        case let .identifier(identifier)?: "the application with the identifier \(identifier.quoted)"
        case nil: "the current application"
        }
    }

    /** True when the compiler can have added a `tell` block with this target. */
    package func has(target: any Expr?) -> Bool {
        if target is CurrentApplication {
            return self.scriptingAdditions
        }
        if let application = target?.applicationName {
            return self.applications.contains(application)
        }
        if let library = target?.libraryName {
            return self.libraries.contains(library)
        }
        return false
    }

    /**
     True when the compiler can have added the `Tell` at `index`: the
     instructions before it push one of the targets.

     ```
     PushLiteral «current application»                          use scripting additions
     PushLiteral «application "Finder"»                         use application "Finder"
     PushMe, PushLiteral 'capp', PushLiteral "com.apple.finder",
       PushLiteral 'kfrmID  ', MakeObjectAlias key              use application id "com.apple.finder"
     PushMe, PushLiteral 'scpt', PushLiteral "Tools",
       MakeObjectAlias index                                    use script "Tools"
     ```

     - `instructions`: the code of `function`, as it is listed.
     */
    package func adds(tellAt index: Int, of instructions: [Instruction], in function: Function) -> Bool {
        guard !self.isEmpty, index > 0, index < instructions.count else {
            return false
        }
        func literal(_ back: Int) -> Value? {
            guard index >= back, case let .pushLiteral(number) = instructions[index - back].opcode else {
                return nil
            }
            return function.literal(number)
        }
        switch instructions[index - 1].opcode {
        case let .pushLiteral(number):
            if function.isCurrentApplication(literal: number) {
                return self.scriptingAdditions
            }
            if let name = function.literal(number)?.aliasApplicationName {
                return self.applications.contains(.name(name))
            }
            return false
        case .makeObjectAlias(form: .index):
            guard index >= 4, instructions[index - 4].opcode == .pushMe, let kind = literal(3), let name = literal(2)?.literalText else {
                return false
            }
            if kind.isConstant("scpt") {
                return self.libraries.contains(name)
            }
            return kind.isConstant("capp") && self.applications.contains(.name(name))
        case .makeObjectAlias(form: .key):
            guard
                index >= 5, instructions[index - 5].opcode == .pushMe, literal(4)?.isConstant("capp") == true,
                let name = literal(3)?.literalText, let form = literal(2)
            else {
                return false
            }
            return self.applications.contains(form.isConstant("name") ? .name(name) : .identifier(name))
        default:
            return false
        }
    }
}

extension Value {
    /**
     The text of a value that is a text of the source, or `nil` for
     another value. The compiler stores such a text in a block of the
     class 177: see `LiteralReader.literal`.
     */
    var literalText: String? {
        switch self {
        case let .object(content):
            content.literalText
        case let .vector(vector) where vector.hasType && vector.type == 177 && vector.children.count > 1:
            switch vector.children[1] {
            case let .bytes(data): String(storedUTF16: data)
            case let .unicodeText(text): text.string
            default: nil
            }
        case let .unicodeText(text):
            text.string
        default:
            nil
        }
    }

    /** The event that the value names, with the fields that say how the source named it, or `nil` for another value. */
    var eventIdentifier: EventIdentifier? {
        switch self {
        case let .eventIdentifier(event), let .object(.eventIdentifier(event)): event
        default: nil
        }
    }

    /** The name of the application that a stored alias names, or `nil` for another value: see `aliasTargetName`. */
    var aliasApplicationName: String? {
        switch self {
        case let .object(content): content.aliasApplicationName
        case let .descriptor(descriptor): descriptor.type == "alis" ? descriptor.content.aliasTargetName : nil
        default: nil
        }
    }
}

/**
 Reads the `use` lines of a script, for what needs them without the
 source: the listing follows the stack with the same `tell` blocks as
 `decompile` (see `CompilerTells`).
 */
package func compilerTells(of script: CompiledScript) -> CompilerTells {
    let decompiler = Decompiler(script: script, options: RebuildOptions())
    for entry in script.table.entries where entry.kind.isValue && entry.name?.isConstant("pimr") == true {
        decompiler.extractUses(entry)
    }
    return CompilerTells(decompiler.output.uses)
}
