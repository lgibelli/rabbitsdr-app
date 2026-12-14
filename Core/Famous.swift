import Foundation

/// Well-known transmissions worth looking for, whether or not the sweep has found them yet.
struct Famous: Identifiable {
    struct Slot {
        let from: Int, to: Int          // minutes after midnight UTC
        let khz: [Double], what: String
        /// 1 is Monday. Empty means every day.
        var days: Set<Int> = []
    }
    struct Place: Hashable { let hz: Double, mode: Mode; var label = "" }

    let name: String, symbol: String, group: String
    let story: String
    /// What to expect, and when it works best.
    let tip: String
    var places: [Place] = []
    var slots: [Slot] = []
    var until: Date?
    var id: String { name }

    private static func at(_ mode: Mode, _ khz: Double...) -> [Place] { khz.map { Place(hz: $0 * 1e3, mode: mode) } }
    private static func slot(_ from: String, _ to: String, _ what: String, _ days: Set<Int> = [], _ khz: Double...) -> Slot {
        func minutes(_ s: String) -> Int { let p = s.split(separator: ":").map { Int($0)! }; return p[0] * 60 + p[1] }
        return Slot(from: minutes(from), to: minutes(to), khz: khz, what: what, days: days)
    }

    /// Programmes on the air at a moment, in UTC.
    func onAir(_ date: Date = Date()) -> [Slot] {
        if let until, date > until { return [] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        let c = cal.dateComponents([.hour, .minute, .weekday], from: date), now = c.hour! * 60 + c.minute!, day = c.weekday! == 1 ? 7 : c.weekday! - 1
        return slots.filter { now >= $0.from && now < $0.to && ($0.days.isEmpty || $0.days.contains(day)) }
    }
    func next(after date: Date = Date()) -> (slot: Slot, starts: Date)? {
        for step in 1...(7 * 24 * 12) {
            let t = Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 300).rounded(.down) * 300 + Double(step) * 300)
            if let s = onAir(t).first(where: { s in !onAir(t.addingTimeInterval(-300)).contains { $0.from == s.from && $0.what == s.what } }) { return (s, t) }
        }
        return nil
    }

    static let all: [Famous] = [
        .init(name: "DCF77, the clock near Frankfurt", symbol: "clock", group: "Time",
              story: "Radio clocks in half of Europe set themselves by this transmitter in Mainflingen. It sends one pulse a second; a minute of them spells out time and date.",
              tip: "Day and night. Needs a full minute or two of good reception before the time appears.", places: at(.cw, 77.5)),
        .init(name: "MSF, the British clock", symbol: "clock", group: "Time", story: "The same idea from Anthorn in the north of England, with its own code.", tip: "Best at night. Its code isn’t read yet.", places: at(.cw, 60)),
        .init(name: "RWM Moscow", symbol: "metronome", group: "Time", story: "A time signal you can hear tick: seconds as short beeps, and its name in Morse code every half hour.", tip: "9.996 MHz is the safest choice.", places: at(.cw, 4_996, 9_996, 14_996)),
        .init(name: "Safety messages for ships (NAVTEX)", symbol: "ferry", group: "Ships and weather",
              story: "Gale warnings, drifting buoys, firing exercises: larger ships must carry a receiver that prints these. Stations all along the coasts share one frequency and take turns of ten minutes, the whole clock round. The app reads them, letter by letter.",
              tip: "Best at night, when stations from 1,000 km away come in. 518 kHz is in English, 490 kHz in the languages of the coasts. Letters can be wrong, so don’t navigate by this.", places: [.init(hz: 518_000, mode: .cw, label: "English"), .init(hz: 490_000, mode: .cw, label: "local")]),
        .init(name: "The German weather service by teletype", symbol: "printer", group: "Ships and weather",
              story: "Forecasts for the North Sea, the Baltic and the Mediterranean, sent to ships as text at 50 steps a second, with a technology from the 1930s. It sounds like a nervous flute.",
              tip: "Day and night. Try 4.583 and 7.646 MHz first, and 10.1008 or 11.039 MHz by day.", places: at(.cw, 4_583, 7_646, 10_100.8, 11_039, 14_467.3, 147.3)),
        .init(name: "Radio to submarines", symbol: "water.waves", group: "Navies",
              story: "Very long waves are the only radio that reaches into the sea, so navies run huge transmitters for them. Cutler in Maine (24 kHz) sends with about a megawatt and is heard across the Atlantic; Rhauderfehn in Germany (23.4 kHz) is much closer. The messages are encrypted. You hear and see the signal, but nobody outside can read it.",
              tip: "Steady, warbling tones. Electronics nearby make a lot of noise down here, so a spot away from power supplies helps more than anything.",
              places: [.init(hz: 23_400, mode: .cw, label: "Germany"), .init(hz: 24_000, mode: .cw, label: "USA"), .init(hz: 20_270, mode: .cw, label: "Italy"), .init(hz: 19_580, mode: .cw, label: "England"),
                       .init(hz: 22_100, mode: .cw, label: "England"), .init(hz: 21_750, mode: .cw, label: "France"), .init(hz: 16_400, mode: .cw, label: "Norway")]),
        .init(name: "SAQ Grimeton", symbol: "gearshape.2", group: "History",
              story: "A Swedish transmitter from 1924 that makes its radio wave with a spinning machine. It is a World Heritage site and goes on the air only a few times a year, in Morse code.",
              tip: Date() < Date(timeIntervalSince1970: 1_798_106_400) ? "Announced for 24 December 2026: tuning from 07:30, message at 08:00 UTC. It can be cancelled at short notice." : "Usually around 1 July and on the morning of 24 December.", places: at(.cw, 17.2)),
        .init(name: "Radio Vaticana", symbol: "cross", group: "Broadcasters",
              story: "The Pope’s radio station, on the air since 1931. Marconi built the first transmitter.",
              tip: "Times are from its winter timetable, 25 October 2026 to 27 March 2027. The beams to Africa and Asia can often be heard in Europe too.",
              slots: [
                slot("05:00", "05:20", "Russian", [], 7_360, 9_710), slot("05:20", "05:40", "Ukrainian", [], 7_360, 9_710), slot("06:20", "07:00", "Mass in Latin", [7], 15_595),
                slot("07:00", "07:10", "Italian", [1, 2, 3, 4, 5, 6], 15_595), slot("07:05", "08:00", "Ukrainian liturgy", [7], 9_710, 11_815), slot("07:10", "07:30", "Arabic", [1, 2, 3, 4, 5, 6], 15_595), slot("07:30", "07:45", "French", [1, 2, 3, 4, 5], 15_595),
                slot("07:30", "07:45", "English", [6], 15_595), slot("08:10", "09:20", "Romanian liturgy", [7], 7_250, 9_710), slot("09:30", "10:50", "Oriental liturgy", [7], 15_595, 17_790), slot("11:30", "12:00", "Mass in English", [5], 15_595, 17_790),
                slot("12:30", "12:50", "Russian", [], 13_825, 15_490), slot("13:00", "13:15", "Spanish", [], 21_730), slot("14:30", "15:30", "Hindi, Tamil and Malayalam", [], 15_490, 17_790), slot("15:30", "16:00", "Amharic", [], 13_830, 15_565),
                slot("16:00", "16:20", "Armenian", [], 7_360, 9_710), slot("16:20", "16:40", "Russian", [], 7_360, 9_710), slot("16:30", "17:00", "Arabic", [], 11_755, 15_595), slot("16:30", "17:00", "English for Africa", [], 15_565),
                slot("17:00", "17:10", "French", [1, 2, 3, 4, 5, 6], 11_755), slot("17:00", "17:20", "Belarusian", [], 9_710), slot("17:00", "17:30", "French for Africa", [], 13_830, 15_565), slot("17:15", "17:30", "English", [], 11_755),
                slot("17:40", "18:00", "Ukrainian", [], 7_360, 9_710), slot("18:00", "18:30", "Portuguese for Africa", [], 15_565), slot("19:40", "20:00", "Rosary in Latin", [7], 11_755, 9_705), slot("20:00", "20:30", "English for Africa", [], 9_705, 11_870),
                slot("20:30", "21:00", "French for Africa", [], 9_705, 11_870), slot("21:00", "21:30", "Portuguese for Africa", [], 11_870), slot("22:00", "22:30", "Chinese", [], 6_155, 7_410, 9_580), slot("23:15", "23:50", "Vietnamese", [], 7_300, 9_580),
                slot("01:00", "01:30", "Portuguese for Brazil", [], 7_305), slot("01:30", "02:00", "Spanish for Latin America", [], 7_305)],
              until: DateComponents(calendar: .init(identifier: .gregorian), timeZone: .gmt, year: 2027, month: 3, day: 28).date),
        .init(name: "The Buzzer", symbol: "speaker.zzz", group: "Mysteries", story: "A Russian military channel that has buzzed about 25 times a minute since the 1970s. Now and then a voice reads a short coded message.", tip: "Evening and night.", places: [.init(hz: 4_625_000, mode: .usb)]),
        .init(name: "American strategic radio", symbol: "shield", group: "Mysteries", story: "The US Air Force reads strings of letters here that only its crews understand, to aircraft anywhere in the world.", tip: "Short messages at any time. Mostly silence in between, so let the recorder wait for you.",
              places: [.init(hz: 8_992_000, mode: .usb), .init(hz: 11_175_000, mode: .usb)]),
        .init(name: "Weather for aircraft over the Atlantic", symbol: "cloud.sun", group: "Aircraft", story: "Shannon in Ireland and the Royal Air Force read airport weather around the clock, in slow and clear English.", tip: "5 MHz at night, 8 and 11 MHz by day.",
              places: [.init(hz: 5_505_000, mode: .usb, label: "Shannon"), .init(hz: 8_957_000, mode: .usb, label: "Shannon"), .init(hz: 13_264_000, mode: .usb, label: "Shannon"), .init(hz: 5_450_000, mode: .usb, label: "RAF"), .init(hz: 11_253_000, mode: .usb, label: "RAF")]),
        .init(name: "Weather satellites", symbol: "cloud.sun.rain", group: "Space",
              story: "Two Russian satellites, Meteor-M N2-3 and N2-4, photograph the Earth from 820 km up and send the picture down to anybody as they go, line by line. One pass shows a strip 2,800 km wide. The American NOAA satellites, which many guides still describe, were switched off in 2025.",
              tip: "The app watches for them by itself and keeps the picture of every pass. Each passes about four times a day for ten minutes. A vertical whip works only when they are high; a V-shaped dipole or a turnstile outdoors is far better.",
              places: BandPlan.weatherSatellites.map { Place(hz: $0, mode: .lrpt) }),
        .init(name: "Space station", symbol: "sparkles", group: "Space", story: "Astronauts talk to schools on 145.800 MHz and sometimes send pictures there. 145.825 MHz repeats packet messages from hams below.", tip: "Only while it passes overhead, for at most ten minutes. Pictures and packets are decoded by themselves.",
              places: [.init(hz: 145_800_000, mode: .nfm, label: "voice, pictures"), .init(hz: 145_825_000, mode: .nfm, label: "packet")]),
        .init(name: "Packet radio and APRS", symbol: "shippingbox", group: "Ham radio", story: "Hams send their position, weather and short messages as bursts of data. The app reads them and shows what they say.", tip: "One frequency for all of Europe. Wait a few minutes.", places: [.init(hz: 144_800_000, mode: .nfm)]),
        .init(name: "Pictures by radio (SSTV)", symbol: "photo", group: "Ham radio", story: "Hams send still pictures as sound. It takes one to two minutes, and the picture builds up line by line.", tip: "Weekends and daytime on 14.230 MHz.",
              places: [.init(hz: 14_230_000, mode: .usb), .init(hz: 3_735_000, mode: .lsb), .init(hz: 7_165_000, mode: .lsb), .init(hz: 28_680_000, mode: .usb)]),
    ]
}
