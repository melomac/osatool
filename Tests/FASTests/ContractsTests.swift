import Extensions
@testable import FAS
import Testing

/**
 Makes a parser over `data`, in the state `FAS.parse` gives it: default
 limits, and an empty table of references.
 */
func contractParser(_ data: [UInt8]) -> Parser {
    Parser(data: data, options: ParseOptions(limits: .defaults()))
}

/**
 No reference is special. Reference 0 is the root object: Apple's writer
 gives the first number to the first object it stores. Before the root is
 loaded, 0 is not known, as any other number.
 */
@Test func `reference zero is the root object`() throws {
    let parser = contractParser([])
    #expect(parser.lookup(0) == nil)
    #expect(parser.lookup(1) == nil)

    // A root block with two items: the block itself, and the integer 7.
    //   0e 0000 0002  00  0000 ffff      value block, reference 0, two items
    //   03 ffff 0007                     the integer 7
    let data = Array("FasdUAS 1.101.10".utf8) + [0x0e, 0, 0, 0, 2, 0, 0, 0, 0xff, 0xff, 3, 0xff, 0xff, 0, 7]
    let document = try parse(data, options: ParseOptions())
    let root = try #require(document.root.vector)
    #expect(root.children.count == 3)
    #expect(root.children[1] == document.root, "the first item is the root itself")
    #expect(root.children[2] == .integer(7))
    #expect(document.diagnostics.isEmpty)
}

@Test func `primitive object contracts`() throws {
    // Case "symbol".
    do {
        var parser = contractParser([])
        #expect(try parser.loadBody(-1, 1, 0) == .null, "zero symbol")
        parser = contractParser([0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88])
        expectError(containing: "must be zero") {
            try parser.loadBody(-1, 1, 8)
        }
    }

    // Case "immediate-size-errors".
    do {
        let parser = contractParser([])
        expectError(containing: "must be 4") {
            try parser.loadBody(-1, 7, 3)
        }
        expectError(containing: "must be 8") {
            try parser.loadBody(-1, 8, 4)
        }
    }

    // Case "long-and-float".
    do {
        let negative: Int32 = -2
        let data = bigEndian32(UInt32(bitPattern: negative)) + bigEndian64(3.25.bitPattern)
        let parser = contractParser(data)
        let integer = try parser.loadBody(-1, 7, 4)
        #expect(integer == .integer(-2))
        let real = try parser.loadBody(-1, 8, 8)
        #expect(real == .real(3.25))
    }

    // Case "unicode-text-and-style".
    do {
        let text: [UInt8] = [0, UInt8(ascii: "H"), 0, UInt8(ascii: "i")]
        let style: [UInt8] = [0, 0]
        let data = bigEndian16(text.count) + text + bigEndian16(style.count) + style
        let value = try contractParser(data).loadBody(-1, 12, UInt16(data.count))
        #expect(value == .object(.unicodeText(UnicodeText(text: text, style: style))))

        let invalidStyle: [UInt8] = [0, 0, 0, 2, 0, 1] + [UInt8](repeating: 0, count: 19)
        expectError(containing: "style table size") {
            try contractParser(invalidStyle).loadBody(-1, 12, 6)
        }
    }
}

@Test func `code identifier contracts`() throws {
    let valid: [(name: String, tag: UInt8, size: UInt16, data: String, want: StoredCode)] = [
        ("eight-byte", 11, 8, "ABCDEFGH", 0x4142_4344_4546_4748),
        ("four-byte", 10, 4, "ABCD", 0x4142_4344),
        ("alternate-four-byte", 47, 4, "WXYZ", 0x5758_595a),
        // Eight bytes that start with zero bytes are not a shorter code.
        ("eight-byte with zero bytes", 11, 8, "\0\0\0\0yes ", StoredCode(0x7965_7320, count: 8)),
        ("eight-byte with one zero byte", 11, 8, "\0BCDEFGH", StoredCode(0x42_4344_4546_4748, count: 8)),
    ]
    for test in valid {
        let value = try contractParser([test.tag] + Array(test.data.utf8)).loadBody(-1, 10, test.size)
        #expect(value == .object(.constant(test.want)), "\(test.name)")
    }

    let wrongSizes: [(tag: UInt8, size: UInt16)] = [(11, 4), (10, 8), (46, 8)]
    for test in wrongSizes {
        #expect(throws: (any Error).self, "tag \(test.tag) size \(test.size) accepted") {
            try contractParser([test.tag]).loadBody(-1, 10, test.size)
        }
    }

    expectError(containing: "unknown code identifier tag") {
        try contractParser([0xff]).loadBody(-1, 10, 4)
    }
}

