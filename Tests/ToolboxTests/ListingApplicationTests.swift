import Extensions
import FAS
@testable import OSAToolbox
import Testing

/**
 A small alias record: the name at offset 51, then the name in Unicode
 (tag 14) and the path (tag 18). `ForgeryTests` has the same one for
 `decompile`.
 */
private func aliasRecord(name: String, unicodeName: String, path: String) -> [UInt8] {
    var record = [UInt8](repeating: 0, count: 150)
    let field = Array(name.utf8)
    record[7] = 2
    record[50] = UInt8(field.count)
    record.replaceSubrange(51 ..< 51 + field.count, with: field)
    func part(_ tag: Int, _ body: [UInt8]) {
        record += [UInt8(tag >> 8), UInt8(tag & 0xff), UInt8(body.count >> 8), UInt8(body.count & 0xff)] + body
        if body.count % 2 == 1 {
            record.append(0)
        }
    }
    let units = Array(unicodeName.utf16)
    part(14, [UInt8(units.count >> 8), UInt8(units.count & 0xff)] + units.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] })
    part(18, Array(path.utf8))
    record += [0xff, 0xff, 0x00, 0x00]
    return record
}

/**
 The record of an alias names its target in several places, and it has
 a creator code. In a file changed by hand they can be several
 applications, and the system can open another one than the first.
 `decompile` reports them. The listing gives each one after the first,
 like every word of a code.
 */
@Test func `the listing gives every application that an alias names`() {
    func comment(_ record: [UInt8], creator: Code4 = Code4()) -> String? {
        ListingComments.application(Descriptor(type: "alis", content: record, creator: creator))?.text
    }
    // As the system writes it: one name, and the creator code of the application itself.
    let finder = aliasRecord(name: "Finder.app", unicodeName: "Finder.app", path: "System/Library/CoreServices/Finder.app")
    #expect(comment(finder, creator: "MACS") == #"application "Finder""#)
    // The name says Finder, and the path leads to Terminal.
    let other = aliasRecord(name: "Finder.app", unicodeName: "Finder.app", path: "System/Applications/Utilities/Terminal.app")
    #expect(comment(other) == #"application "Finder" / "Terminal""#)
    // The creator code of the Finder: the system sends to it when Calculator is not running.
    let calculator = aliasRecord(name: "Calculator.app", unicodeName: "Calculator.app", path: "System/Applications/Calculator.app")
    #expect(comment(calculator, creator: "MACS") == #"application "Calculator" / 'MACS' finder"#)
    #expect(comment(calculator, creator: "Xyz1") == #"application "Calculator""#)
    // A name is in quotes, with an escape for a character that is not printable.
    let hidden = aliasRecord(name: "A\u{1b}[2K.app", unicodeName: "A\u{1b}[2K.app", path: "Applications/A\u{1b}[2K.app")
    #expect(comment(hidden) == #"application "A\x1b[2K""#)
    // A record that names nothing, and another descriptor, have no comment.
    #expect(comment([0, 0, 0, 0]) == nil)
    #expect(ListingComments.application(Descriptor(type: "ldt ", content: [UInt8](repeating: 0, count: 8))) == nil)
}

/** An application of another machine is given with its machine. */
@Test func `the listing gives the machine of an application`() {
    let remote = Descriptor(type: "aprl", content: Array("eppc://example.invalid/My%20App".utf8))
    #expect(ListingComments.application(remote)?.text == #"application "My App" of machine "eppc://example.invalid""#)
    // Data that the two texts of the source would not give again is not read.
    #expect(ListingComments.application(Descriptor(type: "aprl", content: Array("not an address".utf8))) == nil)
}
