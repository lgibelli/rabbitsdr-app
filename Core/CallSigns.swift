import Foundation

/// The beginning of a call sign says which country gave it out. The International Telecommunication Union shares them
/// out, for ships and aircraft as well as for radio amateurs.
enum CallSign {
    private static let series = """
        AA-AL US AM-AO ES AP-AS PK AT-AW IN AX AU AY-AZ AR A2 BW A3 TO A4 OM A5 BT A6 AE A7 QA A8 LR A9 BH B CN BM-BQ TW BU-BX TW \
        CA-CE CL CF-CK CA CL-CM CU CN MA CO CU CP BO CQ-CU PT CV-CX UY CY-CZ CA C2 NR C3 AD C4 CY C5 GM C6 BS C8-C9 MZ \
        DA-DR DE DS-DT KR DU-DZ PH D2-D3 AO D4 CV D5 LR D6 KM D7-D9 KR EA-EH ES EI-EJ IE EK AM EL LR EM-EO UA EP-EQ IR ER MD ES EE ET ET EU-EW BY EX KG EY TJ EZ TM \
        E2 TH E3 ER E4 PS E5 CK E6 NU E7 BA F FR G GB HA HU HB CH HB0 LI HC-HD EC HE CH HF PL HG HU HH HT HI DO HJ-HK CO HL KR HM KP HN IQ HO-HP PA HQ-HR HN HS TH HT NI HU SV HV VA HW-HY FR HZ SA \
        H2 CY H3 PA H4 SB H6-H7 NI H8-H9 PA I IT JA-JS JP JT-JV MN JW-JX NO JY JO JZ ID J2 DJ J3 GD J4 GR J5 GW J6 LC J7 DM J8 VC K US LA-LN NO LO-LW AR LX LU LY LT LZ BG L2-L9 AR M GB N US \
        OA-OC PE OD LB OE AT OF-OJ FI OK-OL CZ OM SK ON-OT BE OU-OZ DK OX GL OY FO PA-PI NL PK-PO ID PP-PY BR PZ SR P2 PG P3 CY P4 AW P5-P9 KP R RU SA-SM SE SN-SR PL SSA-SSM EG SSN-SSZ SD ST SD SU EG SV-SZ GR \
        S2-S3 BD S5 SI S6 SG S7 SC S8 ZA S9 ST TA-TC TR TD GT TE CR TF IS TG GT TH FR TI CR TJ CM TK FR TL CF TM FR TN CG TO-TQ FR TR GA TS TN TT TD TU CI TV-TX FR TY BJ TZ ML \
        T2 TV T3 KI T4 CU T5 SO T6 AF T7 SM T8 PW UA-UI RU UJ-UM UZ UN-UQ KZ UR-UZ UA VA-VG CA VH-VN AU VO CA VR HK VS GB VT-VW IN VX-VY CA VZ AU \
        V2 AG V3 BZ V4 KN V5 NA V6 FM V7 MH V8 BN W US XA-XI MX XJ-XO CA XP DK XQ-XR CL XS CN XT BF XU KH XV VN XW LA XX MO XY-XZ MM YA AF YB-YH ID YI IQ YJ VU YK SY YL LV YM TR YN NI YO-YR RO YS SV YT-YU RS YV-YY VE Y2-Y9 DE \
        ZA AL ZK-ZM NZ ZN-ZO GB ZP PY ZQ GB ZR-ZU ZA ZV-ZZ BR Z2 ZW Z3 MK Z8 SS 2 GB 3A MC 3B MU 3C GQ 3DA-3DM SZ 3DN-3DZ FJ 3D2 FJ 3E-3F PA 3G CL 3H-3U CN 3V TN 3W VN 3X GN 3Y NO 3Z PL \
        4A-4C MX 4D-4I PH 4J-4K AZ 4L GE 4M VE 4O ME 4P-4S LK 4T PE 4V HT 4W TL 4X IL 4Z IL 5A LY 5B CY 5C-5G MA 5H-5I TZ 5J-5K CO 5L-5M LR 5N-5O NG 5P-5Q DK 5R-5S MG 5T MR 5U NE 5V TG 5W WS 5X UG 5Y-5Z KE \
        6A-6B EG 6C SY 6D-6J MX 6K-6N KR 6O SO 6P-6S PK 6T-6U SD 6V-6W SN 6X MG 6Y JM 6Z LR 7A-7I ID 7J-7N JP 7O YE 7P LS 7Q MW 7R DZ 7S SE 7T-7Y DZ 7Z SA 8A-8I ID 8J-8N JP 8O BW 8P BB 8Q MV 8R GY 8S SE 8T-8Y IN 8Z SA \
        9A HR 9B-9D IR 9E-9F ET 9G GH 9H MT 9I-9J ZM 9K KW 9L SL 9M MY 9N NP 9O-9T CD 9U BI 9V SG 9W MY 9X RW 9Y-9Z TT
        """
    /// Every beginning, written out. The longest one that fits is right.
    private static let countries: [String: String] = {
        var out: [String: String] = [:]
        let w = series.split(separator: " ").map(String.init)
        for i in stride(from: 0, to: w.count - 1, by: 2) {
            let ends = w[i].split(separator: "-").map(String.init), first = ends[0], last = ends.last!
            for c in first.unicodeScalars.last!.value...last.unicodeScalars.last!.value { out[first.dropLast() + String(UnicodeScalar(c)!)] = w[i + 1] }
        }
        return out
    }()

