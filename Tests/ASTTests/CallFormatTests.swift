@testable import AST
import Extensions
import Terminology
import Testing

/**
 The parts of a call with labels are printed in the order of the tree,
 which is the order of the file: the compiler keeps the order of the
 source there, and the values are worked out in that order.

 ```
 describe of x with flag to 5        the labels `flag`, then `to`
 describe of x to 5 with flag        the labels `to`, then `flag`
 ```

 The language has one rule: nothing comes after the `given` part. So
 that part starts at the first value that is not `true` or `false`,
 and a `true` or a `false` after it is written there.
 */
@Test func `labeled call layout`() throws {
    let formatter = try contractFormatter()
    func argument(_ label: String, _ value: any Expr) -> LabeledArgument {
        LabeledArgument(label: .word(Name(label)), value: value)
    }
    let to = try LabeledArgument(label: .code(Code4(parsing: "to  ")), value: NumberLiteral(integer: 5))
    let above = try LabeledArgument(label: .code(Code4(parsing: "abve")), value: NumberLiteral(integer: 6))
    let (yes, no) = (BooleanLiteral(value: true), BooleanLiteral(value: false))
    let call = LabeledCall(
        name: "describe",
        direct: Variable(name: "x"),
        arguments: [
            argument("flag", yes), argument("bold", yes), to, argument("quiet", no), argument("wide", yes), above,
            argument("size", NumberLiteral(integer: 2)), argument("last", no),
        ],
    )
    // `bold` and `size` are words of the language: as names of the user they have bars.
    let text = "describe of x with flag and |bold| to 5 without quiet with wide above 6 given |size|:2, |last|:false"
    #expect(formatter.expr(call) == "(" + text + ")")
    // Alone on a line, or after `set … to`, the parentheses are not needed.
    #expect(formatter.expr(call, .statement) == text)

    func printed(_ arguments: [LabeledArgument]) -> String {
        formatter.expr(LabeledCall(name: "describe", direct: Variable(name: "x"), arguments: arguments), .statement).text
    }
    // Each order of the file has its own text.
    #expect(printed([to, argument("flag", yes)]) == "describe of x to 5 with flag")
    #expect(printed([argument("flag", yes), to]) == "describe of x with flag to 5")
    #expect(printed([above, to]) == "describe of x above 6 to 5")
    #expect(printed([argument("quiet", no), argument("flag", yes), argument("wide", yes)]) == "describe of x without quiet with flag and wide")
    #expect(printed([argument("flag", yes), argument("size", NumberLiteral(integer: 2))]) == "describe of x with flag given |size|:2")
    #expect(printed([argument("size", NumberLiteral(integer: 2)), argument("flag", yes)]) == "describe of x given |size|:2, flag:true")
    // A preposition after the `given` part has no source: it is written before that part.
    #expect(printed([argument("size", NumberLiteral(integer: 2)), argument("flag", yes), to]) == "describe of x to 5 given |size|:2, flag:true")
}

/** A value that is an operation is put in parentheses. */
@Test func `labeled call values that are operations`() throws {
    let sum = Binary(op: .add, left: Variable(name: "x"), right: NumberLiteral(integer: 1))
    let text = Binary(op: .concatenate, left: Variable(name: "a"), right: StringLiteral(value: "!"))
    let call = try LabeledCall(
        name: "spread", direct: text,
        arguments: [LabeledArgument(label: .code(Code4(parsing: "by  ")), value: sum)],
    )
    #expect(try contractFormatter().expr(call, .statement) == "spread of (a & \"!\") by (x + 1)")
}

/**
 An argument whose label has no word is written after `given`, with a
 colon. Without `given` the source would not compile.
 */
@Test func `command call with a label that has no word`() throws {
    let call = try CommandCall(
        code: EventCode(parsing: "abcdefgh"),
        arguments: [
            DirectArgument(value: NumberLiteral(integer: 2)),
            NamedArgument(code: Code4(parsing: "kfil"), value: NumberLiteral(integer: 3)),
            NamedArgument(code: Code4(parsing: "zzzz"), value: Binary(op: .add, left: NumberLiteral(integer: 1), right: NumberLiteral(integer: 2))),
        ],
    )
    let got = try contractFormatter().expr(call, .statement)
    #expect(got == "«event abcdefgh» 2 given «class kfil»:3, «class zzzz»:(1 + 2)")
}

