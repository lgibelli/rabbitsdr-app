import AVFoundation
import NaturalLanguage
import Speech

/// What somebody said, as the Mac understood it. Empty text means it tried and understood nothing.
struct Transcript: Codable, Equatable {
    var text = ""
    var confidence = 0.0
    var language: String?
    /// The languages it was tried in, so that one added later gets its chance.
    var tried: [String] = []
}

/// What was said in the last minute heard of a signal. That minute changes, so it counts for one state of it only.
struct Said: Codable, Equatable {
    var words: Transcript
    var recorded: Date
    var text: String? { words.text.isEmpty ? nil : words.text }
}

/// Writes down speech with the recogniser that is part of macOS. The sound never leaves the Mac.
enum Transcriber {
    /// Below this, what it wrote had little to do with what was said on real recordings of aircraft radio.
    static let leastConfidence = 0.35
    static let modes: Set<Mode> = [.am, .nfm, .usb, .lsb]

    static func module(_ language: String) -> SpeechTranscriber {
        SpeechTranscriber(locale: Locale(identifier: language), transcriptionOptions: [], reportingOptions: [], attributeOptions: [.transcriptionConfidence])
    }

    /// Which of these languages to try. Pilots and controllers speak English nearly everywhere.
    static func languages(for r: Recording, from all: [String]) -> [String] {
        guard r.kind != .picture, modes.contains(r.mode), ![.radio, .digital, .image, .beacon].contains(r.category), r.seconds >= 2 else { return [] }
        return r.category == .aircraft ? all.filter(isEnglish) : all
    }
    static func isEnglish(_ language: String) -> Bool { Locale(identifier: language).language.languageCode == .english }

    /// English, because of aviation and shipping, then the languages of this Mac. Of several kinds of English, or of
    /// any language, one that is installed already is better than another one to download.
    static func usual(_ preferred: [String], installed: [String], offered: [String]) -> [String] {
        func parts(_ l: String) -> (String?, String?) { let x = Locale(identifier: l); return (x.language.languageCode?.identifier, x.region?.identifier) }
        var found: [String] = []
        for l in preferred.filter(isEnglish).prefix(1) + ["en_US"] + preferred {
            let (code, region) = parts(l)
            guard !found.contains(where: { parts($0).0 == code }) else { continue }
            func best(_ all: [String]) -> String? {
                let same = all.filter { parts($0).0 == code }.sorted()
                return same.first { parts($0).1 == region } ?? same.first { $0 == "en_US" } ?? same.first
            }
            if let pick = best(installed) ?? best(offered) { found.append(pick) }
        }
        return found
    }

    /// The recogniser always answers with words of its own language, whatever was spoken, so the answer has to be doubted.
    static func accepts(_ text: String, confidence: Double, in language: String, jargon: Bool) -> Bool {
        guard confidence >= leastConfidence, text.split(separator: " ").count >= 2 else { return false }
        if jargon { return true }          // "Speedbird six two alpha, flight level one hundred" isn't much of a language
        let judge = NLLanguageRecognizer()
        judge.processString(text)
        let code = Locale(identifier: language).language.languageCode?.identifier ?? language
        return judge.languageHypotheses(withMaximum: 5).contains { $0.key.rawValue.hasPrefix(code) && $0.value > 0.3 }
    }

    /// "All ships, all ships" opens every safety call at sea. The recogniser, very sure of itself, writes something else,
    /// and neither a list of expected words nor its second guesses help.
    static func mend(_ text: String, band: String) -> String {
        guard band.localizedCaseInsensitiveContains("marine") else { return text }
        return text.replacing(/(?i)bullshits?/) { $0.output.first == "B" ? "All ships" : "all ships" }
    }

    /// Airports repeat their weather and the runway in use all day, as a machine reads it out. It's the same few words everywhere,
    /// so this can be told even where half of it was misheard.
    static func isAirportInformation(_ text: String) -> Bool {
        let t = text.lowercased()
        func has(_ any: String...) -> Bool { any.contains(where: t.contains) }
        guard has("information", "volmet") else { return false }
        let weather = [has("temperature"), has("dew point", "dewpoint", "dupoint"), has("visibility", "cavok"), has("cloud", "overcast", "broken"), has("qnh", "hectopascal"), has("wind")].count { $0 }
        let field = [has("runway"), has("transition level"), has("approach"), has("arrival", "departure")].count { $0 }
        return weather >= 2 && weather + field >= 3
    }

    /// Tries the languages not tried yet and keeps the best answer.
    static func transcribe(_ file: URL, _ r: Recording, in languages: [String]) async throws -> Transcript {
        var best = r.words ?? Transcript()
        for l in languages where !best.tried.contains(l) {
            let (heard, confidence) = try await read(file, in: l), text = mend(heard, band: r.band)
            if confidence > best.confidence, accepts(text, confidence: confidence, in: l, jargon: r.category == .aircraft) { best.text = text; best.confidence = confidence; best.language = l }
            best.tried.append(l)
        }
        return best
    }

    static func read(_ file: URL, in language: String) async throws -> (text: String, confidence: Double) {
        let transcriber = module(language)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw CocoaError(.featureUnsupported) }
        let sound = try load(file, as: format)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .utility, modelRetention: .lingering))
        let answer = Task {
            var text = "", sure: [Double] = []
            for try await r in transcriber.results {
                text += String(r.text.characters)
                sure += r.text.runs.compactMap(\.transcriptionConfidence)
            }
            return (text.trimmingCharacters(in: .whitespacesAndNewlines), sure.isEmpty ? 0 : sure.reduce(0, +) / Double(sure.count))
        }
        do {
            let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
            feed.yield(AnalyzerInput(buffer: sound)); feed.finish()
            if let last = try await analyzer.analyzeSequence(stream) { try await analyzer.finalizeAndFinish(through: last) } else { await analyzer.cancelAndFinishNow() }
        } catch { answer.cancel(); throw error }
        return try await answer.value
    }

    private static func load(_ file: URL, as format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let source = try AVAudioFile(forReading: file), given = source.processingFormat
        guard source.length > 0, let all = AVAudioPCMBuffer(pcmFormat: given, frameCapacity: AVAudioFrameCount(source.length)), let converter = AVAudioConverter(from: given, to: format),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(source.length) * format.sampleRate / given.sampleRate) + 1_024) else { throw CocoaError(.fileReadCorruptFile) }
        try source.read(into: all)
        var isGiven = false, failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            if isGiven { status.pointee = .endOfStream; return nil }
            isGiven = true; status.pointee = .haveData
            return all
        }
        if let failure { throw failure }
        return out
    }
}
