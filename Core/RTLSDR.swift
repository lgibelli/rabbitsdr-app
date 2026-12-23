// Copyright 2024 Jacobo Tarrio Barreiro. All rights reserved.
// Copyright 2013 Google Inc. All rights reserved.
// Copyright 2026 The RabbitSDR authors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// The steps and register values that set up the two chips come from webrtlsdr (github.com/jtarrio/webrtlsdr), which
// continues Google's Radio Receiver. They are written anew in Swift here, for this app's way of reading samples.

import Accelerate
import Foundation

/// The two chips of an RTL-SDR receiver: the tuner (Rafael Micro R820T, R820T2 or R860) and the RTL2832U that digitises
/// what the tuner picked out. Below the tuner's range, the RTL2832U can listen to the antenna directly, which the
/// RTL-SDR Blog V3 is wired for.
final class RTLChips {
    struct Failure: Error {}

    private let usb: OpaquePointer
    static let crystal = 28_800_000.0
    private static let tuner: UInt16 = 0x34                      // its address on the bus between the two
    /// The tuner hands over everything at this frequency.
    private static let between = 3_570_000.0
    static let tunes = 24_000_000.0...1_766_000_000.0
    /// Up to half of the 28.8 MHz it samples at. Above that, frequencies appear folded back. A little more than
    /// half lets the whole 20 m band fit into one window.
    static let direct = 500_000.0...14_500_000.0

    private var registers: [UInt8] = []                         // of the tuner, 0x05 to 0x1f, because most can't be read back
    private var isDirect = false
    private var locked = false

    init(_ usb: OpaquePointer) throws {
        self.usb = usb
        try start()
        guard try tunerPresent() else { throw Failure() }
        try wakeTuner()
        try setBetween(Self.between)
        try automaticGain()
    }

    // MARK: The bus