@Test func `command and handler call contracts`() throws {
    let f = try contractFormatter()
    let badm = try Code4(parsing: "badm")
    let execCode = try EventCode(parsing: "sysoexec")
    let call = CommandCall(code: execCode, name: "do shell script", arguments: [
        DirectArgument(value: StringLiteral(value: "id")),
        FlagArgument(code: badm, name: "administrator privileges", enabled: true),
    ])
    var got = f.expr(call)
    #expect(got == #"(do shell script "id" with administrator privileges)"#, "command = \(got)")
    call.arguments[1] = FlagArgument(code: badm, name: "administrator privileges", enabled: false)
    got = f.expr(call)
    #expect(got == #"(do shell script "id" without administrator privileges)"#, "negative flag = \(got)")
    got = f.expr(CommandCall(name: "activate"))
    #expect(got == "(activate)", "zero argument command = \(got)")
    got = f.expr(CommandCall(name: "path to", arguments: [DirectArgument(value: Me())]))
    #expect(got == "(path to me)", "path to me = \(got)")
    got = f.stmt(ErrorStmt(arguments: [DirectArgument(value: StringLiteral(value: "boom"))]), 1)
    #expect(got == #"    error "boom""#, "error statement = \(got)")
    #expect(f.stmt(ErrorStmt(), 0) == "error")
    got = f.expr(HandlerCall(name: "helper", target: Me()))
    #expect(got == "my helper()", "me handler = \(got)")
    got = f.expr(HandlerCall(name: "length", target: Variable(name: "nsValue")))
    #expect(got == "nsValue's |length|()", "reserved selector = \(got)")
    let objcTarget = Specifier(
        kind: .property,
        object: Variable(name: "NSString"),
        container: CurrentApplication(),
    )
    got = f.expr(HandlerCall(name: "stringWithString_", target: objcTarget, arguments: [Variable(name: "candidate")]))
    // A method of an Objective-C object: one part of the name for each argument.
    #expect(got == "(current application's NSString's stringWithString:candidate)", "specifier receiver = \(got)")
    let objcCall = HandlerCall(name: "stringWithString_", target: objcTarget, arguments: [Variable(name: "candidate")])
    #expect(f.expr(objcCall, .statement) == "current application's NSString's stringWithString:candidate")
    let twoParts = HandlerCall(name: "setValue_forKey_", target: Variable(name: "d"), arguments: [NumberLiteral(integer: 1), StringLiteral(value: "k")])
    #expect(f.expr(twoParts, .statement) == #"d's setValue:1 forKey:"k""#)
    // The same name without a target, or with another count of arguments, is an ordinary call.
    #expect(f.expr(HandlerCall(name: "stringWithString_", arguments: [Variable(name: "x")])) == "stringWithString_(x)")
    #expect(f.expr(HandlerCall(name: "length_", target: Variable(name: "v"))) == "v's length_()")
    // No argument: the owner is written with `'s`, also for a property of something.
    #expect(f.expr(HandlerCall(name: "alloc", target: objcTarget)) == "current application's NSString's alloc()")
}

/**
 A coercion given to a command has parentheses. Without them the
 compiler reads `as` as a parameter of the command, or as a coercion of
 what the command gives back: `osacompile` makes another script from
 `do shell script x as text`.
 */
@Test func `a coercion given to a command has parentheses`() throws {
    let formatter = try contractFormatter()
    let text = Coerce(value: Variable(name: "x"), type: Keyword(code: .four("ctxt")))
    let direct = CommandCall(name: "do shell script", arguments: [DirectArgument(value: text)])
    #expect(formatter.expr(direct, .statement) == "do shell script (x as text)")
    let named = CommandCall(name: "write", arguments: [
        DirectArgument(value: Variable(name: "y")), NamedArgument(code: "refn", name: "to", value: text),
    ])
    #expect(formatter.expr(named, .statement) == "write y to (x as text)")
    // The parameter `as` of the command itself is not a coercion.
    let asParameter = CommandCall(name: "do shell script", arguments: [
        DirectArgument(value: Variable(name: "x")), NamedArgument(code: "rtyp", name: "as", value: Keyword(code: .four("ctxt"))),
    ])
    #expect(formatter.expr(asParameter, .statement) == "do shell script x as text")
    // A coercion inside an operation already has its parentheses.
    let joined = Binary(op: .concatenate, left: StringLiteral(value: "a"), right: text)
    #expect(formatter.expr(CommandCall(name: "log", arguments: [DirectArgument(value: joined)]), .statement) == #"log "a" & (x as text)"#)
}

