import SwiftUI

/// A picture shown from where it is, without keeping it. It keeps its size: where room is short, what holds it scrolls.
struct RemotePicture: View {
    let url: URL
    @State private var image: NSImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image, image.size.width > 0, image.size.height > 0 {
                Image(nsImage: image).resizable().aspectRatio(image.size.width / image.size.height, contentMode: .fit)
            } else if failed {
                Text("The photo didn’t load.").font(.caption).foregroundStyle(.secondary)
            } else {
                Rectangle().fill(.quaternary).aspectRatio(1.5, contentMode: .fit).overlay { ProgressView().controlSize(.small) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: url) {
            image = nil; failed = false
            if let (data, answer) = try? await PlaneLookup.session.data(from: url), (answer as? HTTPURLResponse)?.statusCode ?? 200 == 200, let i = NSImage(data: data) { image = i } else { failed = true }
        }
    }
}

/// What the services know about a plane, under what the receiver heard, with who said it.
struct PlaneFactsView: View {
    @Environment(AppModel.self) private var model
    let craft: Craft

    var body: some View {
        if !model.looksUpPlanes {
            VStack(alignment: .leading, spacing: 4) {
                Text("Its type, owner, route and a photo can be looked up online.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Look Up Planes") { model.looksUpPlanes = true }.controlSize(.small)
                    .help("Asks adsbdb.com, adsb.lol and Planespotters.net about each plane you open. Settings can turn it off again.")
            }
            .padding(.top, 4)
        } else {
            Group {
                switch model.planeLookup.state(of: craft) {
                case .found(let f)?: found(f)
                case .unknown?: Text("adsbdb.com, adsb.lol and Planespotters.net don’t know this plane.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .failed?: Text("The services for planes didn’t answer. The app tries again in a few minutes.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .looking?, nil: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Looking it up…").foregroundStyle(.secondary) }
                }
            }
            .padding(.top, 4)
            .task(id: PlaneLookup.key(craft)) { model.planeLookup.lookUp(craft) }
        }
    }

    private func found(_ f: PlaneFacts) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let p = f.photo {
                Link(destination: p.page) { RemotePicture(url: p.picture).clipShape(.rect(cornerRadius: 4)) }
                    .buttonStyle(.plain).help("Opens the photo on Planespotters.net")
                Text(linked([("Photo © \(p.photographer), ", nil), ("Planespotters.net", p.page)])).font(.caption).foregroundStyle(.secondary)
            }
            if let t = f.type ?? f.registration { Text(f.type != nil && f.registration != nil ? "\(t), registered as \(f.registration!)" : t) }
            if let o = f.owner { Text("Belongs to \(o)") }
            if let r = f.route {
                Text(r.line).fixedSize(horizontal: false, vertical: true)
                    .help("\(r.airports). The route goes with the call sign. Airlines use some call signs for more than one flight, so now and then it is out of date.")
            }
            Text(credit(f.sources)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Who said what, in one line.
    private func credit(_ sources: [PlaneFacts.Source]) -> AttributedString {
        var parts: [(String, URL?)] = []
        func add(_ p: [(String, String?)]) { parts += p.map { ($0.0, $0.1.flatMap(URL.init(string:))) } }
        if sources.contains(.adsbdb) || sources.contains(.routes) {
            add([("From ", nil), ("adsbdb.com", "https://www.adsbdb.com")])
            if sources.contains(.adsbdb) { add([(", with data from ", nil), ("PlaneBase", "http://planebase.biz")]) }
            if sources.contains(.routes) { add([(sources.contains(.adsbdb) ? " and routes by David Taylor and Jim Mason" : ", with routes by David Taylor and Jim Mason", nil)]) }
        }
        if sources.contains(.adsbLol) {
            add([(parts.isEmpty ? "From " : ". Also from ", nil), ("adsb.lol", "https://adsb.lol"), (", under the ", nil), ("ODbL", "https://opendatacommons.org/licenses/odbl/1-0/")])
        }
        return parts.isEmpty ? AttributedString() : linked(parts + [(".", nil)])
    }

    private func linked(_ parts: [(String, URL?)]) -> AttributedString {
        parts.reduce(into: AttributedString()) { all, p in var a = AttributedString(p.0); a.link = p.1; all += a }
    }
}