    private func write(_ block: UInt16, _ address: UInt16, _ bytes: [UInt8]) throws {
        guard rtl_usb_write(usb, address, block | 0x10, bytes, UInt16(bytes.count)) == bytes.count else { throw Failure() }
    }
    private func read(_ block: UInt16, _ address: UInt16, _ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: max(8, count))
        guard rtl_usb_read(usb, address, block, &bytes, UInt16(bytes.count)) >= count else { throw Failure() }
        return Array(bytes[..<count])
    }
    private func usbRegister(_ address: UInt16, _ bytes: [UInt8]) throws { try write(0x100, address, bytes) }
    private func system(_ address: UInt16, _ value: UInt8) throws { try write(0x200, address, [value]) }
    /// Registers of the demodulator. Reading something back afterwards makes sure the write has arrived.
    private func demodulator(_ page: UInt16, _ address: UInt16, _ bytes: UInt8...) throws {
        try write(page, address << 8 | 0x20, bytes)
        _ = try read(0x0a, 0x0120, 1)
    }
    /// The tuner is only connected to the bus while somebody talks to it, because the bus disturbs reception.
    private func talking<T>(_ work: () throws -> T) throws -> T {
        try demodulator(1, 0x01, 0x18)
        defer { try? demodulator(1, 0x01, 0x10) }
        return try work()
    }

    // MARK: The RTL2832U

    private func start() throws {
        try usbRegister(0x2000, [0x09])                          // full packets
        try usbRegister(0x2158, [0x00, 0x02])                    // of 512 bytes
        try usbRegister(0x2148, [0x10, 0x02])                    // nothing in them yet
        try system(0x300b, 0x22)                                 // power and clock
        try system(0x3000, 0xe8)                                 // both converters on
        try restart()
        try demodulator(1, 0x15, 0)                              // spectrum the right way round
        for a in UInt16(0x16)...0x1b { try demodulator(1, a, 0) }       // no shift in frequency yet
        for (k, v) in ([0xca, 0xdc, 0xd7, 0xd8, 0xe0, 0xf2, 0x0e, 0x35, 0x06, 0x50, 0x9c, 0x0d, 0x71, 0x11, 0x14, 0x71, 0x74, 0x19, 0x41, 0xa5] as [UInt8]).enumerated() {
            try demodulator(1, 0x1c + UInt16(k), v)              // the filter before samples are dropped
        }
        try demodulator(0, 0x19, 0x05)                           // plain samples instead of television
        try demodulator(1, 0x93, 0xf0); try demodulator(1, 0x94, 0x0f)
        try demodulator(1, 0x11, 0)                              // its own gain controls off
        try demodulator(1, 0x04, 0)
        try demodulator(0, 0x61, 0x60)                           // let everything through
        try demodulator(0, 0x06, 0x80)
        try demodulator(1, 0xb1, 0x1b)                           // corrects its converters' offset and imbalance
        try demodulator(0, 0x0d, 0x83)                           // no clock on the test pin
    }
    private func restart() throws { try demodulator(1, 0x01, 0x14); try demodulator(1, 0x01, 0x10) }

    /// Returns the rate it really got.
    @discardableResult func setRate(_ rate: Double) throws -> Double {
        let ratio = UInt32(Self.crystal * Double(1 << 22) / rate) & 0x0ffffffc
        try demodulator(1, 0x9f, UInt8(ratio >> 24 & 255), UInt8(ratio >> 16 & 255))
        try demodulator(1, 0xa1, UInt8(ratio >> 8 & 255), UInt8(ratio & 255))
        try restart()
        return Self.crystal * Double(1 << 22) / Double(ratio)
    }
    /// Moves this frequency to zero.
    private func setBetween(_ hz: Double) throws {
        let m = -Int32(hz * Double(1 << 22) / Self.crystal)
        for (a, shift) in [(UInt16(0x19), Int32(16)), (0x1a, 8), (0x1b, 0)] { try demodulator(1, a, UInt8(truncatingIfNeeded: m >> shift) & (shift == 16 ? 0x3f : 0xff)) }
    }
    /// Throws away what was received before.
    func empty() throws { try usbRegister(0x2148, [0x10, 0x02]); try usbRegister(0x2148, [0, 0]) }

    func tune(_ hz: Double) throws {
        let low = hz < Self.tunes.lowerBound
        if low != isDirect {
            if low {
                try sleepTuner()
                try demodulator(1, 0xb1, 0x1a)
                try demodulator(1, 0x15, 0)
                try demodulator(0, 0x06, 0x90)                   // the second converter, where the V3 connects the antenna
                try demodulator(0, 0x19, 0x25)                   // there is no tuner to set the gain
            } else {
                try wakeTuner()
                try setBetween(Self.between)
                try demodulator(0, 0x06, 0x80)
                try demodulator(0, 0x19, 0x05)
                try automaticGain()
            }
            isDirect = low
        }
        if low { try setBetween(hz) } else { try talking { try setFilters(hz + Self.between); try setOscillator(hz + Self.between) } }
    }

    func close() { if !isDirect { try? sleepTuner() } }

    // MARK: The tuner

    private static let fresh: [UInt8] = [0x83, 0x32, 0x75, 0xc0, 0x40, 0xd6, 0x6c, 0xf5, 0x63, 0x75, 0x68, 0x64, 0x83, 0x80, 0x00, 0x0f, 0x00, 0xc0, 0x30, 0x48, 0xcc, 0x60, 0x00, 0x54, 0xae, 0x4a, 0xc0]

    private func tunerPresent() throws -> Bool { try talking { (try? tunerReads(1))?.first == 0x69 } }
    private func tunerReads(_ count: Int) throws -> [UInt8] { try write(0x600, Self.tuner, [0]); return try read(0x600, Self.tuner, count) }
    /// The tuner sends its bits in the opposite order.
    private func status(_ count: Int) throws -> [UInt8] { try tunerReads(count).map { b in (0..<8).reduce(UInt8(0)) { $0 | (b >> $1 & 1) << (7 - $1) } } }
    private func set(_ address: Int, _ value: UInt8, _ mask: UInt8 = 0xff) throws {
        registers[address - 5] = registers[address - 5] & ~mask | value & mask
        try write(0x600, Self.tuner, [UInt8(address), registers[address - 5]])
    }

    private func wakeTuner() throws {
        try demodulator(1, 0xb1, 0x1a)
        try demodulator(0, 0x08, 0x4d)                           // one converter is enough for the tuner
        try demodulator(1, 0x15, 1)                              // it turns the spectrum over
        try talking {
            registers = Self.fresh
            for from in stride(from: 0, to: registers.count, by: 7) { try write(0x600, Self.tuner, [UInt8(from + 5)] + registers[from..<min(registers.count, from + 7)]) }
            Thread.sleep(forTimeInterval: 0.005)
            try set(0x0c, 0, 0x0f); try set(0x13, 0x31, 0x3f); try set(0x1d, 0, 0x38)
            let filter = try calibrate()
            // Filters, amplifiers and their automatic control.
            for (a, v, m) in [(0x0a, 0x10 | filter, 0x1f), (0x0b, 0x6b, 0xef), (0x07, 0, 0x80), (0x06, 0x10, 0x30), (0x1e, 0x40, 0x60), (0x05, 0, 0x80), (0x1f, 0, 0x80), (0x0f, 0, 0x80),
                              (0x19, 0x60, 0x60), (0x1d, 0xe5, 0xc7), (0x1c, 0x24, 0xf8), (0x0d, 0x53, 0xff), (0x0e, 0x75, 0xff), (0x05, 0, 0x60), (0x06, 0, 0x08), (0x11, 0x38, 0x08),
                              (0x17, 0x30, 0x30), (0x0a, 0x40, 0x60), (0x1d, 0, 0x38), (0x1c, 0, 0x04), (0x06, 0, 0x40), (0x1a, 0x30, 0x30), (0x1d, 0x18, 0x38), (0x1c, 0x24, 0x04),
                              (0x1e, 0x0d, 0x1f), (0x1a, 0x20, 0x30)] as [(Int, UInt8, UInt8)] { try set(a, v, m) }
        }
    }
    private func sleepTuner() throws {
        try talking {
            for (a, v) in [(0x06, 0xb1), (0x05, 0xb3), (0x07, 0x3a), (0x08, 0x40), (0x09, 0xc0), (0x0a, 0x3a), (0x0c, 0x35), (0x0f, 0x68), (0x11, 0x03), (0x17, 0xf4), (0x19, 0x0c)] as [(Int, UInt8)] { try set(a, v) }
        }
    }
    /// Its filter is never quite the same from one chip to the next, so it measures itself.
    private func calibrate() throws -> UInt8 {
        for attempt in 0..<2 {
            try set(0x0b, 0x60, 0x60); try set(0x0f, 0x04, 0x04); try set(0x10, 0, 0x03)
            try setOscillator(56_000_000)
            guard locked else { throw Failure() }
            try set(0x0b, 0x10, 0x10); try set(0x0b, 0, 0x10); try set(0x0f, 0, 0x04)
            let code = try status(5)[4] & 15
            if code == 0 || code == 15 { return 0 }
            if attempt == 1 { return code }
        }
        return 0
    }
    private func automaticGain() throws { try talking { try set(0x05, 0, 0x10); try set(0x07, 0x10, 0x10); try set(0x0c, UInt8(headroom.step), 0x9f) } }
    /// Set by hand, for as long as this isn't nil.
    private var reach: Reach?
    func turn(to r: Reach?) throws {
        guard r != reach else { return }
        reach = r
        guard !isDirect else { return }
        guard let r else { return try automaticGain() }
        try talking { try set(0x05, 0x10 | UInt8(r.front), 0x1f); try set(0x07, UInt8(r.front), 0x1f); try set(0x0c, UInt8(r.last), 0x9f) }
    }
    /// The last amplifier is the only one that doesn't look after itself.
    private(set) var headroom = Headroom()
    func make(_ h: Headroom) throws {
        guard h != headroom else { return }
        headroom = h
        if !isDirect { try talking { try set(0x0c, UInt8(h.step), 0x9f) } }
    }

    /// Coarse filters in front of the mixer, by frequency in MHz.
    private static let bands: [(from: Double, drain: UInt8, path: UInt8, pass: UInt8)] = [
        (0, 8, 0x02, 0xdf), (50, 8, 0x02, 0xbe), (55, 8, 0x02, 0x8b), (60, 8, 0x02, 0x7b), (65, 8, 0x02, 0x69), (70, 8, 0x02, 0x58), (75, 0, 0x02, 0x44), (90, 0, 0x02, 0x34),
        (110, 0, 0x02, 0x24), (140, 0, 0x02, 0x14), (180, 0, 0x02, 0x13), (250, 0, 0x02, 0x11), (280, 0, 0x02, 0x00), (310, 0, 0x41, 0x00), (588, 0, 0x40, 0x00)]
    private func setFilters(_ hz: Double) throws {
        let b = Self.bands.last { $0.from <= hz / 1e6 }!
        try set(0x17, b.drain, 0x08); try set(0x1a, b.path, 0xc3); try set(0x1b, b.pass)
        try set(0x10, 0, 0x0b); try set(0x08, 0, 0x3f); try set(0x09, 0, 0x3f)
    }

    /// The numbers that make the oscillator run at `hz`: it runs far faster, at `hz` times a power of two.
    static func oscillator(_ hz: Double) -> (halvings: Int, whole: Int, fraction: Int)? {
        let halvings = max(0, min(6, Int(log2(1_770_000_000 / hz)))), fast = hz * Double(2 << halvings), step = 2 * crystal
        let whole = Int(fast / step)
        guard (13...63).contains(whole) else { return nil }
        return (halvings, whole, min(65_535, Int((fast - Double(whole) * step) / step * 65_536)))
    }
    private func setOscillator(_ hz: Double) throws {
        guard let n = Self.oscillator(hz) else { locked = false; return }
        try set(0x10, 0, 0x10); try set(0x1a, 0, 0x0c); try set(0x12, 0x80, 0xe0)
        // The chip says how its oscillator is doing, and the divider is corrected by one if necessary.
        let fine = try status(5)[4] >> 4 & 3
        let halvings = fine > 2 ? max(0, n.halvings - 1) : fine < 2 ? min(6, n.halvings + 1) : n.halvings
        try set(0x10, UInt8(halvings) << 5, 0xe0)
        try set(0x12, n.fraction == 0 ? 8 : 0, 0x08)
        let (quarter, rest) = (n.whole - 13).quotientAndRemainder(dividingBy: 4)
        try set(0x14, UInt8(quarter | rest << 6))
        try set(0x15, UInt8(n.fraction & 255)); try set(0x16, UInt8(n.fraction >> 8))
        locked = false
        for k in 0..<8 where !locked {
            if try status(3)[2] & 0x40 != 0 { locked = true; break }
            Thread.sleep(forTimeInterval: 0.005 * Double(k % 4 + 1))
            if k == 3 { try set(0x12, 0x60, 0xe0) }              // more power for the oscillator
        }
        try set(0x1a, 0x08, 0x08)
    }
}

