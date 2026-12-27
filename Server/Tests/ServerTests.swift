import XCTest
@testable import rabbitsdr

/// What a browser gets back.
struct Reply {
    var status = 0, headers: [String: String] = [:], body = Data()
    var text: String { String(decoding: body, as: UTF8.self) }
    var json: Any? { try? JSONSerialization.jsonObject(with: body) }
    var object: [String: Any] { json as? [String: Any] ?? [:] }

    init?(_ all: Data) {
        guard let blank = all.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: all[..<blank.lowerBound], as: UTF8.self).components(separatedBy: "\r\n"), first = lines[0].split(separator: " ")
        guard first.count > 1, let s = Int(first[1]) else { return nil }
        status = s; body = Data(all[blank.upperBound...])
        for l in lines.dropFirst() { let p = l.split(separator: ":", maxSplits: 1); if p.count == 2 { headers[p[0].lowercased()] = p[1].trimmingCharacters(in: .whitespaces) } }
    }
}

/// The server as it runs, with the invented radio world, asked over real connections. The real receiver is never opened.
@MainActor final class ServerTests: XCTestCase {
    private static var shared: (model: AppModel, site: Site)?
    private var model: AppModel { Self.shared!.model }
    private var site: Site { Self.shared!.site }

    override func setUp() async throws {
        guard Self.shared == nil else { return }
        #if !os(Windows)
        signal(SIGPIPE, SIG_IGN)
        #endif
        Folders.data = FileManager.default.temporaryDirectory.appending(path: "rabbitsdr-tests-\(UUID().uuidString)")
        try Folders.make()
        let m = AppModel(demo: true), s = try Site(model: m, port: 0, isOpen: false, folder: Folders.data)
        s.start()
        Self.shared = (m, s)
    }

    // MARK: Asking

    /// Everything that comes back until the other end closes, or until `seconds` are over.
    private nonisolated static func raw(_ d: Data, _ port: Int, seconds: Double = 5) async -> Data {
        await withCheckedContinuation { c in
            Thread {
                guard let s = try? Socket.connect(port: port) else { return c.resume(returning: Data()) }
                let limit = Date(timeIntervalSinceNow: seconds)
                _ = s.write(d, until: limit)
                var all = Data()
                while let more = s.read(65_536, until: limit), !more.isEmpty { all += more }
                s.close()
                c.resume(returning: all)
            }.start()
        }
    }
    private func ask(_ first: String, _ headers: [String: String?] = [:], body: String = "", port: Int? = nil, seconds: Double = 5) async -> Reply? {
        let port = port ?? site.port
        var all: [String: String?] = ["Host": "127.0.0.1:\(port)", "Connection": "close"]
        if !body.isEmpty { all["Content-Length"] = "\(body.utf8.count)" }
        for (k, v) in headers { all.updateValue(v, forKey: k) }
        let lines = all.compactMap { k, v in v.map { "\(k): \($0)\r\n" } }.joined()
        return Reply(await Self.raw(Data("\(first) HTTP/1.1\r\n\(lines)\r\n\(body)".utf8), port, seconds: seconds))
    }
    private func get(_ path: String, _ headers: [String: String?] = [:]) async -> Reply? { await ask("GET \(path)", headers) }
    private func act(_ json: String, _ headers: [String: String?] = [:]) async -> Reply? {
        var all: [String: String?] = ["Content-Type": "application/json", "X-RabbitSDR-Token": site.door.token, "Origin": "http://127.0.0.1:\(site.port)", "Sec-Fetch-Site": "same-origin"]
        for (k, v) in headers { all.updateValue(v, forKey: k) }
        return await ask("POST /do", all, body: json)
    }
    private func until(_ seconds: Double, _ what: () -> Bool) async -> Bool {
        let limit = Date(timeIntervalSinceNow: seconds)
        while !what() { if Date() > limit { return false }; try? await Task.sleep(for: .milliseconds(100)) }
        return true
    }

    // MARK: Who gets in

    func testOnlyUnderItsOwnName() async throws {
        let good = await get("/")
        XCTAssertEqual(good?.status, 200)
        for host in ["evil.example", "evil.example:\(site.port)", "127.0.0.1:1", "127.0.0.1", "localhost.evil.example:\(site.port)", "192.168.1.5:\(site.port)", "", "[::1]:\(site.port)@evil.example"] {
            let r = await get("/", ["Host": host])
            XCTAssertEqual(r?.status, 403, host)
        }
        let none = await get("/", ["Host": nil]), local = await get("/", ["Host": "localhost:\(site.port)"])
        XCTAssertEqual(none?.status, 403); XCTAssertEqual(local?.status, 200)
        let twice = Reply(await Self.raw(Data("GET / HTTP/1.1\r\nHost: 127.0.0.1:\(site.port)\r\nHost: evil.example\r\n\r\n".utf8), site.port))
        XCTAssertEqual(twice?.status, 400)
    }

    func testNotFromOtherSites() async throws {
        for origin in ["http://evil.example", "null", "https://127.0.0.1:\(site.port)", "http://127.0.0.1:1", "http://localhost:\(site.port)"] {
            let r = await get("/data/state", ["Origin": origin])
            XCTAssertEqual(r?.status, 403, origin)
        }
        for from in ["cross-site", "same-site"] {
            let data = await get("/data/state", ["Sec-Fetch-Site": from]), page = await get("/", ["Sec-Fetch-Site": from, "Sec-Fetch-Mode": "navigate", "Sec-Fetch-Dest": "document"]), frame = await get("/", ["Sec-Fetch-Site": from, "Sec-Fetch-Mode": "navigate", "Sec-Fetch-Dest": "iframe"])
            XCTAssertEqual(data?.status, 403); XCTAssertEqual(page?.status, 200, "A link to the page works"); XCTAssertEqual(frame?.status, 403)
        }
        let own = await get("/data/state", ["Origin": "http://127.0.0.1:\(site.port)", "Sec-Fetch-Site": "same-origin"])
        XCTAssertEqual(own?.status, 200)
        XCTAssertNil(own?.headers["access-control-allow-origin"])
    }

