import Extensions
import FAS
import Testing
import TestSupport

/** Small values are equal by content; containers only when they are the same object. */
@Test func `value equality`() {
    #expect(Value.integer(7) == .integer(7))
    #expect(Value.integer(7) != .integer(8))
    #expect(Value.integer(1) != .boolean(true))
    #expect(Value.bytes([1, 2]) == .bytes([1, 2]))
    #expect(Value.object(.constant(0x706e_616d)) == .object(.constant(0x706e_616d)))
    #expect(Value.object(.constant(1)) != .constant(1))
    #expect(Value.null.isNull)
    #expect(!Value.secondActor.isNull)

    let vector = Vector(children: [.integer(1)])
    let twin = Vector(children: [.integer(1)])
    #expect(Value.vector(vector) == .vector(vector))
    #expect(Value.vector(vector) != .vector(twin))
    #expect(Value.object(.vector(vector)) == .object(.vector(vector)))
    #expect(Value.pair(Pair(empty: true)) != .pair(Pair(empty: true)))

    // A block of raw data is equal to a block with the same bytes, and it is still another object.
    let block = RawData([1, 2])
    #expect(Value.rawData(block) == .rawData(RawData([1, 2])))
    #expect(Value.rawData(block) != .rawData(RawData([1, 3])))
    #expect(block !== RawData([1, 2]))
}

/**
 A code is a number and the count of its bytes. Eight bytes that start
 with four zero bytes hold the number of a code of four bytes, and they
 are another value: the outline of a file tells the two apart.
 */
@Test func `a stored code keeps the count of its bytes`() throws {
    let narrow = StoredCode(0x7965_7320, count: 4)
    let wide = StoredCode(0x7965_7320, count: 8)
    #expect(narrow != wide && Value.constant(narrow) != .constant(wide))
    #expect(narrow.hex == "79657320" && wide.hex == "0000000079657320")
    #expect(StoredCode("yes " as Code4) == narrow && StoredCode(EventCode(first: Code4(), second: "yes ")) == wide)
    // A number written in the code has four bytes when it fits in them.
    #expect((0x7965_7320 as StoredCode) == narrow && (0x7361_766f_7965_7320 as StoredCode).count == 8)

    // The fixture `return «constant testABCD»`, with four zero bytes in place of `test`.
    var data = try TestData.bytes("compiled/enumeration_unknown.scpt")
    let place = try #require(data.indices.first { data[$0...].starts(with: Array("testABCD".utf8)) })
    data.replaceSubrange(place ..< place + 4, with: [0, 0, 0, 0])
    let outline = try parse(data, options: ParseOptions()).outline(comparable: true)
    #expect(outline.contains("constant 0000000041424344"))
}

@Test func `reading one case`() {
    let vector = Vector()
    #expect(Value.bytes([65]).bytes == [65])
    #expect(Value.integer(65).bytes == nil)
    #expect(Value.vector(vector).vector === vector)
    #expect(Value.null.vector == nil)
    #expect(Value.object(.integer(3)).object == .integer(3))
    #expect(Value.constant(9).constant == 9)
    // A constant inside an object is not a bare constant.
    #expect(Value.object(.constant(9)).constant == nil)
}

@Test func `type names`() {
    #expect(Value.null.typeName == "nil")
    #expect(Value.real(1.5).typeName == "float")
    #expect(Value.unicodeText(UnicodeText()).typeName == "unicode-text")
    #expect(Value.vector(Vector()).typeName == "vector")
    // No value at all is not the stored nil.
    #expect(Value?.none.typeName == "nothing")
    #expect(Value?.some(.null).typeName == "nil")
}

