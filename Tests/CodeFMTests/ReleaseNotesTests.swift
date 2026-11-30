import XCTest
@testable import CodeFM

final class ReleaseNotesTests: XCTestCase {
    private let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    @MainActor
    func test_latestReleaseMatchesReadmeAndBundleVersion() throws {
        let newest = try XCTUnwrap(readmeReleases().first)
        let latest = try XCTUnwrap(WhatsNewWindow.releases.first)
        let data = try Data(contentsOf: repository.appendingPathComponent("Resources/Info.plist"))
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        let bundleVersion = try XCTUnwrap(plist["CFBundleShortVersionString"] as? String)

        XCTAssertEqual(newest.version, bundleVersion, "README and Info.plist versions must agree")
        XCTAssertEqual(newest.version, latest.version, "README and What's New versions must agree")
        XCTAssertTrue(latest.isLatest, "The first What's New release must be marked latest")
        XCTAssertEqual(WhatsNewWindow.releases.filter(\.isLatest).count, 1, "Only the first release is latest")
    }

    @MainActor
    func test_sharedReleaseDatesMatch() throws {
        let readme = try readmeReleases()
        var sharedCount = 0
        for release in WhatsNewWindow.releases {
            XCTAssertTrue(
                readme.contains { $0.version == release.version },
                "What's New release \(release.version) must have a README changelog entry"
            )
            for entry in readme where entry.version == release.version {
                // README uses YYYY-MM-DD; the window displays M/d/yy.
                let parts = entry.date.split(separator: "-")
                let year = try XCTUnwrap(Int(parts[0]))
                let month = try XCTUnwrap(Int(parts[1]))
                let day = try XCTUnwrap(Int(parts[2]))
                let displayDate = String(format: "%d/%d/%02d", month, day, year % 100)
                XCTAssertEqual(release.date, displayDate, "Release \(release.version) dates must agree")
                sharedCount += 1
            }
        }
        XCTAssertGreaterThan(sharedCount, 0, "There must be shared releases to compare")
    }

    private func readmeReleases() throws -> [(version: String, date: String)] {
        let readme = try String(contentsOf: repository.appendingPathComponent("README.md"), encoding: .utf8)
        let lines = readme.components(separatedBy: .newlines)
        let start = try XCTUnwrap(lines.firstIndex(of: "## Changelog"), "README needs a Changelog section")
        let section = lines.dropFirst(start + 1).prefix { !$0.hasPrefix("## ") }
        let heading = try NSRegularExpression(pattern: #"^### ([0-9]+(?:\.[0-9]+)+) — ([0-9]{4}-[0-9]{2}-[0-9]{2})$"#)
        var releases: [(version: String, date: String)] = []
        for line in section where line.hasPrefix("### ") {
            let match = try XCTUnwrap(
                heading.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                "Changelog heading must use ### <version> — <YYYY-MM-DD>: \(line)"
            )
            let versionRange = try XCTUnwrap(Range(match.range(at: 1), in: line))
            let dateRange = try XCTUnwrap(Range(match.range(at: 2), in: line))
            releases.append((String(line[versionRange]), String(line[dateRange])))
        }
        XCTAssertFalse(releases.isEmpty, "README Changelog must contain releases")
        return releases
    }
}
