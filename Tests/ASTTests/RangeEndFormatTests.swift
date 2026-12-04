@testable import AST
import Extensions
import Terminology
import Testing

private var one: NumberLiteral {
    NumberLiteral(integer: 1)
}

private func word(_ index: Int64, of container: any Expr) -> Specifier {
    Specifier(kind: .index, object: Keyword(code: .four("cwor")), container: container, from: NumberLiteral(integer: index))
}

private func property(_ code: Code4, of container: any Expr) -> Specifier {
    Specifier(kind: .property, object: Keyword(code: .four(code)), container: container)
}

private func range(_ code: Code4, of container: any Expr, _ from: any Expr, _ to: any Expr) -> Specifier {
    Specifier(kind: .range, object: Keyword(code: .four(code)), container: container, from: from, to: to)
}

private func global(_ code: Code4, isPart: Bool) -> Keyword {
    let word = Keyword(code: .four(code))
    word.isGlobal = true
    word.isPart = isPart
    return word
}

/**
 An end of a range can be a part of the container of the range. The
 compiler stores `word 2 of x` in the end, with the container itself,
 the same object. The source names the container once:

 ```
 text 1 thru word 2 of x          text 1 thru (word 2 of x) of x is other code:
 text from word 2 to 9 of x       `x` is read a second time
 ```

 `osacompile` gives the code of each line for the source that is
 printed. With `thru`, a first end that is a part would be read with
 the class: `text word 2 thru 9 of x` is `text (words 2 thru 9) of x`.
 */
@Test func `an end of a range that is a part of the container has no container`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    #expect(f.expr(range("ctxt", of: x, one, property("leng", of: x))) == "text 1 thru length of x")
    #expect(f.expr(range("ctxt", of: x, one, word(2, of: x))) == "text 1 thru word 2 of x")
    #expect(f.expr(range("ctxt", of: x, property("leng", of: x), one)) == "text from length to 1 of x")
    #expect(f.expr(range("ctxt", of: x, word(2, of: x), one)) == "text from word 2 to 1 of x")
    #expect(f.expr(range("ctxt", of: x, word(2, of: x), property("leng", of: x))) == "text from word 2 to length of x")
    // A part of a part.
    #expect(f.expr(range("ctxt", of: x, one, property("pnam", of: word(2, of: x)))) == "text 1 thru name of word 2 of x")
    // The container itself is `it`.
    #expect(f.expr(range("ctxt", of: x, one, x)) == "text 1 thru it of x")
    #expect(f.expr(range("ctxt", of: x, x, one)) == "text it thru 1 of x")
    // Another object that is written the same way is read a second time.
    #expect(f.expr(range("ctxt", of: x, one, property("leng", of: Variable(name: "x")))) == "text 1 thru (length of x) of x")
    #expect(f.expr(range("ctxt", of: x, one, Variable(name: "x"))) == "text 1 thru x of x")
}

/**
 A part can be a range too. Its ends are parts of the same container,
 and no end names it.
 */
@Test func `a range that is an end of a range has ends of the same container`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    let words = range("cwor", of: x, one, property("leng", of: x))
    #expect(f.expr(range("ctxt", of: x, words, NumberLiteral(integer: 9))) == "text from words 1 thru length to 9 of x")
    #expect(f.expr(range("ctxt", of: x, one, range("cwor", of: x, word(1, of: x), x))) == "text 1 thru words from word 1 to it of x")
    // Alone, the range names its container.
    #expect(f.expr(words) == "words 1 thru length of x")
}

/**
 In an end of a range, the word `it` is the container of the range.
 The target of the `tell` block is written with `get` there, and so
 is a part of the target. Inside another expression the words have
 their usual sense.
 */
@Test func `the target of the block has get in an end of a range`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    #expect(f.expr(range("ctxt", of: x, one, It())) == "text 1 thru (get it) of x")
    #expect(f.expr(range("ctxt", of: x, It(), one)) == "text (get it) thru 1 of x")
    #expect(f.expr(range("ctxt", of: x, one, property("leng", of: It()))) == "text 1 thru (length of (get it)) of x")
    #expect(f.expr(range("ctxt", of: x, one, GetExpr(value: property("leng", of: It())))) == "text 1 thru (get length) of x")
    #expect(f.expr(range("ctxt", of: x, one, Unary(op: .negate, value: property("leng", of: It())))) == "text 1 thru (-(length)) of x")
    // The range of the target itself: the container is `it`, and its copy is the end.
    let target = It()
    #expect(f.expr(range("ctxt", of: target, one, target)) == "text 1 thru it")
}

/**
 A global of the language that stands for a part is written alone:
 the compiler gives it no `Pop` (see `Keyword.isPart`). The word
 `return` with a `Pop` is a value like any other, and its raw form is
 the one with no `Pop`.
 */
@Test func `a global that stands for a part is written alone`() throws {
    let f = try contractFormatter()
    let x = Variable(name: "x")
    #expect(f.expr(range("ctxt", of: x, one, global("tab ", isPart: true))) == "text 1 thru tab of x")
    #expect(f.expr(range("ctxt", of: x, global("tab ", isPart: true), one)) == "text tab thru 1 of x")
    #expect(f.expr(range("ctxt", of: x, word(1, of: x), global("pi  ", isPart: true))) == "text from word 1 to pi of x")
    #expect(f.expr(range("ctxt", of: x, one, global("ret ", isPart: true))) == "text 1 thru «property ret » of x")
    #expect(f.expr(range("ctxt", of: x, one, global("ret ", isPart: false))) == "text 1 thru (return) of x")
    #expect(f.expr(range("ctxt", of: x, one, global("scnd", isPart: true))) == "text 1 thru «property scnd» of x")
}

/**
 In the test of a filter, `it` is the object that is tested, and a
 property with no container is one of that object. The target of the
 `tell` block is `(get it)` in a side of a comparison:

 ```
 every item of x whose name = it                 the tested object
 every item of x whose name = (get it)           the target
 every item of x whose name = name of (get it)   a part of the target
 every item of x whose name = (get name)         the value of that part
 ```
 */
@Test func `the target of the block has get in a side of a test`() throws {
    let f = try contractFormatter()
    let tested = It(isTested: true)
    let items = Specifier(kind: .every, object: Keyword(code: .four("cobj")), container: Variable(name: "x"))
    func filter(_ test: any Expr) -> SourceText {
        f.expr(Whose(object: items, predicate: test))
    }
    let name = property("pnam", of: tested)
    #expect(filter(Binary(op: .equal, left: name, right: tested)) == "every item of x whose name = it")
    #expect(filter(Binary(op: .equal, left: name, right: It())) == "every item of x whose name = (get it)")
    #expect(filter(Binary(op: .contains, left: It(), right: tested)) == "every item of x whose (get it) contains it")
    #expect(filter(Binary(op: .equal, left: name, right: property("pnam", of: It()))) == "every item of x whose name = name of (get it)")
    #expect(filter(Binary(op: .equal, left: name, right: GetExpr(value: property("pnam", of: It())))) == "every item of x whose name = (get name)")
    // `and`, `or` and `not` join comparisons.
    let target = Binary(op: .equal, left: name, right: It())
    let size = Binary(op: .greater, left: property("leng", of: tested), right: NumberLiteral(integer: 2))
    #expect(filter(Binary(op: .and, left: size, right: target)) == "every item of x whose length > 2 and name = (get it)")
    #expect(filter(Unary(op: .not, value: target)) == "every item of x whose not (name = (get it))")
    // Outside a test, the word is the target.
    #expect(f.expr(Binary(op: .equal, left: property("pnam", of: It()), right: It())) == "name = it")
}
