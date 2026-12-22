import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// One stretch of sound, or one picture, with everything known about it when it was received.
struct Recording: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case chatter, visit, live, picture }
    var id = UUID()
    var kind: Kind
    var hz: Double
    var mode: Mode
    var name: String
    var station: String?
    var band: String
    var category: Category
    var start: Date
    var seconds: Double
    var snr: Float
    /// How many separate transmissions it holds.
    var parts = 1
    /// How sure the Mac is that somebody speaks, 0 to 1.
    var speech: Float?
    var text: String?
    /// Kept in the library, never deleted automatically.
    var saved = false
    /// Played at least once, like an opened letter.
    var heard = false
    var note: String?
    /// When it was taken out of the library. From then on it stays as long as one that has just been received.
    var released: Date?
    /// A weather map that came by short-wave fax.
    var isMap: Bool { kind == .picture && name.hasPrefix("Weather maps") }
    /// Letters somebody drew in Hellschreiber.
    var isDrawn: Bool { kind == .picture && name == Hell.mode }
    /// The low tone a repeater sent, in hertz.
    var tone: Double?
    /// Pressed on somebody's radio, to control a repeater.
    var keys: String?
    /// What was said in it, once the Mac has listened.
    var words: Transcript?

    var title: String { station ?? name }
    /// What else came with the voices.
    var extras: String? {
        let all = [tone.map { String(format: "Tone %.1f Hz", $0) }, keys.map { "Keys \($0)" }].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: ", ")
    }
    var file: String { "\(id.uuidString).\(kind == .picture ? "png" : "m4a")" }
}

/// Keeps recordings as files with a list beside them. Those not saved to the library go after some days.
final class RecordingStore {
    static let rate = LoopStore.rate
    /// For signals that are always there, such as broadcasters, only the newest are worth keeping.
    static let perSignal = 12

    private let folder: URL, library: URL
    private let queue = DispatchQueue(label: "recordings", qos: .utility)
    private let lock = NSLock()
    private var all: [Recording] = []
    // Keep an index fallback for recovered files until their description can be written.
    private var needsDescription = Set<UUID>()
    private var retention: Int
    var days: Int {
        get { lock.withLock { retention } }
        set { lock.withLock { retention = newValue } }
    }
    var onError: (String) -> Void = { NSLog("%@", $0) }
    /// Called on a background queue whenever the list changed.
    var changed: ([Recording]) -> Void = { _ in }

    init(folder: URL, days: Int = 1) {
        retention = days
        self.folder = folder.appending(path: "Recordings")
        library = folder.appending(path: "Library")
        for f in [self.folder, library] { try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        all = SavedList.read(list).all.filter { !$0.saved }
        // Each saved recording has its own description next to it, so the library survives without the list.
        for f in (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            if let data = try? Data(contentsOf: f), let r = try? Self.decoder.decode(Recording.self, from: data) { all.append(r) }
        }
        // A previous version could move audio before saving its description.
        // Recover it from the old index while we still know what it is.
        let described = Set(all.filter(\.saved).map(\.id))
        for i in all.indices where !all[i].saved && !described.contains(all[i].id) {
            var r = all[i]
            guard !FileManager.default.fileExists(atPath: url(r).path) else { continue }
            r.saved = true
            guard FileManager.default.fileExists(atPath: url(r).path) else { continue }
            all[i] = r
            do { try describe(r) }
            catch { needsDescription.insert(r.id) }
        }
        all = all.filter { FileManager.default.fileExists(atPath: url($0).path) }.sorted { $0.start > $1.start }
    }

    private var list: URL { folder.appending(path: "recordings.json") }
    func url(_ r: Recording) -> URL { (r.saved ? library : folder).appending(path: r.file) }
    var recordings: [Recording] { lock.withLock { all } }

    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }()