    /// Two letters, as in an address on the internet. Nil for calls that belong to no country, or to a territory that isn't known from them.
    static func region(_ call: String) -> String? {
        // Abroad, the beginning of the other country's calls goes in front: F/IK2ABC is in France. After the call, /P only means portable.
        // FT8 writes a long call between angle brackets when it only sent a short code for it.
        let parts = call.uppercased().trimmingCharacters(in: .init(charactersIn: "<>")).split(separator: "/").map(String.init)
        guard let first = parts.first else { return nil }
        let c = parts.count > 1 && first.count < parts[1].count ? first : parts.max { $0.count < $1.count }!
        for n in stride(from: min(3, c.count), through: 1, by: -1) { if let r = countries[String(c.prefix(n))] { return r } }
        return nil
    }
    /// A radio amateur's call as the databases know it: without what portable stations add, and without the number
    /// after a dash that packet radio uses for one station's several devices. Nil for what isn't a radio amateur's call.
    static func base(_ call: String) -> String? {
        var c = call.uppercased().trimmingCharacters(in: .whitespaces).trimmingCharacters(in: .init(charactersIn: "<>"))
        if let dash = c.firstIndex(of: "-") { c = String(c[..<dash]) }
        guard let longest = c.split(separator: "/").map(String.init).max(by: { $0.count < $1.count }) else { return nil }
        c = longest
        guard c.range(of: "^[A-Z0-9]{1,3}[0-9][A-Z0-9]{0,3}[A-Z]$", options: .regularExpression) != nil, c.range(of: "^[A-R]{2}[0-9]{2}([A-X]{2})?$", options: .regularExpression) == nil, region(c) != nil else { return nil }
        return c
    }
    /// Where to read more about a radio amateur: who holds the call, at QRZ.com, and where its signals were heard in
    /// the last day, at PSK Reporter. They open in the browser, and only when somebody clicks them.
    static func lookups(_ call: String) -> [(name: String, url: URL)] {
        guard let c = base(call) else { return [] }
        return [("QRZ.com", "https://www.qrz.com/db/\(c)"), ("PSK Reporter", "https://pskreporter.info/pskmap.html?preset&callsign=\(c)&txrx=tx&timerange=86400")]
            .compactMap { n, u in URL(string: u).map { (n, $0) } }
    }
    /// Where the country of a radio amateur's call lies, and around it, always at the same spot for each call, where to
    /// put the station on a map when it didn't say where it is. Nil for what isn't such a call.
    static func roughly(_ call: String) -> (latitude: Double, longitude: Double, region: String)? {
        guard base(call) != nil, let r = region(call), let c = Countries.middle(r) else { return nil }
        let h = call.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        let dy = Double(h >> 8 & 0xFFFF) / 32_767.5 - 1, dx = Double(h >> 32 & 0xFFFF) / 32_767.5 - 1
        return (c.latitude + c.spread * dy, c.longitude + c.spread * dx / max(0.3, cos(c.latitude * .pi / 180)), r)
    }
    /// As it goes into a sentence, after “from”.
    static func country(_ call: String) -> String? {
        guard let r = region(call), let name = Locale.english.localizedString(forRegionCode: r) else { return nil }
        return ["US", "GB", "NL", "AE", "PH", "BS", "GM", "MV", "MH", "KM", "SB", "CF", "DO", "CK", "FO"].contains(r) ? "the " + name : name
    }
}

extension Locale {
    /// For names of countries, because the sentences around them are in English.
    static let english = Locale(identifier: "en")
}
