import Foundation

/// Dots and dashes in a row, for drawing. Which of them is on the air right now only depends on the time.
struct KeyStrip: Equatable {
    struct Mark: Equatable { var x: Double, width: Double }
    struct Letter: Equatable { var x: Double, sign: Character }       // its middle
    private(set) var marks: [Mark] = [], letters: [Letter] = [], width = 0.0
    /// When the marks were sent. A beacon repeats its name, so it's shown once, with the times of every round.
    private(set) var rounds: [[Morse.Mark]] = []
    private let isRefrain: Bool

    static let dot = 8.0
    init(_ words: [Morse.Word]) {
        isRefrain = words.count > 1 && words.allSatisfy { $0.text == words[0].text && $0.letters.map(\.marks.count) == words[0].letters.map(\.marks.count) }
        var x = 0.0
        for (n, w) in (isRefrain ? Array(words.prefix(1)) : words).enumerated() {
            if n > 0 { x += 18 }
            for (k, l) in w.letters.enumerated() where !l.marks.isEmpty {
                if n + k > 0 { x += 14 }
                let from = x
                for (i, m) in l.marks.enumerated() {
                    if i > 0 { x += 5 }
                    marks.append(Mark(x: x, width: m.isDash ? 3 * Self.dot : Self.dot)); x = marks.last!.x + marks.last!.width
                }
                letters.append(Letter(x: (from + x) / 2, sign: l.sign))
            }
        }
        width = x
        rounds = isRefrain ? words.map { $0.letters.flatMap(\.marks) } : marks.isEmpty ? [] : [words.flatMap { $0.letters.flatMap(\.marks) }]
    }

    /// The row for a name that is known, without the times it was sent.
    init(name: String) {
        let signs = Dictionary(Morse.alphabet.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        self.init([Morse.Word(text: name, from: 0, to: 0, letters: name.uppercased().compactMap { c in
            signs[c].map { Morse.Letter(sign: c, marks: $0.map { Morse.Mark(from: 0, to: 0, isDash: $0 == "-") }) }
        })])
        rounds = []
    }

    /// How many marks have begun at a moment of the recording, whether the last of them is still being sent, and how far
    /// along the row that is. Some seconds after a round the row is dark again, ready for the next one.
    func at(_ time: Double) -> (begun: Int, isOn: Bool, x: Double) {
        guard let r = rounds.last(where: { $0[0].from <= time }) else { return (0, false, 0) }
        if isRefrain, time > r.last!.to + 1.5 { return (0, false, 0) }
        var low = 0, high = r.count
        while low < high { let m = (low + high) / 2; if r[m].from <= time { low = m + 1 } else { high = m } }
        let m = r[low - 1], drawn = marks[low - 1]
        if time < m.to { return (low, true, drawn.x + drawn.width * (time - m.from) / (m.to - m.from)) }
        guard low < r.count else { return (low, false, drawn.x + drawn.width) }
        return (low, false, drawn.x + drawn.width + (marks[low].x - drawn.x - drawn.width) * (time - m.to) / max(0.001, r[low].from - m.to))
    }
}
