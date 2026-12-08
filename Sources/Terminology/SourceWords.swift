/**
 What the words of a registry are, for a reader of source text that
 does not compile it: a word, or several words that follow each other,
 and the kind of thing that they name.

 ```
 if, tell, starts with, end tell      keyword
 display dialog, make                 command
 with prompt, buttons                 parameter
 window, text, missing value          type
 name, startup disk                   property
 true, ask, current application       constant
 ```

 A word that is more than one thing has one kind, the first of these
 that it is: a keyword, a command, a class, a property, an enumerator,
 the label of a parameter. The compiler keeps a command before a
 class, a class before a property and a property before an enumerator
 (see `ScriptingDictionary.readings`). Three words of the language
 are not keywords here, though the language reserves them: `text` is
 the class, and `true` and `false` are the enumerators.

 The words are those of the registry that is given: of the whole
 script, or of a `tell` block (`Registry.scoped`).
 */
package struct SourceWords: Sendable {
    package enum Kind: Sendable {
        case keyword
        case command
        case parameter
        case type
        case property
        case constant
    }

    /** The kind of each word, in lower case, with one space between its parts. */
    private var kinds: [String: Kind] = [:]
    /** The start of every word that has more than one part: `text item` for `text item delimiters`. */
    private var starts: Set<String> = []

    /** The keywords that are read as what a dictionary says of them. */
    private static let notKeywords: Set<String> = ["text", "true", "false"]

    /** No word at all: every name is then a name of the author. */
    package init() {}

    package init(_ registry: Registry) {
        // The weakest kind first: a stronger one takes the word.
        for command in registry.commands.values {
            for parameter in command.parameters.values {
                self.add(parameter.name, .parameter)
            }
        }
        for name in registry.enums.values {
            self.add(name, .constant)
        }
        for name in registry.constants.values {
            self.add(name, .constant)
        }
        for (code, name) in registry.terms where registry.isClass(code) != true {
            self.add(name, .property)
        }
        for (code, name) in registry.terms where registry.isClass(code) == true {
            self.add(name, .type)
        }
        for name in registry.plurals.values {
            self.add(name, .type)
        }
        for name in registry.classNames.values {
            self.add(name, .type)
        }
        for command in registry.commands.values {
            self.add(command.name, .command)
        }
        for word in registry.keywords where !Self.notKeywords.contains(word) {
            self.add(word, .keyword)
        }
    }

    private mutating func add(_ name: String, _ kind: Kind) {
        let parts = name.lowercased().split(separator: " ")
        guard !parts.isEmpty else {
            return
        }
        self.kinds[parts.joined(separator: " ")] = kind
        for count in 1 ..< parts.count {
            self.starts.insert(parts.prefix(count).joined(separator: " "))
        }
    }

    /** The kind of a word, in lower case and with one space between its parts. `nil` for a word that no dictionary has. */
    package func kind(of word: String) -> Kind? {
        self.kinds[word]
    }

    /** True when a longer word starts with these parts: the reader then looks at the next part. */
    package func isStart(_ word: String) -> Bool {
        self.starts.contains(word)
    }
}

package extension Registry {
    /**
     True when a dictionary describes an application: a `tell` block
     for it has words of its own (`scoped(to:)`). Every application
     that none describes has the same words there.
     */
    func describes(_ application: ApplicationName) -> Bool {
        self.words(of: application) != nil
    }
}
