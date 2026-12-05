import AST
@testable import Decompilation
import Extensions
import FAS
import Model
import Terminology
import Testing

/**
 The source of a handler `f(x, y)` with this code. Its only literal is
 a code of four bytes, so `PushGlobal 0` reads the global with that
 code.
 */
private func source(global: String, _ opcodes: [UInt8]) throws -> String {
    let vector = Vector(type: 16, hasType: true, children: [
        .null, bytes("f"), .null, .vector(Vector(children: [.null, .null, .vector(Vector(children: [bytes("x"), bytes("y")]))])), .null,
        .vector(Vector(children: [bytes("x"), bytes("y")])),
        .vector(Vector(children: [code(global)])), .bytes(opcodes),
    ])
    let function = try #require(Function(offset: 2, vector: vector))
    let terms = try Registry.default()
    let decompiler = Decompiler(script: CompiledScript(), options: RebuildOptions(strict: true, terms: terms))
    let text = try format(Script(handlers: [decompiler.function(function, [])]), terms: terms)
    return text.split(separator: "\n").dropFirst().dropLast().map { $0.drop { $0 == " " } }.joined(separator: "\n")
}

/**
 Thirteen codes are globals of the language: `PushGlobal` reads them.
 The compiler reads the value of a global as it reads a property, with
 `GetData`. The word `return` is the exception: it is never read that
 way, and its raw form is. So the tool prints the raw form where the
 global was read:

 ```
 return return               PushGlobal 'ret ', Return
 return «property ret »      PushGlobal 'ret ', GetData, Return
 ```

 `osacompile` was asked for the word and for the raw form in 60
 places.
 */
@Test func `the global return keeps its code where the compiler reads it`() throws {
    #expect(try source(global: "ret ", [0xc0, 0x0f, 0x0f]) == "return return")
    #expect(try source(global: "ret ", [0xc0, 0x45, 0x0f, 0x0f]) == "return «property ret »")
    // An item of a list: PushGlobal, GetData, PushGlobal, Push2, MakeVector.
    #expect(try source(global: "ret ", [0xc0, 0x45, 0xc0, 0x6c, 0x76, 0x0f, 0x0f]) == "return {«property ret », return}")
    // `set` reads the value that it takes, so the two forms are one code there.
    #expect(try source(global: "ret ", [0xc0, 0x45, 0xb1, 0x0f]) == "set y to return")
    // With `get`, the raw form is read twice.
    #expect(try source(global: "ret ", [0xc0, 0x45, 0x45, 0xb1, 0x0f]) == "set y to get «property ret »")
    // `a reference to return` is stored as `return of me`: only the raw form is the global there.
    #expect(try source(global: "ret ", [0xc0, 0x11, 0x0f, 0x0f]) == "return a reference to «property ret »")
    #expect(try source(global: "tab ", [0xc0, 0x11, 0x0f, 0x0f]) == "return a reference to tab")
}

/**
 Every other global has a word that compiles to the same code as its
 raw form. The tool prints the word, and it prints `get` where the
 source has it: the compiler does not read an operand of `&` by
 itself.
 */
@Test func `a get around a global of the language is kept`() throws {
    #expect(try source(global: "tab ", [0xc0, 0x45, 0x0f, 0x0f]) == "return tab")
    #expect(try source(global: "pi  ", [0xc0, 0x45, 0xb1, 0x0f]) == "set y to pi")
    // PushGlobal, GetData, PushVariable 0, Concatenate.
    #expect(try source(global: "tab ", [0xc0, 0x45, 0xa0, 0x25, 0x0f, 0x0f]) == "return (get tab) & x")
    #expect(try source(global: "tab ", [0xc0, 0xa0, 0x25, 0x0f, 0x0f]) == "return tab & x")
    #expect(try source(global: "tab ", [0xc0, 0x45, 0x45, 0xb1, 0x0f]) == "set y to get tab")
}

/**
 The code 'scnd' is a global too, but its word `seconds` is a class,
 the unit of a duration: the compiler stores the class for the word.
 Only the raw form is the global.
 */
@Test func `the global with the code of seconds keeps its code`() throws {
    #expect(try source(global: "scnd", [0xc0, 0x45, 0x0f, 0x0f]) == "return «property scnd»")
    #expect(try source(global: "scnd", [0xc0, 0x45, 0xb1, 0x0f]) == "set y to «property scnd»")
    #expect(try source(global: "min ", [0xc0, 0x45, 0x0f, 0x0f]) == "return minutes")
}
