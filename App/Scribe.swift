import Speech
import SwiftUI

/// Has recordings written down, one after another, and looks after the speech models this needs.
@MainActor @Observable final class Scribe {
    /// Something with voices in it. The key stays the same for as long as the sound does.
    struct Piece { var key: String, recording: Recording, file: URL }
    enum Model: Equatable { case ready, missing, downloading(Double), failed(String) }

    var isOn = UserDefaults.standard.object(forKey: "transcribes") as? Bool ?? true { didSet { UserDefaults.standard.set(isOn, forKey: "transcribes"); wake() } }
    /// Only if the user chose to have conversations recorded and written down. Until then nothing is written down.
    var isAllowed = false { didSet { if isAllowed != oldValue { wake() } } }
    var works: Bool { isOn && isAllowed }
    /// False on a Mac that has no speech recogniser of this kind.
    let isAvailable = SpeechTranscriber.isAvailable
    private(set) var languages: [String] = []
    private static let key = "speechLanguages"
    private(set) var models: [String: Model] = [:]
    /// Everything that can be added.
    private(set) var offered: [String] = []
    /// The languages written down by dictation, which writes less.
    private(set) var dictated: Set<String> = []
    private(set) var isWorking = false
    /// Somebody said "not now" to the offer to download.
    var isDeclined = UserDefaults.standard.bool(forKey: "declinedSpeechModel") { didSet { UserDefaults.standard.set(isDeclined, forKey: "declinedSpeechModel") } }

    /// In the order in which they are wanted: what somebody is listening to, then whole conversations, then the last minute of each signal.
    @ObservationIgnored var pieces: [() -> [Piece]] = []
    @ObservationIgnored var finished: (Piece, Transcript) -> Void = { _, _ in }
    /// What was tried since the start, because the list of recordings follows a little later, and because of damaged files.
    @ObservationIgnored private var tried: [String: Set<String>] = [:]

    var missing: [String] { languages.filter { models[$0] != nil && models[$0] != .ready } }

    func start() {
        guard isAvailable else { return }
        Task {
            offered = await Transcriber.offered().sorted { Self.name($0) < Self.name($1) }
            for l in offered where await Transcriber.isDictated(l) { dictated.insert(l) }
            let chosen = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
            languages = chosen.isEmpty ? Transcriber.usual(Locale.preferredLanguages, installed: await Transcriber.installed(), offered: offered) : chosen
            await look()
            wake()
        }
    }
    /// Only what was chosen by hand is kept, so the usual choice follows the Mac.
    private func keep() { UserDefaults.standard.set(languages, forKey: Self.key) }
    static func name(_ l: String) -> String { Locale.current.localizedString(forIdentifier: l) ?? l }

    private func look() async {
        // The state of a model is "installed" only for apps that reserved its language, even if it has long been on this Mac.
        let here = Set(await Transcriber.installed()), reserved = Set(await AssetInventory.reservedLocales.map(\.identifier))
        for l in languages {
            if case .downloading = models[l] { continue }
            if here.contains(l), !reserved.contains(l) { _ = try? await AssetInventory.reserve(locale: Locale(identifier: l)) }    // so macOS doesn't clear it away
            let state = await AssetInventory.status(forModules: [await Transcriber.module(l)])
            models[l] = here.contains(l) || state == .installed ? .ready : .missing
        }
    }

    /// macOS lets an app use only a few languages at a time.
    var canAdd: Bool { languages.count < AssetInventory.maximumReservedLocales }
    func add(_ l: String) { guard canAdd, !languages.contains(l) else { return }; languages.append(l); keep(); Task { await look(); if models[l] == .ready { wake() } else { download(l) } } }
    func remove(_ l: String) { languages.removeAll { $0 == l }; models[l] = nil; keep(); Task { await AssetInventory.release(reservedLocale: Locale(identifier: l)) } }

