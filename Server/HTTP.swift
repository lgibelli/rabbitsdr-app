import Foundation

/// What a browser asks for.
struct Request {
    var method: String, path: String, query: [String: String] = [:], headers: [String: String] = [:], body = Data()
    /// Who asks, and whether the connection goes on afterwards.
    var peer = "", keepsOpen = true

    /// The most a request may take. Anything the page sends is far smaller.
    static let mostHead = 16_384, mostLine = 4_096, mostHeaders = 60, mostBody = 65_536

    enum Failure: Error { case bad(String), tooLong, tooLarge, unknown }

    /// Reads the lines before the body. Strict: whoever writes in a way no browser does gets no answer but that.
    init(head: Data) throws {
        guard !head.contains(0), let text = String(data: head, encoding: .utf8) else { throw Failure.bad("not text") }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.contains(where: { $0.contains("\n") || $0.contains("\r") }) else { throw Failure.bad("line ends") }
        let first = lines.removeFirst()
        guard first.utf8.count <= Self.mostLine else { throw Failure.tooLong }
        let parts = first.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0" else { throw Failure.bad("first line") }
        guard ["GET", "HEAD", "POST"].contains(parts[0]) else { throw parts[0].range(of: "^[A-Z]{1,20}$", options: .regularExpression) != nil ? Failure.unknown : .bad("method") }
        method = parts[0]
        guard parts[1].hasPrefix("/"), parts[1].utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { throw Failure.bad("address") }
        let halves = parts[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let p = Self.decoded(halves[0]) else { throw Failure.bad("address") }
        path = p
        // Files are found by their name in a list and never by a path, but nobody honest asks like this.
        guard !p.contains("\\"), !p.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { throw Failure.bad("address") }
        for part in (halves.count > 1 ? halves[1] : "").split(separator: "&").prefix(20) {
            let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.replacingOccurrences(of: "+", with: " ") }
            guard let k = Self.decoded(pair[0]), let v = pair.count > 1 ? Self.decoded(pair[1]) : "" else { throw Failure.bad("address") }
            query[k] = v
        }
        lines.removeAll(where: \.isEmpty)
        guard lines.count <= Self.mostHeaders else { throw Failure.tooLong }
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), case let name = line[..<colon], !name.isEmpty,
                  name.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 || $0 >= 0x41 && $0 <= 0x5A || $0 >= 0x61 && $0 <= 0x7A || $0 == 0x2D || $0 == 0x5F }) else { throw Failure.bad("header") }
            let key = name.lowercased(), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !value.unicodeScalars.contains(where: { $0.value < 0x20 && $0.value != 9 || $0.value == 0x7F }) else { throw Failure.bad("header") }
            // Two hosts or two lengths are a trick.
            if headers[key] != nil, ["host", "origin", "content-length", "cookie", "transfer-encoding"].contains(key) { throw Failure.bad("twice") }
            headers[key] = value
        }
        guard headers["transfer-encoding"] == nil else { throw Failure.bad("chunks") }
        let connection = headers["connection"]?.lowercased() ?? ""
        keepsOpen = parts[2] == "HTTP/1.1" ? !connection.contains("close") : connection.contains("keep-alive")
    }
    /// How long the body is. Browsers send digits and nothing else.
    func length() throws -> Int {
        guard let l = headers["content-length"] else { return 0 }
        guard !l.isEmpty, l.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { throw Failure.bad("length") }
        guard l.count < 10, let n = Int(l), n <= Self.mostBody else { throw Failure.tooLarge }
        return n
    }

    /// With each %41 as the letter it stands for. Nil if that makes no text, or holds anything that isn't written.
    static func decoded(_ s: String) -> String? {
        var out: [UInt8] = [], left = Array(s.utf8)[...]
        func digit(_ c: UInt8) -> UInt8? { switch c { case 0x30...0x39: c - 0x30; case 0x41...0x46: c - 0x37; case 0x61...0x66: c - 0x57; default: nil } }
        while let c = left.popFirst() {
            guard c == 0x25 else { out.append(c); continue }
            guard let a = left.popFirst().flatMap(digit), let b = left.popFirst().flatMap(digit) else { return nil }
            out.append(a << 4 | b)
        }
        guard !out.contains(where: { $0 < 0x20 || $0 == 0x7F }) else { return nil }
        return String(validating: out, as: UTF8.self)
    }
    var cookies: [String: String] {
        (headers["cookie"] ?? "").split(separator: ";").reduce(into: [:]) { all, c in
            let p = c.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if p.count == 2 { all[p[0]] = p[1] }
        }
    }
}

/// What it gets.
struct Response {
    enum Body {
        case data(Data)
        case file(URL)
        /// As long as it goes on. The closure sends pieces until it has nothing more, or until one doesn't get through.
        case stream((_ send: (Data) -> Bool) -> Void)
    }
    var status = 200, type = "text/plain; charset=utf-8", headers: [(String, String)] = [], body = Body.data(Data())

