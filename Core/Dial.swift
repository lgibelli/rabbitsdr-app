import Foundation

/// The frequency as the display of a radio of the nineties shows it: megahertz, kilohertz and tens of hertz, such as
/// "1090.000.00" or " 145.500.00". Dashes while it is tuned nowhere.
enum Dial {
    static func text(_ hz: Double?) -> String {
        guard let hz, hz > 0 else { return " ---.---.--" }
        let tens = Int((hz / 10).rounded()), mhz = String(tens / 100_000)
        return String(repeating: " ", count: max(0, 4 - mhz.count)) + mhz + "." + String(format: "%03d.%02d", tens / 100 % 1_000, tens % 100)
    }
}
