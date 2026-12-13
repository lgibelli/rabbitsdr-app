import Accelerate
import Foundation

/// Takes noise away from speech with DPDFNet, a neural network made for this, in its version for telephone-like sound
/// up to 4 kHz. Radio voices have nothing above that.
final class VoiceFilter {
    enum Use: String, CaseIterable, Identifiable, Codable { case automatic = "Automatic", on = "Always", off = "Off"; var id: String { rawValue } }
    /// How much quieter noise may become. Some of it left in place sounds more natural and hides the filter's mistakes.
    enum Strength: String, CaseIterable, Identifiable, Codable {
        case little = "Some", most = "Most", all = "All"
        var id: String { rawValue }
        fileprivate var left: Float { switch self { case .little: 0.25; case .most: 0.063; case .all: 0 } }      // 12 dB, 24 dB
    }
    var strength = Strength.most

    private static let file: Data? = Bundle(for: VoiceFilter.self).url(forResource: "dpdfnet8_8khz", withExtension: "onnx").flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }
    private static let size = 160, hop = 80, bins = 81, factor = 6
    /// The network answers four steps of 10 ms late.
    private static let late = 4
    private static let window: [Float] = (0..<size).map { let s = sin(Double.pi * (Double($0) + 0.5) / Double(size)); return Float(sin(Double.pi / 2 * s * s)) }
    /// From sound to spectrum and back, for so short a window simply as tables. Both include the window.
    private static let forward: [Float] = (0..<bins).flatMap { k in [0, 1].flatMap { part in (0..<size).map { n -> Float in
        let a = -2 * Double.pi * Double(k * n % size) / Double(size)
        return Float(part == 0 ? cos(a) : sin(a)) * window[n]
    } } }
    private static let backward: [Float] = (0..<size).flatMap { n in (0..<bins).flatMap { k in [0, 1].map { part -> Float in
        let a = 2 * Double.pi * Double(k * n % size) / Double(size), w = (k == 0 || k == bins - 1 ? 1.0 : 2.0) / Double(size)
        return Float((part == 0 ? cos(a) : -sin(a)) * w) * window[n]
    } } }

    private let net: Network?
    private let down = FIR(lowpass(cutoff: 3_850, rate: Rate.audio, taps: 193), by: factor), up = FIR(lowpass(cutoff: 3_850, rate: Rate.audio, taps: 193))
    private var rest: [Float] = [], sound = [Float](repeating: 0, count: size), tail = [Float](repeating: 0, count: size)
    private var before = [[Float]](repeating: [Float](repeating: 0, count: 2 * bins), count: late)

    init() {
        net = Self.file.flatMap { do { return try Network($0) } catch { NSLog("Voice filter: \(error)"); return nil } }
        guard let net, net.inputs.map(\.count) == [2 * Self.bins, net.outputs.last?.count ?? 0], net.outputs.first?.count == 2 * Self.bins else { return }
        // It starts with an idea of how loud each part of the spectrum normally is.
        let start = ["erb_norm_init", "spec_norm_init"].flatMap { net.notes[$0]?.split(separator: ",").compactMap { Float($0) } ?? [] }
        for (i, x) in start.enumerated() where i < net.inputs[1].count { net.inputs[1].data[i] = x }
    }
    var isReady: Bool { net != nil }

    /// `x` at 48 kHz. Works in steps of 10 ms and keeps what is left over for the next call.
    func callAsFunction(_ x: [Float]) -> [Float] {
        guard net != nil else { return x }
        rest += x
        let step = Self.hop * Self.factor, n = rest.count / step * step
        guard n > 0 else { return [] }
        let slow = down(Array(rest[..<n]))
        rest.removeFirst(n)
        var out = [Float](repeating: 0, count: n)
        for i in stride(from: 0, to: slow.count, by: Self.hop) {
            let clean = clean(slow[i..<i + Self.hop])
            for (k, v) in clean.enumerated() { out[(i + k) * Self.factor] = v * Float(Self.factor) }
        }
        return up(out)
    }

    private func clean(_ new: ArraySlice<Float>) -> [Float] {
        let net = net!, both = 2 * Self.bins
        sound.removeFirst(Self.hop); sound += new
        let spectrum = net.inputs[0].data, state = net.inputs[1]
        vDSP_mmul(Self.forward, 1, sound, 1, spectrum, 1, vDSP_Length(both), 1, vDSP_Length(Self.size))
        before.append(Array(UnsafeBufferPointer(start: spectrum, count: both)))
        let noisy = before.removeFirst()
        net.run()
        state.data.update(from: net.outputs[1].data, count: state.count)
        var mix = [Float](repeating: 0, count: both), left = strength.left, rest = 1 - strength.left
        vDSP_vsmsma(noisy, 1, &left, net.outputs[0].data, 1, &rest, &mix, 1, vDSP_Length(both))
        var part = [Float](repeating: 0, count: Self.size)
        vDSP_mmul(Self.backward, 1, mix, 1, &part, 1, vDSP_Length(Self.size), 1, vDSP_Length(both))
        vDSP_vadd(tail, 1, part, 1, &tail, 1, vDSP_Length(Self.size))
        let done = Array(tail[..<Self.hop])
        tail.removeFirst(Self.hop); tail += [Float](repeating: 0, count: Self.hop)
        return done
    }
}