/**
 After the word of a tight-binding function, the compiler reads one
 term, and not a whole expression: `ASCII character a + 1` is
 `(ASCII character a) + 1`. So an operation that is the direct
 parameter of such a command has parentheses. The code of the command
 has no such rule.
 */
@Test func `an operation given to a tight-binding function has parentheses`() throws {
    let formatter = try contractFormatter()
    let a = Variable(name: "a")
    let sum = Binary(op: .add, left: a, right: NumberLiteral(integer: 1))
    func call(_ value: any Expr, tight: Bool = true) -> CommandCall {
        let call = CommandCall(code: "sysontoc", name: "ASCII character", arguments: [DirectArgument(value: value)])
        call.bindsTightly = tight
        return call
    }
    #expect(formatter.expr(call(sum), .statement) == "ASCII character (a + 1)")
    #expect(formatter.expr(call(Binary(op: .concatenate, left: a, right: StringLiteral(value: "b"))), .statement) == #"ASCII character (a & "b")"#)
    #expect(formatter.expr(call(Unary(op: .not, value: a)), .statement) == "ASCII character (not a)")
    // A coercion has one pair of parentheses, as after any command.
    #expect(formatter.expr(call(Coerce(value: a, type: Keyword(code: .four("long")))), .statement) == "ASCII character (a as integer)")
    // One term needs none: a name, a minus sign, a call to a handler.
    #expect(formatter.expr(call(a), .statement) == "ASCII character a")
    #expect(formatter.expr(call(Unary(op: .negate, value: a)), .statement) == "ASCII character -a")
    #expect(formatter.expr(call(HandlerCall(name: "f", arguments: [sum])), .statement) == "ASCII character f(a + 1)")
    // The call is one term of the operation around it.
    #expect(formatter.expr(Binary(op: .add, left: call(a), right: NumberLiteral(integer: 1)), .statement) == "(ASCII character a) + 1")
    // A command without the mark takes the whole operation.
    #expect(formatter.expr(call(sum, tight: false), .statement) == "ASCII character a + 1")
    // So does the code of the command: `«event sysontoc» a + 1` is the character of the sum.
    let raw = call(sum)
    raw.keepsCode = true
    #expect(formatter.expr(raw, .statement) == "«event sysontoc» a + 1")
}

/**
 A label has a word only when its command gives it one. The word that
 another command has for the same code is not used: after an unknown
 command, `as text` would be read as a coercion.
 */
@Test func `a label without a word of its command is printed raw`() throws {
    let formatter = try contractFormatter()
    let call = CommandCall(code: "abcdefgh", arguments: [
        DirectArgument(value: NumberLiteral(integer: 2)),
        NamedArgument(code: "rtyp", value: Keyword(code: .four("ctxt"))),
        NamedArgument(code: "pnam", value: Variable(name: "v")),
        FlagArgument(code: "flag", enabled: true),
        NamedArgument(code: "nope", value: BooleanLiteral(value: false)),
    ])
    #expect(formatter.expr(call, .statement) == "«event abcdefgh» 2 with «class flag» without «class nope» given «class rtyp»:text, name:v")
    // Without terminology every label is raw.
    #expect(SourceFormatter().expr(call, .statement).text.hasSuffix("given «class rtyp»:«class ctxt», «class pnam»:v"))
    // With its word, a flag is `with` or `without`, and a label is its word.
    let known = CommandCall(name: "display dialog", arguments: [
        DirectArgument(value: StringLiteral(value: "x")),
        FlagArgument(code: "htxt", name: "hidden answer", enabled: true),
        NamedArgument(code: "zzzz", value: NumberLiteral(integer: 1)),
    ])
    #expect(formatter.expr(known, .statement) == #"display dialog "x" with hidden answer given «class zzzz»:1"#)
    // The labels of `error` are words of the language.
    let error = ErrorStmt(arguments: [
        DirectArgument(value: StringLiteral(value: "boom")), NamedArgument(code: "errn", value: NumberLiteral(integer: 42)),
        NamedArgument(code: "erob", value: Variable(name: "x")),
    ])
    #expect(SourceFormatter().line(error) == #"error "boom" number 42 from x"#)
}

/**
 The compiler reads a label of a command wherever it finds one in the
 line of the command, also inside a value. `offset of "a" in name of x`
 is refused: "The of parameter is specified more than once." So a
 value that has a label outside parentheses gets its own.
 */