/// How far the RTL-SDR's last amplifier is turned up. Its samples have 8 bits, and what is too large for them gets cut off.
/// Then a strong station appears again where it isn't: three times as far from the middle on the other side, five times as
/// far on its own side, and so on.
struct Headroom: Equatable {
    static let usual = 11, least = 2
    var step = usual
    /// `cut` is the share of numbers within 10 ms that were as large as they can be.
    func next(_ cut: Float) -> Headroom { cut > 0.0005 ? Headroom(step: max(Self.least, step - (cut > 0.03 ? 3 : 1))) : self }
    /// What to go by, from the shares of the last blocks. A strong station overflows in most of them. A light switch does it
    /// in one, and is no reason to turn anything down.
    static func lasting(_ cuts: [Float]) -> Float { cuts.count < 4 ? 0 : cuts.sorted()[(cuts.count - 1) / 2] }
    /// One step is 3.5 dB. This makes up for it, so that nothing looks weaker than before.
    var makeUp: Float { pow(10, Float(Self.usual - step) * 3.5 / 20) }
}

/// An RTL-SDR receiver, for the app.
final class RTLSource: RadioSource {
    let title = "RTL-SDR"
    /// Its chip can't sample as slowly as the app wants to, and more samples also mean less noise from its 8 bits.
    static let rate = 3 * Rate.radio
    /// With the tuner, and directly below it.
    static let coverage = [RTLChips.direct, RTLChips.tunes]
    var coverage: [ClosedRange<Double>] { Self.coverage }
    var crystal: Double? { RTLChips.crystal }
    static var isConnected: Bool { rtl_usb_is_plugged_in() == 1 }

