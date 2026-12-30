import Foundation
@testable import OSAToolbox
import Testing
import TestSupport

/** The scripts of a tree from the input down: each one is the first that the one before carries. */
private func firsts(_ tree: CarriedScript) -> [CarriedScript] {
    var scripts = [tree]
    while let next = scripts[scripts.count - 1].carried.first {
        scripts.append(next)
    }
    return scripts
}

/** Loaders one inside the other, around the script that `seccon.scpt` carries: `count` loaders in all. */
private func loaders(_ count: Int) throws -> [UInt8] {
    let loader = try TestData.bytes("seccon.scpt")
    var data = loader
    for _ in 1 ..< count {
        data = try carrying(data, in: loader)
    }
    return data
}

@Test func `a script that carries none is a tree of one script`() throws {
    let demo = try TestData.bytes("demo.scpt")
    #expect(try carriedScripts(of: demo) == CarriedScript(size: demo.count))
    let javaScript = try TestData.bytes("jxa/hello.scpt")
    #expect(try carriedScripts(of: javaScript) == CarriedScript(size: javaScript.count, language: .javaScript))
    #expect(throws: (any Error).self) {
        try carriedScripts(of: Array("no compiled script".utf8))
    }
}

/**
 The tree has every script that is stored in another one, and it tells
 the one that `decompile` opens by itself: the one of a loader.

 ```
 seccon.scpt                 a loader, and the script that it runs
 the same, changed           a script that does more than run its data, and that data
 the first around the second three scripts: the loader is the only one that is opened
 the second around itself    three scripts, and none is opened
 ```
 */
@Test func `the tree tells each script that is carried, and the one that a loader runs`() throws {
    let loader = try TestData.bytes("seccon.scpt")
    let inner = try #require(decompile(loader).scriptRange).count
    let more = try scriptThatDoesMore()

    var tree = try carriedScripts(of: loader)
    #expect(tree.size == loader.count && tree.language == .appleScript && !tree.isDataAlone && !tree.isCut)
    #expect(tree.opened == 0)
    #expect(tree.carried == [CarriedScript(size: inner)])

    tree = try carriedScripts(of: more)
    #expect(tree.opened == nil)
    #expect(tree.carried == [CarriedScript(size: inner)])

    let both = try carrying(more, in: loader)
    tree = try carriedScripts(of: both)
    #expect(firsts(tree).map(\.size) == [both.count, more.count, inner])
    #expect(firsts(tree).map(\.opened) == [0, nil, nil])
    #expect(firsts(tree).allSatisfy { $0.carried.count <= 1 && !$0.isCut })

    tree = try carriedScripts(of: carrying(more, in: more))
    #expect(firsts(tree).map(\.size) == [more.count + more.count - inner, more.count, inner])
    #expect(firsts(tree).map(\.opened) == [nil, nil, nil])
}

/** A file that is the data of a script alone has no code: `decompile` opens the script, as it opens the one of a loader. */
@Test func `the tree tells a file that is the data of a script alone`() throws {
    let inner = try TestData.bytes("demo.scpt")
    let size = UInt32(inner.count + 4)
    let count = (0 ..< 4).map { UInt8(truncatingIfNeeded: size >> (24 - 8 * UInt32($0))) }
    let data = Array("FasdUAS 1.101.10".utf8) + [18, 0, 0, 0, 0, 13] + count + Array("scpt".utf8) + inner
    let tree = try carriedScripts(of: data)
    #expect(tree.isDataAlone && tree.opened == 0)
    #expect(tree.carried == [CarriedScript(size: inner.count)])
    #expect(try decompile(data, options: DecompileOptions(carriedPath: [0])).source == decompile(inner).source)
}

/**
 `carriedPath` reads any script of the tree, itself: what it carries
 is not opened, and the code around it is not in the result.

 ```
 set res to run script «data scpt…»              []        the loader
   set res to do shell script «data scpt…»       [0]       the script that it runs, which does more
     use framework "Foundation" …                [0, 0]    the script that this one carries
 ```
 */
