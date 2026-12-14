import Foundation

/// Well-known transmissions worth looking for, whether or not the sweep has found them yet. They're listed in famous.json,
/// because timetables change twice a year.
struct Famous: Identifiable, Equatable, Decodable {
    struct Slot: Equatable, Decodable {
        let from: Int, to: Int          // minutes after midnight UTC
        let khz: [Double], mode: Mode, what: String
        /// 1 is Monday. Empty means every day.
        let days: Set<Int>

        private enum Key: String, CodingKey { case from, to, what, khz, mode, days }
        init(from decoder: any Swift.Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            func minutes(_ k: Key) throws -> Int {
                let p = try c.decode(String.self, forKey: k).split(separator: ":").compactMap { Int($0) }
                guard p.count == 2, (0...24).contains(p[0]), (0..<60).contains(p[1]), p[0] * 60 + p[1] <= 1_440 else { throw DecodingError.dataCorruptedError(forKey: k, in: c, debugDescription: "no time of day") }
                return p[0] * 60 + p[1]
            }
            from = try minutes(.from); to = try minutes(.to)
            khz = try c.decode([Double].self, forKey: .khz); mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? .am; what = try c.decode(String.self, forKey: .what)
            days = try c.decodeIfPresent(Set<Int>.self, forKey: .days) ?? []
        }
    }
    struct Place: Hashable, Decodable {
        let hz: Double, mode: Mode, label: String
        private enum Key: String, CodingKey { case khz, mode, label }
        init(from decoder: any Swift.Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            hz = try c.decode(Double.self, forKey: .khz) * 1e3; mode = try c.decode(Mode.self, forKey: .mode); label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        }
    }
    /// Takes the place of the tip until it's over.
    struct News: Equatable, Decodable { let text: String, until: Date }

    let name: String, symbol: String, group: String
    let story: String
    /// What to expect, and when it works best.
    let tip: String, news: News?
    let places: [Place], slots: [Slot]
    /// When the timetable ends.
    let until: Date?
    var id: String { name }

    private enum Key: String, CodingKey { case name, symbol, group, story, tip, news, places, times, until }
    init(from decoder: any Swift.Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        name = try c.decode(String.self, forKey: .name); symbol = try c.decode(String.self, forKey: .symbol); group = try c.decode(String.self, forKey: .group)
        story = try c.decode(String.self, forKey: .story); tip = try c.decode(String.self, forKey: .tip); news = try c.decodeIfPresent(News.self, forKey: .news)
        places = try c.decodeIfPresent([Place].self, forKey: .places) ?? []; slots = try c.decodeIfPresent([Slot].self, forKey: .times) ?? []
        until = try c.decodeIfPresent(Date.self, forKey: .until)
    }

    private struct List: Decodable { var famous: [Famous] }
    /// Nil if anything in it can't be right.
    static func list(_ d: Data) -> [Famous]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let all = try? decoder.decode(List.self, from: d).famous, !all.isEmpty, Set(all.map(\.name)).count == all.count else { return nil }
        func isPlace(_ khz: Double) -> Bool { (3...2_000_000).contains(khz) }
        let isSound = all.allSatisfy { f in
            (1...80).contains(f.name.count) && (1...40).contains(f.group.count) && f.story.count < 1_200 && f.tip.count < 600 && (f.news?.text.count ?? 0) < 600
                && f.places.count < 20 && f.places.allSatisfy { isPlace($0.hz / 1e3) && $0.mode != .none && $0.label.count < 40 } && f.slots.count < 200
                && f.slots.allSatisfy { s in s.from < s.to && !s.khz.isEmpty && s.khz.count < 8 && s.khz.allSatisfy(isPlace) && s.mode != .none && s.days.allSatisfy((1...7).contains) && s.what.count < 80 }
        }
        return isSound ? all : nil
    }
    static var newest: [Famous] { FreshList.famous.data.flatMap(list) ?? [] }

    func advice(_ date: Date = Date()) -> String { if let news, date < news.until { news.text } else { tip } }

    /// Programmes on the air at a moment, in UTC.
    func onAir(_ date: Date = Date()) -> [Slot] {
        if let until, date > until { return [] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        let c = cal.dateComponents([.hour, .minute, .weekday], from: date), now = c.hour! * 60 + c.minute!, day = c.weekday! == 1 ? 7 : c.weekday! - 1
        return slots.filter { now >= $0.from && now < $0.to && ($0.days.isEmpty || $0.days.contains(day)) }
    }
    func next(after date: Date = Date()) -> (slot: Slot, starts: Date)? {
        let midnight = (date.timeIntervalSince1970 / 86_400).rounded(.down) * 86_400
        for day in 0...7 {
            let all = slots.map { ($0, Date(timeIntervalSince1970: midnight + Double(day * 86_400 + $0.from * 60))) }
            // A programme may be split in two that follow each other, so being on the air is checked as well.
            if let (slot, starts) = all.filter({ $0.1 > date && onAir($0.1).contains($0.0) }).min(by: { $0.1 < $1.1 }) { return (slot, starts) }
        }
        return nil
    }
}