    private var usb: OpaquePointer?, chips: RTLChips?
    private let lock = NSCondition()
    private var re: [Float] = [], im: [Float] = []
    /// All samples as they come, which are three times as many. Pulses of half a microsecond need them.
    private var isWide = false
    private var alive = true, hz: Double?, astray = false
    private var zero: (x: Float, y: Float) = (0, 0), fresh = 0
    /// How much was cut off in each of the last blocks, and how many blocks are still on their way from before the last change.
    private var cuts: [Float] = [], stale = 0, makeUp: Float = 1
    /// What was right for each frequency, and since when. Stations come and go, so now and then it tries a little more.
    private var headrooms: [Double: (right: Headroom, since: Date)] = [:]
    /// Short and strong bursts are no reason to miss the weak ones after them.
    private var adapts = true
    private var reach: Reach?
    private let filters = (FIR(lowpass(cutoff: 384_000, rate: RTLSource.rate, taps: 63), by: 3), FIR(lowpass(cutoff: 384_000, rate: RTLSource.rate, taps: 63), by: 3))

    init() throws {
        guard Self.isConnected else { throw RadioError.notFound }
        guard open() else { throw busy == 2 ? RadioError.refused : .busy }
    }

    /// Why it couldn't be opened, see rtl_usb.h.
    private var busy: Int32 = 0
    private func open() -> Bool {
        usb = rtl_usb_open(&busy)
        guard let usb else { return false }
        do {
            let c = try RTLChips(usb)
            try c.setRate(Self.rate)
            try c.empty()
            chips = c
        } catch { shut(); return false }
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard rtl_usb_start(usb, Int32(6 * Rate.block), { bytes, count, context in
            Unmanaged<RTLSource>.fromOpaque(context!).takeUnretainedValue().receive(UnsafeBufferPointer(start: bytes!, count: Int(count)))
        }, me) == 0 else { shut(); return false }
        return true
    }
    private func shut() {
        if let usb { rtl_usb_stop(usb); chips?.close(); rtl_usb_close(usb) }
        usb = nil; chips = nil
    }

