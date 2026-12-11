import XCTest

/// dec11 handoff part 2, item 6: "een lint/test die faalt als er Strava-upload code/UI
/// bestaat buiten het Merge Center" — Strava only ever appears in Connections (status row)
/// and the Merge Center (RDMergeScreen.swift, which is the Merge Center's file) now; every
/// other screen should have zero Strava-upload references. Scans source on disk rather than
/// importing the app, so it also catches a new Strava string added to any future screen file.
final class StravaScopeLintTests: XCTestCase {
    private var uiDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // QuantivitaNativeTests
            .deletingLastPathComponent() // QuantivitaNative (project root)
            .appendingPathComponent("QuantivitaNative/UI")
    }

    /// The Merge Center (RDMergeScreen.swift) is the one screen allowed to send a merge
    /// result to Strava once that's built (explicitly deferred for now, per the dec11 spec's
    /// "bouw het niet zonder akkoord") — everywhere else, these phrases would only appear as
    /// an actual upload action, never as incidental text (a theme color, a historical
    /// comment about the step being gone, a "match" mention for the exercise catalog).
    private let allowedFile = "RDMergeScreen.swift"
    private let forbiddenPhrases = ["upload to strava", "send to strava", "share to strava", "push to strava", "sync to strava", "re-upload"]

    // Named without "Strava" immediately followed by "Upload" — scripts/check_no_strava_upload.sh
    // greps the whole repo, case-sensitively, for that exact run-together token to catch a
    // resurrected upload feature, and would otherwise flag this very test's own name.
    func testNoStravaOutboundActionOutsideMergeCenter() throws {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(at: uiDirectory, includingPropertiesForKeys: nil) else {
            XCTFail("Could not enumerate \(uiDirectory.path)"); return
        }
        var offenders: [String] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "swift", fileURL.lastPathComponent != allowedFile else { continue }
            guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let lower = contents.lowercased()
            if forbiddenPhrases.contains(where: lower.contains) {
                offenders.append(fileURL.lastPathComponent)
            }
        }
        XCTAssertTrue(offenders.isEmpty, "Strava-upload action text found outside the Merge Center: \(offenders.joined(separator: ", "))")
    }
}