/** The places are the words used in the path of a script object. */
@Test func `children and their places`() {
    func places(_ value: Value) -> [String] {
        value.children.map(\.place)
    }
    #expect(places(.integer(1)).isEmpty)
    #expect(places(.object(.integer(1))) == ["object"])
    #expect(places(.pair(Pair())) == ["head", "tail"])
    #expect(places(.binding(Binding())) == ["key", "value", "extra", "next"])
    #expect(places(.vector(Vector(children: [.null, .integer(2)]))) == ["vector[0]", "vector[1]"])
    #expect(places(.statement(Statement(children: [.null]))) == ["statement[0]"])

    let pair = Value.pair(Pair(head: .integer(1), tail: .integer(2)))
    #expect(pair.children.map(\.value) == [.integer(1), .integer(2)])
    #expect(Value.object(.integer(5)).children.first?.value == .integer(5))
}

@Test func `a walk enters a container once`() {
    let vector = Vector()
    let value = Value.vector(vector)
    var visited = Visited()
    // Each call says whether the walk may enter.
    var answers = [visited.enter(value), visited.enter(value), visited.enter(vector)]
    #expect(answers == [true, false, false])
    #expect(visited.contains(vector))

    // Another container with the same content is another node.
    answers = [visited.enter(.vector(Vector()))]
    #expect(answers == [true])

    // A value that is not a container can always be entered.
    answers = [
        visited.enter(.integer(1)), visited.enter(.integer(1)),
        visited.enter(.object(.integer(1))), visited.enter(.object(.integer(1))),
    ]
    #expect(answers == [true, true, true, true])

    // After `leave`, the container can be entered again.
    visited.leave(value)
    #expect(!visited.contains(vector))
    answers = [visited.enter(value)]
    #expect(answers == [true])
}

/**
 A loop in the graph: a vector that holds a pair whose tail is the
 vector. A walk with `Visited` ends, and sees each container once.
 */
@Test func `a walk of a graph with a loop ends`() {
    let vector = Vector()
    let pair = Pair(head: .integer(1), tail: .vector(vector))
    vector.children = [.pair(pair), .pair(pair), .bytes([1])]
    defer { vector.children = [] }

    var visited = Visited()
    var entered: [String] = []
    func walk(_ value: Value) {
        guard visited.enter(value) else {
            return
        }
        entered.append(value.typeName)
        value.children.forEach { walk($0.value) }
    }
    walk(.vector(vector))
    #expect(entered == ["vector", "pair", "integer", "bytes"])
}

/**
 The four last fields of an event say how the source named it. With no
 dictionary the compiler writes the same values every time.
 */
@Test func `an event named by its code has the default description`() {
    func event(_ third: Code4, _ flags: UInt32, _ fifth: Code4, _ last: UInt32) -> EventIdentifier {
        EventIdentifier(fields: ["emal", "cpma", third, Code4(rawValue: flags), fifth, Code4(rawValue: last)])
    }
    #expect(event("****", 0, "****", 0x9000).isRawForm)
    #expect(!event("null", 0xffff_8000, "****", 0).isRawForm)
    #expect(!event("null", 0x8000, "****", 0x9000).isRawForm)
    #expect(!EventIdentifier().isRawForm)
    #expect(event("****", 0, "****", 0x9000).code == "emalcpma")
}

/**
 Bit 12 of the flags of the reply marks a tight-binding function: after
 the word of such a command, the compiler reads one term, and not a
 whole expression. An event that the source named by its code never
 has the mark.
 */
@Test func `an event says when its command is a tight-binding function`() {
    func event(_ id: Code4, _ third: Code4, _ flags: UInt32, _ fifth: Code4, _ last: UInt32) -> EventIdentifier {
        EventIdentifier(fields: ["syso", id, third, Code4(rawValue: flags), fifth, Code4(rawValue: last)])
    }
    // `ASCII character` and `do shell script`, as the compiler writes them.
    #expect(event("ntoc", "TEXT", 0x1000, "shor", 0).bindsTightly)
    #expect(!event("exec", "TEXT", 0xffff_8000, "TEXT", 0).bindsTightly)
    // The mark with another bit of the flags: a reply that is a list.
    #expect(event("lvol", "utxt", 0x5000, "null", 0xffff_8000).bindsTightly)
    // `«event sysontoc»`.
    #expect(!event("ntoc", "****", 0, "****", 0x9000).bindsTightly)
    #expect(!EventIdentifier().bindsTightly)
}