/**
 A block of raw data is one stored object. Two slots with the same
 reference hold the same block. A block that is stored again with the
 same bytes is another object: the source wrote the value two times.

 ```
 property e : date "…"       reference 2
 property f : e              reference 2 again
 property g : date "…"       reference 3, the same bytes
 ```
 */
@Test func `two references to a block of raw data give one object`() throws {
    let block: [UInt8] = [13] + Array("ldt ".utf8) + [0, 0, 0, 0, 0, 0, 0, 1]
    let stream: [UInt8] = [16, 0, 1, 0, 3, 0, 2, 0, 2, 0, 3] + [15, 0, 2, 0, 12] + block + [15, 0, 3, 0, 12] + block
    let parser = contractParser(stream)
    let root = try parser.loadObject(1)
    #expect(parser.reader.remaining == 0)
    let children = try #require(root.vector?.children)
    guard children.count == 3, case let .rawData(first) = children[0], case let .rawData(second) = children[1], case let .rawData(third) = children[2] else {
        Issue.record("three blocks of raw data are expected")
        return
    }
    #expect(first === second)
    #expect(first !== third && first == third)
    // The outline shows which place holds a block again.
    #expect(Document(root: root).outline() == """
    root: vector #1 [3]
      vector[0]: raw data 6c6474200000000000000001
      vector[1]: same raw data 6c6474200000000000000001
      vector[2]: raw data 6c6474200000000000000001

    """)
}

@Test func `data block contracts`() throws {
    let scriptData = Array("scptDATA".utf8)

    // Case "typed-short-and-long".
    do {
        let short = contractParser([13] + scriptData)
        var value = try short.loadBody(9, 15, 8)
        #expect(value == .rawData(RawData(scriptData)), "short data")
        #expect(short.lookup(9) == value, "short data was not registered")

        let data: [UInt8] = [13] + bigEndian32(8) + scriptData
        value = try contractParser(data).loadBody(-1, 18, 0)
        #expect(value == .rawData(RawData(scriptData)), "long data")
    }

    // Case "untyped-short-and-long".
    do {
        var value = try contractParser(Array("hello".utf8)).loadBody(-1, 17, 5)
        #expect(value == .bytes(Array("hello".utf8)), "short bytes")
        let data = bigEndian32(5) + Array("world".utf8)
        value = try contractParser(data).loadBody(-1, 19, 0)
        #expect(value == .bytes(Array("world".utf8)), "long bytes")
    }

    // Case "descriptor".
    do {
        let content = Array("payload".utf8)
        var data: [UInt8] = [8] + [UInt8](repeating: 0, count: 82)
        data += [UInt8](repeating: 0, count: 8)
        data += Array("alis".utf8)
        data += content
        let parser = contractParser(data)
        let value = try parser.loadBody(3, 15, UInt16(94 + content.count))
        #expect(value == .descriptor(Descriptor(type: "alis", content: content)))
        #expect(parser.lookup(3) == value, "descriptor was not registered")
    }
}

@Test func `user identifier contracts`() throws {
    func encode(_ key: String, _ value: String) -> [UInt8] {
        var data: [UInt8] = [48]
        data += bigEndian16(key.utf8.count)
        data += Array(key.utf8)
        data += bigEndian16(value.utf8.count)
        data += Array(value.utf8)
        return data
    }
    // The key is the name in lower case, and the value the name as it was typed.
    let tests: [(key: String, value: String, want: String)] = [
        ("totalcount", "totalCount", "totalCount"),
        ("sourceName", "", "sourceName"),
        ("été", "Été", "Été"),
    ]
    for test in tests {
        let encoded = encode(test.key, test.value)
        let parser = contractParser(encoded)
        let value = try parser.loadBody(-1, 11, UInt16(encoded.count - 1))
        #expect(value == .bytes(Array(test.want.utf8)))
        #expect(parser.diagnostics.isEmpty, "\(test.key)")
    }

    // The system knows an identifier by its key. A value that is another name is not
    // used: shown as `helper`, a call would read as one to another handler.
    let other = encode("evil", "helper")
    let parser = contractParser(other + other)
    #expect(try parser.loadBody(-1, 11, UInt16(other.count - 1)) == .bytes(Array("evil".utf8)))
    #expect(try parser.loadBody(-1, 11, UInt16(other.count - 1)) == .bytes(Array("evil".utf8)))
    // It is reported once for the two.
    #expect(parser.diagnostics.map(\.message) == [
        #"an identifier is shown as "helper" and kept as "evil": the system knows it by the second name, which is the one printed"#,
    ])

    #expect(throws: (any Error).self, "invalid marker accepted") {
        try contractParser([0]).loadBody(-1, 11, 0)
    }
    let oversized: [UInt8] = [48, 1, 0] + [UInt8](repeating: UInt8(ascii: "a"), count: 256) + [0, 0]
    #expect(throws: (any Error).self, "oversized identifier accepted") {
        try contractParser(oversized).loadBody(-1, 11, 0)
    }
}

/**
 The compiler writes the key of a name without bars in lower case, and
 the key of a name between bars as it is typed: `Foo` has the key `foo`
 and the value `Foo`, and `|Foo|` has the key `Foo` and no value. The
 two are shown as `Foo`. The parser notes the key with a capital letter,
 and it shows the other one by its key when it is told to. See
 `Document.barredNames`.

 The keys were read in files made by `osacompile`.
 */
@Test func `a key with a capital letter is noted, and a key can be shown in place of its value`() throws {
    func encode(_ key: String, _ value: String) -> [UInt8] {
        [48] + bigEndian16(key.utf8.count) + Array(key.utf8) + bigEndian16(value.utf8.count) + Array(value.utf8)
    }
    let names: [(key: String, value: String)] = [
        ("Foo", ""),
        ("foo", "Foo"),
        ("total", "Total"),
        ("my name", ""),
        ("été", "Été"),
    ]
    // The name that is shown for each identifier, read with `parser`.
    func shown(_ parser: Parser) throws -> [String] {
        try names.map { name in
            let encoded = encode(name.key, name.value)
            parser.reader = ByteReader(encoded)
            let value = try parser.loadBody(-1, 11, UInt16(encoded.count - 1))
            return try String(decoding: #require(value.bytes), as: UTF8.self)
        }
    }

    let first = contractParser([])
    #expect(try shown(first) == ["Foo", "Foo", "Total", "my name", "Été"])
    // Only the key `Foo` has a capital letter A to Z, and it is the value of the key `foo`.
    #expect(first.barredKeys == [Array("Foo".utf8)])
    #expect(first.keysOfValues[Array("Foo".utf8)] == [Array("foo".utf8)])
    #expect(first.keysOfValues[Array("Total".utf8)] == [Array("total".utf8)])

    // The second reading of such a file: the key `foo` is shown, and nothing is reported.
    let second = contractParser([])
    second.keysToShow = [Array("foo".utf8)]
    #expect(try shown(second) == ["Foo", "foo", "Total", "my name", "Été"])
    #expect(second.barredKeys == [Array("Foo".utf8)])
    #expect(second.diagnostics.isEmpty)
}

@Test func `composite object contracts`() throws {
    // Case "value-block-and-pointer-order".
    do {
        var parser = contractParser([15])
        var value = try parser.loadBody(5, 4, 0)
        #expect(value == .secondActor)
        #expect(parser.lookup(5) == .secondActor, "actor not registered")

        parser = contractParser([4, 0, 2, 0, 3])
        try parser.register(2, .integer(10))
        try parser.register(3, .integer(20))
        value = try parser.loadBody(6, 4, 2)
        let vector = try #require(value.vector)
        #expect(vector.type == 4)
        try #require(vector.children.count == 3)
        #expect(vector.children[1] == .integer(10))
        #expect(vector.children[2] == .integer(20))

        parser = contractParser([0, 4, 0, 5])
        try parser.register(4, .integer(1))
        try parser.register(5, .integer(2))
        value = try parser.loadBody(8, 16, 2)
        let children = try #require(value.vector).children
        try #require(children.count == 2)
        #expect(children[0] == .integer(1))
        #expect(children[1] == .integer(2))
    }

    // Case "statement".
    do {
        let parser = contractParser([9, 0, 10, 0, 20, 0, 30, 0, 4, 0, 5])
        try parser.register(4, .integer(1))
        try parser.register(5, .integer(2))
        let value = try parser.loadBody(7, 13, 2)
        guard case let .statement(statement) = value else {
            Issue.record("the value is \(value.typeName), want statement")
            return
        }
        #expect(statement.tag == 9)
        #expect(statement.typeInfo == 10)
        #expect(statement.start == 20)
        #expect(statement.end == 30)
        try #require(statement.children.count == 5)
        #expect(statement.children[3] == .integer(1))
        #expect(statement.children[4] == .integer(2))
    }

    // Case "empty-and-linked-list".
    do {
        var value = try contractParser([]).loadBody(-1, 2, 0)
        #expect(value.pair?.empty == true, "empty list")

        let parser = contractParser([0, 1, 0, 2])
        try parser.register(1, .integer(1))
        let tail = Value.pair(Pair(head: .integer(2), tail: .pair(Pair(empty: true))))
        try parser.register(2, tail)
        value = try parser.loadBody(-1, 2, 2)
        let head = try #require(value.pair)
        #expect(head.head == .integer(1))
        // Two containers are equal only when they are the same object.
        #expect(head.tail == tail, "the tail is not the registered object")
    }

    // Case "record-shapes".
    do {
        var value = try contractParser([]).loadBody(-1, 6, 0)
        #expect(value.binding?.empty == true, "empty record")
        #expect(throws: (any Error).self, "unknown record shape accepted") {
            try contractParser([]).loadBody(-1, 6, 2)
        }

        let parser = contractParser([0, 1, 0, 2, 0, 3])
        try parser.register(1, .bytes(Array("alpha".utf8)))
        try parser.register(2, .integer(9))
        try parser.register(3, .null)
        value = try parser.loadBody(12, 6, 3)
        let head = try #require(value.binding)
        #expect(head.key == .bytes(Array("alpha".utf8)))
        #expect(head.value == .integer(9))
        #expect(head.next == .null)
        #expect(parser.lookup(12) == value, "record head was not registered")
    }
}

@Test func `parser resource limits`() throws {
    let preamble = Array("FasdUAS 1.10".utf8) + Array("1.10".utf8)
    let data = preamble + [3, 0, 0, 0, 1]
    #expect(throws: (any Error).self, "input limit was not enforced") {
        try parse(data, options: ParseOptions(limits: Limits(maxInputBytes: 4)))
    }
    expectError(containing: "unknown FAS object type 255") {
        try contractParser([]).loadBody(-1, 255, 0)
    }
    let value = try contractParser([0xfe, 0xaa, 0xbb]).loadBody(-1, 15, 2)
    #expect(value == .typedData(TypedData(type: 0xfe, data: [0xaa, 0xbb])), "unknown runtime value")
}

/**
 The system reads the slots of the class of a typed block, and no
 other: for a script object, slots 0 to 4, and it empties slot 5 when
 the file is loaded (`FasLoad_SanitizeLoadedObject`). The table of the
 handlers is slot 4. A file changed by hand can store one slot more,
 with another table: read as the last slot, that one would be printed
 in place of the table that the system runs.
 */
@Test func `a typed block has the slots that the system reads`() throws {
    let parser = contractParser([])
    let table = Value.vector(Vector(children: [.null, .integer(1)]))
    let decoy = Value.vector(Vector(children: [.null, .integer(2)]))
    let script = Vector(type: 15, hasType: true, children: [.null, .null, .null, .null, table, decoy])
    try parser.fit(script)
    #expect(script.children.count == 5 && script.children.last == table)
    #expect(parser.diagnostics.map(\.message) == ["a script object holds 1 more value than the system reads in it: it is left out"])

    // As the compiler stores it, and with an empty slot more: nothing to report.
    let plain = contractParser([])
    let whole = Vector(type: 15, hasType: true, children: [.null, .null, .null, .null, table])
    let padded = Vector(type: 15, hasType: true, children: [.null, .null, .null, .null, table, .null])
    try plain.fit(whole)
    try plain.fit(padded)
    #expect(whole.children.count == 5 && padded.children.count == 5 && plain.diagnostics.isEmpty)

    // A function has eight slots.
    let function = Vector(type: 16, hasType: true, children: [Value](repeating: .null, count: 8) + [.integer(1), .integer(2)])
    try plain.fit(function)
    #expect(function.children.count == 8)
    #expect(plain.diagnostics.map(\.message) == ["a function holds 2 more values than the system reads in it: they are left out"])

    // A parameter with a type or a default value has four: the ones that are not stored are empty.
    let parameter = Vector(type: 123, hasType: true, children: [.null, .bytes(Array("x".utf8))])
    try plain.fit(parameter)
    #expect(parameter.children == [.null, .bytes(Array("x".utf8)), .null, .null])

    // In strict mode a value that is left out is an error.
    let strict = Parser(data: [], options: ParseOptions(strict: true, limits: .defaults()))
    #expect(throws: (any Error).self) {
        try strict.fit(Vector(type: 15, hasType: true, children: [.null, .null, .null, .null, table, decoy]))
    }
}
