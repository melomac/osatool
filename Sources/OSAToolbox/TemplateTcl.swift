import Extensions
import Foundation

/**
 What the Tcl of Hex Fiend (8.5) makes of a value, in Swift.

 The template for Hex Fiend, `Templates/AppleScript Compiled.tcl`, is
 a script of Tcl, and the library has the same template in Swift
 (`CompiledScriptTemplate`). The two must show the same tree. Most of
 a template is the same in any language. Four things are of Tcl
 alone, and they are here:

 ```
 real(_:)          a real number as text             10000.0   1e+300   -Inf   NaN(1)
 decimal(of:)      a whole number of any size        the digits of 2^64 are "18446744073709551616"
 units(utf8:)      the characters of bytes in UTF-8  a byte that is not UTF-8 is one character
 lowercased(_:)    small letters                     the table of Unicode that Tcl 8.5 has
 ```

 A test gives the same values to `/usr/bin/tclsh`, and compares.
 */
enum TclText {
    // MARK: - A real number

    /**
     A real number as Tcl writes it: the fewest digits that give the
     same number back, with a point always, or with an exponent.

     ```
     1.5      10000.0      0.0001      1e-5      1e+17      1.2345678901234568e+17      -0.0
     ```

     An exponent is written for a number under 0.0001, and from
     100000000000000000 (17 zeros) up. A number that is not finite is
     `Inf`, `-Inf`, or `NaN` with its sign and the bits that it
     carries.

     Swift writes a number with the fewest digits too, and it does
     not always find the digits of Tcl: see `digits(of:)`.
     */
    static func real(_ value: Double) -> String {
        let sign = value.sign == .minus ? "-" : ""
        if value.isNaN {
            let carried = value.bitPattern & ((1 << 51) - 1)
            return sign + "NaN" + (carried == 0 ? "" : "(" + carried.hex + ")")
        }
        if value.isInfinite {
            return sign + "Inf"
        }
        if value == 0 {
            return sign + "0.0"
        }
        // The number is 0.digits, times ten to `power`.
        let (digits, power) = self.digits(of: value.magnitude)
        let zero = UInt8(ascii: "0")
        var out = Array(sign.utf8)
        if power < -3 || power > 17 {
            out.append(digits[0])
            if digits.count > 1 {
                out.append(UInt8(ascii: "."))
                out += digits[1...]
            }
            out += Array("e\(power > 0 ? "+" : "")\(power - 1)".utf8)
        } else {
            let before = min(max(power, 0), digits.count)
            if power <= 0 {
                out.append(zero)
            }
            out += digits[..<before]
            out += [UInt8](repeating: zero, count: max(power, 0) - before)
            out.append(UInt8(ascii: "."))
            if before == digits.count {
                out.append(zero)
            } else {
                out += [UInt8](repeating: zero, count: max(-power, 0))
                out += digits[before...]
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /**
     The digits that Tcl 8.5 writes for a number above zero, and the
     power of ten of 0.digits. It is `TclDoubleDigits` of Tcl
     (`generic/tclStrToD.c`), step by step: the digits are made one
     after the other, with whole numbers of any size, until the text
     can be no other number of the machine.

     ```
     r / s                     the number
     plus / s, minus / s       half of the way to the number above, and to the number below
     ```

     Two things in it are of Tcl alone, and Swift writes another text
     there:

     ```
     1099514114116857.25       just in the middle of …857.2 and …857.3: Tcl takes the digit above, Swift the even one
     2^-1018                   3.560118173611523e-307 for Tcl, 3.5601181736115222e-307 for Swift
     ```

     The second one is a mistake of Tcl 8.5. For a power of two under
     2^53, it counts the way to the number above twice, so it stops
     one digit early: the text can then give the number above back.
     The mistake is kept here, as Hex Fiend shows such a number.
     */
    private static func digits(of value: Double) -> (digits: [UInt8], power: Int) {
        // The number is `bits`, times two to the power `exponent`.
        let isNormal = value.exponentBitPattern != 0
        let bits = value.significandBitPattern | (isNormal ? 1 << 52 : 0)
        let exponent = (isNormal ? Int(value.exponentBitPattern) : 1) - 1075
        // A power of two: the number below is half as far as the number above.
        let isSmallest = isNormal && value.significandBitPattern == 0
        // The text can be just at the end of the way when the number is even: it is read back to the even number.
        let isEven = bits & 1 == 0

        // The powers of two in r, s, plus and minus.
        let twos: (r: Int, s: Int, plus: Int, minus: Int) = if exponent >= 0 {
            isSmallest ? (exponent + 2, 2, exponent + 1, exponent) : (exponent + 1, 1, exponent, exponent)
        } else if exponent <= -1074 || !isSmallest {
            (1, 1 - exponent, 0, 0)
        } else {
            // The mistake of Tcl 8.5: `plus` has 2 here, and 1 is right.
            (2, 2 - exponent, 2, 0)
        }
        // Ten to `power` is the first power of ten above the number: this first value can be one off.
        var power = Int((Foundation.log(value) / Foundation.log(10)).rounded(.up))
        var r = Whole(bits)
        var s = Whole(1)
        var plus = Whole(1)
        var minus = Whole(1)
        for _ in 0 ..< abs(power) {
            if power >= 0 {
                s.multiply(by: 5)
            } else {
                r.multiply(by: 5)
                plus.multiply(by: 5)
                minus.multiply(by: 5)
            }
        }
        r.shift(by: twos.r + max(-power, 0))
        s.shift(by: twos.s + max(power, 0))
        plus.shift(by: twos.plus + max(-power, 0))
        minus.shift(by: twos.minus + max(-power, 0))
        while true {
            let top = r + plus
            guard top > s || (isEven && top == s) else {
                break
            }
            s.multiply(by: 10)
            power += 1
        }
        while true {
            var top = r + plus
            top.multiply(by: 10)
            guard top < s || (!isEven && top == s) else {
                break
            }
            r.multiply(by: 10)
            plus.multiply(by: 10)
            minus.multiply(by: 10)
            power -= 1
        }

        var digits: [UInt8] = []
        while true {
            r.multiply(by: 10)
            var digit: UInt8 = 0
            while r >= s {
                r.subtract(s)
                digit += 1
            }
            plus.multiply(by: 10)
            minus.multiply(by: 10)
            // The digits so far, with this one, are near enough from below; with one more, near enough from above.
            let isLowEnough = r < minus || (isEven && r == minus)
            let top = r + plus
            let isHighEnough = top > s || (isEven && top == s)
            if !isLowEnough, !isHighEnough {
                digits.append(UInt8(ascii: "0") + digit)
                continue
            }
            if isLowEnough, isHighEnough {
                // The nearer of the two; just in the middle, the digit above.
                r.shift(by: 1)
                digit += r < s ? 0 : 1
            } else if isHighEnough {
                digit += 1
            }
            digits.append(UInt8(ascii: "0") + digit)
            return (digits, power)
        }
    }

    /**
     A whole number of any size, with no sign: the digits of a real
     number are counted with it. It has only what `digits(of:)` needs.
     */
    private struct Whole: Comparable {
        /** The number in parts of 32 bits, the least significant first, with no zero at the end. */
        private var parts: [UInt32]

        init(_ value: UInt64) {
            self.parts = [UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]
            self.trim()
        }

        private mutating func trim() {
            while self.parts.last == 0 {
                self.parts.removeLast()
            }
        }

        mutating func multiply(by factor: UInt32) {
            var carry: UInt64 = 0
            for index in self.parts.indices {
                let value = UInt64(self.parts[index]) * UInt64(factor) + carry
                self.parts[index] = UInt32(truncatingIfNeeded: value)
                carry = value >> 32
            }
            if carry != 0 {
                self.parts.append(UInt32(carry))
            }
        }

        /** Multiplies by two to the power `count`. */
        mutating func shift(by count: Int) {
            guard count > 0, !self.parts.isEmpty else {
                return
            }
            let bits = UInt32(count % 32)
            if bits != 0 {
                var carry: UInt32 = 0
                for index in self.parts.indices {
                    let value = self.parts[index]
                    self.parts[index] = value << bits | carry
                    carry = value >> (32 - bits)
                }
                if carry != 0 {
                    self.parts.append(carry)
                }
            }
            self.parts.insert(contentsOf: [UInt32](repeating: 0, count: count / 32), at: 0)
        }

        /** Takes a number that is not larger. */
        mutating func subtract(_ other: Whole) {
            var borrow: UInt64 = 0
            for index in self.parts.indices {
                let taken = (index < other.parts.count ? UInt64(other.parts[index]) : 0) + borrow
                let value = UInt64(self.parts[index])
                self.parts[index] = UInt32(truncatingIfNeeded: value &- taken)
                borrow = value < taken ? 1 : 0
            }
            self.trim()
        }

        static func + (one: Whole, other: Whole) -> Whole {
            var sum = one
            var carry: UInt64 = 0
            for index in 0 ..< max(one.parts.count, other.parts.count) {
                let value = (index < one.parts.count ? UInt64(one.parts[index]) : 0) + (index < other.parts.count ? UInt64(other.parts[index]) : 0) + carry
                if index < sum.parts.count {
                    sum.parts[index] = UInt32(truncatingIfNeeded: value)
                } else {
                    sum.parts.append(UInt32(truncatingIfNeeded: value))
                }
                carry = value >> 32
            }
            if carry != 0 {
                sum.parts.append(UInt32(carry))
            }
            return sum
        }

        static func < (one: Whole, other: Whole) -> Bool {
            if one.parts.count != other.parts.count {
                return one.parts.count < other.parts.count
            }
            for index in one.parts.indices.reversed() where one.parts[index] != other.parts[index] {
                return one.parts[index] < other.parts[index]
            }
            return false
        }
    }

    // MARK: - A whole number of any size

    /**
     The digits of a whole number that has no sign and any size. The
     number is given as bytes, the first one the most significant: Tcl
     counts with numbers of any size, and a template can make one of
     all the bytes of a block.

     The work grows with the square of the size. `check` is called
     again and again during it, and stops it by throwing: see
     `TemplateCommands.checkTime()`.
     */
    static func decimal(of bytes: some Collection<UInt8>, check: () throws(TemplateStop) -> Void = {}) throws(TemplateStop) -> String {
        // The number in parts of 32 bits, the most significant first.
        var parts: [UInt32] = []
        var part: UInt32 = 0
        var left = bytes.count
        for byte in bytes {
            part = part << 8 | UInt32(byte)
            left -= 1
            if left % 4 == 0 {
                if part != 0 || !parts.isEmpty {
                    parts.append(part)
                }
                part = 0
            }
        }
        // Each division by 1,000,000,000 gives nine digits, the last ones first.
        var groups: [UInt32] = []
        var first = 0
        while first < parts.count {
            try check()
            var rest: UInt64 = 0
            for index in first ..< parts.count {
                let value = rest << 32 | UInt64(parts[index])
                parts[index] = UInt32(value / 1_000_000_000)
                rest = value % 1_000_000_000
            }
            groups.append(UInt32(rest))
            while first < parts.count, parts[first] == 0 {
                first += 1
            }
        }
        guard let last = groups.last else {
            return "0"
        }
        var out = Array(String(last).utf8)
        for group in groups.dropLast().reversed() {
            let digits = Array(String(group).utf8)
            out += [UInt8](repeating: UInt8(ascii: "0"), count: 9 - digits.count) + digits
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: - Text

    /**
     The characters that Tcl reads in bytes of UTF-8
     (`encoding convertfrom utf-8`), each as one unit of 16 bits.

     Tcl 8.5 reads a character of one, two or three bytes. It does not
     ask for the shortest form, and it reads half of a pair too. Any
     other byte is the character of its own number: a byte of a
     character of four bytes, a byte that starts a character whose
     other bytes are not there.

     ```
     c3 a9          00e9
     c0 80          0000              not the shortest form
     ed a0 80       d800              half of a pair
     f0 9f 98 80    00f0 009f 0098 0080
     e2 82          00e2 0082         the third byte is not there
     ```
     */
    static func units(utf8 bytes: [UInt8]) -> [UInt16] {
        var out: [UInt16] = []
        out.reserveCapacity(bytes.count)
        var index = 0
        func follows(_ offset: Int) -> Bool {
            index + offset < bytes.count && bytes[index + offset] & 0xc0 == 0x80
        }
        while index < bytes.count {
            let byte = UInt16(bytes[index])
            if byte >= 0xc0, byte < 0xe0, follows(1) {
                out.append((byte & 0x1f) << 6 | UInt16(bytes[index + 1] & 0x3f))
                index += 2
            } else if byte >= 0xe0, byte < 0xf0, follows(1), follows(2) {
                out.append((byte & 0x0f) << 12 | UInt16(bytes[index + 1] & 0x3f) << 6 | UInt16(bytes[index + 2] & 0x3f))
                index += 3
            } else {
                out.append(byte)
                index += 1
            }
        }
        return out
    }

    /**
     A text in small letters, as `string tolower` of Tcl 8.5 gives it:
     each character alone, with the table of that Tcl. The table is
     older than the one of Swift, and it gives one character for one
     character.
     */
    static func lowercased(_ units: [UInt16]) -> [UInt16] {
        units.map { self.small[$0] ?? $0 }
    }

    /** The small letter of each capital letter that Tcl 8.5 knows. */
    private static let small: [UInt16: UInt16] = {
        var table: [UInt16: UInt16] = [:]
        for run in smallRuns {
            for index in 0 ..< run.count {
                let capital = run.first + index * run.step
                table[UInt16(capital)] = UInt16(capital + run.distance)
            }
        }
        return table
    }()

    /**
     The table, as runs of capital letters that are as far from their
     small letters: the first capital, how many there are, the step
     from one to the next, and how far the small letter is.

     ```
     (0x0041, 26, 1, 32)     A to Z: a is 32 after A
     (0x0100, 24, 2, 1)      every second letter from U+0100: the small one comes next
     ```

     It was read from `/usr/bin/tclsh` (8.5.9), one character at a
     time. So a capital letter that Tcl leaves as it is has no line
     here.
     */
    private static let smallRuns: [(first: Int, count: Int, step: Int, distance: Int)] = [
        (0x0041, 26, 1, 32), (0x00c0, 23, 1, 32), (0x00d8, 7, 1, 32), (0x0100, 24, 2, 1), (0x0130, 1, 1, -199), (0x0132, 3, 2, 1), (0x0139, 8, 2, 1),
        (0x014a, 23, 2, 1), (0x0178, 1, 1, -121), (0x0179, 3, 2, 1), (0x0181, 1, 1, 210), (0x0182, 2, 2, 1), (0x0186, 1, 1, 206), (0x0187, 1, 1, 1),
        (0x0189, 2, 1, 205), (0x018b, 1, 1, 1), (0x018e, 1, 1, 79), (0x018f, 1, 1, 202), (0x0190, 1, 1, 203), (0x0191, 1, 1, 1), (0x0193, 1, 1, 205),
        (0x0194, 1, 1, 207), (0x0196, 1, 1, 211), (0x0197, 1, 1, 209), (0x0198, 1, 1, 1), (0x019c, 1, 1, 211), (0x019d, 1, 1, 213), (0x019f, 1, 1, 214),
        (0x01a0, 3, 2, 1), (0x01a6, 1, 1, 218), (0x01a7, 1, 1, 1), (0x01a9, 1, 1, 218), (0x01ac, 1, 1, 1), (0x01ae, 1, 1, 218), (0x01af, 1, 1, 1),
        (0x01b1, 2, 1, 217), (0x01b3, 2, 2, 1), (0x01b7, 1, 1, 219), (0x01b8, 1, 1, 1), (0x01bc, 1, 1, 1), (0x01c4, 1, 1, 2), (0x01c5, 1, 1, 1),
        (0x01c7, 1, 1, 2), (0x01c8, 1, 1, 1), (0x01ca, 1, 1, 2), (0x01cb, 9, 2, 1), (0x01de, 9, 2, 1), (0x01f1, 1, 1, 2), (0x01f2, 2, 2, 1),
        (0x01f6, 1, 1, -97), (0x01f7, 1, 1, -56), (0x01f8, 20, 2, 1), (0x0222, 9, 2, 1), (0x0386, 1, 1, 38), (0x0388, 3, 1, 37), (0x038c, 1, 1, 64),
        (0x038e, 2, 1, 63), (0x0391, 17, 1, 32), (0x03a3, 9, 1, 32), (0x03da, 11, 2, 1), (0x03f4, 1, 1, -60), (0x0400, 16, 1, 80), (0x0410, 32, 1, 32),
        (0x0460, 17, 2, 1), (0x048c, 26, 2, 1), (0x04c1, 2, 2, 1), (0x04c7, 1, 1, 1), (0x04cb, 1, 1, 1), (0x04d0, 19, 2, 1), (0x04f8, 1, 1, 1),
        (0x0531, 38, 1, 48), (0x1e00, 75, 2, 1), (0x1ea0, 45, 2, 1), (0x1f08, 8, 1, -8), (0x1f18, 6, 1, -8), (0x1f28, 8, 1, -8), (0x1f38, 8, 1, -8),
        (0x1f48, 6, 1, -8), (0x1f59, 4, 2, -8), (0x1f68, 8, 1, -8), (0x1f88, 8, 1, -8), (0x1f98, 8, 1, -8), (0x1fa8, 8, 1, -8), (0x1fb8, 2, 1, -8),
        (0x1fba, 2, 1, -74), (0x1fbc, 1, 1, -9), (0x1fc8, 4, 1, -86), (0x1fcc, 1, 1, -9), (0x1fd8, 2, 1, -8), (0x1fda, 2, 1, -100), (0x1fe8, 2, 1, -8),
        (0x1fea, 2, 1, -112), (0x1fec, 1, 1, -7), (0x1ff8, 2, 1, -128), (0x1ffa, 2, 1, -126), (0x1ffc, 1, 1, -9), (0x2126, 1, 1, -349),
        (0x212a, 1, 1, -191), (0x212b, 1, 1, -70), (0x2160, 16, 1, 16), (0x24b6, 26, 1, 26), (0xff21, 26, 1, 32),
    ]
}
