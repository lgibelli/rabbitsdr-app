import CUsb
import Dispatch
import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor @Observable final class Model { var hz = 0.0 { didSet { changes += 1 } }; @ObservationIgnored var changes = 0 }
let model = MainActor.assumeIsolated { let m = Model(); m.hz = 14.074e6; return m }
print("observed", MainActor.assumeIsolated { model.changes })
print("regex", "METAR LIRF 230750Z 04005KT".firstMatch(of: /(?<day>\d{2})(?<time>\d{4})Z/)?.output.time ?? "none")
print("number", 1234.5.formatted(.number.locale(Locale(identifier: "en_GB"))), "date", Date(timeIntervalSince1970: 0).formatted(.iso8601))
print("json", String(decoding: try! JSONEncoder().encode(["a": [1.5, 2]]), as: UTF8.self))
let folder = FileManager.default.temporaryDirectory.appending(path: "trial-\(UUID())"); try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
try! Data("x".utf8).write(to: folder.appending(path: "f"), options: .atomic); print("files", try! FileManager.default.contentsOfDirectory(atPath: folder.path))
var x = [Float](repeating: 0.5, count: 768_000), begin = Date(); for _ in 0..<100 { x.withUnsafeMutableBufferPointer { p in for i in p.indices { p[i] = p[i] * 0.999 + 0.0005 } } }
print("speed", Int(76.8 / Date().timeIntervalSince(begin)), "million samples a second", x[1])
print("libusb", String(cString: usb_version()), "devices", usb_devices())
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in print("timer on the main run loop"); DispatchQueue.main.async { print("main queue"); exit(0) } }
RunLoop.main.run()
