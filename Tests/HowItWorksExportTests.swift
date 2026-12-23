import XCTest

/// The website's "How it works" pages are made from the same texts as the app's. This keeps docs/how-it-works.json in
/// step: when a text changes, the test writes the file anew and fails once, so that the new one gets committed and copied
/// to the website.
final class HowItWorksExportTests: XCTestCase {
    #if os(macOS) && !PORTABLE      // the website has the Mac's texts, and elsewhere a few of them differ
    func testTheWebsiteCopyIsCurrent() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/how-it-works.json")
        let data = try Self.export()
        guard (try? Data(contentsOf: file)) != data else { return }
        try data.write(to: file)
        XCTFail("docs/how-it-works.json was out of date and has been written anew. Commit it, and copy it to the website.")
    }
    #endif

    func testEveryTopicHasItsOwnAddress() {
        let all = HowItWorks.groups.flatMap(\.all).map { Self.slug($0.name) }
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertTrue(all.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" } })
        XCTAssertEqual(Self.slug("DAB, digital radio"), "dab-digital-radio")
    }

    /// The address of a topic on the website, from its name.
    static func slug(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .init(identifier: "en"))
            .lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-")
    }

    static func export() throws -> Data {
        struct Topic: Encodable { var slug, name, kind, idea: String, table: [[String]], more, readingTitle, reading: String }
        struct Group: Encodable { var name: String, topics: [Topic] }
        struct File: Encodable { var note: String, groups: [Group] }
        let file = File(note: "Written by the app's tests from Core/HowItWorks.swift. Change the texts there, not here.",
                        groups: HowItWorks.groups.map { g in
                            Group(name: g.name, topics: g.all.map { h in
                                Topic(slug: slug(h.name), name: h.name, kind: h.kind, idea: h.idea, table: h.table.map { [$0.what, $0.value] },
                                      more: h.more, readingTitle: h.readingTitle, reading: h.reading)
                            })
                        })
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(file) + Data("\n".utf8)
    }
}