    static func text(_ s: String, _ status: Int) -> Response { Response(status: status, body: .data(Data((s + "\n").utf8))) }
    static func json(_ j: JSON) -> Response { Response(type: "application/json", headers: [("Cache-Control", "no-store")], body: .data(j.data)) }

    static let names = [200: "OK", 204: "No Content", 206: "Partial Content", 303: "See Other", 304: "Not Modified", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 408: "Request Timeout",
                        409: "Conflict", 413: "Content Too Large", 414: "URI Too Long", 415: "Unsupported Media Type", 416: "Range Not Satisfiable", 429: "Too Many Requests", 431: "Request Header Fields Too Large", 501: "Not Implemented", 503: "Service Unavailable"]
    /// The page loads nothing from anywhere else but the pictures of the map, and runs no script but its own files.
    static let always = [("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' https://tile.openstreetmap.org; connect-src 'self'; media-src 'self'; manifest-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"),
                         ("X-Content-Type-Options", "nosniff"), ("X-Frame-Options", "DENY"), ("Cross-Origin-Resource-Policy", "same-origin"), ("Cross-Origin-Opener-Policy", "same-origin"),
                         // OpenStreetMap wants to know which site asks. It learns the address of this server and not the page.
                         ("Referrer-Policy", "strict-origin-when-cross-origin"), ("Permissions-Policy", "camera=(), geolocation=(), microphone=()")]
}

/// The part of a file a browser asks for, to go to another place in a recording for example.
enum Excerpt {
    case whole, part(Int, Int), never
    /// Only one part at a time; whoever wants several gets everything.
    static func of(_ header: String?, size: Int) -> Excerpt {
        guard let header, header.hasPrefix("bytes="), !header.contains(",") else { return .whole }
        let ends = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard ends.count == 2, ends.allSatisfy({ $0.count < 16 && $0.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 } }) else { return .whole }
        switch (Int(ends[0]), Int(ends[1])) {
        case (let a?, let b?): return a > b ? .whole : a < size ? .part(a, min(b, size - 1)) : .never
        case (let a?, nil): return a < size ? .part(a, size - 1) : .never
        case (nil, let last?): return last > 0 && size > 0 ? .part(max(0, size - last), size - 1) : .never
        default: return .whole
        }
    }
}

/// A small web server: a thread for each connection, and limits on everything others decide.
final class WebServer: @unchecked Sendable {
    /// Browsers keep up to six connections open, and one of them brings the news.
    static let most = 96, mostEach = 40
    /// Seconds for the lines of a request to arrive, and for its body.
    static let patience = 10.0
    /// Seconds a connection may be silent between two requests.
    static let rest = 20.0

    private let socket: Socket, answer: (Request) -> Response
    let port: Int
    private let lock = NSLock()
    private var open: [String: Int] = [:], isOver = false

    init(port: Int, everywhere: Bool, answer: @escaping (Request) -> Response) throws {
        socket = try Socket.listen(port: port, everywhere: everywhere)
        self.port = socket.port
        self.answer = answer
    }
    func start() { thread { [self] in while !lock.withLock({ isOver }) { if let s = socket.accept(within: 1) { welcome(s) } } } }
    func stop() { lock.withLock { isOver = true }; socket.close() }
    /// For the tests.
    var connections: Int { lock.withLock { open.values.reduce(0, +) } }

