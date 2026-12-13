import Foundation

/// One message received in a digital mode.
struct Message: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case ft8 = "FT8", ft4 = "FT4", aprs = "APRS", packet = "Packet", acars = "ACARS" }
    var id = UUID()
    var time: Date
    var hz: Double
    var kind: Kind
    var from: String?
    var to: String?
    var text: String
    /// As WSJT-X reports it for FT8 and FT4.
    var snr: Float?
    var latitude: Double?, longitude: Double?
}

extension Message {
    /// The message in plain words.
    var meaning: String {
        switch kind {
        case .ft8, .ft4:
            var w = text.split(separator: " ").map(String.init)
            func place(_ s: String) -> String { ", from locator \(s)" }
            let square = w.last.flatMap { Locator.isSquare($0) ? $0 : nil }
            if square != nil { w.removeLast() }
            if w.first == "CQ" {
                let wanted = w.count > 2 ? w[1] : ""
                return "\(w.last!) calls " + (wanted.isEmpty ? "anyone" : wanted == "DX" ? "distant stations" : "“\(wanted)” stations") + (square.map(place) ?? "")
            }
            guard w.count >= 2 else { return "Free text" }
            let to = w[0], from = w[1]
            guard w.count > 2 else { return square.map { "\(from) answers \(to)\(place($0))" } ?? "\(from) calls \(to)" }
            switch w[2] {
            case "73": return "\(from) says goodbye to \(to)"
            case "RR73", "RRR": return "\(from) confirms and says goodbye to \(to)"
            case let r where r.hasPrefix("R+") || r.hasPrefix("R-"): return "\(from) confirms; hears \(to) at \(r.dropFirst()) dB"
            case let r where r.hasPrefix("+") || r.hasPrefix("-"): return "\(from) hears \(to) at \(r) dB"
            default: return ""
            }
        case .aprs: return latitude.map { String(format: "At %.3f° %@, %.3f° %@", abs($0), $0 < 0 ? "S" : "N", abs(longitude ?? 0), (longitude ?? 0) < 0 ? "W" : "E") } ?? ""
        case .packet: return to.map { "To \($0)" } ?? ""
        case .acars: return "Between an airliner and its company"
        }
    }
}

/// What a decoder got out of a signal.
enum Decoded {
    /// Everything heard in one FT8 or FT4 slot, possibly nothing.
    case slot(Message.Kind, [Message])
    case message(Message)
    case picture(Picture)
    /// How a weather satellite comes in, whether or not there is a picture yet.
    case satellite(WeatherSatellite.State)
    case guidance(Guidance)
    /// A very long wave signal with the rhythm navies use to reach submarines.
    case navy
    /// The time sent, at the moment it became valid.
    case clock(Date)
    /// One of the international beacons, recognised in its turn.
    case beacon(String, BeaconProject.Heard)
    /// What a time signal looks like, whether or not it can be read.
    case ticking(TimeSignal.State)
}

/// Turns one kind of transmission into something readable. Fed with every 10 ms block of a signal.
protocol Decoder: AnyObject {
    func process(_ d: Demodulator, at time: Date)
    /// The visit is over; whatever is complete should be reported.
    func finish()
}
extension Decoder { func finish() {} }

enum Decoders {
    /// Picks what can make sense of a signal. Where several formats are possible all of them listen:
    /// each checks what it finds, so only the right one ever says something.
    static func suitable(for s: Signal, live: Bool = false, emit: @escaping (Decoded) -> Void) -> [Decoder] {
        let mark = BandPlan.landmark(near: s.hz), band = BandPlan.band(at: s.hz)
        switch s.mode {
        case .usb, .lsb:
            var out: [Decoder] = []
            if s.mode == .usb {
                if live || mark?.name == "FT8" { out.append(FT8(four: false, dial: s.hz, emit: emit)) }
                if live || mark?.name == "FT4" { out.append(FT8(four: true, dial: s.hz, emit: emit)) }
            }
            if live || out.isEmpty && band?.category == .ham { out.append(SSTV(emit: emit)) }
            return out
        case .nfm:
            guard live || band?.category == .ham || band?.category == .satellite || mark?.category == .digital else { return [] }
            return [Packet(hz: s.hz, emit: emit), SSTV(emit: emit)]
        case .am:
            if (108e6...117.975e6).contains(s.hz) { return [Navigation(emit: emit)] }
            if live && band?.name == "Airband" || mark?.name.contains("ACARS") == true { return [ACARS(hz: s.hz, emit: emit)] }
            return []
        case .cw:
            if mark?.isNavy == true { return [NavyRhythm(emit: emit)] }
            if mark?.isProject == true { return [BeaconTurns(hz: s.hz, emit: emit)] }
            if abs(s.hz - 77_500) < 200 { return [TimeSignal(emit: emit)] }
            return mark?.isClock == true ? [TimeSignal(coded: false, emit: emit)] : []
        case .lrpt: return [WeatherSatellite(emit: emit)]
        case .wfm, .none: return []
        }
    }
}