    private func writeIndex(_ recordings: [Recording]) throws {
        let indexed = recordings.compactMap { r -> Recording? in
            if !r.saved { return r }
            guard needsDescription.contains(r.id) else { return nil }
            var fallback = r
            fallback.saved = false   // run recovery again on the next launch
            return fallback
        }
        try JSONEncoder().encode(indexed).write(to: list, options: .atomic)
    }

    private func update(_ change: (inout [Recording]) -> Void) {
        let now = lock.withLock { change(&all); return all }
        do { try writeIndex(now) }
        catch { onError("Could not save the recording list. \(error.localizedDescription)") }
        changed(now)
    }

    func add(_ r: Recording, samples: [Int16]) {
        queue.async { [self] in
            do { try Self.write(samples, to: url(r), r); insert(r); isFailing = false } catch { failed(r, error) }
        }
    }
    func add(_ r: Recording, picture p: Picture) {
        queue.async { [self] in
            guard let image = p.image else { return }
            guard let out = CGImageDestinationCreateWithURL(url(r) as CFURL, UTType.png.identifier as CFString, 1, nil) else { return failed(r, CocoaError(.fileWriteUnknown)) }
            CGImageDestinationAddImage(out, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGTitle: Self.title(r), kCGImagePropertyPNGDescription: r.text ?? ""]] as CFDictionary)
            if CGImageDestinationFinalize(out) { insert(r); isFailing = false } else { failed(r, CocoaError(.fileWriteUnknown)) }
        }
    }
    /// On a full disk every recording fails, and saying it once is enough until one works again.
    private var isFailing = false
    private func failed(_ r: Recording, _ error: Error) {
        try? FileManager.default.removeItem(at: url(r))
        if isFailing { NSLog("Could not save a recording: \(error.localizedDescription)") } else { onError("New recordings can’t be saved. \(error.localizedDescription)") }
        isFailing = true
    }
    /// Puts a copy of a finished sound file straight into the library.
    func keep(_ file: URL, as r: Recording) {
        queue.async { [self] in
            var r = r
            r.saved = true
            do {
                try describe(r)
                try FileManager.default.copyItem(at: file, to: url(r))
            } catch {
                onError("Could not save a recording. \(error.localizedDescription)")
                return
            }
            insert(r)
        }
    }
    private func insert(_ r: Recording) {
        update { $0.insert(r, at: $0.firstIndex { $0.start < r.start } ?? $0.count) }
        tidy()
    }

    /// Deletes what is neither saved nor recent.
    func tidy(now: Date = Date()) {
        queue.async { [self] in
            let limit = now.addingTimeInterval(-Double(days) * 86_400)
            var seen: [String: Int] = [:]
            let old = recordings.filter { r in
                guard !r.saved else { return false }
                if max(r.start, r.released ?? r.start) < limit { return true }
                guard r.kind == .visit, r.released == nil else { return false }
                let key = Signal.id(r.hz, r.mode)
                seen[key, default: 0] += 1
                return seen[key]! > Self.perSignal
            }
            remove(old)
            // Sound and pictures that never got into the list, because writing failed or the app ended first, go when the others of their age do.
            let listed = Set(recordings.filter { !$0.saved }.map(\.file))
            for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            where ["m4a", "png"].contains(f.pathExtension) && !listed.contains(f.lastPathComponent)
                && ((try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now) < limit {
                try? FileManager.default.removeItem(at: f)
            }
        }
    }
    func delete(_ gone: [Recording]) { queue.async { [self] in remove(gone) } }
    private func remove(_ gone: [Recording]) {
        guard !gone.isEmpty else { return }
        for r in gone {
            try? FileManager.default.removeItem(at: url(r))
            if r.saved { try? FileManager.default.removeItem(at: url(r).deletingPathExtension().appendingPathExtension("json")) }
        }
        let ids = Set(gone.map(\.id))
        update { $0.removeAll { ids.contains($0.id) } }
    }

    func mark(_ some: [Recording], heard: Bool) {
        let ids = Set(some.filter { $0.heard != heard }.map(\.id))
        guard !ids.isEmpty else { return }
        queue.async { [self] in
            update { for i in $0.indices where ids.contains($0[i].id) { $0[i].heard = heard } }
            for r in recordings where r.saved && ids.contains(r.id) { try? describe(r) }
        }
    }

    func write(_ words: Transcript, for id: UUID) {
        queue.async { [self] in
            guard recordings.contains(where: { $0.id == id }) else { return }       // deleted in the meantime
            update { if let i = $0.firstIndex(where: { $0.id == id }) { $0[i].words = words } }
            if let r = recordings.first(where: { $0.id == id }), r.saved { try? describe(r) }
        }
    }

    private func describe(_ r: Recording) throws {
        try Self.encoder.encode(r).write(to: library.appending(path: "\(r.id.uuidString).json"), options: .atomic)
        needsDescription.remove(r.id)
    }

    /// Moves a recording into the library together with its description, or back.
    func save(_ r: Recording, _ on: Bool, note: String? = nil) {
        queue.async { [self] in
            guard let old = recordings.first(where: { $0.id == r.id }) else { return }
            var new = old
            new.saved = on
            if old.saved != on { new.released = on ? nil : Date() }
            if let note { new.note = note.isEmpty ? nil : note }
            let description = library.appending(path: "\(r.id.uuidString).json")
            do {
                // Prepare the destination's metadata first. On restart a description
                // without its media is ignored, so either side of the move is readable.
                if on {
                    try describe(new)
                } else if old.saved {
                    try writeIndex(recordings.map { $0.id == old.id ? new : $0 })
                }
                if old.saved != on { try FileManager.default.moveItem(at: url(old), to: url(new)) }
                if !on { try? FileManager.default.removeItem(at: description) }
            } catch {
                onError("Could not update the library. \(error.localizedDescription)")
                return
            }
            update { if let i = $0.firstIndex(where: { $0.id == r.id }) { $0[i] = new } }
        }
    }

    /// Bytes used by the library and by everything else.
    func size() -> (saved: Int, other: Int) {
        func sum(_ f: URL) -> Int {
            ((try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: [.fileSizeKey])) ?? []).reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        }
        return (sum(library), sum(folder))
    }
    var libraryFolder: URL { library }
    /// Finish pending changes before reloading the index.
    func wait() { for _ in 0..<2 { queue.sync {} } }      // the first round may have asked for tidying

    static func title(_ r: Recording) -> String {
        "\(megahertz(r.hz)) \(r.mode == .none ? "" : r.mode.title + " ")\(r.title), \(r.start.formatted(.iso8601))"
    }

    /// Writes an M4A that carries its own title and description, so they stay with it wherever it is sent.
    private static func write(_ samples: [Int16], to url: URL, _ r: Recording) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 40_000])
        func item(_ id: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
            let i = AVMutableMetadataItem()
            i.identifier = id; i.value = text as NSString; i.extendedLanguageTag = "und"
            return i
        }
        writer.metadata = [item(.iTunesMetadataSongName, title(r)), item(.iTunesMetadataArtist, r.title), item(.iTunesMetadataAlbum, "RabbitSDR"),
                           item(.iTunesMetadataUserComment, [r.band, "\(Int(r.snr)) dB above the noise", r.text, r.note].compactMap { $0 }.joined(separator: ". "))]
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: .init(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                                                      mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0))
        for start in stride(from: 0, to: samples.count, by: 24_000) {
            let part = Array(samples[start..<min(samples.count, start + 24_000)]), bytes = part.count * 2
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
            guard let block else { throw CocoaError(.fileWriteUnknown) }
            _ = part.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: part.count,
                                                                 presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(rate)), packetDescriptions: nil, sampleBufferOut: &sample)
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
}

extension Picture {
    var image: CGImage? {
        guard let data = CGDataProvider(data: Data(rgb) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: width * 3, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