    private func thread(_ work: @escaping () -> Void) {
        let t = Thread(block: work)
        t.stackSize = 1 << 20
        t.start()
    }
    private func welcome(_ s: Socket) {
        let isWelcome = lock.withLock {
            guard open.values.reduce(0, +) < Self.most, open[s.peer, default: 0] < Self.mostEach else { return false }
            open[s.peer, default: 0] += 1
            return true
        }
        guard isWelcome else {
            _ = s.write(Data("HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8), until: Date(timeIntervalSinceNow: 0.2))
            return s.close()
        }
        thread { [self] in
            serve(s)
            s.close()
            lock.withLock { open[s.peer]! -= 1; if open[s.peer] == 0 { open[s.peer] = nil } }
        }
    }

    private func serve(_ s: Socket) {
        var waiting = Data(), isFirst = true
        while !lock.withLock({ isOver }) {
            // Until the first letter comes there is time; from then on it has to go quickly.
            if waiting.isEmpty {
                guard let d = s.read(8_192, until: Date(timeIntervalSinceNow: isFirst ? Self.patience : Self.rest)), !d.isEmpty else { return }
                waiting = d
            }
            isFirst = false
            let limit = Date(timeIntervalSinceNow: Self.patience)
            var r: Request
            do {
                let blank = Data("\r\n\r\n".utf8)
                while waiting.range(of: blank) == nil {
                    guard waiting.count <= Request.mostHead else { throw Request.Failure.tooLong }
                    guard let d = s.read(8_192, until: limit) else { return refuse(s, .text("Too slow", 408)) }
                    if d.isEmpty { return }
                    waiting += d
                }
                let end = waiting.range(of: blank)!
                guard end.lowerBound - waiting.startIndex <= Request.mostHead else { throw Request.Failure.tooLong }
                r = try Request(head: Data(waiting[..<end.lowerBound]))
                waiting = Data(waiting[end.upperBound...])
                let n = try r.length()
                while waiting.count < n {
                    guard let d = s.read(8_192, until: limit) else { return refuse(s, .text("Too slow", 408)) }
                    if d.isEmpty { return }
                    waiting += d
                }
                r.body = Data(waiting.prefix(n))
                waiting = Data(waiting.dropFirst(n))
            } catch let e as Request.Failure {
                switch e {
                case .bad: return refuse(s, .text("This isn’t a request a browser would send", 400))
                case .tooLong: return refuse(s, .text("Too long", 431))
                case .tooLarge: return refuse(s, .text("Too large", 413))
                case .unknown: return refuse(s, .text("Only GET, HEAD and POST", 501))
                }
            } catch { return }
            r.peer = s.peer
            guard send(answer(r), to: r, s), r.keepsOpen else { return }
        }
    }
    /// After something wrong nobody knows where the next request would begin, so the connection ends.
    private func refuse(_ s: Socket, _ a: Response) {
        guard case .data(let d) = a.body, s.write(head(a, [("Content-Length", "\(d.count)"), ("Connection", "close")]) + d, until: Date(timeIntervalSinceNow: 2)) else { return }
        // What still arrives is thrown away for a moment, or the other end might not see the answer.
        s.finishWriting()
        let limit = Date(timeIntervalSinceNow: 0.5)
        for _ in 0..<64 { guard let d = s.read(65_536, until: limit), !d.isEmpty else { return } }
    }
    private func head(_ a: Response, _ more: [(String, String)]) -> Data {
        let all = [("Content-Type", a.type)] + a.headers + Response.always + more
        // Nothing that came from outside gets into a header, but a line end there would be bad enough to look twice.
        func clean(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })) }
        return Data(("HTTP/1.1 \(a.status) \(Response.names[a.status] ?? "OK")\r\n" + all.map { "\($0.0): \(clean($0.1))\r\n" }.joined() + "\r\n").utf8)
    }
    /// At least 20 kilobytes a second, or the connection is given to somebody else.
    private func limit(_ bytes: Int) -> Date { Date(timeIntervalSinceNow: 20 + Double(bytes) / 20_000) }

    /// True if another request may follow.
    private func send(_ a: Response, to r: Request, _ s: Socket) -> Bool {
        let connection = [("Connection", r.keepsOpen ? "keep-alive" : "close")], isHead = r.method == "HEAD"
        switch a.body {
        case .data(let d):
            return s.write(head(a, [("Content-Length", "\(d.count)")] + connection) + (isHead ? Data() : d), until: limit(d.count))
        case .file(let url):
            guard let f = try? FileHandle(forReadingFrom: url), let size = (try? f.seekToEnd()).map(Int.init) else {
                return send(.text("This isn’t there any more", 404), to: r, s)
            }
            defer { try? f.close() }
            var a = a, from = 0, to = size - 1
            a.headers.append(("Accept-Ranges", "bytes"))
            switch Excerpt.of(r.headers["range"], size: size) {
            case .whole: break
            case .part(let x, let y): from = x; to = y; a.status = 206; a.headers.append(("Content-Range", "bytes \(x)-\(y)/\(size)"))
            case .never: return send(Response(status: 416, headers: [("Content-Range", "bytes */\(size)")]), to: r, s)
            }
            let n = max(0, to - from + 1), limit = limit(n)
            guard s.write(head(a, [("Content-Length", "\(n)")] + connection), until: limit) else { return false }
            if isHead { return true }
            guard (try? f.seek(toOffset: UInt64(from))) != nil else { return false }
            var left = n
            while left > 0 {
                guard let d = try? f.read(upToCount: min(left, 262_144)), !d.isEmpty, s.write(d, until: limit) else { return false }
                left -= d.count
            }
            return true
        case .stream(let work):
            guard s.write(head(a, [("Transfer-Encoding", "chunked")] + connection), until: Date(timeIntervalSinceNow: 10)) else { return false }
            if isHead { return false }
            var isFine = true
            work { d in
                if isFine, !d.isEmpty { isFine = s.write(Data("\(String(d.count, radix: 16))\r\n".utf8) + d + Data("\r\n".utf8), until: Date(timeIntervalSinceNow: 10)) }
                return isFine
            }
            return isFine && s.write(Data("0\r\n\r\n".utf8), until: Date(timeIntervalSinceNow: 5))
        }
    }
}
