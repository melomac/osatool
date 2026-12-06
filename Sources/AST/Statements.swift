import Extensions

/** `set target to value`. */
package final class SetStmt: Stmt {
    package var target: any Expr?
    package var value: any Expr?

    package init(target: any Expr? = nil, value: any Expr? = nil) {
        self.target = target
        self.value = value
    }
}

/** `copy source to target`. */
package final class Copy: Stmt {
    package var source: any Expr?
    package var target: any Expr?

    package init(source: any Expr? = nil, target: any Expr? = nil) {
        self.source = source
        self.target = target
    }
}

/** An expression used as a statement, for example a command call. */
package final class Expression: Stmt {
    package var value: any Expr?
    /**
     True when the source has `get` before the expression: `get x`. As
     a statement it is the same code as `x`, so only the stored source
     of the script says it (see `SourceComment`).
     */
    package var hasGet = false

    package init(value: any Expr? = nil) {
        self.value = value
    }
}

/**
 The `error` statement, which stops the handler with an error:

 ```
 error "message" number 42 from x to t partial result p
       └ direct ┘ └ each other part is a named argument ─┘
 ```

 It is a statement of the language with its own instruction, not a
 command: it has no event code, and it is never inside parentheses.
 */
package final class ErrorStmt: Stmt {
    package var arguments: [any Argument]

    package init(arguments: [any Argument] = []) {
        self.arguments = arguments
    }
}

/** `local a, b` or `global a, b`. */
package final class Declaration: Stmt {
    package var names: [String]
    package var global: Bool
    /** The code of each name that the compiler stored as a code: `local name` (see `Variable.code`). */
    package var codes: [String: Code4] = [:]

    package init(names: [String] = [], global: Bool = false) {
        self.names = names
        self.global = global
    }
}

package final class If: Stmt {
    package var condition: any Expr?
    package var then: [any Stmt]
    package var `else`: [any Stmt]
    /**
     True when the source has the statement on one line: `if x then y`.
     It is the same code as the block, so only the stored source of the
     script says it. The printer writes it that way when the block is
     one statement and nothing else (see `SourceFormatter.oneLine`).
     */
    package var isOnOneLine = false

    package init(condition: any Expr? = nil, then: [any Stmt] = [], else: [any Stmt] = []) {
        self.condition = condition
        self.then = then
        self.else = `else`
    }
}

package enum RepeatKind: String, Sendable {
    case forever
    case times
    case `while`
    case until
    case `in`
    case range
}

/**
 A `repeat` block. Which fields are used depends on `kind`:

 ```
 forever   repeat
 times     repeat <times> times
 while     repeat while <condition>
 until     repeat until <condition>
 in        repeat with <variable> in <collection>
 range     repeat with <variable> from <from> to <to> [by <by>]
 ```
 */
package final class Repeat: Stmt {
    package var kind: RepeatKind
    package var variable: String
    /** The code that names the variable, when the compiler stored one: see `Variable`. */
    package var variableCode: Code4?
    package var times: any Expr?
    package var condition: any Expr?
    package var collection: any Expr?
    package var from: any Expr?
    package var to: any Expr?
    package var by: any Expr?
    package var body: [any Stmt]

    package init(
        kind: RepeatKind = .forever, variable: String = "", times: any Expr? = nil,
        condition: any Expr? = nil, collection: any Expr? = nil, from: any Expr? = nil, to: any Expr? = nil,
        by: any Expr? = nil, body: [any Stmt] = [],
    ) {
        self.kind = kind
        self.variable = variable
        self.times = times
        self.condition = condition
        self.collection = collection
        self.from = from
        self.to = to
        self.by = by
        self.body = body
    }
}

/** What a part of an `on error` line receives, after the message. */
package enum ErrorLabel: String, Sendable {
    case number
    case from
    case to
    case partialResult = "partial result"

    /** The label stored with this code, or `nil` for another code. */
    package init?(code: Code4) {
        switch code {
        case "errn": self = .number
        case "erob": self = .from
        case "errt": self = .to
        case "ptlr": self = .partialResult
        default: return nil
        }
    }
}

