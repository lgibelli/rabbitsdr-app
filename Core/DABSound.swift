import Foundation
#if canImport(AudioToolbox) && !PORTABLE
import AudioToolbox
#endif

/// Turns the audio units of a DAB+ station into 48 kHz sound with the Mac's own AAC decoder.
///
/// DAB+ codes its sound in blocks of 960 samples instead of AAC's usual 1,024, and the decoder refuses those. The numbers
/// in a block are written the same way in both, only fewer of them, so the decoder is told it gets the usual kind. Each
/// block then comes out as 1,024 samples: the same sound, stretched. Taken as 16/15 of the rate the decoder thinks it
/// makes, 51.2 kHz instead of 48, it is exactly right, and that is what is turned into 48 kHz.
///
/// No other system has a decoder that can be counted on, and the app doesn't bring one of its own. There the names of the
/// stations and what they say is playing are read all the same.
final class DABSound {
    #if canImport(AudioToolbox) && !PORTABLE
    static let isPossible = true
    #else
    static let isPossible = false
    #endif
    /// To be said where somebody wants to listen all the same.
    static let whyNot = "DAB+ sends its sound as AAC, and this system has no decoder for that which the app could use. So its stations can’t be played here. Their names, and what they say is playing, are read all the same."

    #if canImport(AudioToolbox) && !PORTABLE
    /// The third byte of a superframe, which says how the sound is coded.
    private var header: UInt8?
    private var converter: AudioConverterRef?
    private var resampler: Resampler?
    private var channels = 1, samplesPerUnit = 1_024
    /// Units the decoder refused. A few are normal when a unit arrives damaged.
    private(set) var refused = 0

    deinit { if let converter { AudioConverterDispose(converter) } }

    /// Sound for these units, in order. A different header starts the decoder afresh.
    func take(_ units: [(au: [UInt8], header: UInt8)]) -> [Float] {
        var out: [Float] = []
        for u in units {
            if u.header != header { start(u.header) }
            guard let converter, let resampler else { continue }
            let pcm = decode(u.au, with: converter)
            guard !pcm.isEmpty else { continue }
            var mono = pcm
            if channels == 2 { mono = (0..<(pcm.count / 2)).map { (pcm[2 * $0] + pcm[2 * $0 + 1]) / 2 } }
            out += resampler.process(IQ(re: mono, im: [Float](repeating: 0, count: mono.count))).re
        }
        return out
    }
    #else
    func take(_ units: [(au: [UInt8], header: UInt8)]) -> [Float] { [] }
    #endif

    /// What the header says: 48 or 32 kHz, spectral band replication (the treble rebuilt from the bass), stereo, and
    /// parametric stereo (stereo rebuilt from mono).
    struct Coding: Equatable {
        var rate48: Bool, sbr: Bool, stereo: Bool, ps: Bool
        init(_ header: UInt8) { rate48 = header & 0x40 != 0; sbr = header & 0x20 != 0; stereo = header & 0x10 != 0; ps = header & 0x08 != 0 }
        var rate: Double { rate48 ? 48_000 : 32_000 }
        var coreRate: Double { sbr ? rate / 2 : rate }
        var channelsIn: UInt32 { ps ? 1 : stereo ? 2 : 1 }
        var channelsOut: UInt32 { ps || stereo ? 2 : 1 }
    }

    /// The AudioSpecificConfig the way DAB+ itself describes the stream: the core first, then the treble and stereo
    /// rebuilt behind their sync words. `trick` says 1,024 samples a block instead of the true 960.
    static func config(_ c: Coding, trick: Bool = true) -> [UInt8] {
        var bits: [UInt8] = []
        func put(_ v: UInt32, _ n: Int) { for k in stride(from: n - 1, through: 0, by: -1) { bits.append(UInt8(v >> UInt32(k) & 1)) } }
        func index(_ r: Double) -> UInt32 { UInt32([96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000].firstIndex(of: Int(r)) ?? 3) }
        put(2, 5); put(index(c.coreRate), 4); put(c.channelsIn, 4)
        put(trick ? 0 : 1, 1); put(0, 1); put(0, 1)     // frame length, depends on core coder, extension
        if c.sbr {
            put(0x2B7, 11); put(5, 5); put(1, 1); put(index(c.rate), 4)
            if c.ps { put(0x548, 11); put(1, 1) }
        }
        while bits.count % 8 != 0 { bits.append(0) }
        return stride(from: 0, to: bits.count, by: 8).map { b in bits[b..<(b + 8)].reduce(UInt8(0)) { $0 << 1 | $1 } }
    }