@Test func `a value that has a label of its command has parentheses`() throws {
    let formatter = try contractFormatter()
    let x = Variable(name: "x")
    let name = Specifier(kind: .property, object: Keyword(code: .four("pnam")), container: x)
    let offset = CommandCall(code: "sysooffs", arguments: [
        NamedArgument(code: "psof", name: "of", value: StringLiteral(value: "a")), NamedArgument(code: "psin", name: "in", value: name),
    ])
    #expect(formatter.expr(offset, .statement) == #"offset of "a" in (name of x)"#)
    // A property of the same dictionary with the word of the label: bars would name another thing.
    let volume = Specifier(kind: .property, object: Keyword(code: .four("ouvl")), container: x)
    let set = CommandCall(code: "aevtstvl", arguments: [NamedArgument(code: "ouvl", name: "output volume", value: volume)])
    #expect(formatter.expr(set, .statement) == "set volume output volume (output volume of x)")
    // What a list, a text or a call holds is not read as a label.
    let dialog = CommandCall(code: "sysodlog", arguments: [
        DirectArgument(value: StringLiteral(value: "buttons of x")),
        NamedArgument(code: "btns", name: "buttons", value: List(elements: [name])),
    ])
    #expect(formatter.expr(dialog, .statement) == #"display dialog "buttons of x" buttons {name of x}"#)
}

/** `get x` and `a reference to x` are not read as a value after a label: "Expected expression but found “get”". */
@Test func `get and a reference to have parentheses after a label`() throws {
    let formatter = try contractFormatter()
    let x = Variable(name: "x")
    let name = Specifier(kind: .property, object: Keyword(code: .four("pnam")), container: x)
    let dialog = CommandCall(code: "sysodlog", arguments: [
        DirectArgument(value: GetExpr(value: name)), NamedArgument(code: "btns", name: "buttons", value: GetExpr(value: name)),
        NamedArgument(code: "dtxt", name: "default answer", value: Reference(value: x)),
    ])
    #expect(formatter.expr(dialog, .statement) == "display dialog (get name of x) buttons (get name of x) default answer (a reference to x)")
}

/**
 A name of the user that is a label of the command has bars in the
 arguments of this command, and only there: Apple's formatter writes
 the same. In a call inside, the labels are those of that call.
 */
@Test func `a name that is a label of its command has bars in its arguments`() throws {
    let formatter = try contractFormatter()
    let buttons = Variable(name: "buttons")
    let s = Variable(name: "s")
    let part = Specifier(kind: .property, object: Variable(name: "buttons"), container: s)
    let dialog = CommandCall(code: "sysodlog", arguments: [
        DirectArgument(value: buttons), NamedArgument(code: "btns", name: "buttons", value: List(elements: [part])),
        NamedArgument(code: "dflt", name: "default button", value: HandlerCall(name: "f", arguments: [buttons])),
    ])
    #expect(formatter.expr(dialog, .statement) == "display dialog |buttons| buttons {|buttons| of s} default button f(buttons)")
    #expect(formatter.stmt(SetStmt(target: s, value: part), 0) == "set s to buttons of s")
    // `buttons` is not a label of `choose from list`.
    let choose = CommandCall(code: "gtqpchlt", arguments: [DirectArgument(value: dialog)])
    #expect(formatter.expr(choose, .statement) == "choose from list (display dialog |buttons| buttons {|buttons| of s} default button f(buttons))")
    #expect(formatter.expr(CommandCall(code: "gtqpchlt", arguments: [DirectArgument(value: buttons)]), .statement) == "choose from list buttons")
}

/** The words that `hasLabel` reads: those outside every pair, in the order of the text. */
@Test func `the words of a value that are read as a label`() throws {
    let formatter = try contractFormatter()
    let labels = [["in"], ["giving", "up", "after"], ["output", "volume"]]
    #expect(formatter.hasLabel("name of x in y", labels))
    #expect(formatter.hasLabel("Output Volume of s", labels))
    #expect(formatter.hasLabel("x giving up after 2", labels))
    #expect(!formatter.hasLabel("(name of x in y)", labels))
    #expect(!formatter.hasLabel("{a in b} & [in] & \"in \\\" in\" & |in| & «class in  »", labels))
    #expect(!formatter.hasLabel("giving up, after", labels))
    #expect(!formatter.hasLabel("output (1) volume", labels))
    #expect(!formatter.hasLabel("inside within", labels))
    #expect(!formatter.hasLabel("name of x in y", []))
}
