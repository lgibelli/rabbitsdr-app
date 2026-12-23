import XCTest
#if canImport(AudioToolbox) && !PORTABLE
import AudioToolbox
#endif

/// DAB+ sound through the Mac's own decoder. Real DAB+ can't be made here, because the Mac doesn't encode AAC in blocks
/// of 960. So the Mac's encoder makes the usual kind, and it is handed over as if it came from DAB+: a tone must then come
/// out 16/15 higher, which shows that every block is decoded and taken at the right rate.
final class DABSoundTests: XCTestCase {
    func testDescribesTheStreamTheWayDABPlusDoes() {
        // 48 kHz, rebuilt treble and rebuilt stereo: a mono core of 24 kHz, then both extensions behind their sync words.
        XCTAssertEqual(DABSound.config(.init(0x40 | 0x20 | 0x08)), [0x13, 0x08, 0x56, 0xE5, 0x9D, 0x48, 0x80])
        // The honest description differs only in the bit for blocks of 960.
        XCTAssertEqual(DABSound.config(.init(0x40 | 0x20 | 0x08), trick: false), [0x13, 0x0C, 0x56, 0xE5, 0x9D, 0x48, 0x80])
        XCTAssertEqual(DABSound.config(.init(0x40 | 0x10)), [0x11, 0x90])     // plain AAC, 48 kHz, stereo
    }

    #if canImport(AudioToolbox) && !PORTABLE        // only macOS has a decoder for this
    func testPlaysPlainAACSixteenFifteenthsFaster() throws {
        try check(header: 0x40, format: kAudioFormatMPEG4AAC, samplesPerPacket: 1_024)
    }

    func testPlaysAACWithItsTrebleRebuilt() throws {
        try check(header: 0x40 | 0x20, format: kAudioFormatMPEG4AAC_HE, samplesPerPacket: 2_048)
    }
    #endif

    func testRowsAreTheStationsOfABlockThatWasRead() {
        let now = Date()
        var block = Signal(id: "dab-1", hz: 227_360_000, mode: .none, name: "DAB block 12C", band: Detector.dabBand, category: .radio, snr: 9, firstSeen: now, lastSeen: now)
        XCTAssertEqual(block.rows.map(\.id), ["dab-1"])
        block.ensemble = Ensemble(id: 1, name: "Test", stations: [
            .init(id: 0x5001, name: "Radio Uno", plus: true, kbps: 48, nowPlaying: "A song"),
            .init(id: 0x5003, name: "Old Radio", plus: false, kbps: 128),
        ])
        let rows = block.rows
        XCTAssertEqual(rows.map(\.id), ["dab-1#20481", "dab-1#20483"])
        XCTAssertEqual(rows.map(\.mode), [.dab, .none])
        XCTAssertEqual(rows.map(\.station), ["Radio Uno", "Old Radio"])
        XCTAssertEqual(rows.map(\.text), ["A song", nil])
        XCTAssertEqual(rows[0].dabStation?.kbps, 48)
        XCTAssertEqual(rows[0].rows.map(\.id), [rows[0].id])           // a row stays a row
    }

    func testAReadingKeepsWhatItDidntRead() {
        let older = Ensemble(id: 1, name: "Test", stations: [.init(id: 1, name: "A", plus: true, nowPlaying: "Old song"), .init(id: 2, name: "B", plus: true, nowPlaying: "B's song")])
        let now = Ensemble(id: nil, name: nil, stations: [.init(id: 1, name: "A", plus: true, nowPlaying: "New song")])
        let e = now.keeping(older)
        XCTAssertEqual(e.name, "Test")
        XCTAssertEqual(e.stations.map(\.nowPlaying), ["New song", "B's song"])
    }

    #if canImport(AudioToolbox) && !PORTABLE
    // MARK: Helpers

    private func check(header: UInt8, format: AudioFormatID, samplesPerPacket: Int) throws {
        let tone = 1_500.0, seconds = 2.0
        let pcm = (0..<Int(48_000 * seconds)).map { Float(0.5 * sin(2 * .pi * tone * Double($0) / 48_000)) }
        let packets = try encode(pcm, format: format, samplesPerPacket: samplesPerPacket)
        XCTAssertGreaterThan(packets.count, 40)
        let sound = DABSound()
        let out = sound.take(packets.map { ($0, header) })
        XCTAssertEqual(sound.refused, 0)
        // Each packet holds 960 samples' worth, not 1,024 (with rebuilt treble, twice that).
        let expected = Double(packets.count * samplesPerPacket) * 15 / 16
        XCTAssertEqual(Double(out.count), expected, accuracy: expected * 0.01)
        // The pitch from the crossings of zero in the middle, away from the start and end.
        let middle = Array(out[(out.count / 4)..<(out.count * 3 / 4)])
        let crossings = zip(middle, middle.dropFirst()).count { $0 < 0 && $1 >= 0 }
        let heard = Double(crossings) / (Double(middle.count) / 48_000)
        XCTAssertEqual(heard, tone * 16 / 15, accuracy: 10)
    }

    /// Packets of AAC made by the Mac from 48 kHz mono sound.
    private func encode(_ pcm: [Float], format: AudioFormatID, samplesPerPacket: Int) throws -> [[UInt8]] {
        var input = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var output = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: format, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: UInt32(samplesPerPacket),
                                                 mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        var made: AudioConverterRef?
        guard AudioConverterNew(&input, &output, &made) == noErr, let converter = made else { throw XCTSkip("The Mac has no encoder for this") }
        defer { AudioConverterDispose(converter) }
        // Memory of its own, because the encoder keeps the pointer it is given until it asks again.
        final class Source {
            let samples: UnsafeMutablePointer<Float>, count: Int
            var at = 0
            init(_ s: [Float]) { count = s.count; samples = .allocate(capacity: s.count); samples.initialize(from: s, count: s.count) }
            deinit { samples.deallocate() }
        }
        let source = Source(pcm)
        var packets: [[UInt8]] = []
        var buffer = [UInt8](repeating: 0, count: 8_192)
        var descriptions = [AudioStreamPacketDescription](repeating: .init(), count: 1)
        while true {
            var count: UInt32 = 1
            let status = buffer.withUnsafeMutableBytes { b in
                descriptions.withUnsafeMutableBufferPointer { d in
                    var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(b.count), mData: b.baseAddress))
                    return AudioConverterFillComplexBuffer(converter, { _, n, data, _, user in
                        let s = Unmanaged<Source>.fromOpaque(user!).takeUnretainedValue()
                        let take = min(Int(n.pointee), s.count - s.at)
                        n.pointee = UInt32(take)
                        data.pointee.mBuffers.mDataByteSize = UInt32(take * 4)
                        data.pointee.mBuffers.mData = UnsafeMutableRawPointer(s.samples + s.at)
                        s.at += take
                        return noErr
                    }, Unmanaged.passUnretained(source).toOpaque(), &count, &list, d.baseAddress)
                }
            }
            guard status == noErr, count > 0 else { break }
            let d = descriptions[0]
            packets.append(Array(buffer[Int(d.mStartOffset)..<(Int(d.mStartOffset) + Int(d.mDataByteSize))]))
        }
        return packets
    }
    #endif
}