    func testNothingChangesWithoutTheToken() async throws {
        let before = model.sort, other = before == .strength ? "frequency" : "strength", wish = "{\"act\":\"sort\",\"text\":\"\(other)\"}"
        for (headers, status) in [(["X-RabbitSDR-Token": nil], 403), (["X-RabbitSDR-Token": "x"], 403), (["X-RabbitSDR-Token": String(site.door.token.dropLast()) + "?"], 403), (["Content-Type": "text/plain"], 415),
                                  (["Content-Type": "application/x-www-form-urlencoded"], 415), (["Origin": "http://evil.example"], 403), (["Sec-Fetch-Site": "cross-site"], 403), (["Host": "evil.example"], 403)] as [([String: String?], Int)] {
            let r = await act(wish, headers)
            XCTAssertEqual(r?.status, status, "\(headers)")
        }
        let read = await get("/do")
        XCTAssertEqual(read?.status, 404)
        XCTAssertEqual(model.sort, before)
        let r = await act(wish)
        XCTAssertEqual(r?.status, 200)
        XCTAssertEqual("\(model.sort)", other)
        model.sort = before
    }

    func testThePageHoldsNoScriptOfItsOwn() async throws {
        let r = try await XCTUnwrapAsync(await get("/"))
        XCTAssert(r.text.contains("content=\"\(site.door.token)\""))
        XCTAssertFalse(r.text.contains("{{")); XCTAssertFalse(r.text.contains("onclick")); XCTAssertFalse(r.text.contains("style=")); XCTAssertFalse(r.text.contains("<style"))
        XCTAssertNil(r.text.range(of: #"<script(?![^>]* src="/)"#, options: .regularExpression))
        let policy = try XCTUnwrap(r.headers["content-security-policy"])
        XCTAssert(policy.contains("default-src 'none'")); XCTAssert(policy.contains("frame-ancestors 'none'")); XCTAssertFalse(policy.contains("unsafe"))
        XCTAssertEqual(r.headers["x-content-type-options"], "nosniff"); XCTAssertEqual(r.headers["cache-control"], "no-store")
        // Nothing in the page makes HTML out of text, and nothing is loaded from elsewhere but the map.
        for f in try FileManager.default.contentsOfDirectory(at: XCTUnwrap(Files.folder), includingPropertiesForKeys: nil) where f.pathExtension == "js" {
            let s = try String(contentsOf: f, encoding: .utf8)
            for bad in ["innerHTML =", ".innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "new Function", "createContextualFragment", "DOMParser"] { XCTAssertFalse(s.contains(bad), "\(f.lastPathComponent) has \(bad)") }
            XCTAssertNil(s.range(of: #"(src|import|fetch\()[^\n]{0,30}https?://(?!tile\.openstreetmap\.org)"#, options: .regularExpression), f.lastPathComponent)
        }
    }

    // MARK: What gets out

    func testOnlyItsOwnFiles() async throws {
        for path in ["/../password", "/..%2fpassword", "/%2e%2e/%2e%2e/etc/passwd", "/..%5c..%5cpassword", "/Web/../password", "/./index.html", "//etc/passwd", "/style.css/../../password", "/%00", "/style.css%00.png", "/%", "/%zz", "/%c0%ae%c0%ae/", "/settings.plist", "/password", "/Data", "/data/", "/data/nothing", "/index.html/", "/INDEX.HTML"] {
            let r = await get(path)
            XCTAssert([400, 404].contains(r?.status ?? 0), "\(path) gave \(r?.status ?? 0)")
        }
        for (path, type) in [("/app.js", "text/javascript; charset=utf-8"), ("/style.css", "text/css; charset=utf-8"), ("/rabbit.png", "image/png"), ("/rabbit-head.png", "image/png"), ("/index.html", "text/html; charset=utf-8")] {
            let r = await get(path)
            XCTAssertEqual(r?.status, 200, path); XCTAssertEqual(r?.headers["content-type"], type)
        }
        let mark = await get("/app.js"), again = await get("/app.js", ["If-None-Match": mark?.headers["etag"]])
        XCTAssertEqual(again?.status, 304); XCTAssertEqual(again?.body.count, 0)
        for path in ["/sound?id=../../password", "/sound?id=\(UUID().uuidString)", "/sound", "/picture?id=%2e%2e%2fpassword", "/last-minute?id=../x", "/message.wav?id=x", "/arriving.bmp"] {
            let r = await get(path)
            XCTAssertEqual(r?.status, 404, path)
        }
    }

    func testAPartOfAFile() async throws {
        let url = Folders.data.appending(path: "part.bin"), all = Data((0..<1_000).map { UInt8($0 % 251) })
        try all.write(to: url)
        let server = try WebServer(port: 0, everywhere: false) { _ in Response(type: "audio/wav", body: .file(url)) }
        server.start()
        defer { server.stop() }
        let cases: [(String, Int, Data)] = [("bytes=0-9", 206, Data(all[0..<10])), ("bytes=990-", 206, Data(all[990...])), ("bytes=-5", 206, Data(all[995...])), ("bytes=5-5000", 206, Data(all[5...])), ("bytes=1000-", 416, Data()), ("bytes=0-1,5-6", 200, all), ("bytes=9-3", 200, all), ("bytes=-0", 416, Data()),
                                            ("lines=1-2", 200, all), ("bytes=99999999999999999999-", 200, all)]
        for (range, status, want) in cases {
            let r = await ask("GET /", ["Range": range], port: server.port)
            XCTAssertEqual(r?.status, status, range); XCTAssertEqual(r?.body, want, range)
        }
        let r = await ask("GET /", ["Range": "bytes=10-19"], port: server.port), head = await ask("HEAD /", port: server.port)
        XCTAssertEqual(r?.headers["content-range"], "bytes 10-19/1000"); XCTAssertEqual(head?.body.count, 0); XCTAssertEqual(head?.headers["content-length"], "1000")
    }

    // MARK: Whatever is no request

    func testBrokenRequests() async throws {
        let host = "Host: 127.0.0.1:\(site.port)\r\n", many = (0..<100).map { "a\($0): b\r\n" }.joined()
        func plain(_ s: String) -> Data { Data(s.utf8) }
        var broken: [(String, Data, Int)] = [("no request", plain("hello\r\n\r\n"), 400), ("an old one", plain("GET /\r\n\r\n"), 400)]
        for (what, first, status) in [("another version", "GET / HTTP/2.0", 400), ("two blanks", "GET  / HTTP/1.1", 400), ("a whole address", "GET http://evil.example/ HTTP/1.1", 400), ("other methods", "DELETE / HTTP/1.1", 501), ("no method", "<script> / HTTP/1.1", 400),
                                      ("a long address", "GET /" + String(repeating: "a", count: 5_000) + " HTTP/1.1", 431)] as [(String, String, Int)] { broken.append((what, plain(first + "\r\n" + host + "\r\n"), status)) }
        for (what, line, status) in [("no colon", "nothing", 400), ("a blank in a name", "a b: c", 400), ("a folded line", "a: b\r\n c", 400), ("a zero", "a: b\0c", 400), ("a long head", "a: " + String(repeating: "b", count: 20_000), 431), ("many lines", many, 431)] as [(String, String, Int)] {
            broken.append((what, plain("GET / HTTP/1.1\r\n" + host + line + "\r\n\r\n"), status))
        }
        for (what, line, status) in [("chunks", "Transfer-Encoding: chunked", 400), ("two lengths", "Content-Length: 1\r\nContent-Length: 2", 400), ("a negative length", "Content-Length: -1", 400), ("no length", "Content-Length: x", 400), ("a huge body", "Content-Length: 99999999999999999999", 413)] as [(String, String, Int)] {
            broken.append((what, plain("POST /do HTTP/1.1\r\n" + host + line + "\r\n\r\nab"), status))
        }
        broken.append(("only line feeds", plain("GET / HTTP/1.1\n" + host + "\r\n\r\n"), 400))
        broken.append(("no text", plain("GET / HTTP/1.1\r\n" + host + "a: ") + Data([0xFF, 0xFE]) + plain("\r\n\r\n"), 400))
        broken.append(("a large body", plain("POST /do HTTP/1.1\r\n" + host + "Content-Length: 70000\r\n\r\n") + Data(count: 70_000), 413))
        broken.append(("an endless head", plain("GET / HTTP/1.1\r\n" + host + "a: ") + Data(repeating: 98, count: 300_000), 431))
        for (what, d, want) in broken {
            let r = Reply(await Self.raw(d, site.port))
            XCTAssertEqual(r?.status, want, what)
        }
        // Nonsense of every kind, always the same one.
        var seed: UInt64 = 7
        func next() -> UInt8 { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return UInt8(truncatingIfNeeded: seed >> 33) }
        for n in 0..<40 { _ = await Self.raw(Data((0..<(n * 37 + 1)).map { _ in next() }) + Data("\r\n\r\n".utf8), site.port, seconds: 1) }
        let after = await get("/data/state")
        XCTAssertEqual(after?.status, 200, "It still answers")
    }

    func testStrangeWishes() async throws {
        let long = String(repeating: "x", count: 5_000)
        for wish in ["", "[]", "{}", "null", "{\"act\":5}", "{\"act\":\"nothing\"}", "{\"act\":\"listen\",\"hz\":1e400}", "{\"act\":\"row\",\"id\":\"../x\"}", "{\"act\":\"job\",\"id\":\"sweep\"}", "{\"act\":\"least\",\"page\":\"x\",\"value\":1}", "{\"act\":\"longLive\"}", String(repeating: "[", count: 30_000)] {
            let r = await act(wish)
            XCTAssertEqual(r?.status, 400, String(wish.prefix(60)))
        }
        for wish in ["{\"act\":\"listen\",\"hz\":-5}", "{\"act\":\"listen\",\"hz\":5e9}", "{\"act\":\"tune\",\"id\":\"\(long)\"}", "{\"act\":\"play\",\"id\":\"x\"}", "{\"act\":\"delete\",\"id\":\"\(UUID().uuidString)\"}", "{\"act\":\"diary\",\"id\":\"1\"}", "{\"act\":\"mesh\",\"id\":\"/etc/passwd\"}"] {
            let r = await act(wish)
            XCTAssertEqual(r?.status, 200); XCTAssertEqual(r?.object["ok"] as? Bool, false, wish); XCTAssertNotNil(r?.object["why"])
        }
        let days = model.keepDays
        for (v, isFine) in [("12", true), ("0", false), ("-5", false), ("5000", false), ("2.5", false), ("91", false), ("null", false), ("90", true)] {
            let was = model.keepDays, r = await act("{\"act\":\"keepDays\",\"value\":\(v)}")
            XCTAssertEqual(r?.object["ok"] as? Bool, isFine, v); XCTAssertEqual(model.keepDays, isFine ? Int(v) : was, "What isn't a number of days changes nothing")
        }
        let none = await act("{\"act\":\"keepDays\"}")
        XCTAssertEqual(none?.object["ok"] as? Bool, false); XCTAssertEqual(model.keepDays, 90)
        model.keepDays = days
        let r = await get("/data/messages?most=99999999999999999999&map=1&span=%22&band=\(String(repeating: "%F0%9F%90%B0", count: 200))")
        XCTAssertEqual(r?.status, 200)
    }

    func testManyClientsAndSlowOnes() async throws {
        let port = site.port, slow = try (0..<30).map { _ in try Socket.connect(port: port) }
        for s in slow { _ = s.write(Data("GET / HT".utf8), until: Date(timeIntervalSinceNow: 1)) }
        // There is still room for whoever asks properly.
        let one = await get("/data/state")
        XCTAssertEqual(one?.status, 200)
        let more = (0..<30).compactMap { _ in try? Socket.connect(port: port) }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertLessThanOrEqual(site.connections, WebServer.mostEach)
        let full = Reply(await Self.raw(Data("GET / HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n".utf8), port))
        XCTAssert(full == nil || full?.status == 503)
        (slow + more).forEach { $0.close() }
        let empty = await until(15) { site.connections == 0 }
        XCTAssert(empty, "All of them are let go")
        // Many at once, all served.
        let answers = await withTaskGroup(of: Int.self) { g in
            for n in 0..<120 { g.addTask {
                try? await Task.sleep(for: .milliseconds(n * 8))
                return Reply(await Self.raw(Data("GET /data/\(["state", "signals?page=everything", "diary", "dial?page=everything"][n % 4]) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n".utf8), port, seconds: 10))?.status ?? 0
            } }
            return await g.reduce(into: [Int]()) { $0.append($1) }
        }
        XCTAssertEqual(answers.filter { $0 == 200 }.count, 120)
    }

    func testSlowRequestIsGivenUp() async throws {
        let began = Date(), d = Data("GET / HTTP/1.1\r\nHost: 127.".utf8), r = Reply(await Self.raw(d, site.port, seconds: 20))
        XCTAssertEqual(r?.status, 408); XCTAssertLessThan(Date().timeIntervalSince(began), WebServer.patience + 4)
    }

    func testTwoRequestsOnOneConnection() async throws {
        let one = "GET /data/state HTTP/1.1\r\nHost: 127.0.0.1:\(site.port)\r\n", all = await Self.raw(Data("\(one)\r\n\(one)Connection: close\r\n\r\n".utf8), site.port)
        XCTAssertEqual(String(decoding: all, as: UTF8.self).components(separatedBy: "HTTP/1.1 200 OK").count, 3)
    }

    // MARK: Open to the network

    func testThePasswordOpensIt() async throws {
        let folder = Folders.data.appending(path: "open")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Still only on this computer, but as strict as if it were open.
        let door = Guard(port: 8_073, isOpen: true, folder: folder), password = try XCTUnwrap(door.password)
        XCTAssertGreaterThanOrEqual(password.filter { $0 != "-" }.count, 16)
        #if !os(Windows)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.appending(path: "password").path)[.posixPermissions] as? Int, 0o600)
        #endif
        XCTAssertEqual(Guard(port: 8_073, isOpen: true, folder: folder).password, password, "It stays the same")
        XCTAssertNotEqual(Guard(port: 8_073, isOpen: true, folder: folder).token, door.token)
        func request(_ method: String, _ path: String, _ headers: [String: String] = [:], body: String = "", host: String = "192.168.1.5:8073", peer: String = "192.168.1.9") -> Request {
            var r = try! Request(head: Data("\(method) \(path) HTTP/1.1\r\nHost: \(host)\r\n\(headers.map { "\($0): \($1)\r\n" }.joined())".utf8))
            r.body = Data(body.utf8); r.peer = peer
            return r
        }
        XCTAssertEqual(door.refusal(request("GET", "/"))?.status, 303)
        for path in ["/data/state", "/events", "/listen", "/app.js", "/sound", "/index.html"] { XCTAssertEqual(door.refusal(request("GET", path))?.status, 401, path) }
        for path in ["/login.html", "/login.js", "/style.css", "/rabbit.png"] { XCTAssertNil(door.refusal(request("GET", path)), path) }
        XCTAssertEqual(door.refusal(request("POST", "/do", ["Content-Type": "application/json", "X-RabbitSDR-Token": door.token], body: "{}"))?.status, 401)
        XCTAssertEqual(door.refusal(request("GET", "/", host: "evil.example:8073"))?.status, 403, "A name nobody gave it")
        let wrong = door.login(request("POST", "/login", body: "password=abc"))
        XCTAssertNil(wrong.headers.first { $0.0 == "Set-Cookie" })
        let right = door.login(request("POST", "/login", body: "password=\(password.uppercased().replacingOccurrences(of: "-", with: "+"))")), cookie = try XCTUnwrap(right.headers.first { $0.0 == "Set-Cookie" }?.1)
        XCTAssert(cookie.contains("HttpOnly")); XCTAssert(cookie.contains("SameSite=Strict"))
        let kept = String(cookie.prefix { $0 != ";" })
        XCTAssertNil(door.refusal(request("GET", "/data/state", ["Cookie": "a=b; \(kept)"])))
        XCTAssertEqual(door.refusal(request("GET", "/data/state", ["Cookie": String(kept.dropLast())]))?.status, 401)
        XCTAssertEqual(door.refusal(request("POST", "/do", ["Cookie": kept, "Content-Type": "application/json"], body: "{}"))?.status, 403, "The cookie alone changes nothing")
        // Whoever tries many waits, and nobody else does.
        for _ in 0..<5 { _ = door.login(request("POST", "/login", body: "password=no")) }
        XCTAssertNil(door.login(request("POST", "/login", body: "password=\(password)")).headers.first { $0.0 == "Set-Cookie" })
        XCTAssertNotNil(door.login(request("POST", "/login", body: "password=\(password)", peer: "192.168.1.10")).headers.first { $0.0 == "Set-Cookie" })
    }

    func testThePasswordOverAConnection() async throws {
        let folder = Folders.data.appending(path: "asked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let site = try Site(model: model, port: 0, isOpen: true, folder: folder, listensEverywhere: false), port = site.port
        site.start()
        defer { site.stop() }
        let first = await ask("GET /", port: port), page = await ask("GET /login.html", port: port), data = await ask("GET /data/state", port: port)
        XCTAssertEqual(first?.status, 303); XCTAssertEqual(first?.headers["location"], "/login.html"); XCTAssertEqual(page?.status, 200); XCTAssertEqual(data?.status, 401); XCTAssertFalse(data?.text.contains("{") ?? true)
        let form: [String: String?] = ["Content-Type": "application/x-www-form-urlencoded", "Origin": "http://127.0.0.1:\(port)"], password = try XCTUnwrap(site.door.password)
        let wrong = await ask("POST /login", form, body: "password=x", port: port), right = await ask("POST /login", form, body: "password=\(password)", port: port)
        XCTAssertEqual(wrong?.headers["location"], "/login.html?wrong"); XCTAssertNil(wrong?.headers["set-cookie"])
        XCTAssertEqual(right?.headers["location"], "/")
        let cookie = String(try XCTUnwrap(right?.headers["set-cookie"]).prefix { $0 != ";" }), inside = await ask("GET /data/state", ["Cookie": cookie], port: port)
        XCTAssertEqual(inside?.status, 200)
        let elsewhere = await ask("POST /login", form.merging(["Origin": "http://evil.example"]) { $1 }, body: "password=\(password)", port: port)
        XCTAssertEqual(elsewhere?.status, 403)
    }

    func testOnlyTheSameIsTheSame() {
        for n in [1, 5, 16, 32, 48] {
            for _ in 0..<20_000 {
                let a = Guard.secret(n), b = Guard.secret(n)
                if Guard.same(a, b) != (a == b) { return XCTFail("\(a) and \(b)") }
            }
        }
        // One letter at every place, changed to every other.
        let word = Guard.secret(32), letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        XCTAssert(Guard.same(word, word)); XCTAssert(Guard.same("", "")); XCTAssertFalse(Guard.same(word, word + "x")); XCTAssertFalse(Guard.same(word, ""))
        for i in 0..<32 { for l in letters { var c = Array(word); c[i] = l; XCTAssertEqual(Guard.same(word, String(c)), String(c) == word) } }
        // Two differences that cancel each other out if they are only added up.
        XCTAssertFalse(Guard.same("ab", "ba")); XCTAssertFalse(Guard.same("aabb", "bbaa")); XCTAssertFalse(Guard.same("aa", "bb"))
    }

    // MARK: One program in a folder

    func testOneProgramInAFolder() throws {
        let folder = Folders.data.appending(path: "locked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var first: FolderLock? = try FolderLock(folder)
        XCTAssertNotNil(first)
        XCTAssertThrowsError(try FolderLock(folder, patience: 0.3)) { XCTAssertEqual($0 as? FolderLock.Failure, .taken) }
        first = nil
        // The file is still there, as after a program that was killed, and that is no reason to stay away.
        XCTAssert(FileManager.default.fileExists(atPath: folder.appending(path: "lock").path))
        let next = try FolderLock(folder, patience: 0), other = Folders.data.appending(path: "beside")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        XCTAssertNoThrow(try FolderLock(other, patience: 0), "Another folder has its own")
        withExtendedLifetime(next) {}
        XCTAssertThrowsError(try FolderLock(Folders.data.appending(path: "not there"), patience: 0)) { XCTAssertNotEqual($0 as? FolderLock.Failure, .taken) }
    }

    // MARK: A decoder outside the app

    func testWhatAnOutsideDecoderReadsIsShown() throws {
        let h = Handover(), t = Date(timeIntervalSince1970: 1_780_000_000), node = DemoMesh.nodes.first { $0.place != nil }!
        var stations: [MeshCore.Station] = [], messages: [Message] = [], changes = 0
        h.station = { stations.append($0) }; h.message = { messages.append($0) }; h.changed = { changes += 1 }
        h.received(.said(.text("too early", from: nil, snr: nil)), session: 0, at: t)
        XCTAssertEqual(messages.count, 0, "it's switched off")
        h.isOn = true
        XCTAssertEqual(h.state, .calling); XCTAssertEqual(changes, 1)
        h.received(.lost(.nobody(8_690)), session: 1, at: t); XCTAssertEqual(h.state, .lost("Nothing answers at port 8690. Is the decoder running?"))
        h.received(.connected, session: 1, at: t); h.received(.said(.hello("Made up")), session: 1, at: t)
        XCTAssertEqual(h.state, .connected); XCTAssertEqual(h.name, "Made up")
        let packet = DemoMesh.announcement(node, at: t)
        h.received(.said(.packet(packet, snr: -3.5, rssi: nil)), session: 1, at: t)
        let s = try XCTUnwrap(stations.first)
        XCTAssertEqual(s.name, node.name); XCTAssertEqual(s.heard, t); XCTAssertEqual(s.snr, -3.5); XCTAssertNil(s.rssi)
        var damaged = packet; damaged[damaged.count - 1] ^= 1
        h.received(.said(.packet(damaged, snr: nil, rssi: nil)), session: 1, at: t)
        XCTAssertEqual(stations.count, 1, "the signature doesn't fit"); XCTAssertEqual(h.answers.count, 2); XCTAssertFalse(h.hasTexts)
        h.received(.said(.text("CQ", from: "Q1ABC", snr: 4)), session: 1, at: t)
        XCTAssertEqual(messages.first?.kind, .outside); XCTAssertEqual(messages.first?.line, "Q1ABC: CQ"); XCTAssertEqual(messages.first?.hz, h.decoder.hz)
        // Another frequency: what the connection before still says would be shown at the wrong one.
        let before = h.decoder
        defer { h.decoder = before }
        h.decoder.hz += 100_000
        XCTAssertEqual(h.state, .calling); XCTAssertEqual(changes, 2)
        h.received(.said(.text("late", from: nil, snr: nil)), session: 1, at: t); h.received(.lost(.gone), session: 1, at: t)
        XCTAssertEqual(messages.count, 1); XCTAssertEqual(h.state, .calling)
        h.isOn = false
        XCTAssertEqual(h.state, .off); XCTAssertEqual(changes, 3)
    }

    // MARK: Text from the air

    func testNamesFromTheAirStayText() async throws {
        let bad = "<script>alert(1)</script></title>\u{2028}\"'&<img src=x onerror=alert(2)>"
        model.mesh.received(Message(time: Date(), hz: 869_618_000, kind: .mesh, from: "<b>\(bad)", to: "Public", text: bad, snr: 3), false)
        let r = try await XCTUnwrapAsync(await get("/data/messages?kind=MeshCore&most=5"))
        XCTAssertEqual(r.headers["content-type"], "application/json")
        XCTAssertFalse(r.text.contains("<")); XCTAssertFalse(r.text.contains(">")); XCTAssertFalse(r.text.contains("\u{2028}"))
        let first = try XCTUnwrap((r.object["rows"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["text"] as? String, bad, "Nothing of it is lost")
        let diary = try await XCTUnwrapAsync(await get("/data/diary"))
        XCTAssertFalse(diary.text.contains("<script"))
        let news = await Self.raw(Data("GET /events?who=test HTTP/1.1\r\nHost: 127.0.0.1:\(site.port)\r\n\r\n".utf8), site.port, seconds: 2)
        XCTAssertFalse(String(decoding: news, as: UTF8.self).contains("<"))
    }

    func testJSON() throws {
        let j: JSON = ["a": .text("\u{1}\n\"\\/é🐰<"), "b": .number(.nan), "c": .number(1.5), "d": .list([true, .null, .number(3)]), "e": .null]
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: j.data) as? [String: Any])
        XCTAssertEqual(back["a"] as? String, "\u{1}\n\"\\/é🐰<"); XCTAssertEqual(back["c"] as? Double, 1.5); XCTAssertEqual((back["d"] as? [Any])?.count, 3); XCTAssertNil(back["e"])
    }

    // MARK: What the pages get

    func testEveryPageGetsItsData() async throws {
        let pages: [(String, [String])] = [
            ("state", ["now", "demo", "running", "mode", "dial", "groups", "jobs", "turns", "marks", "receivers"]), ("signals?page=everything", ["rows", "marked", "sort", "sorts", "least"]), ("signals?page=localRadio", ["rows"]), ("signals?page=aircraft-talking", ["rows"]), ("dial?page=everything", ["strips"]),
            ("recordings?page=people", ["rows", "count", "plan", "counts"]), ("recordings?page=recordings", ["rows"]), ("recordings?page=library", ["rows", "marked"]), ("frequencies", ["rows", "skipped", "orders"]), ("images", ["rows"]), ("messages?map=1", ["rows", "stations", "lines", "bands", "counts"]), ("mesh", ["state", "stations"]), ("diary", ["rows", "count"]),
            ("planes", ["rows", "counts"]), ("ships", ["rows", "counts"]), ("sky", ["weather", "watches"]), ("sensors", ["sensors", "cars", "remotes", "strangers"]), ("masts", ["sweeps"]), ("beacons", ["rows", "lines"]), ("beacons?aircraft=1", ["rows"]), ("today", ["counts", "messages"]), ("antenna?page=aircraft", ["title", "why", "short", "stance"]), ("settings", ["version", "folder", "keepDays"]), ("explanations", ["groups", "names", "modes"]),
        ]
        for (page, keys) in pages {
            let r = await get("/data/\(page)"), o = r?.object ?? [:]
            XCTAssertEqual(r?.status, 200, page)
            for k in keys { XCTAssertNotNil(o[k], "\(page) lacks \(k)") }
        }
        let famous = await get("/data/famous"), unknown = await get("/data/signals?page=nothing"), gone = await get("/data/signal?id=nothing")
        XCTAssertGreaterThan((famous?.json as? [Any])?.count ?? 0, 5); XCTAssertEqual(unknown?.status, 404); XCTAssertEqual(gone?.object["gone"] as? Bool, true)
        let words = try await XCTUnwrapAsync(await get("/data/explanations"))
        XCTAssertFalse(words.text.contains("this Mac")); XCTAssertFalse(words.text.contains("your Mac"))
    }

    private func messages(_ q: String) async throws -> [String: Any] { let r = await get("/data/messages?\(q)"); return try XCTUnwrap(r?.object) }
    private func kinds(_ m: [String: Any]) -> Set<String> { Set((m["rows"] as? [[String: Any]] ?? []).compactMap { $0["kind"] as? String }) }
    private func ids(_ m: [String: Any]) -> [String] { (m["rows"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }

    func testAKindOfMessages() async throws {
        // As the pages of planes, ships and MeshCore ask for them.
        for (n, kind) in [Message.Kind.acars, .navtex, .mesh, .ft8].enumerated() { model.mesh.received(Message(time: Date(), hz: 131_725_000, kind: kind, from: "TEST\(n)", text: "One of each \(n)", snr: 3), false) }
        for kind in ["ACARS", "NAVTEX", "MeshCore"] {
            let m = try await messages("kind=\(kind)&most=2000")
            XCTAssertEqual(kinds(m), [kind]); XCTAssertEqual(m["count"] as? Int, model.messages.count { $0.kind.rawValue == kind })
        }
        let all = try await messages("most=2000"), wrong = try await messages("kind=acars")
        XCTAssertGreaterThan(kinds(all).count, 3); XCTAssertEqual(ids(wrong), [], "A kind that doesn't exist isn't all of them")
        // The page has to use the same names.
        let page = await get("/traffic.js"), script = try XCTUnwrap(page?.text)
        for kind in ["'ACARS'", "'NAVTEX'", "kind: 'MeshCore'"] { XCTAssert(script.contains(kind), kind) }
        for kind in ["'acars' :", "'navtex',", "'mesh' : null"] { XCTAssertFalse(script.contains(kind), kind) }
    }

    func testMessagesOfOneStation() async throws {
        for n in 0..<7 { model.mesh.received(Message(time: Date(timeIntervalSinceNow: Double(n) - 30), hz: 14_074_000, kind: .ft8, from: n < 4 ? "Q1AAA" : "Q1BBB", text: "Number \(n)", snr: 1), true) }
        let all = try await messages("map=1&span=hour"), one = try await messages("map=1&span=hour&only=Q1AAA"), few = try await messages("span=hour&only=Q1AAA&most=3")
        XCTAssertGreaterThanOrEqual(all["count"] as? Int ?? 0, 7)
        XCTAssertEqual(one["count"] as? Int, 4); XCTAssertEqual(ids(one).count, 4)
        XCTAssertEqual(few["count"] as? Int, 4); XCTAssertEqual(ids(few).count, 3)
    }

    func testLongListsComeInPieces() async throws {
        let begin = Date(timeIntervalSinceNow: -40 * 86_400)
        for n in 0..<4_500 { model.mesh.received(Message(time: begin.addingTimeInterval(Double(n)), hz: 7_074_000, kind: .js8, from: "Q\(n % 9)LONG", text: "Line \(n)"), n == 4_499) }
        var all: [String] = [], from = "", rounds = 0
        while rounds < 10 {
            let m = try await messages("kind=JS8&most=99999\(from)"), part = ids(m)
            XCTAssertEqual(m["count"] as? Int, model.messages.count { $0.kind == .js8 }); XCTAssertLessThanOrEqual(part.count, 2_000); XCTAssertEqual(m["before"] as? Int, max(0, all.count - 1))
            // Each piece begins with the last line of the one before.
            if let last = all.last { XCTAssertEqual(part.first, last) }
            all += all.isEmpty ? part : Array(part.dropFirst())
            if part.count < 2 { break }
            from = "&from=\(part.last!)"; rounds += 1
        }
        XCTAssertEqual(all, model.messages.filter { $0.kind == .js8 }.map(\.id.uuidString), "Every message can be reached, and none comes twice")
        let gone = try await messages("kind=JS8&most=5&from=\(UUID().uuidString)"), odd = try await messages("kind=JS8&most=-3&from=%27x")
        XCTAssertEqual(ids(gone), Array(all.prefix(5)), "A line that is gone leads back to the newest"); XCTAssertEqual(ids(odd).count, 1)
        for path in ["/data/diary?most=2", "/data/recordings?page=recordings&most=2"] { let r = await get(path); XCTAssertNotNil(r?.object["before"], path) }
        let (rows, before) = Pages.piece((0..<10).map { _ in Message(time: begin, hz: 1, kind: .ft8, text: "") }, from: nil, most: 3)
        XCTAssertEqual(rows.count, 3); XCTAssertEqual(before.data, Data("0".utf8))
    }

    func testARowAfterChoosingToRecord() async throws {
        let cb = try XCTUnwrap(Subject.cb.turnable), was = model.plan
        defer { model.plan = was }
        // On already, because choosing to record switches voices on: it must not go off again.
        model.turn(cb, on: true)
        _ = await act("{\"act\":\"row\",\"id\":\"cb\",\"all\":true}"); XCTAssertEqual(model.state(cb), .on)
        model.turn(cb, on: false); XCTAssertEqual(model.state(cb), .off)
        _ = await act("{\"act\":\"row\",\"id\":\"cb\",\"all\":true}"); XCTAssertEqual(model.state(cb), .on)
        // Without the choice it is a switch.
        _ = await act("{\"act\":\"row\",\"id\":\"cb\"}"); XCTAssertEqual(model.state(cb), .off)
    }

    /// The pieces of sound and the cuts that came, one letter each, and how many bytes of sound.
    private func pieces(_ l: Air.Listener, until limit: Double, _ over: () -> Bool = { false }) async -> (kinds: String, sound: Int) {
        var all = Data(), kinds = "", sound = 0
        let end = Date(timeIntervalSinceNow: limit)
        while Date() < end, !over() { all += l.next(within: 0.02) ?? Data(); try? await Task.sleep(for: .milliseconds(10)) }
        all += l.next(within: 0.05) ?? Data()
        while all.count >= 4 { let b = [UInt8](all.prefix(4)), n = Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3]); let kind = Character(UnicodeScalar(b[0])); if "sc".contains(kind) { kinds.append(kind) }; if kind == "s" { sound += n }; all = Data(all.dropFirst(4 + n)) }
        return (kinds, sound)
    }
    func testTheEndOfARecordingIsHeard() async throws {
        let speaker = Speaker(), sound = Speaker.Sound(samples: [Float](repeating: 0.1, count: 24_000), outline: []), l = Air.shared.join()
        defer { Air.shared.leave(l) }
        var ended = false
        // The model stops it, or starts the next one, as soon as it is over.
        speaker.finished = { ended = true; speaker.stop() }
        speaker.play(sound, repeats: false)
        let whole = await pieces(l, until: 5) { ended }
        XCTAssert(ended); XCTAssertEqual(whole.sound, 96_000, "One second"); XCTAssertEqual(whole.kinds.filter { $0 == "c" }, "c", "Only before it, never at its end")
        XCTAssertEqual(whole.kinds.first, "c")
        speaker.finished = { ended = true; speaker.play(sound, repeats: false) }
        ended = false; speaker.play(sound, repeats: false)
        let two = await pieces(l, until: 5) { ended }
        XCTAssertEqual(two.kinds.filter { $0 == "c" }, "c", "The next one follows without a cut")
        // Stopping it, or going to another place in it, is heard at once.
        speaker.finished = {}
        speaker.progress = 0.5
        let there = await pieces(l, until: 0.1)
        XCTAssert(there.kinds.contains("c"))
        speaker.stop()
        let after = await pieces(l, until: 0.1)
        XCTAssertEqual(after.kinds.last, "c")
    }
    func testTheFilterChangesWhileItPlays() async throws {
        let speaker = Speaker(), l = Air.shared.join()
        defer { Air.shared.leave(l); speaker.stop() }
        speaker.play(.init(samples: (0..<48_000).map { sin(Float($0) / 9) / 4 }, outline: []), repeats: true)
        for n in 0..<200 {
            speaker.filtersVoice = n % 2 == 0; speaker.strength = VoiceFilter.Strength.allCases[n % VoiceFilter.Strength.allCases.count]
            XCTAssertEqual(speaker.filtersVoice, n % 2 == 0)
            try await Task.sleep(for: .milliseconds(5))
        }
        let some = await pieces(l, until: 0.1)
        XCTAssertGreaterThan(some.sound, 0)
    }

    func testASignalAndItsSound() async throws {
        let found = await until(120) { model.signals.contains { $0.playable && $0.mode == .wfm } }
        XCTAssert(found, "The demo finds a station within two minutes")
        let s = try XCTUnwrap(model.signals.first { $0.playable && $0.mode == .wfm })
        let list = await get("/data/signals?page=localRadio"), detail = await get("/data/signal?id=\(s.id)")
        XCTAssert(((list?.object["rows"] as? [[String: Any]]) ?? []).contains { $0["id"] as? String == s.id })
        XCTAssertNotNil(detail?.object["explains"]); XCTAssertNotNil(detail?.object["dial"]); XCTAssertNotNil(detail?.object["way"])
        // Somebody listens and tunes in, as the page does it.
        let port = site.port
        async let heard = Self.raw(Data("GET /listen HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n".utf8), port, seconds: 8)
        try await Task.sleep(for: .milliseconds(300))
        let tuned = await act("{\"act\":\"tune\",\"id\":\"\(s.id)\"}")
        XCTAssertEqual(tuned?.object["ok"] as? Bool, true)
        if model.asksLive != nil { _ = await act("{\"act\":\"goLive\",\"on\":true}") }
        let state = await get("/data/state")
        XCTAssertEqual((state?.object["playing"] as? [String: Any])?["kind"] as? String, "live")
        let sound = await heard
        XCTAssertGreaterThan(sound.count, 48_000 * 2 * 3, "Some seconds of sound came")
        // Nobody listens any more, so the receiver goes back to its work.
        let back = await until(20) { model.playing == nil }
        XCTAssert(back)
    }

    func testVisitorsKeepTheReceiver() async throws {
        func visit(_ who: String, _ job: String?) async { _ = await act("{\"act\":\"visit\",\"page\":\"\(who)\"\(job.map { ",\"id\":\"\($0)\"" } ?? "")}") }
        await visit("a", "planes"); XCTAssertEqual(model.focus, .planes)
        await visit("b", "messages"); XCTAssertEqual(model.focus, .messages, "The page opened last decides")
        await visit("b", nil); XCTAssertEqual(model.focus, .planes)
        await visit("a", nil); XCTAssertNil(model.focus)
        let v = Visitors(model)
        v.visit("c", .ships); XCTAssertEqual(model.focus, .ships)
        v.left("c"); v.tidy(); XCTAssertEqual(model.focus, .ships, "It may only be loading again")
        v.tidy(at: Date(timeIntervalSinceNow: 6)); XCTAssertNil(model.focus)
        for n in 0..<500 { v.visit("x\(n)", .ships) }
        v.visit(String(repeating: "y", count: 1_000), .planes)
        XCTAssertEqual(model.focus, .ships)
        for n in 0..<500 { v.left("x\(n)") }
        v.tidy(at: Date(timeIntervalSinceNow: 6)); XCTAssertNil(model.focus)
        // After a break the page is connected again before the old connection is given up.
        v.arrived("z"); v.visit("z", .ships); v.arrived("z"); v.left("z")
        v.tidy(at: Date(timeIntervalSinceNow: 6)); XCTAssertEqual(model.focus, .ships)
        v.left("z"); v.tidy(at: Date(timeIntervalSinceNow: 6)); XCTAssertNil(model.focus)
    }

    func testAConnectionThatComesBack() async throws {
        let port = site.port
        func news(_ seconds: Double) async -> Data { await Self.raw(Data("GET /events?who=again HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n".utf8), port, seconds: seconds) }
        async let old = news(2)
        try await Task.sleep(for: .milliseconds(500))
        _ = await act("{\"act\":\"visit\",\"page\":\"again\",\"id\":\"planes\"}"); XCTAssertEqual(model.focus, .planes)
        async let new = news(12)
        _ = await old
        try await Task.sleep(for: .seconds(8))
        XCTAssertEqual(model.focus, .planes, "The page is still open")
        _ = await new
        let gone = await until(30) { model.focus == nil }
        XCTAssert(gone, "Now it is closed")
    }

    func testNewsComeByThemselves() async throws {
        let port = site.port
        async let news = Self.raw(Data("GET /events?who=n HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n".utf8), port, seconds: 3)
        try await Task.sleep(for: .milliseconds(800))
        let was = model.showsAll
        _ = await act("{\"act\":\"showsAll\",\"on\":\(!was)}")
        let text = String(decoding: await news, as: UTF8.self)
        XCTAssert(text.contains("text/event-stream")); XCTAssert(text.contains("data: {")); XCTAssert(text.contains("\"changed\""))
        XCTAssertGreaterThan(text.components(separatedBy: "data: {").count, 2)
        model.showsAll = was
    }

    // MARK: The command line

    func testOptions() throws {
        let all = try Options(["--demo", "--port", "9000", "--data=/x y", "--open-to-network", "--no-browser"])
        XCTAssert(all.demo && all.isOpen && !all.opensBrowser); XCTAssertEqual(all.port, 9_000); XCTAssertEqual(all.data, "/x y"); XCTAssertNil(all.shows)
        let none = try Options([])
        XCTAssertFalse(none.demo || none.isOpen); XCTAssertEqual(none.port, 8_073); XCTAssert(none.opensBrowser)
        XCTAssertEqual(try Options(["--version"]).shows, .version); XCTAssertEqual(try Options(["--version", "-h"]).shows, .help)
        for bad in [["--port"], ["--port", "x"], ["--port", "0"], ["--port", "70000"], ["--data"], ["--data="], ["--data", "--demo"], ["--demo=1"], ["demo"], ["--nothing"]] { XCTAssertThrowsError(try Options(bad), "\(bad)") }
    }

    /// The number is in the project of the Mac app and here.
    func testVersionIsThatOfTheApp() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "project.yml")
        guard let s = try? String(contentsOf: project, encoding: .utf8) else { throw XCTSkip("Only beside the project") }
        XCTAssertNotNil(s.range(of: "MARKETING_VERSION: *\"?\(NSRegularExpression.escapedPattern(for: appVersion))\"?\\s", options: .regularExpression))
    }

    func testSettingsStayAfterAStart() throws {
        let d = rabbitsdr.UserDefaults.standard
        d.set(["a", "b"], forKey: "test-list"); d.set(2.5, forKey: "test-number"); d.set(true, forKey: "test-on"); d.flush()
        let kept = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: Folders.data.appending(path: "settings.plist")), format: nil) as? [String: Any])
        XCTAssertEqual(kept["test-list"] as? [String], ["a", "b"]); XCTAssertEqual(kept["test-number"] as? Double, 2.5); XCTAssertEqual(kept["test-on"] as? Bool, true)
    }

    func testAPictureForTheBrowser() {
        let p = Picture(mode: "Test", width: 3, height: 2, rgb: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18], progress: 1), d = Site.bitmap(p)
        XCTAssertEqual(d.count, 54 + 2 * 12); XCTAssertEqual(Array(d[0..<2]), Array("BM".utf8)); XCTAssertEqual(Array(d[54..<57]), [3, 2, 1], "Blue first, the upper line first")
    }
}

/// `XCTUnwrap` takes nothing that has to be waited for.
@MainActor func XCTUnwrapAsync<T>(_ v: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T { try XCTUnwrap(v, file: file, line: line) }
