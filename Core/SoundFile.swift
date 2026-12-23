import Foundation
#if canImport(AVFoundation) && !PORTABLE
import AVFoundation
#endif
#if os(Windows)
import WinSDK
#endif

/// The kind of sound file this system can write and play: AAC in an M4A on a Mac, FLAC elsewhere.
enum SoundFile {
    /// Said about a recording in its own file.
    private static func comment(_ r: Recording) -> String { [r.band, "\(Int(r.snr)) dB above the noise", r.text, r.note].compactMap { $0 }.joined(separator: ". ") }

    #if canImport(AVFoundation) && !PORTABLE
    static let ending = "m4a"

    /// `pcm` holds whole numbers of 16 bits. The old file stays until the new one is complete.
    static func replace(_ url: URL, with pcm: Data, rate: Double) throws {
        let fresh = url.deletingLastPathComponent().appending(path: "\(UUID().uuidString).m4a")
        let n = pcm.count / 2
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        buffer.frameLength = AVAudioFrameCount(n)
        pcm.withUnsafeBytes { p in
            let s = p.bindMemory(to: Int16.self), out = buffer.floatChannelData![0]
            for i in 0..<n { out[i] = Float(s[i]) / 32_768 }
        }
        do {   // the file is complete only once AVAudioFile is released
            let file = try AVAudioFile(forWriting: fresh, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000])
            try file.write(from: buffer)
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: fresh)
    }

    /// Writes an M4A that carries its own title and description, so they stay with it wherever it is sent.
    static func write(_ samples: [Int16], to url: URL, _ r: Recording) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: RecordingStore.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 40_000])
        func item(_ id: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
            let i = AVMutableMetadataItem()
            i.identifier = id; i.value = text as NSString; i.extendedLanguageTag = "und"
            return i
        }
        writer.metadata = [item(.iTunesMetadataSongName, RecordingStore.title(r)), item(.iTunesMetadataArtist, r.title), item(.iTunesMetadataAlbum, "RabbitSDR"),
                           item(.iTunesMetadataUserComment, comment(r))]
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: .init(mSampleRate: RecordingStore.rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                                                      mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0))
        for start in stride(from: 0, to: samples.count, by: 24_000) {
            let part = Array(samples[start..<min(samples.count, start + 24_000)]), bytes = part.count * 2
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
            guard let block else { throw CocoaError(.fileWriteUnknown) }
            _ = part.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: part.count,
                                                                 presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(RecordingStore.rate)), packetDescriptions: nil, sampleBufferOut: &sample)
            // A writer that failed, on a full disk for example, is never ready again.
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                Thread.sleep(forTimeInterval: 0.002)
            }
            guard let sample, input.append(sample) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
    #else
    static let ending = "flac"

    /// `pcm` holds whole numbers of 16 bits. The old file stays until the new one is complete.
    static func replace(_ url: URL, with pcm: Data, rate: Double) throws {
        let fresh = url.deletingLastPathComponent().appending(path: "\(UUID().uuidString).flac")
        do {
            let file = try FlacWriter(fresh, rate: rate)
            try file.write(pcm.withUnsafeBytes { p in (0..<pcm.count / 2).map { p.loadUnaligned(fromByteOffset: 2 * $0, as: Int16.self) } })
            try file.finish()
            try move(fresh, over: url)
        } catch {
            try? FileManager.default.removeItem(at: fresh)
            throw error
        }
    }

    /// Writes a FLAC file that carries its own title and description, so they stay with it wherever it is sent.
    static func write(_ samples: [Int16], to url: URL, _ r: Recording) throws {
        let file = try FlacWriter(url, rate: RecordingStore.rate, tags: [("TITLE", RecordingStore.title(r)), ("ARTIST", r.title), ("ALBUM", "RabbitSDR"), ("DATE", r.start.formatted(.iso8601)), ("COMMENT", comment(r))])
        // Piece by piece, so that what is there can be played if the program ends meanwhile.
        for start in stride(from: 0, to: samples.count, by: 60 * Flac.block) { try file.write(samples[start..<min(samples.count, start + 60 * Flac.block)]) }
        try file.finish()
    }

    /// In one step, so that whoever plays the old file gets either that or the new one. Foundation's own way of doing this
    /// isn't the same on every system when there is no old file.
    private static func move(_ fresh: URL, over old: URL) throws {
        #if os(Windows)
        let done = fresh.path.withCString(encodedAs: UTF16.self) { from in old.path.withCString(encodedAs: UTF16.self) { to in MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING)) } }
        #else
        let done = rename(fresh.path, old.path) == 0
        #endif
        if !done { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: old.path]) }
    }
    #endif
}
