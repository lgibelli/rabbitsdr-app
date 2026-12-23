import Accelerate
import Foundation

/// FT8 and FT4: short messages sent in fixed slots that start on the exact second.
/// The spectrum is computed here; finding and checking the messages is done by ft8_lib.
final class FT8: Decoder {
    struct Heard { var text: String, hz: Double, snr: Float }

    private let four: Bool
    private let dial: Double
    private let emit: (Decoded) -> Void
    private let reduce = FIR(lowpass(cutoff: 3_600, rate: Rate.audio, taps: 161), by: 6)
    private var samples: [Float] = []
    private var slot = -1.0
    private static let queue = DispatchQueue(label: "ft8", qos: .utility, attributes: .concurrent)

    init(four: Bool, dial: Double, emit: @escaping (Decoded) -> Void) { self.four = four; self.dial = dial; self.emit = emit }

    var length: Double { four ? 7.5 : 15 }

    func process(_ d: Demodulator, at time: Date) {
        let small = reduce(d.plain), now = time.timeIntervalSince1970, current = (now / length).rounded(.down)
        if current != slot {
            finish()
            slot = current
            // What was missed of a slot already under way stays silent.
            samples = [Float](repeating: 0, count: Int((now - slot * length) * Self.rate))
        }
        samples += small
    }

    func finish() {
        guard slot >= 0, samples.count > Int(Self.rate * length * 0.85), samples.prefix(Int(Self.rate * 2.4)).contains(where: { $0 != 0 }) else { return }
        let x = samples, start = Date(timeIntervalSince1970: slot * length), kind: Message.Kind = four ? .ft4 : .ft8
        samples = []
        Self.queue.async { [four, dial, emit] in
            let heard = Self.decode(x, four: four)
            emit(.slot(kind, heard.map { Message(time: start, hz: dial + $0.hz, kind: kind, text: $0.text, snr: $0.snr) }))
        }
    }

    // MARK: Decoding one slot

    /// Chosen so that Accelerate has a Fourier transform of exactly the right size for both modes.
    static let rate = 8_000.0
    /// Frequency and time steps per tone and per symbol.
    private static let fine = 2

