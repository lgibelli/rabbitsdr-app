import XCTest
#if canImport(CryptoKit)
import CryptoKit
#endif

/// What Linux and Windows get in place of parts of macOS. On a Mac both are there, so they are compared.
final class ElsewhereTests: XCTestCase {
    private func bytes(_ hex: String) -> [UInt8] { stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! } }

    // MARK: Signatures

    /// The examples of FIPS 180 and of RFC 8032, section 7.1.
    func testPublishedExamplesOfSignatures() {
        XCTAssertEqual(MeshCore.hex(SHA2.sha256(Array("abc".utf8))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(MeshCore.hex(SHA2.sha512(Array("abc".utf8))), "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f")
        for (secret, key, message, signature) in [
            ("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60", "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "",
             "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"),
            ("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", "72",
             "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"),
            ("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7", "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", "af82",
             "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a"),
        ] {
            XCTAssertEqual(MeshCore.hex(Ed25519.key(of: bytes(secret))), key)
            XCTAssertEqual(MeshCore.hex(Ed25519.sign(bytes(message), with: bytes(secret))), signature)
            XCTAssertTrue(Ed25519.fits(bytes(signature), key: bytes(key), for: bytes(message)))
            XCTAssertFalse(Ed25519.fits(bytes(signature), key: bytes(key), for: bytes(message) + [0]))
        }
    }
    func testBadKeysAndSignaturesAreRefused() {
        let secret = [UInt8](repeating: 9, count: 32), key = Ed25519.key(of: secret), m: [UInt8] = [1, 2, 3], good = Ed25519.sign(m, with: secret)
        XCTAssertFalse(Ed25519.fits([], key: key, for: m)); XCTAssertFalse(Ed25519.fits(good, key: [], for: m)); XCTAssertFalse(Ed25519.fits(good, key: [UInt8](repeating: 255, count: 32), for: m))
        // The same signature with the order of the curve added to its second half would fit too, if that weren't looked at.
        let order = bytes("edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010")
        var more = good, carry = 0
        for i in 0..<32 { let v = Int(good[32 + i]) + Int(order[i]) + carry; more[32 + i] = UInt8(v & 255); carry = v >> 8 }
        XCTAssertFalse(Ed25519.fits(more, key: key, for: m))
    }
    #if canImport(CryptoKit)
    func testSignaturesAgreeWithTheMacs() throws {
        var dice = TypingCase.Dice()
        func random(_ n: Int) -> [UInt8] { (0..<n).map { _ in UInt8.random(in: 0...255, using: &dice) } }
        for n in Array(0...260) + [1_000, 5_000] {
            let b = random(n)
            XCTAssertEqual(SHA2.sha256(b), Array(SHA256.hash(data: b)), "\(n)"); XCTAssertEqual(SHA2.sha512(b), Array(SHA512.hash(data: b)), "\(n)")
        }
        for n in 0..<60 {
            let secret = random(32), message = random(3 * n), mac = try Curve25519.Signing.PrivateKey(rawRepresentation: secret), key = Ed25519.key(of: secret)
            XCTAssertEqual(key, Array(mac.publicKey.rawRepresentation))
            let own = Ed25519.sign(message, with: secret), theirs = Array(try mac.signature(for: message))
            XCTAssertTrue(mac.publicKey.isValidSignature(own, for: message)); XCTAssertTrue(Ed25519.fits(theirs, key: key, for: message))
            // One wrong bit anywhere: both say no, or if the key itself is another one, both the same.
            var bad = theirs, other = key
            bad[Int.random(in: 0..<64, using: &dice)] ^= 1 << UInt8.random(in: 0...7, using: &dice); other[Int.random(in: 0..<32, using: &dice)] ^= 1 << UInt8.random(in: 0...7, using: &dice)
            XCTAssertFalse(Ed25519.fits(bad, key: key, for: message)); XCTAssertFalse(mac.publicKey.isValidSignature(bad, for: message))
            XCTAssertFalse(Ed25519.fits(theirs, key: other, for: message))
        }
    }
    #endif

    // MARK: Packed words

    /// Two files made with `xz`, with other settings than the app's list of words.
    func testUnpacksWhatXZPacked() {
        let text = Array("Rabbits hear well. Rabbits hear very well. Rabbits hear 433.92 MHz.".utf8)
        for packed in ["/Td6WFoAAAFpIt42BMAzQyEBHAAAAAAAAAAAAC85jhTgAEIAK10AKRhIWGk7wA1G5VW8z8HFN9xyzMF+lDqrl11nzmAObKm+bb1CeGCO+flpogAAbyWf6AABS0PPM97ckEKZDQEAAAAAAVla",
                       "/Td6WFoAAATm1rRGA8AzQyEBAAAAAAAAaleSWuAAQgArEgApGQuEb485vb+xNb/hQaT//9/iAh8Q3sZe1/yqKgVtjaej0hxBYFb1DA4TAAB+jDahahOt6wABS0PPM97cH7bzfQEAAAAABFla"] {
            let b = [UInt8](Data(base64Encoded: packed)!)
            XCTAssertEqual(XZ.unpack(b), text)
            var bad = b
            for i in 0..<b.count { bad[i] ^= 0x10; if let x = XZ.unpack(bad) { XCTAssertEqual(x.count, text.count) }; bad[i] ^= 0x10; _ = XZ.unpack(Array(b[..<i])) }
        }
        XCTAssertNil(XZ.unpack([])); XCTAssertNil(XZ.unpack([UInt8](repeating: 0, count: 100)))
    }
    func testAllWordsOfJS8AreThere() throws {
        let packed = try Data(contentsOf: XCTUnwrap(BuiltIn.url("jsc-words", "lzma"))), start = Date(), own = try XCTUnwrap(XZ.unpack([UInt8](packed)))
        print("XZ: \(own.count) bytes in \(Int(Date().timeIntervalSince(start) * 1_000)) ms")
        // JS8Core's checksum of its dictionary, as in scripts/js8-words.py.
        var h: UInt32 = 2_166_136_261, at = 262_144
        for n in own[..<262_144] {
            for b in [n, 0, 0, 0] + own[at..<at + Int(n)] { h = (h ^ UInt32(b)) &* 16_777_619 }
            at += Int(n)
        }
        XCTAssertEqual(at, own.count); XCTAssertEqual(h, 0x2C22_36AC)
        #if canImport(Darwin)
        XCTAssertTrue(try (packed as NSData).decompressed(using: .lzma) as Data == Data(own))
        #endif
    }
    #if canImport(Darwin)
    func testUnpacksWhatTheMacPacks() throws {
        var dice = TypingCase.Dice()
        for n in [1, 2, 300, 70_000, 3_000_000] {
            for kinds in [2, 30, 256] {
                let d = Data((0..<n).map { _ in UInt8(Int.random(in: 0..<kinds, using: &dice)) } + [UInt8](repeating: 5, count: n / 3))
                XCTAssertTrue(try XZ.unpack([UInt8]((d as NSData).compressed(using: .lzma) as Data)) == [UInt8](d), "\(n) \(kinds)")
            }
        }
    }
    #endif

    // MARK: Serial ports

    #if !os(Windows)
    /// A made-up /dev and /sys, as Linux shows them: a MeshCore radio, a cable with a chip of another kind, and a port that
    /// belongs to no USB device.
    func testPortsOfLinuxAreListed() throws {
        let f = FileManager.default, root = URL.temporaryDirectory.appending(path: UUID().uuidString).path
        defer { try? f.removeItem(atPath: root) }
        func file(_ path: String, _ text: String = "") throws { let u = URL(fileURLWithPath: root + path); try f.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(text.utf8).write(to: u) }
        func link(_ path: String, _ to: String) throws { try f.createDirectory(atPath: String((root + path).prefix(upTo: (root + path).lastIndex(of: "/")!)), withIntermediateDirectories: true); try f.createSymbolicLink(atPath: root + path, withDestinationPath: to) }
        for n in ["ttyACM0", "ttyUSB0", "ttyUSB1", "ttyS0", "tty1", "null"] { try file("/dev/" + n) }
        let usb = "/sys/devices/pci0000:00/0000:00:14.0/usb1"
        try file(usb + "/idVendor", "1d6b\n"); try file(usb + "/idProduct", "0002\n"); try file(usb + "/product", "xHCI Host Controller\n")
        try file(usb + "/1-2/idVendor", "303a\n"); try file(usb + "/1-2/idProduct", "1001\n"); try file(usb + "/1-2/product", "USB JTAG/serial debug unit\n"); try file(usb + "/1-2/serial", "F4:12:FA:00:11:22\n")
        try file(usb + "/1-2/1-2:1.0/bInterfaceClass", "02\n"); try file(usb + "/1-2/1-2:1.0/tty/ttyACM0/dev", "166:0\n")
        try file(usb + "/1-3/idVendor", "1a86\n"); try file(usb + "/1-3/idProduct", "7523\n"); try file(usb + "/1-3/product", " USB Serial \n"); try file(usb + "/1-3/1-3:1.0/ttyUSB0/tty/ttyUSB0/dev", "188:0\n")
        try file("/sys/devices/platform/odd/tty/ttyUSB1/dev", "1:1\n")
        try link(usb + "/1-2/1-2:1.0/tty/ttyACM0/device", "../../../1-2:1.0"); try link(usb + "/1-3/1-3:1.0/ttyUSB0/tty/ttyUSB0/device", "../../../ttyUSB0"); try link("/sys/devices/platform/odd/tty/ttyUSB1/device", "../../../odd")
        try link("/sys/class/tty/ttyACM0", "../../devices/pci0000:00/0000:00:14.0/usb1/1-2/1-2:1.0/tty/ttyACM0")
        try link("/sys/class/tty/ttyUSB0", "../../devices/pci0000:00/0000:00:14.0/usb1/1-3/1-3:1.0/ttyUSB0/tty/ttyUSB0"); try link("/sys/class/tty/ttyUSB1", "../../devices/platform/odd/tty/ttyUSB1")
        try link("/dev/serial/by-id/usb-Espressif_USB_JTAG_serial_debug_unit_F4:12:FA:00:11:22-if00", "../../ttyACM0")
        let all = SerialDevice.linux(root: root)
        XCTAssertEqual(all.map(\.path), ["/dev/serial/by-id/usb-Espressif_USB_JTAG_serial_debug_unit_F4:12:FA:00:11:22-if00", "/dev/ttyUSB0", "/dev/ttyUSB1"].map { root + $0 })
        XCTAssertEqual(all.map(\.name), ["USB JTAG/serial debug unit", "USB Serial", "ttyUSB1"])
        XCTAssertEqual(all.map(\.vendor), [0x303A, 0x1A86, 0]); XCTAssertEqual(all.map(\.product), [0x1001, 0x7523, 0]); XCTAssertEqual(all.map(\.serial), ["F4:12:FA:00:11:22", nil, nil])
        XCTAssertEqual(SerialDevice.linux(root: root + "/nowhere"), [])
    }
    #endif
    /// Windows remembers every device it has ever seen. Only those there now count, and the number of a device with several
    /// parts stands with the whole device.
    func testPortsOfWindowsAreListed() {
        let all = SerialDevice.windows(ports: ["COM10", "COM3", "COM4", "COM7", "COM1"], [
            .init(kind: "ROOT_HUB30", instance: "4&1a2b&0&0"),
            .init(kind: "VID_303A&PID_1001", instance: "F4:12:FA:00:11:22", name: nil, parts: "6&2f1c&0"),
            .init(kind: "VID_303A&PID_1001&MI_00", instance: "6&2f1c&0&0000", port: "COM10", name: "USB Serial Device (COM10)"),
            .init(kind: "VID_10C4&PID_EA60", instance: "0001", port: "COM3", name: "Silicon Labs CP210x USB to UART Bridge (COM3)"),
            .init(kind: "VID_1A86&PID_7523", instance: "5&3c4d&0&2", port: "COM4", name: "USB-SERIAL CH340 (COM4)"),
            .init(kind: "VID_1A86&PID_7523", instance: "5&3c4d&0&9", port: "COM5", name: "USB-SERIAL CH340 (COM5)"),
            .init(kind: "VID_0403+PID_6001+A50285BIA", instance: "0000", port: "COM7"),
        ])
        XCTAssertEqual(all.map(\.path), ["COM3", "COM4", "COM7", "COM10"])
        XCTAssertEqual(all.map(\.name), ["Silicon Labs CP210x USB to UART Bridge", "USB-SERIAL CH340", "COM7", "USB Serial Device"])
        XCTAssertEqual(all.map(\.vendor), [0x10C4, 0x1A86, 0x0403, 0x303A]); XCTAssertEqual(all.map(\.product), [0xEA60, 0x7523, 0x6001, 0x1001])
        XCTAssertEqual(all.map(\.serial), ["0001", nil, "A50285BI", "F4:12:FA:00:11:22"])
    }

    // MARK: The demo

    /// Every text on the demo's map can be written with the few letters there are, and the letters differ.
    func testTheDemosLettersAreThere() {
        for c in "DEMO WEATHER SERVICE THE WEATHER OF NOWHERE, AND HOW IT WILL PROBABLY STAY PLEASE DO NOT SAIL BY THIS MAP 0123456789 H L" where c != " " { XCTAssertNotNil(DemoLetters.all[c], "\(c)") }
        XCTAssertEqual(Set(DemoLetters.all.values).count, DemoLetters.all.count); XCTAssertTrue(DemoLetters.all.values.allSatisfy { $0 > 0 && $0 < 1 << 35 })
    }
    func testTheRobotSpeaksEveryLineInTime() {
        for s in DemoSource.stations where !s.speech.isEmpty {
            let x = RobotVoice.speak(s.speech), seconds = Double(x.count) / RobotVoice.rate
            XCTAssertGreaterThan(seconds, 2, s.speech); XCTAssertLessThan(seconds, s.lasts - 0.3, s.speech)
            XCTAssertEqual(x.map(abs).max() ?? 0, 0.9, accuracy: 0.001)
        }
    }
    #if !canImport(AVFoundation) || PORTABLE
    func testWhatThisSystemCannotDoIsSaid() async {
        XCTAssertFalse(DABSound.isPossible); XCTAssertEqual(DABSound().take([([1, 2, 3], 0x40)]), [])
        var s = Signal(id: "x", hz: 227.36e6, mode: .dab, name: "", band: Detector.dabBand, category: .radio, snr: 9, firstSeen: Date(), lastSeen: Date())
        XCTAssertFalse(s.playable); s.mode = .wfm; XCTAssertTrue(s.playable)
        XCTAssertFalse(Transcriber.isPossible)
        let offered = await Transcriber.offered(); XCTAssertEqual(offered, [])
    }
    #endif
}
