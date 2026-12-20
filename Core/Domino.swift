import Foundation

/// DominoEX and THOR, for typing to each other with 18 tones, one at a time. What is sent isn't the tone itself but how far it is from the
/// last one, so it doesn't matter if a radio is a little off or drifts. Two more are always added, so that no tone follows itself and
/// echoes do no harm. DominoEX sends letters that way, THOR the mended bits of MFSK.
/// Written after the descriptions by Murray Greenman, ZL1BPU, who designed them, and Dave Freese, W1HKJ, whose THOR it is. Recordings
/// confirmed which way round everything goes.
enum Domino {
    static let speeds: [(name: Int, baud: Double, spacing: Int)] = [(11, 11_025.0 / 1_024, 1), (16, 15.625, 1), (22, 22_050.0 / 1_024, 1), (8, 7.8125, 2), (5, 11_025.0 / 2_048, 2), (4, 3.906_25, 2)]
    /// THOR is easier to be certain about, so it comes first.
    static func formats(_ s: (name: Int, baud: Double, spacing: Int)) -> [Tones.Format] {
        [(Message.Kind.thor, "THOR", 10), (.domino, "DominoEX", 0)].map { Tones.Format(kind: $0.0, name: "\($0.1) \(s.name)", tones: 18, baud: s.baud, spacing: s.spacing, depth: $0.2) }
    }

    /// How each character is sent in DominoEX, in the order of ASCII: one to three steps of 0 to 15. The first is always below 8 and the
    /// others never, so it's clear where the next character begins. Those in the second alphabet, for what is sent in pauses, aren't here.
    static let codes: [[Int]] = """
        1F9 1FA 1FB 1FC 1FD 1FE 1FF 288 2C 289 28A 28B 28C 2D 28D 28E \
        28F 298 299 29A 29B 29C 29D 29E 29F 2A8 2A9 2AA 2AB 2AC 2AD 2AE \
        0 7B 08E 0AB 09A 099 08F 7A 08C 08B 09D 088 2B 7E 7D 089 \
        3F 4A 4F 59 68 5C 5E 6C 6B 6E 08A 08D 0A8 7F 09F 7C \
        098 39 4E 3C 3E 38 4C 58 5A 3A 78 6A 4B 48 4D 3B \
        49 6F 3D 2F 2E 5B 6D 5D 5F 69 79 0AE 0A9 0AF 0AA 09C \
        09B 4 1B 0C 0B 1 0F 19 0A 5 2A 1E 09 0E 6 3 \
        18 28 7 08 2 0D 1D 1C 1F 1A 29 0AC 09E 0AD 0B8 2AF
        """.split(separator: " ").map { $0.map { $0.hexDigitValue! } }
    private static let characters = Dictionary(uniqueKeysWithValues: codes.enumerated().map { ($1, Character(UnicodeScalar(UInt8($0)))) })

    /// What THOR needs: for every bit how much speaks for a zero, from this step and the one before.
    final class Steps {
        private var last: [Float]?
        func soft(_ tones: [Float]) -> [Float]? {
            defer { last = tones }
            guard let last else { return nil }
            let top = max(1e-20, tones.max()! + last.max()!)
            let values = (0..<16).map { v in (0..<18).reduce(Float(0)) { max($0, last[$1] + tones[($1 + 2 + v) % 18]) } }
            return (0..<4).map { j in
                var none: Float = 0, one: Float = 0
                for v in 0..<16 { if v >> (3 - j) & 1 == 0 { none = max(none, values[v]) } else { one = max(one, values[v]) } }
                return (none - one) / top
            }
        }
    }

    /// Reads DominoEX. Nothing is mended here, but two kinds of steps never happen: those of 0 or 1, and a third one above 7 in a row. And three
    /// quarters of all codes with three steps stand for characters that hardly anybody types.
    final class Reader: ToneReader {
        private static let after = 3, long = 100, short = 60
        private var last: Int?, letter: (code: [Int], at: Int) = ([], 0), run = 0, count = 0
        private var wrong: [Bool] = [], rare: [Bool] = [], waiting: [(character: Character, at: Int, end: Int)] = [], level: Float = 0
        private(set) var isRight = false, isReading = false, hasStopped = false
        var isClear: Bool { isReading }
        var letters: [(character: Character, ago: Double, quality: Float)] = []
        let delay = Double(after + 3)