/**
 One part of an `on error` line after the message: its label, and the
 variable that receives the value. A number can stand for the variable:
 `on error number -128` handles that error only.
 */
package struct ErrorParameter {
    package var label: ErrorLabel
    package var value: any Expr

    package init(_ label: ErrorLabel, _ value: any Expr) {
        self.label = label
        self.value = value
    }
}

/**
 A `try` block.

 ```
 try
     …                                              body
 on error message number n from f to t partial result p
          └ errorName ┘ └ parameters, in the order of the source ┘
     …                                              errorBody
 end try
 ```
 */
package final class Try: Stmt {
    package var body: [any Stmt]
    /** The variable that receives the message, or nothing. */
    package var errorName: String
    /**
     What receives the message when it is not a plain name: a variable
     named by a code (`on error quote`), a value, or a pattern
     (`on error {a, b}`). It is printed in place of `errorName`.
     */
    package var errorPattern: any Expr?
    package var parameters: [ErrorParameter]
    package var errorBody: [any Stmt]

    package init(body: [any Stmt] = [], errorName: String = "", parameters: [ErrorParameter] = [], errorBody: [any Stmt] = []) {
        self.body = body
        self.errorName = errorName
        self.parameters = parameters
        self.errorBody = errorBody
    }

    /** The names of the variables that the `on error` line sets. */
    package var names: [String] {
        let message = self.errorPattern.map(\.patternNames) ?? (self.errorName.isEmpty ? [] : [self.errorName])
        return message + self.parameters.flatMap(\.value.patternNames)
    }
}

package final class Tell: Stmt {
    package var target: any Expr?
    package var body: [any Stmt]
    /** True when the source has the statement on one line: `tell x to y`. See `If.isOnOneLine`. */
    package var isOnOneLine = false

    package init(target: any Expr? = nil, body: [any Stmt] = []) {
        self.target = target
        self.body = body
    }
}

/**
 A `considering` or `ignoring` block. It says how text is compared in
 its statements, and whether the answers of applications are waited for:

 ```
 considering case, diacriticals and punctuation … end considering
 ignoring white space and hyphens … end ignoring
 considering case but ignoring white space … end considering
 ignoring application responses … end ignoring
 ```

 The compiler keeps two lists, and not which one the source gave first.
 */
package final class Considering: Stmt {
    /** The attributes that are considered. */
    package var options: [String]
    /** The attributes that are ignored. */
    package var ignored: [String]
    package var body: [any Stmt]

    package init(options: [String] = [], ignored: [String] = [], body: [any Stmt] = []) {
        self.options = options
        self.ignored = ignored
        self.body = body
    }
}

/** `with timeout of seconds seconds`. */
package final class Timeout: Stmt {
    package var seconds: any Expr?
    package var body: [any Stmt]

    package init(seconds: any Expr? = nil, body: [any Stmt] = []) {
        self.seconds = seconds
        self.body = body
    }
}

/** `with transaction` … `end transaction`, or `with transaction session` when the script names one. */
package final class Transaction: Stmt {
    package var session: any Expr?
    package var body: [any Stmt]

    package init(session: any Expr? = nil, body: [any Stmt] = []) {
        self.session = session
        self.body = body
    }
}

/** `continue call`: passes the message to the parent handler. */
package final class Continue: Stmt {
    package var call: any Expr?

    package init(call: any Expr? = nil) {
        self.call = call
    }
}

package final class Return: Stmt {
    package var value: any Expr?
    package var explicit: Bool

    package init(value: any Expr? = nil, explicit: Bool = false) {
        self.value = value
        self.explicit = explicit
    }
}

package final class ExitRepeat: Stmt {
    package init() {}
}

/**
 An empty line.

 One that ends a block has code. The compiler writes it, and the block
 then gives back the result of the statement before:

 ```
 on f()
     log 1
                 StoreResult, GetResult
 end f
 ```

 An empty line anywhere else is one that the file keeps in its stored
 source, like a comment (see `SourceComment`). It only sets two lines
 apart, and `hasCode` is false.
 */
