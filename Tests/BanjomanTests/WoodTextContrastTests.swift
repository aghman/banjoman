import XCTest
@testable import Banjoman

/// ban-0mv — wood #8B5A2B failed WCAG AA as a text foreground (2.85:1 on
/// #1E1E1E, 2.46:1 on #2A2A2A). The four text-role sites in the Lessons /
/// Practice / Markdown views now use textDim (#9A9A9A) or accent (#F5A623);
/// wood stays for strokes, tints and chart-mark graphics.
///
/// Two layers of protection:
///   1. Palette math — the replacement pairs clear AA at the exact audited
///      values, and wood is pinned as a known failure so reverting a site
///      back to wood cannot silently pass the audit.
///   2. Source pins — each fixed call site is located by its unique view
///      marker and must paint the declared hex; an opaque
///      `foregroundColor(Color(hex: "8B5A2B"))` must not return.
final class WoodTextContrastTests: XCTestCase {

    // MARK: - 1. Palette math (WCAG 2.1, values from the ban-if3.4 audit)

    func testReplacementRolesClearAaOnBothBackgrounds() {
        let textDim = AppPalette.contrastRatio(foreground: AppPalette.textDim,
                                               background: AppPalette.background)
        XCTAssertEqual(textDim, 5.92, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(textDim, 4.5)

        let textDimOnPanel = AppPalette.contrastRatio(foreground: AppPalette.textDim,
                                                      background: AppPalette.panel)
        XCTAssertEqual(textDimOnPanel, 5.10, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(textDimOnPanel, 4.5)

        let accent = AppPalette.contrastRatio(foreground: AppPalette.accent,
                                              background: AppPalette.background)
        XCTAssertEqual(accent, 8.23, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(accent, 4.5)

        let accentOnPanel = AppPalette.contrastRatio(foreground: AppPalette.accent,
                                                     background: AppPalette.panel)
        XCTAssertEqual(accentOnPanel, 7.08, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(accentOnPanel, 4.5)
    }

    func testWoodStillFailsNormalTextMinimums() {
        // Pins WHY this fix exists: wood must never re-enter as an opaque
        // text foreground. It fails even the 3.0 large-text threshold on
        // the panel background.
        let woodOnBackground = AppPalette.contrastRatio(foreground: AppPalette.wood,
                                                        background: AppPalette.background)
        XCTAssertEqual(woodOnBackground, 2.85, accuracy: 0.05)
        XCTAssertLessThan(woodOnBackground, 3.0)

        let woodOnPanel = AppPalette.contrastRatio(foreground: AppPalette.wood,
                                                  background: AppPalette.panel)
        XCTAssertEqual(woodOnPanel, 2.46, accuracy: 0.05)
        XCTAssertLessThan(woodOnPanel, 3.0)
    }

    func testBan0mvPairsAreDeclaredAndPass() {
        let names = Set(AppPalette.auditedPairs.map(\.name))
        for required in ["lessonRow.chevron/panel",
                         "markdown.bullet/background",
                         "practice.messageIcon/background",
                         "progress.messageIcon/panel"] {
            XCTAssertTrue(names.contains(required),
                          "ban-0mv replacement usage \(required) must stay in the audit table")
        }
        XCTAssertEqual(AppPalette.contrastFailures(), [],
                       "every declared pair, including the ban-0mv replacements, must pass WCAG AA")
    }

    // MARK: - 2. Source pins on the four fixed call sites

    /// Repo root, resolved from this test file's compile-time path
    /// (…/Tests/BanjomanTests/WoodTextContrastTests.swift).
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // BanjomanTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private func lines(of view: String) throws -> [String] {
        let url = repoRoot.appendingPathComponent("Banjoman/Views/\(view).swift")
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else {
            throw XCTSkip("\(url.path) not readable from this test context")
        }
        return contents.components(separatedBy: "\n")
    }

    /// The hex of the first `.foregroundColor(Color(hex: "…"))` after the
    /// (unique) marker line, skipping comment lines.
    private func foregroundHex(after marker: String, in lines: [String]) -> (line: Int, hex: String)? {
        let hits = lines.indices.filter { lines[$0].contains(marker) }
        guard hits.count == 1 else {
            return nil // missing or ambiguous marker — caller asserts
        }
        var offset = 1
        while offset <= 6, hits[0] + offset < lines.count {
            let line = lines[hits[0] + offset]
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                offset += 1
                continue
            }
            if let range = line.range(of: "foregroundColor(Color(hex: \"") {
                let rest = line[range.upperBound...]
                if let end = rest.firstIndex(of: "\"") {
                    return (hits[0] + offset + 1, String(rest[..<end]))
                }
            }
            offset += 1
        }
        return nil
    }

    private func assertSitePaints(view: String, marker: String, expectedHex: String,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let sourceLines = try lines(of: view)
        guard let found = foregroundHex(after: marker, in: sourceLines) else {
            XCTFail("\(view): expected exactly one \(marker) followed by a "
                    + "foregroundColor(Color(hex:)) within 6 lines", file: file, line: line)
            return
        }
        XCTAssertEqual(found.hex, expectedHex,
                       "\(view):\(found.line) must paint \(expectedHex) (ban-0mv)",
                       file: file, line: line)
    }

    func testFixedTextSitesPaintTheirDeclaredColors() throws {
        // LessonRowView affordance chevron on a panel card → textDim.
        try assertSitePaints(view: "LessonListView",
                             marker: "Image(systemName: \"chevron.right\")",
                             expectedHex: AppPalette.textDim)
        // PracticeLogView message header glyph on the window background → accent.
        try assertSitePaints(view: "PracticeLogView",
                             marker: "Image(systemName: symbol)",
                             expectedHex: AppPalette.accent)
        // LearningProgressView message-panel glyph on a panel → accent.
        try assertSitePaints(view: "LearningProgressView",
                             marker: "Image(systemName: \"chart.xyaxis.line\")",
                             expectedHex: AppPalette.accent)
        // Markdown list bullet/number markers in lesson body → textDim.
        try assertSitePaints(view: "MarkdownContentView",
                             marker: "Text(verbatim: row.bullet)",
                             expectedHex: AppPalette.textDim)
    }

    func testNoOpaqueWoodForegroundRemainsInBeadFiles() throws {
        // `.foregroundColor(Color(hex: "8B5A2B"))` — the exact failing pattern
        // from the ban-if3.4 audit. Strokes/tints/fills use .stroke, .fill,
        // .tint or an .opacity modifier and are allowed to stay wood.
        let banned = "foregroundColor(Color(hex: \"8B5A2B\"))"
        for view in ["LessonListView", "PracticeLogView",
                     "LearningProgressView", "MarkdownContentView"] {
            let offenders = try lines(of: view).enumerated()
                .filter { $0.element.contains(banned) }
                .map { $0.offset + 1 }
            XCTAssertTrue(offenders.isEmpty,
                          "\(view) paints an opaque wood text foreground at line(s) \(offenders)")
        }
    }
}