    /// `x` at `rate`, beginning with the slot.
    static func decode(_ x: [Float], four: Bool = false) -> [Heard] {
        let period = Double(four ? FT4_SYMBOL_PERIOD : FT8_SYMBOL_PERIOD)
        let block = Int((rate * period).rounded()), step = block / fine, size = block * fine
        let low = Int(150 * period), bins = Int(3_000 * period) + 1 - low
        let blocks = min(x.count / block, Int((four ? 7.5 : 15) / period))
        guard blocks > 20, let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return [] }
        let window = (0..<size).map { Float(2 / Double(size) * pow(sin(.pi * Double($0) / Double(size)), 2)) }
        let padded = [Float](repeating: 0, count: size - step) + x, zeros = [Float](repeating: 0, count: size)
        var map = [UInt8](repeating: 0, count: blocks * fine * fine * bins), at = 0
        for k in 0..<blocks * fine {
            let (re, im) = dft.transform(real: vDSP.multiply(padded[(k * step)..<(k * step + size)], window), imaginary: zeros)
            for sub in 0..<fine {
                for b in low..<(low + bins) {
                    let i = b * fine + sub, level = 10 * log10(1e-12 + re[i] * re[i] + im[i] * im[i])
                    map[at] = UInt8(max(0, min(255, 2 * level + 240)))
                    at += 1
                }
            }
        }
        return map.withUnsafeMutableBufferPointer { m in
            // Noise: average each frequency over the whole slot, then take the quiet ones around a signal.
            var average = [Float](repeating: 0, count: bins)
            for b in stride(from: 0, to: blocks, by: 2) { for f in 0..<bins { average[f] += pow(10, Float(m[b * fine * fine * bins + f]) / 20) } }
            func noise(_ bin: Int) -> Float {
                let near = average[max(0, bin - 40)..<min(bins, bin + 48)].sorted()
                return near[near.count / 10] / Float((blocks + 1) / 2)
            }
            var wf = ftx_waterfall_t(max_blocks: Int32(blocks), num_blocks: Int32(blocks), num_bins: Int32(bins), time_osr: Int32(fine), freq_osr: Int32(fine),
                                     mag: m.baseAddress, block_stride: Int32(fine * fine * bins), protocol: four ? FTX_PROTOCOL_FT4 : FTX_PROTOCOL_FT8)
            // ft8_lib looks for messages that begin up to 20 symbols into the slot. That's three seconds in FT8, but in FT4 less than one, of
            // which half is over before anybody sends. So there it looks once more, 30 symbols later, for those whose clock is behind.
            var candidates: [ftx_candidate_t] = []
            for later in four ? [0, 30] : [0] {
                var part = wf, found = [ftx_candidate_t](repeating: .init(), count: 200)
                part.mag = m.baseAddress! + later * fine * fine * bins; part.num_blocks -= Int32(min(later, blocks))
                let n = Int(ftx_find_candidates(&part, 200, &found, 10))
                candidates += found.prefix(n).map { var c = $0; c.time_offset += Int16(later); return c }
            }
            var seen = Set<Data>(), out: [Heard] = []
            for c in candidates.sorted(by: { $0.score > $1.score }) {
                var c = c, message = ftx_message_t(), status = ftx_decode_status_t()
                guard ftx_decode_candidate(&wf, &c, 25, &message, &status) else { continue }
                let payload = withUnsafeBytes(of: message.payload) { Data($0) }
                guard seen.insert(payload).inserted else { continue }
                var text = [CChar](repeating: 0, count: Int(FTX_MAX_MESSAGE_LENGTH) + 1), parts = ftx_message_offsets_t(), names = CallNames.interface
                guard ftx_message_decode(&message, &names, &text, &parts) == FTX_MESSAGE_RC_OK else { continue }
                let string = String(cString: text).trimmingCharacters(in: .whitespaces)
                guard !string.isEmpty else { continue }
                // Strength: what arrived on the tones that were really sent, against the noise around them.
                var tones = [UInt8](repeating: 0, count: Int(FT4_NN))
                payload.withUnsafeBytes { p in four ? ft4_encode(p.bindMemory(to: UInt8.self).baseAddress, &tones) : ft8_encode(p.bindMemory(to: UInt8.self).baseAddress, &tones) }
                var power: Float = 0, count: Float = 0
                for i in 0..<Int(four ? FT4_NN : FT8_NN) {
                    let b = Int(c.time_offset) + i, f = Int(c.freq_offset) + Int(tones[i])
                    guard b >= 0, b < blocks, f < bins else { continue }
                    let k = ((b * fine + Int(c.time_sub)) * fine + Int(c.freq_sub)) * bins + f
                    power += pow(10, Float(m[k]) / 20); count += 1
                }
                let ratio = power / max(count, 1) / max(noise(Int(c.freq_offset)), 1e-12)
                let snr = dB(max(ratio - 1, 0.02)) - 25.5 + (four ? 5.2 : 0)   // as WSJT-X counts: noise in 2.5 kHz
                out.append(Heard(text: string, hz: (Double(low + Int(c.freq_offset)) + Double(c.freq_sub) / Double(fine)) / period, snr: snr.rounded()))
            }
            return out
        }
    }

    /// Sound of one message at `rate`, for the demo and the tests.
    static func sound(_ text: String, hz: Double, four: Bool = false) -> [Float] {
        var message = ftx_message_t(), names = CallNames.interface
        guard ftx_message_encode(&message, &names, text) == FTX_MESSAGE_RC_OK else { return [] }
        let count = Int(four ? FT4_NN : FT8_NN), period = Double(four ? FT4_SYMBOL_PERIOD : FT8_SYMBOL_PERIOD), each = Int((rate * period).rounded())
        var tones = [UInt8](repeating: 0, count: count)
        withUnsafeBytes(of: message.payload) { p in four ? ft4_encode(p.bindMemory(to: UInt8.self).baseAddress, &tones) : ft8_encode(p.bindMemory(to: UInt8.self).baseAddress, &tones) }
        // Glide between tones instead of jumping.
        func pulse(_ t: Double) -> Double { let k = .pi * (2 / log(2.0)).squareRoot() * (four ? 1.0 : 2.0); return (erf(k * (t + 0.5)) - erf(k * (t - 0.5))) / 2 }
        var phase = 0.0
        return (0..<count * each).map { i in
            let t = Double(i) / Double(each) - 0.5, s = Int((t + 0.5).rounded(.down))
            var tone = 0.0
            for k in (s - 1)...(s + 1) { tone += Double(tones[max(0, min(count - 1, k))]) * pulse(t - Double(k)) }
            phase += 2 * .pi * (hz + tone / period) / rate
            return Float(sin(phase)) * Float(min(1, Double(min(i, count * each - 1 - i)) / Double(each) * 8))
        }
    }
}

/// Long callsigns are sent in full once and as a short hash afterwards; this remembers which is which.
private enum CallNames {
    private static let lock = NSLock()
    /// For each length of the hash its own, because many calls share a short one. Then it stands for the one heard last.
    private static var names: [UInt32: [UInt32: String]] = [:]

    static let interface = ftx_callsign_hash_interface_t(
        lookup_hash: { type, hash, out in
            let shift: UInt32 = type == FTX_CALLSIGN_HASH_10_BITS ? 12 : type == FTX_CALLSIGN_HASH_12_BITS ? 10 : 0
            let name = CallNames.lock.withLock { CallNames.names[shift]?[hash] }
            guard let name, let out else { return false }
            let letters = name.utf8.prefix(11)          // there is room for 12, and the last is a zero
            for (i, b) in letters.enumerated() { out[i] = CChar(bitPattern: b) }
            out[letters.count] = 0
            return true
        },
        save_hash: { name, hash in
            guard let name else { return }
            CallNames.lock.withLock {
                if CallNames.names[0]?.count ?? 0 > 4_000 { CallNames.names.removeAll() }
                for shift: UInt32 in [0, 10, 12] { CallNames.names[shift, default: [:]][(hash & 0x3FFFFF) >> shift] = String(cString: name) }
            }
        })
}
