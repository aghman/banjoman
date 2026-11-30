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
///
/// ban-cy2 hardens the source-pin layer per the code-review-lead advisory
/// on rev-20261130-192018-2400 (and follow-ups from rev-20261130-202244-7220):
///   (1) unreadable view sources XCTFail instead of XCTSkip — under
///       test-without-building or relocated bundles the pins must not
///       silently no-op; repoRoot is validated against the checkout first,
///       and unreadable views never abort the scan of the remaining ones.
///   (2) the banned scan runs over the whole file text, so hex case, extra
///       whitespace (including line breaks inside the call) and fully-
///       opaque `.opacity(1)` / `.opacity(1.0)` tokens cannot evade it; it
///       also catches the `Color(hex: AppPalette.wood)` constant indirection.
///       It does NOT extend beyond the opaque-text-foreground shape:
///       `.tint` / `.fill` / `.stroke` / `.foregroundStyle` and real
///       sub-1.0 opacities remain allowed (ban-0mv scope).
///   (3) foregroundHex follows the marker's own modifier chain (ends at the
///       first non-modifier, non-comment, depth-0 code line) instead of a
///       blind 6-line window that could pin a sibling view's color. A
///       `/* … */` block comment or a multi-line argument continuation
///       inside the chain does not end it.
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

    /// ban-cy2(1): a source file we cannot read is a FAILURE, not a skip —
    /// skipping would let the four pins and the banned-pattern scan silently
    /// no-op under test-without-building or a relocated bundle. repoRoot is
    /// checked against the checkout first so the failure names the real cause.
    private func sourceLines(of view: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) -> [String]? {
        let viewsDir = repoRoot.appendingPathComponent("Banjoman/Views")
        guard FileManager.default.fileExists(atPath: viewsDir.path) else {
            XCTFail("ban-cy2: \(viewsDir.path) (resolved from #filePath) is not a checkout — "
                    + "\(view) source pin cannot run and must not silently pass",
                    file: file, line: line)
            return nil
        }
        let url = viewsDir.appendingPathComponent("\(view).swift")
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("ban-cy2: \(url.path) not readable — \(view) source pin must not silently pass",
                    file: file, line: line)
            return nil
        }
        return contents.components(separatedBy: "\n")
    }

    /// ban-cy2(3) + rev-7220: hex of the first `foregroundColor(Color(hex: "…"))`
    /// in the marker's OWN modifier chain. The walk starts at the line after
    /// the unique marker and stays in the chain while lines are blank,
    /// `//`- or `/* … */` comments, `.`-prefixed modifiers, or argument
    /// continuations of an unbalanced open `(`. The first depth-0,
    /// non-modifier code line ends the chain: a color that only appears
    /// once a sibling element has started no longer pins this site. (A
    /// `foregroundColor(` call itself split across lines is outside the
    /// pinned shape and will fail loudly — an accepted formatting bias.)
    private static let foregroundHexPattern = try! NSRegularExpression(
        pattern: #"foregroundColor\s*\(\s*Color\s*\(\s*hex\s*:\s*"([0-9a-fA-F]{6})"\s*\)\s*\)"#)

    private func foregroundHex(after marker: String, in lines: [String]) -> (line: Int, hex: String)? {
        let hits = lines.indices.filter { lines[$0].contains(marker) }
        guard hits.count == 1 else {
            return nil // missing or ambiguous marker — caller asserts
        }
        var offset = 1
        var parenDepth = 0
        var inBlockComment = false
        while hits[0] + offset < lines.count {
            let trimmed = lines[hits[0] + offset].trimmingCharacters(in: .whitespaces)
            if inBlockComment {
                if trimmed.contains("*/") { inBlockComment = false }
                offset += 1
                continue
            }
            if parenDepth == 0 {
                if trimmed.isEmpty || trimmed.hasPrefix("//") {
                    offset += 1
                    continue
                }
                if trimmed.hasPrefix("/*") {
                    inBlockComment = !trimmed.contains("*/")
                    offset += 1
                    continue
                }
                guard trimmed.hasPrefix(".") else { break } // marker's chain has ended
            }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if let match = Self.foregroundHexPattern.firstMatch(in: trimmed, range: range),
               let hexRange = Range(match.range(at: 1), in: trimmed) {
                return (hits[0] + offset + 1, String(trimmed[hexRange]))
            }
            // Track argument nesting so continuation lines (e.g. `.frame(` /
            // `maxWidth: …` / `)`) keep the chain alive.
            parenDepth += trimmed.filter { $0 == "(" }.count
            parenDepth -= trimmed.filter { $0 == ")" }.count
            offset += 1
        }
        return nil
    }

    private func assertSitePaints(view: String, marker: String, expectedHex: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        guard let sourceLines = sourceLines(of: view, file: file, line: line) else {
            return // already XCTFail'd (ban-cy2: unreadable source must not pass)
        }
        guard let found = foregroundHex(after: marker, in: sourceLines) else {
            XCTFail("\(view): expected exactly one \(marker) whose modifier chain "
                    + "contains a foregroundColor(Color(hex:)) before the first "
                    + "non-modifier line (ban-cy2). If the site was only reformatted, "
                    + "keep the chain walkable: modifiers .-prefixed, no depth-0 code "
                    + "line between marker and color.", file: file, line: line)
            return
        }
        XCTAssertEqual(found.hex, expectedHex,
                       "\(view):\(found.line) must paint \(expectedHex) (ban-0mv)",
                       file: file, line: line)
    }

    func testFixedTextSitesPaintTheirDeclaredColors() {
        // LessonRowView affordance chevron on a panel card → textDim.
        assertSitePaints(view: "LessonListView",
                         marker: "Image(systemName: \"chevron.right\")",
                         expectedHex: AppPalette.textDim)
        // PracticeLogView message header glyph on the window background → accent.
        assertSitePaints(view: "PracticeLogView",
                         marker: "Image(systemName: symbol)",
                         expectedHex: AppPalette.accent)
        // LearningProgressView message-panel glyph on a panel → accent.
        assertSitePaints(view: "LearningProgressView",
                         marker: "Image(systemName: \"chart.xyaxis.line\")",
                         expectedHex: AppPalette.accent)
        // Markdown list bullet/number markers in lesson body → textDim.
        assertSitePaints(view: "MarkdownContentView",
                         marker: "Text(verbatim: row.bullet)",
                         expectedHex: AppPalette.textDim)
    }

    /// ban-cy2(2) + rev-7220: the banned shape is an opaque wood text color.
    /// Fully opaque `.opacity(1)` / `.opacity(1.0)` tokens are stripped first
    /// (inside or trailing the call — they change nothing visually), then the
    /// match is case-tolerant on the hex and whitespace-tolerant INCLUDING
    /// line breaks, so a call split across lines cannot hide it, and it also
    /// catches the `Color(hex: AppPalette.wood)` constant indirection (the
    /// constant is literally "8B5A2B"). Real sub-1.0 opacities and the
    /// non-foreground APIs (.tint/.fill/.stroke/.foregroundStyle) stay
    /// allowed — this scan pins the ban-if3.4 pattern, not all wood use.
    private static let fullOpacityToken = try! NSRegularExpression(
        pattern: #"\s*\.opacity\s*\(\s*1(?:\.0+)?\s*\)"#)

    private static let opaqueWoodForeground = try! NSRegularExpression(
        pattern: #"foregroundColor\s*\(\s*Color\s*\(\s*hex\s*:\s*(?:"8b5a2b"|AppPalette\.wood)\s*\)\s*\)"#,
        options: [.caseInsensitive])

    /// 1-based line numbers of banned matches. The scan joins the file so
    /// `\s` can span newlines; reported positions count newlines in the
    /// opacity-stripped text (line numbers are advisory, the test is boolean).
    private func opaqueWoodForegroundLines(in lines: [String]) -> [Int] {
        let joined = lines.joined(separator: "\n")
        let all = NSRange(joined.startIndex..., in: joined)
        let stripped = Self.fullOpacityToken.stringByReplacingMatches(
            in: joined, range: all, withTemplate: "")
        let strippedRange = NSRange(stripped.startIndex..., in: stripped)
        return Self.opaqueWoodForeground.matches(in: stripped, range: strippedRange).map { match in
            guard let r = Range(match.range, in: stripped) else { return 0 }
            return stripped[stripped.startIndex..<r.lowerBound]
                .reduce(1) { $0 + ($1 == "\n" ? 1 : 0) }
        }
    }

    func testNoOpaqueWoodForegroundRemainsInBeadFiles() {
        // `.foregroundColor(Color(hex: "8B5A2B"))` — the exact failing pattern
        // from the ban-if3.4 audit. Strokes/tints/fills use .stroke, .fill,
        // .tint or a real .opacity modifier and are allowed to stay wood.
        for view in ["LessonListView", "PracticeLogView",
                     "LearningProgressView", "MarkdownContentView"] {
            guard let sourceLines = sourceLines(of: view) else {
                continue // already XCTFail'd; keep scanning the other views (rev-7220)
            }
            let offenders = opaqueWoodForegroundLines(in: sourceLines)
            XCTAssertTrue(offenders.isEmpty,
                          "\(view) paints an opaque wood text foreground at line(s) \(offenders)")
        }
    }

    // MARK: - 3. ban-cy2 regression coverage for the hardened scanners

    func testRepoRootResolvesIntoTheCheckout() {
        // The pins read sources from #filePath; if that resolution breaks the
        // suite must say so loudly instead of skipping (ban-cy2 finding 1).
        let viewsDir = repoRoot.appendingPathComponent("Banjoman/Views")
        XCTAssertTrue(FileManager.default.fileExists(atPath: viewsDir.path),
                      "ban-cy2: repoRoot resolved from #filePath does not contain Banjoman/Views: \(viewsDir.path)")
    }

    func testBannedScanCatchesCaseAndOpacityEvasion() {
        let evasions: [(String, [String])] = [
            ("canonical", [".foregroundColor(Color(hex: \"8B5A2B\"))"]),
            ("lowercase hex", [".foregroundColor(Color(hex: \"8b5a2b\"))"]),
            ("mixed case", [".foregroundColor(Color(hex: \"8B5a2B\"))"]),
            ("trailing .opacity(1)", [".foregroundColor(Color(hex: \"8B5A2B\")).opacity(1)"]),
            ("inner .opacity(1.0)", [".foregroundColor(Color(hex: \"8b5a2b\").opacity(1.0))"]),
            ("whitespace noise", [".foregroundColor( Color( hex:  \"8B5A2B\" ) )"]),
            ("split across lines", [".foregroundColor(", "    Color(hex: \"8B5A2B\")", ")"]),
            ("palette indirection", [".foregroundColor(Color(hex: AppPalette.wood))"]),
            ("indirect + opaque", [".foregroundColor(Color(hex: AppPalette.wood).opacity(1))"]),
        ]
        for (label, snippet) in evasions {
            XCTAssertEqual(opaqueWoodForegroundLines(in: snippet).count, 1,
                           "banned scan must catch \(label): \(snippet.joined(separator: " ⏎ "))")
        }
    }

    func testBannedScanKeepsAllowedWoodGraphics() {
        let allowed: [(String, [String])] = [
            ("tint role", [".tint(Color(hex: \"8B5A2B\"))"]),
            ("translucent stroke", [".stroke(Color(hex: \"8B5A2B\").opacity(0.45), lineWidth: 1)"]),
            ("translucent fill", [".fill(Color(hex: \"8B5A2B\").opacity(0.25))"]),
            ("real sub-1.0 opacity foreground", [".foregroundColor(Color(hex: \"8B5A2B\").opacity(0.6))"]),
            ("chart-mark API", [".foregroundStyle(Color(hex: \"8B5A2B\"))"]),
            ("different color", [".foregroundColor(Color(hex: \"9A9A9A\"))"]),
            ("palette constant in tint", [".tint(Color(hex: AppPalette.wood))"]),
        ]
        for (label, snippet) in allowed {
            XCTAssertEqual(opaqueWoodForegroundLines(in: snippet), [],
                           "banned scan must not flag \(label): \(snippet.joined(separator: " ⏎ "))")
        }
    }

    func testForegroundHexFollowsTheModifierChain() {
        let marker = "Image(systemName: \"chevron.right\")"
        let chained = [
            "            \(marker)",
            "                .font(.caption.weight(.semibold))",
            "                // comment inside the chain",
            "                .foregroundColor(Color(hex: \"9A9A9A\"))",
        ]
        XCTAssertEqual(foregroundHex(after: marker, in: chained)?.hex, "9A9A9A")
        XCTAssertEqual(foregroundHex(after: marker, in: chained)?.line, 4)

        // rev-7220: block comments and multi-line argument continuations
        // must not end the chain.
        let blockCommented = [
            "            \(marker)",
            "                /* ban-0mv: wood failed AA as a foreground */",
            "                .frame(",
            "                    minWidth: 18,",
            "                    alignment: .trailing)",
            "                .foregroundColor(Color(hex: \"9A9A9A\"))",
        ]
        XCTAssertEqual(foregroundHex(after: marker, in: blockCommented)?.hex, "9A9A9A",
                       "chain must survive /* */ comments and split arguments")

        // ban-cy2(3): a color that only appears once a sibling element has
        // started must NOT pin the marker — the old 6-line window found it.
        let sibling = [
            "            \(marker)",
            "            HStack {",
            "                Text(\"next\")",
            "                    .foregroundColor(Color(hex: \"9A9A9A\"))",
            "            }",
        ]
        XCTAssertNil(foregroundHex(after: marker, in: sibling),
                     "chain must stop at the first non-modifier line")

        // Ambiguous marker remains a caller-visible nil.
        let duplicated = chained + chained
        XCTAssertNil(foregroundHex(after: marker, in: duplicated))
    }
}