    /// The decoder takes the config only inside an elementary stream descriptor, the way an MP4 file carries it.
    static func descriptor(_ config: [UInt8]) -> [UInt8] {
        func part(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] { [tag, 0x80, 0x80, 0x80, UInt8(body.count)] + body }
        let specific = part(0x05, config)
        let decoder = part(0x04, [0x40, 0x15] + [UInt8](repeating: 0, count: 11) + specific)   // MPEG-4 audio, an audio stream
        return part(0x03, [0, 0, 0] + decoder + part(0x06, [0x02]))
    }

    #if canImport(AudioToolbox) && !PORTABLE
    /// A decoder for this coding, or nil if the Mac refuses it.
    static func converter(for c: Coding) -> AudioConverterRef? {
        var input = AudioStreamBasicDescription(mSampleRate: c.rate, mFormatID: c.sbr ? (c.ps ? kAudioFormatMPEG4AAC_HE_V2 : kAudioFormatMPEG4AAC_HE) : kAudioFormatMPEG4AAC,
                                                mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: c.sbr ? 2_048 : 1_024, mBytesPerFrame: 0,
                                                mChannelsPerFrame: c.channelsOut, mBitsPerChannel: 0, mReserved: 0)
        var output = AudioStreamBasicDescription(mSampleRate: c.rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: 4 * c.channelsOut, mFramesPerPacket: 1, mBytesPerFrame: 4 * c.channelsOut,
                                                 mChannelsPerFrame: c.channelsOut, mBitsPerChannel: 32, mReserved: 0)
        var made: AudioConverterRef?
        guard AudioConverterNew(&input, &output, &made) == noErr, let made else { return nil }
        var cookie = descriptor(config(c))
        guard AudioConverterSetProperty(made, kAudioConverterDecompressionMagicCookie, UInt32(cookie.count), &cookie) == noErr else {
            AudioConverterDispose(made); return nil
        }
        return made
    }

    private func start(_ h: UInt8) {
        header = h
        if let converter { AudioConverterDispose(converter) }
        let c = Coding(h)
        converter = Self.converter(for: c)
        channels = Int(c.channelsOut)
        samplesPerUnit = c.sbr ? 2_048 : 1_024
        // From 16/15 of the rate to 48 kHz. Both multiplied by 15, so they are whole numbers.
        resampler = Resampler(from: c.rate * 16, to: Rate.audio * 15)
    }

    /// What the decoder reads from: memory of its own, because the decoder holds on to the pointers it is given.
    private final class Feed {
        private(set) var bytes = UnsafeMutableRawBufferPointer.allocate(byteCount: 4_096, alignment: 16)
        let description = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1)
        var count = 0, given = false
        deinit { bytes.deallocate(); description.deallocate() }
        func load(_ unit: [UInt8]) {
            if unit.count > bytes.count { bytes.deallocate(); bytes = .allocate(byteCount: unit.count, alignment: 16) }
            unit.withUnsafeBytes { bytes.copyMemory(from: $0) }
            count = unit.count; given = false
            description.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(unit.count))
        }
    }
    private let feed = Feed()

    private func decode(_ au: [UInt8], with converter: AudioConverterRef) -> [Float] {
        feed.load(au)
        var pcm = [Float](repeating: 0, count: samplesPerUnit * channels)
        var frames = UInt32(samplesPerUnit)
        let status = pcm.withUnsafeMutableBytes { b -> OSStatus in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(b.count), mData: b.baseAddress))
            return AudioConverterFillComplexBuffer(converter, { _, count, data, descriptions, user in
                let f = Unmanaged<Feed>.fromOpaque(user!).takeUnretainedValue()
                // One unit at a time; asked for more, there is none yet.
                guard !f.given else { count.pointee = 0; return DABSound.noMore }
                f.given = true
                count.pointee = 1
                data.pointee.mBuffers.mData = f.bytes.baseAddress
                data.pointee.mBuffers.mDataByteSize = UInt32(f.count)
                data.pointee.mBuffers.mNumberChannels = 0
                descriptions?.pointee = f.description
                return noErr
            }, Unmanaged.passUnretained(feed).toOpaque(), &frames, &list, nil)
        }
        guard status == noErr || status == Self.noMore else {
            refused += 1
            AudioConverterReset(converter)
            return []
        }
        return Array(pcm.prefix(Int(frames) * channels))
    }
    /// What the feed answers when asked for a second unit.
    private static let noMore: OSStatus = 1
    #endif
}
