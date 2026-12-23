import Foundation

/// Who may ask for what. Other web pages in the same browser must not reach the program, and nobody on the network unless
/// that was wanted.
final class Guard: @unchecked Sendable {
    let port: Int, isOpen: Bool
    /// The page has it, and sends it along with everything that changes something. Another site can't read it.
    let token = Guard.secret(32)
    /// What people on the network have to type, once in each browser. Nil if only this computer gets in.
    let password: String?
    /// What a browser keeps after that.
    private let pass: String
    private let names: Set<String>
    private let lock = NSLock()
    /// Who typed something wrong how often, and until when they have to wait.
    private var wrong: [String: (count: Int, until: Date)] = [:]

    init(port: Int, isOpen: Bool, folder: URL) {
        self.port = port; self.isOpen = isOpen
        guard isOpen else { password = nil; pass = ""; names = []; return }
        // Both stay the same, or everybody would have to type it again after each start.
        let file = folder.appending(path: "password"), old = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).map(String.init)
        if old.count == 2, old[0].count >= 16, old[1].count >= 32 { (password, pass) = (old[0], old[1]) } else {
            let new = Guard.secret(16, from: "abcdefghjkmnpqrstuvwxyz23456789"), grouped = stride(from: 0, to: 16, by: 4).map { String(Array(new)[$0..<$0 + 4]) }.joined(separator: "-")
            (password, pass) = (grouped, Guard.secret(48))
            FileManager.default.createFile(atPath: file.path, contents: Data("\(grouped)\n\(pass)\n".utf8), attributes: Guard.mine)
        }
        // By name only under those this computer has. Any other name that leads here is a trick, see `isKnown`.
        let host = ProcessInfo.processInfo.hostName.lowercased().trimmingCharacters(in: .init(charactersIn: ".")), short = host.split(separator: ".").first.map(String.init) ?? host
        names = Set([host, short, short + ".local", short + ".lan", short + ".home", short + ".fritz.box"])
    }
    #if os(Windows)
    private static let mine: [FileAttributeKey: Any]? = nil
    #else
    private static let mine: [FileAttributeKey: Any]? = [.posixPermissions: 0o600]
    #endif

    /// Swift's own generator is made for secrets on every system.
    static func secret(_ n: Int, from letters: String = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789") -> String { let all = Array(letters); return String((0..<n).map { _ in all.randomElement()! }) }
    /// Takes as long whether the first letter is wrong or the last.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0       // without the brackets Swift takes the first two first
    }

    /// A page on the internet can give its own name the address of this computer, and the browser would then let it in. But
    /// it says under which name it came. Numbers can't be bent like that.
    func isKnown(_ host: String) -> Bool {
        var name = host.lowercased(), at: Int? = 80
        if let colon = name.lastIndex(of: ":"), !name.hasSuffix("]") { at = Int(name[name.index(after: colon)...]); name = String(name[..<colon]) }
        guard at == port else { return false }
        if ["127.0.0.1", "localhost", "[::1]"].contains(name) { return true }
        guard isOpen else { return false }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return names.contains(name) || parts.count == 4 && parts.allSatisfy { p in p.count < 4 && UInt8(p) != nil }
    }

    /// Nil if the request is fine, otherwise what it gets instead.
    func refusal(_ r: Request) -> Response? {
        guard let host = r.headers["host"], isKnown(host) else { return .text("RabbitSDR doesn’t answer under this name", 403) }
        if let origin = r.headers["origin"], origin.lowercased() != "http://" + host.lowercased() { return .text("Not from another site", 403) }
        // Browsers say where a request comes from. A link that leads here is fine, a request made by another page isn't.
        if let site = r.headers["sec-fetch-site"], site != "same-origin", site != "none",
           !(r.method == "GET" && r.path == "/" && r.headers["sec-fetch-mode"] == "navigate" && r.headers["sec-fetch-dest"] == "document") { return .text("Not from another site", 403) }
        if isOpen, !isIn(r) {
            if Self.beforePassword.contains(r.path) { return nil }
            return r.path == "/" && r.method == "GET" ? Response(status: 303, headers: [("Location", "/login.html"), ("Cache-Control", "no-store")]) : .text("The password is missing", 401)
        }
        guard r.method == "POST", r.path != "/login" else { return nil }
        guard r.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else { return .text("Only JSON", 415) }
        guard let t = r.headers["x-rabbitsdr-token"], Self.same(t, token) else { return .text("Load the page again", 403) }
        return nil
    }
    private static let beforePassword: Set<String> = ["/login", "/login.html", "/login.js", "/style.css", "/rabbit.png"]
    private func isIn(_ r: Request) -> Bool { r.cookies["rabbitsdr"].map { Self.same($0, pass) } ?? false }

    /// The form on the page that asks for the password.
    func login(_ r: Request) -> Response {
        guard isOpen, let password else { return Response(status: 303, headers: [("Location", "/")]) }
        guard r.method == "POST" else { return .text("Only by the form", 405) }
        // After some wrong ones that computer waits. The password has 80 bits, so nobody gets in by trying.
        if lock.withLock({ wrong[r.peer].map { Date() < $0.until } ?? false }) { return Response(status: 303, headers: [("Location", "/login.html?wait")]) }
        let typed = String(decoding: r.body, as: UTF8.self).split(separator: "&").first { $0.hasPrefix("password=") }.flatMap { Request.decoded($0.dropFirst(9).replacingOccurrences(of: "+", with: " ")) } ?? ""
        let letters = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        guard Self.same(letters(typed), letters(password)) else {
            lock.withLock {
                if wrong.count > 1_000 { wrong = [:] }
                let n = (wrong[r.peer]?.count ?? 0) + 1
                wrong[r.peer] = n >= 5 ? (0, Date(timeIntervalSinceNow: 10)) : (n, .distantPast)
            }
            return Response(status: 303, headers: [("Location", "/login.html?wrong")])
        }
        lock.withLock { wrong[r.peer] = nil }
        return Response(status: 303, headers: [("Location", "/"), ("Set-Cookie", "rabbitsdr=\(pass); Path=/; HttpOnly; SameSite=Strict; Max-Age=31536000"), ("Cache-Control", "no-store")])
    }
}