    func download(_ l: String) {
        if case .downloading = models[l] { return }
        models[l] = .downloading(0)
        Task {
            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [await Transcriber.module(l)]) {
                    let watch = Task { while !Task.isCancelled { models[l] = .downloading(request.progress.fractionCompleted); try? await Task.sleep(for: .milliseconds(300)) } }
                    defer { watch.cancel() }
                    try await request.downloadAndInstall()
                }
                models[l] = .missing          // unless it is there now
                await look()
                wake()
            } catch { models[l] = .failed(error.localizedDescription) }
        }
    }

    /// Call it whenever there may be something new.
    func wake() {
        guard works, isAvailable, !isWorking, let first = next() else { return }
        isWorking = true
        Task(priority: .utility) {
            var job: Job? = first
            while let j = job {
                tried[j.piece.key, default: []].formUnion(j.languages)
                do { finished(j.piece, try await Transcriber.transcribe(j.piece.file, j.piece.recording, in: j.languages)) } catch { NSLog("Could not write down a recording: \(error.localizedDescription)") }
                job = works ? next() : nil
            }
            isWorking = false
        }
    }
    private struct Job { var piece: Piece, languages: [String] }
    private func next() -> Job? {
        let ready = languages.filter { models[$0] == .ready }
        guard !ready.isEmpty else { return nil }
        for some in pieces { for p in some() {
            let done = Set(p.recording.words?.tried ?? []).union(tried[p.key] ?? []), left = Transcriber.languages(for: p.recording, from: ready).filter { !done.contains($0) }
            if !left.isEmpty { return Job(piece: p, languages: left) }
        } }
        return nil
    }
}

/// Offers the download where transcripts would appear.
struct SpeechModelOffer: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let s = model.scribe
        if s.works, s.isAvailable, !s.isDeclined, let l = s.missing.first(where: Transcriber.isEnglish) ?? s.missing.first {
            HStack {
                Image(systemName: "text.bubble")
                Text("RabbitSDR can write down what people say. For that, macOS needs Apple’s speech model for \(Scribe.name(l)).").fixedSize(horizontal: false, vertical: true)
                Spacer()
                SpeechModelButton(language: l)
                Button("Not Now") { s.isDeclined = true }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).background(.blue.opacity(0.12))
        }
    }
}

struct SpeechModelButton: View {
    @Environment(AppModel.self) private var model
    let language: String
    var body: some View {
        switch model.scribe.models[language] {
        case .ready: Text("Ready").foregroundStyle(.secondary)
        case .downloading(let p): ProgressView(value: p).frame(width: 100).accessibilityLabel("Downloading \(Scribe.name(language))")
        case .missing: Button("Download") { model.scribe.download(language) }
        case .failed(let why):
            Text("Download failed").foregroundStyle(.red).help(why)
            Button("Try Again") { model.scribe.download(language) }
        case nil: ProgressView().controlSize(.small)
        }
    }
}

struct SpeechSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var scribe = model.scribe
        if scribe.isAvailable {
            Toggle("Write down what people say", isOn: $scribe.isOn)
            if scribe.isOn {
                ForEach(scribe.languages, id: \.self) { l in
                    LabeledContent {
                        HStack {
                            SpeechModelButton(language: l)
                            Button("Remove", systemImage: "minus.circle") { scribe.remove(l) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Don’t try this language").disabled(scribe.languages.count == 1)
                        }
                    } label: {
                        Text(Scribe.name(l))
                        if scribe.dictated.contains(l) { Text("With dictation, which writes only what it’s sure of") }
                    }
                }
                Menu("Add Language") { ForEach(scribe.offered.filter { !scribe.languages.contains($0) }, id: \.self) { l in Button(Scribe.name(l)) { scribe.add(l) } } }.fixedSize().disabled(!scribe.canAdd)
            }
            Text("This happens on your Mac, with the speech recogniser of macOS. For languages it doesn’t know, such as Polish, Dutch or Swedish, macOS’s dictation writes instead: it leaves out words it isn’t sure of, so expect fewer of them. Radio is hard to understand, so expect mistakes. Aircraft are always read as English. The models come from Apple and are shared with other apps.").font(.callout).foregroundStyle(.secondary)
        } else {
            Text("This Mac has no speech recogniser that RabbitSDR could use to write down what people say. Everything else works.").font(.callout).foregroundStyle(.secondary)
        }
    }
}