    /// Runs on the USB thread: bytes around 127.5, taking turns between the two halves of a sample.
    private func receive(_ b: UnsafeBufferPointer<UInt8>) {
        guard b.count == 6 * Rate.block else { return }
        var x = [Float](repeating: 0, count: b.count / 2), y = x
        var full = 0
        for i in x.indices {
            let p = b[2 * i], q = b[2 * i + 1]
            if p == 0 || p == 255 { full += 1 }
            if q == 0 || q == 255 { full += 1 }
            x[i] = (Float(p) - 127.5) / 128; y[i] = (Float(q) - 127.5) / 128
        }
        let (wide, more) = lock.withLock { (isWide, makeUp) }
        if more != 1 { x = vDSP.multiply(more, x); y = vDSP.multiply(more, y) }
        var a = wide ? x : filters.0(x), z = wide ? y : filters.1(y)
        lock.lock()
        // The converter's zero is never exactly zero, which looks like a steady signal in the middle. It's followed so slowly that only that goes.
        let pace: Float = fresh > 0 ? 0.5 : 0.01
        fresh = max(0, fresh - 1)
        if stale > 0 { stale -= 1 } else { cuts = (cuts + [Float(full) / Float(b.count)]).suffix(5) }
        zero.x += pace * (vDSP.mean(a) - zero.x); zero.y += pace * (vDSP.mean(z) - zero.y)
        a = vDSP.add(-zero.x, a); z = vDSP.add(-zero.y, z)
        if re.count > Int(wide ? Self.rate : Rate.radio) { re.removeAll(keepingCapacity: true); im.removeAll(keepingCapacity: true) }      // the reader stalled
        re += a; im += z
        lock.signal()
        lock.unlock()
    }

