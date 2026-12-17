import Foundation

/// What a JS8 frame says. Its 72 bits begin with what kind of frame it is: a heartbeat or a CQ with a call sign and a locator,
/// a message from one call sign to another with a command, half of such a message for a long call sign, or text. Text is
/// written in short codes for common letters or, when that is shorter, as numbers of words in JS8Call's dictionary.
enum JS8Text {
    enum Part: Equatable {
        /// A heartbeat says that a station is on the air and listening; a CQ, in one of its wordings, calls anyone.
        case beacon(call: String, square: String?, cq: String?)
        /// The first frame from a call sign too long for a directed frame: who sends, and from where.
        case compound(call: String, square: String?)
        /// What follows that: to whom, and the command.
        case compoundDirected(to: String, command: Int?, number: Int?)
        case directed(from: String, to: String, command: Int, number: Int?)
        case text(String)
    }

    /// Nil when the frame doesn't make sense, as a wrong one that passed its checksum by chance mostly doesn't.
    static func read(_ frame: String, flags: Int) -> Part? {
        let chars = Array(frame)
        guard chars.count == 12 else { return nil }
        var bits: [Bool] = []
        for c in chars {
            guard let v = JS8Tables.frameAlphabet.firstIndex(of: c) else { return nil }
            for b in (0..<6).reversed() { bits.append(v >> b & 1 == 1) }
        }
        func number(_ r: Range<Int>) -> Int { bits[r].reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }

        // Faster speeds pack text without the two bits that say it is text.
        if flags & 4 != 0 { return words(unpadded(bits[...])).map { .text($0) } }
        if bits[0] {
            let rest = unpadded(bits[2...])
            return (bits[1] ? words(rest) : letters(rest)).map { .text($0) }
        }
        switch number(0..<3) {
        case 3:
            let extra = number(64..<72), value = extra % 64
            guard let from = call(number(3..<31), portable: extra >> 7 & 1 == 1), let to = call(number(31..<59), portable: extra >> 6 & 1 == 1) else { return nil }
            let command = number(59..<64)
            return .directed(from: from, to: to, command: command, number: value == 0 ? nil : value - 31)
        case let kind:
            guard let who = longCall(number(3..<53)) else { return nil }
            let packed = number(64..<72), extra = number(53..<64) << 5 | packed >> 3
            if kind == 0 {
                let square = grid(extra & 0x7FFF)
                return .beacon(call: who, square: square, cq: extra & 0x8000 != 0 ? JS8Tables.calls[packed & 7] : nil)
            }
            if extra <= 180 * 180 { return kind == 1 ? .compound(call: who, square: grid(extra)) : .compoundDirected(to: who, command: nil, number: nil) }
            guard extra >= 180 * 180 + 10, extra < 0x7FFF else { return kind == 1 ? .compound(call: who, square: nil) : .compoundDirected(to: who, command: nil, number: nil) }
            // The command takes one byte: up to 127 as it is, or a strength in two ranges of 64 above that.
            let byte = extra - (180 * 180 + 10)
            let (command, value) = byte >= 0xC0 ? (29, byte - 0xC0) : byte >= 0x80 ? (25, byte - 0x80) : (byte, 0)
            return .compoundDirected(to: who, command: command, number: JS8Tables.reports.contains(command) ? value - 31 : nil)
        }
    }

    /// Text ends with a 0 and then ones up to the end of the frame.
    private static func unpadded(_ bits: ArraySlice<Bool>) -> ArraySlice<Bool> {
        guard let last = bits.lastIndex(of: false) else { return bits[bits.startIndex..<bits.startIndex] }
        return bits[..<last]
    }

    // MARK: Call signs and locators

    /// A call sign of up to six characters in 28 bits, or a group such as @ALLCALL.
    static func call(_ value: Int, portable: Bool) -> String? {
        if value > JS8Tables.callCount { return JS8Tables.groups.indices.contains(value - JS8Tables.callCount - 1) ? JS8Tables.groups[value - JS8Tables.callCount - 1] : nil }
        let a = JS8Tables.callAlphabet
        var v = value, word = [Character](repeating: " ", count: 6)
        for i in (3...5).reversed() { word[i] = a[v % 27 + 10]; v /= 27 }
        word[2] = a[v % 10]; v /= 10
        word[1] = a[v % 36]; v /= 36
        guard v < 37 else { return nil }
        word[0] = a[v]
        var s = String(word).trimmingCharacters(in: .whitespaces)
        // Prefixes that don't fit the pattern travel in disguise.
        if s.hasPrefix("3D0") { s = "3DA0" + s.dropFirst(3) }
        if s.hasPrefix("Q"), s.dropFirst().first?.isLetter == true { s = "3X" + s.dropFirst() }
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        return s + (portable ? "/P" : "")
    }

    /// A call sign of up to eleven characters, slashes included, in 50 bits.
    static func longCall(_ value: Int) -> String? {
        let radix = [39, 38, 38, 2, 38, 38, 38, 2, 38, 38, 38]
        var v = value, word = [Character](repeating: " ", count: 11)
        for i in (0..<11).reversed() {
            let d = v % radix[i]
            v /= radix[i]
            word[i] = i == 3 || i == 7 ? (d != 0 ? "/" : " ") : JS8Tables.callAlphabet[d]
        }
        let s = String(word.filter { $0 != " " })
        return s.isEmpty ? nil : s
    }