        /// Not a sign, not the end of a line, not one of the marks, and not from the second alphabet, which many programs use in pauses.
        private static func isRare(_ c: [Int]) -> Bool {
            guard c.count == 3 else { return false }
            return switch c[0] { case 0: c[1] > 10; case 1: c[1] != 15; case 2: c[1] != 8; case 3: c[1] != 8; case 4: c[1] == 8; case 5: c[1] > 10; default: true }
        }
        /// Now it's certain. What noise said before and after it goes away.
        private func begin(_ share: Float, _ ago: Int) { isRight = true; level = share; letters.removeAll { $0.quality < 0.4 * level || $0.ago < Double(ago) } }
        func take(_ tones: [Float], _ past: Tones.Past) {
            guard !hasStopped else { isReading = false; return }
            let top = tones.indices.max { tones[$0] < tones[$1] }!
            defer { last = top; count += 1 }
            guard let last else { return }
            let step = (top - last + 18) % 18, value = max(0, step - 2)
            run = value < 8 ? 0 : run + 1
            wrong.append(step < 2 || run > 2); rare.append(value < 8 && Self.isRare(letter.code)); if wrong.count > Self.long + 16 { wrong.removeFirst(); rare.removeFirst() }
            let recent = past.share(from: 39, to: 0)
            isReading = wrong.suffix(40).count { $0 } <= 3 && past.isMoving && recent > past.least
            // With more errors than that it couldn't be read anyway, and it might be a THOR that is too weak.
            let errors = wrong.suffix(Self.long).count { $0 }
            if !isRight, wrong.count >= Self.long, errors <= 2, errors + rare.suffix(Self.long).count(where: { $0 }) <= 3, past.isEven, past.share(from: Self.long - 1, to: 0) > past.least { begin(recent, 0) }
            // A short call may be over already. Then fewer steps have to be enough, but without any error. While it goes on, THOR gets its chance.
            if !isRight, wrong.count >= Self.short + 16, past.isEven, past.share(from: 9, to: 0) < 1.25 * past.least,
               let ago = (10...16).first(where: { !wrong.dropLast($0).suffix(Self.short).contains(true) && rare.dropLast($0).suffix(Self.short).count { $0 } < 2 && past.share(from: $0 + Self.short - 1, to: $0) > 1.5 * past.least }) {
                begin(past.share(from: ago + Self.short - 1, to: ago), ago)
            }
            // There is no mark for the end, but where a strong tone was, there is none any more. Whoever answers may be between the old tones.
            if isRight, level > 2.2 * past.least, past.share(from: 11, to: 0) < 1.25 * past.least { hasStopped = true }
            if value < 8 {
                if let c = Domino.characters[letter.code] { waiting.append((c, letter.at, count - 1)) }
                letter = ([value], count)
            } else if letter.code.count < 4 { letter.code.append(value) }
            for i in letters.indices { letters[i].ago += 1 }
            while let w = waiting.first, count - w.end >= Self.after {
                waiting.removeFirst()
                // Right after the last letter of a station, noise makes more of them, but no tone stands out any more.
                let share = past.share(from: count - w.at + 1, to: count - w.end - Self.after)
                if share > max(past.least, 0.4 * level) { letters.append((w.character, Double(count - w.at + 1), share)); if isRight { level = level * 0.95 + 0.05 * share } }
            }
        }
    }

    // MARK: Sending, for the tests

    static func tones(_ text: String, _ f: Tones.Format) -> [Int] {
        let steps = f.kind == .thor ? [Int](repeating: 0, count: 8) + MFSK.steps(text, bits: 4, depth: f.depth)
            : ("\0\0\r" + text + "\r\0\0\0").unicodeScalars.filter(\.isASCII).flatMap { codes[Int($0.value)] }
        return steps.reduce(into: [0]) { $0.append(($0.last! + 2 + $1) % 18) }
    }
    static func sound(_ text: String, hz: Double, _ f: Tones.Format, rate: Double) -> [Float] { Tones.sound(tones(text, f), hz: hz, f, rate: rate) }
}
