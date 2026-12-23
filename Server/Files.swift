import Foundation

/// The files of the page. They are found by their name in this list, so no request can reach any other.
enum Files {
    private static let types = ["html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8", "js": "text/javascript; charset=utf-8", "png": "image/png", "svg": "image/svg+xml", "webmanifest": "application/manifest+json"]
    static let folder = Bundle.module.url(forResource: "Web", withExtension: nil)
    private static let all: [String: URL] = {
        var out: [String: URL] = [:]
        if let folder {
            for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where types[f.pathExtension] != nil { out["/" + f.lastPathComponent] = f }
        }
        // The rabbit is the one of the Mac app.
        for part in ["head", "earl1", "earl2", "earl3", "earr1", "earr2", "earr3"] { if let f = BuiltIn.url("rabbit-\(part)", "png") { out["/rabbit-\(part).png"] = f } }
        return out
    }()
    static var isComplete: Bool { all["/index.html"] != nil }

    static func answer(_ r: Request, token: String) -> Response {
        let name = r.path == "/" ? "/index.html" : r.path
        guard let url = all[name], let type = types[url.pathExtension], var d = try? Data(contentsOf: url) else { return .text("Nothing here", 404) }
        if name == "/index.html" {
            d = Data(String(decoding: d, as: UTF8.self).replacingOccurrences(of: "{{token}}", with: token).replacingOccurrences(of: "{{version}}", with: appVersion).utf8)
            return Response(type: type, headers: [("Cache-Control", "no-store")], body: .data(d))
        }
        // The browser keeps them, but asks each time whether they are still the same.
        let mark = "\"" + String(d.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 16) + "\""
        if r.headers["if-none-match"] == mark { return Response(status: 304, type: type, headers: [("ETag", mark), ("Cache-Control", "no-cache")]) }
        return Response(type: type, headers: [("ETag", mark), ("Cache-Control", "no-cache")], body: .data(d))
    }
}