    /// A locator square in 15 bits, as the number of a field of two degrees by one, counted from the east.
    static func grid(_ value: Int) -> String? {
        guard value <= 180 * 180 else { return nil }
        // JS8Call counts degrees of longitude westwards, as WSJT does.
        var west = Double(value / 180 * 2 - 180 + 2)
        let north = Double(value % 180 - 90)
        if west < -180 { west += 360 }
        if west > 180 { west -= 360 }
        let x = Int(60 * (180 - west) / 5), y = Int(60 * (north + 90) / 2.5)
        let s = [Character(UnicodeScalar(65 + x / 240)!), Character(UnicodeScalar(65 + y / 240)!), Character(UnicodeScalar(48 + (x % 240) / 24)!), Character(UnicodeScalar(48 + (y % 240) / 24)!)]
        let square = String(s)
        return Locator.isSquare(square) ? square : nil
    }

    // MARK: Text

    /// The codes as a tree: each node has the numbers of its two children, or none and a letter.
    private static let tree: (children: [[Int]], leaves: [Int: Character]) = {
        var children = [[-1, -1]], leaves: [Int: Character] = [:]
        for (letter, code) in JS8Tables.letters {
            var node = 0
            for c in code {
                let side = c == "1" ? 1 : 0
                if children[node][side] < 0 { children[node][side] = children.count; children.append([-1, -1]) }
                node = children[node][side]
            }
            leaves[node] = letter
        }
        return (children, leaves)
    }()

    /// Text in the short codes for common letters.
    static func letters(_ bits: ArraySlice<Bool>) -> String? {
        let (children, leaves) = tree
        var text = "", node = 0
        for b in bits {
            let next = children[node][b ? 1 : 0]
            guard next >= 0 else { break }
            node = next
            if let letter = leaves[node] { text.append(letter); node = 0 }
        }
        return text.isEmpty ? nil : text
    }

    /// Text as numbers of words in the dictionary. Each number is groups of four bits: some that go on, values 7 to 15, then
    /// one that ends it, 0 to 6, followed by a bit that says whether a space comes after the word.
    static func words(_ bits: ArraySlice<Bool>) -> String? {
        var groups: [Int] = [], spaces: Set<Int> = [], i = bits.startIndex
        while i + 4 <= bits.endIndex {
            let g = bits[i..<i + 4].reduce(0) { $0 << 1 | ($1 ? 1 : 0) }
            groups.append(g)
            i += 4
            if g < 7 {
                if i < bits.endIndex, bits[i] { spaces.insert(groups.count - 1) }
                i += 1
            }
        }
        guard let dictionary = JS8Words.shared else { return nil }
        var text = "", at = 0
        while at < groups.count {
            var on = 0, count = 0
            while at + count < groups.count, groups[at + count] >= 7 {
                guard count < 7 else { return nil }
                on = on * 9 + groups[at + count] - 7
                count += 1
            }
            guard at + count < groups.count else { return text.isEmpty ? nil : text }
            // The numbers that take one more group to say begin where those of the fewer groups end.
            var base = 0, span = 7
            for _ in 0..<count { base += span; span *= 9 }
            let index = on * 7 + groups[at + count] + base
            guard let word = dictionary.word(index) else { break }
            text += word
            if spaces.contains(at + count) { text += " " }
            at += count + 1
        }
        return text.isEmpty ? nil : text
    }

    /// Some commands end their text with a checksum of it, three characters after a space. Nil if it is there and wrong.
    static func checked(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count > 4, t.dropLast(3).last == " " else { return nil }
        let body = String(t.dropLast(4)), sum = String(t.suffix(3))
        var crc = 0
        for byte in body.utf8 {
            crc ^= Int(byte)
            for _ in 0..<8 { crc = crc & 1 != 0 ? crc >> 1 ^ 0x8408 : crc >> 1 }
        }
        let a = JS8Tables.checksumAlphabet, written = String([a[crc / (41 * 41)], a[crc / 41 % 41], a[crc % 41]])
        return written == sum ? body : nil
    }
    /// The CRC-16 that JS8 calls KERMIT, for the tests.
    static func kermit(_ s: String) -> Int {
        var crc = 0
        for byte in s.utf8 { crc ^= Int(byte); for _ in 0..<8 { crc = crc & 1 != 0 ? crc >> 1 ^ 0x8408 : crc >> 1 } }
        return crc
    }
}

/// JS8Call's dictionary: 262,144 words and pieces of words, each sent as its number. Loaded the first time a frame needs it.
final class JS8Words {
    static let shared = JS8Words()
    private let lengths: [UInt8], text: [UInt8], starts: [Int]

    private init?() {
        guard let url = Bundle(for: JS8Words.self).url(forResource: "jsc-words", withExtension: "lzma") ?? Bundle.main.url(forResource: "jsc-words", withExtension: "lzma"),
              let packed = try? Data(contentsOf: url), let data = try? (packed as NSData).decompressed(using: .lzma) as Data, data.count > 262_144 else { return nil }
        lengths = Array(data.prefix(262_144))
        text = Array(data.dropFirst(262_144))
        var starts = [Int](repeating: 0, count: 262_145)
        for i in 0..<262_144 { starts[i + 1] = starts[i] + Int(lengths[i]) }
        guard starts[262_144] == text.count else { return nil }
        self.starts = starts
    }

    var count: Int { lengths.count }
    func word(_ index: Int) -> String? {
        guard index >= 0, index < lengths.count else { return nil }
        return String(decoding: text[starts[index]..<starts[index + 1]], as: UTF8.self)
    }
}