    /// Turns the receiver down if numbers were cut off. True if something changed.
    private func makeRoom() -> Bool {
        guard adapts, !isWide, let hz, hz >= RTLChips.tunes.lowerBound, let chips else { return false }
        let now = chips.headroom, next = now.next(Headroom.lasting(lock.withLock { cuts }))
        guard next != now, (try? chips.make(next)) != nil else { return false }
        headrooms[hz] = (next, Date())
        lock.withLock { stale = 4; cuts = []; makeUp = next.makeUp }
        return true
    }

    func tune(_ hz: Double) { go(to: hz, wide: false) }
    func tuneToPlanes() -> Double? { go(to: ModeS.hz, wide: true); return astray ? nil : Self.rate }
    func tuneWide(_ hz: Double) -> Double? { guard covers(hz) else { return nil }; go(to: hz, wide: true); return astray ? nil : Self.rate }
    private func go(to hz: Double, wide: Bool, adapts: Bool = true) {
        guard covers(hz) else { return }
        self.hz = hz; self.adapts = adapts
        var room = Headroom()
        if adapts, !wide, hz >= RTLChips.tunes.lowerBound, let h = headrooms[hz] {
            room = h.right
            if Date().timeIntervalSince(h.since) > 1_200 { room.step = min(Headroom.usual, room.step + 1); headrooms[hz] = room == Headroom() ? nil : (room, Date()) }
        }
        reach = nil
        try? chips?.turn(to: nil)
        try? chips?.make(room)
        astray = (try? chips?.tune(hz)) == nil && (try? chips?.tune(hz)) == nil
        // What is still on its way belongs to the old frequency, and the tuner has to find the right gain.
        lock.lock(); isWide = wide; re.removeAll(keepingCapacity: true); im.removeAll(keepingCapacity: true); fresh = Self.settling
        stale = 4; cuts = []; makeUp = hz < RTLChips.tunes.lowerBound ? 1 : room.makeUp; lock.unlock()
        for _ in 0..<Self.settling { if take(within: 0.5) == nil { return } }
        for _ in 0..<4 where makeRoom() { for _ in 0..<8 { if take(within: 0.5) == nil { return } } }
    }
    static let settling = 8      // blocks of 10 ms

    func turn(to r: Reach) -> Bool {
        guard !astray, !isWide, let chips, (try? chips.turn(to: r)) != nil else { return false }
        reach = r
        lock.lock(); re.removeAll(keepingCapacity: true); im.removeAll(keepingCapacity: true); fresh = 4; stale = 4; cuts = []; makeUp = r.makeUp; lock.unlock()
        for _ in 0..<4 { if take(within: 0.5) == nil { break } }
        return true
    }

    /// 433.92 MHz is well within its range.
    func tuneToSensors(converted: Double?) -> Bool { tuneToGadgets(.mhz433) }
    func tuneToGadgets(_ band: GadgetBand) -> Bool { go(to: band.rawValue + PulseCatcher.offset, wide: false, adapts: false); return !astray }

    func read() -> IQ? {
        _ = makeRoom()
        if !astray, let x = take(within: 1) { return x }
        // As with the Airspy, a loose plug shouldn't end anything.
        let limit = Date(timeIntervalSinceNow: 30)
        while Date() < limit, lock.withLock({ alive }) {
            shut()
            Thread.sleep(forTimeInterval: 0.25)
            guard Self.isConnected, open() else { continue }
            astray = false
            let before = reach
            if let hz { go(to: hz, wide: isWide, adapts: adapts) }
            if let before { _ = turn(to: before) }
            if !astray, let x = take(within: 1) { return x }
        }
        lock.withLock { alive = false }
        return nil
    }
    private func take(within seconds: Double) -> IQ? {
        lock.lock()
        defer { lock.unlock() }
        let limit = Date(timeIntervalSinceNow: seconds)
        let n = isWide ? 3 * Rate.block : Rate.block
        while re.count < n { if !alive || !lock.wait(until: limit) { return nil } }
        let out = IQ(re: Array(re[..<n]), im: Array(im[..<n]))
        re.removeFirst(n); im.removeFirst(n)
        return out
    }
    func interrupt() { lock.lock(); alive = false; lock.signal(); lock.unlock() }
    func close() {
        interrupt()
        shut()
    }
}