@Test func `a script of the tree is read by its place`() throws {
    let loader = try TestData.bytes("seccon.scpt")
    let more = try scriptThatDoesMore()
    let both = try carrying(more, in: loader)
    func read(_ data: [UInt8], _ path: [Int]) throws -> DecompileResult {
        try decompile(data, options: DecompileOptions(carriedPath: path))
    }

    // The input itself: the same as `disableEmbeddedUnwrap`.
    let outer = try read(both, [])
    #expect(try outer.source == decompile(both, options: DecompileOptions(disableEmbeddedUnwrap: true)).source)
    #expect(outer.source.hasPrefix("set res to run script «data scpt"))
    #expect(!outer.embedded && !outer.omitsOuterCode && outer.scriptRange == 0 ..< both.count)

    // The script that the loader runs: `decompile` opens it by itself, and prints it in the same way.
    let middle = try read(both, [0])
    #expect(try middle.source == decompile(both).source)
    #expect(middle.source.hasPrefix("set res to do shell script «data scpt"))
    #expect(middle.embedded && middle.omitsOuterCode && !middle.holdsUnopenedScript)
    #expect(try Array(both[#require(middle.scriptRange)]) == more)

    // The script inside that one.
    let last = try read(both, [0, 0])
    #expect(try last.source == decompile(loader).source)
    #expect(last.embedded && last.omitsOuterCode)
    #expect(try Array(both[#require(last.scriptRange)]) == Array(loader[#require(decompile(loader).scriptRange)]))

    // A script that does more around itself: the other two options do not reach the last script.
    let twice = try carrying(more, in: more)
    #expect(try read(twice, [0]).source == decompile(twice, options: DecompileOptions(forceEmbeddedUnwrap: true)).source)
    #expect(try read(twice, [0, 0]).source == decompile(loader).source)
    // The other options about stored scripts do nothing then.
    #expect(try decompile(twice, options: DecompileOptions(disableEmbeddedUnwrap: true, forceEmbeddedUnwrap: true, carriedPath: [0, 0])).source == last.source)
    #expect(try decompile(twice, options: DecompileOptions(strict: true, carriedPath: [0, 0])).source == last.source)

    // The place of no script.
    for path in [[1], [0, 1], [0, 0, 0], [-1]] {
        #expect(throws: (any Error).self, "\(path)") {
            try read(both, path)
        }
    }
    #expect(throws: (any Error).self) {
        try read(TestData.bytes("jxa/hello.scpt"), [0])
    }
    #expect(try read(TestData.bytes("jxa/hello.scpt"), []).language == .javaScript)
}

/**
 `decompile` opens eight scripts by itself, and no more. The tree goes
 deeper, and a script that is asked for by its place is read where it
 is: the reader chose it.
 */
@Test func `scripts that are too deep to be opened are in the tree, and each one is read by its place`() throws {
    let data = try loaders(10)
    #expect(throws: (any Error).self) {
        try decompile(data)
    }
    let tree = try carriedScripts(of: data)
    // Ten loaders, and the script that the last one runs.
    #expect(firsts(tree).count == 11)
    #expect(firsts(tree).map(\.opened) == Array(repeating: 0, count: 10) + [nil])
    #expect(firsts(tree).allSatisfy { !$0.isCut })
    let last = try decompile(data, options: DecompileOptions(carriedPath: Array(repeating: 0, count: 10)))
    #expect(try last.source == decompile(TestData.bytes("seccon.scpt")).source)
    #expect(try decompile(data, options: DecompileOptions(carriedPath: Array(repeating: 0, count: 9))).source.hasPrefix("set res to run script «data scpt"))
}

/** The tree has limits: a file can be made of thousands of scripts. A script whose scripts are not all in the tree says so. */
@Test func `the tree of carried scripts has a depth and a size`() throws {
    let data = try loaders(maximumCarriedDepth + 4)
    let deep = try firsts(carriedScripts(of: data))
    // The input, and the scripts under it down to the limit.
    #expect(deep.count == maximumCarriedDepth + 1)
    #expect(deep.dropLast().allSatisfy { $0.opened == 0 && !$0.isCut })
    let last = try #require(deep.last)
    #expect(last.isCut && last.carried.isEmpty && last.opened == nil)
    // The last script of the tree is read, and none under it.
    #expect(try decompile(data, options: DecompileOptions(carriedPath: Array(repeating: 0, count: maximumCarriedDepth))).source.hasPrefix("set res to run script"))
    #expect(throws: (any Error).self) {
        try decompile(data, options: DecompileOptions(carriedPath: Array(repeating: 0, count: maximumCarriedDepth + 1)))
    }

    // Two scripts in all under the input.
    let few = try firsts(carriedScripts(of: data, most: 2))
    #expect(few.count == 3)
    #expect(few.map(\.isCut) == [false, false, true])
    #expect(few.map(\.opened) == [0, 0, nil])
    #expect(maximumCarriedScripts > maximumCarriedDepth)
}