package final class Blank: Stmt {
    /** True for the empty line that ends a block, which the code has. */
    package var hasCode: Bool

    package init(hasCode: Bool = true) {
        self.hasCode = hasCode
    }
}

/**
 `using terms from application "Finder"` … `end using terms from`.
 Without an application: `using terms from scripting additions`.
 */
package final class UsingTerms: Stmt {
    package var application: any Expr?
    package var body: [any Stmt]

    package init(application: any Expr? = nil, body: [any Stmt] = []) {
        self.application = application
        self.body = body
    }
}

/** A line that the tool adds to say something about the code: `-- text`. It is not a comment of the source (see `SourceComment`). */
package final class Comment: Stmt {
    package var text: String

    package init(text: String = "") {
        self.text = text
    }
}

/** How a comment of the source is written. */
package enum CommentKind: Sendable {
    /** `-- text`, to the end of the line. */
    case dashes
    /** `# text`, to the end of the line. */
    case hash
    /** `(* text *)`, on one line or on several. */
    case block
}

/** Where a comment of the source is. */
package enum CommentPlace: Sendable {
    /** On a line of its own. */
    case ownLine
    /** At the end of the last line of the statement before it: `set x to 1 -- …`, `end if -- …`. */
    case endOfLine
    /** At the end of the first line of the block it is the first statement of: `if x then -- …`, `else -- …`. */
    case header
}

/**
 A comment of the source, as the file stores it.

 An editable script keeps its comments, and a run-only script keeps
 those of a script object that is defined in a handler. The compiler
 allows a comment in two places: on lines of its own, or at the end of
 a line. So it is a statement of the list it is in:

 ```
 -- about x                      ownLine
 set x to 1 -- one               endOfLine, after the `set` statement
 if x > 0 then -- positive       header, the first statement of the `then` part
     log x
 end if (* done *)               endOfLine, after the `if` statement
 ```

 `text` is what the file has between the marks, with nothing changed:
 it is text of the file, and the printer makes sure that it stays a
 comment (see `SourceComment.printed`).
 */
package final class SourceComment: Stmt {
    package var kind: CommentKind
    package var text: String
    package var place: CommentPlace

    package init(kind: CommentKind = .dashes, text: String = "", place: CommentPlace = .ownLine) {
        self.kind = kind
        self.text = text
        self.place = place
    }
}

/**
 A place that a `JumpTo` leads to: `«label 2»`.

 AppleScript has no jump and no label. The three statements below are
 for code that was changed by hand after it was compiled, where a jump
 ends no `if` and no `repeat` (see `ControlFlow.RunPlan`). They are
 printed between chevrons, like every text of the tool that is not
 AppleScript: such a handler does not compile again.
 */
package final class JumpLabel: Stmt {
    package var number: Int

    package init(number: Int = 0) {
        self.number = number
    }
}

/**
 A jump that no statement of AppleScript can say:

 ```
 «jump to label 2»                    Jump
 «jump to label 2 unless x > 5»       TestIf: the jump is made when the test is false
 «jump to 0x40, outside the code»     a place that has no label
 ```

 - `label`: the number of the `JumpLabel` it leads to, or `nil`.
 - `place`: what is printed for the target when it has no label.
 - `unless`: the test of a `TestIf`.
 */
package final class JumpTo: Stmt {
    package var label: Int?
    package var place: String
    package var unless: any Expr?

    package init(label: Int? = nil, place: String = "", unless: any Expr? = nil) {
        self.label = label
        self.place = place
        self.unless = unless
    }
}

/**
 Statements that no run reaches, because a jump goes over them. They
 are printed as comments:

 ```
 -- never reached:
 --     set x to 10
 ```

 What follows a `return` in compiled code is not such a block: it is in
 the source, and it is printed as it is.
 */
package final class Unreached: Stmt {
    package var body: [any Stmt]

    package init(body: [any Stmt] = []) {
        self.body = body
    }
}
