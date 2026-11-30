import XCTest
@testable import Banjoman

/// Lesson markdown renderer tests for ban-02f.2.
///
/// The block parser is hand-written (no third-party dependencies are allowed), so
/// these tests cover both directions of its contract: the constructs the seeded
/// curriculum actually uses must parse into the right blocks, and constructs it
/// does *not* model must still reach the screen rather than disappear.
///
/// `testEveryLineOfEverySeededLessonRenders` is the acceptance-criterion test: it
/// parses all 22 stored lessons and checks that every line of every lesson's
/// `content_markdown` survives into the rendered text.
final class LessonMarkdownTests: XCTestCase {

    // MARK: - Blocks

    func testHeadingsAndParagraphs() {
        let doc = MarkdownDocument(markdown: """
        # Parts of the Banjo
        The head is the drum-like surface.

        ## The Pot
        Two kinds exist.
        This line folds into the same paragraph.
        """)

        XCTAssertEqual(doc.blocks, [
            .heading(level: 1, text: "Parts of the Banjo"),
            .paragraph(text: "The head is the drum-like surface."),
            .heading(level: 2, text: "The Pot"),
            .paragraph(text: "Two kinds exist. This line folds into the same paragraph."),
        ])
    }

    func testHeadingSyntaxEdgeCases() {
        XCTAssertEqual(MarkdownDocument(markdown: "### Rolls ###").blocks,
                       [.heading(level: 3, text: "Rolls")])
        XCTAssertEqual(MarkdownDocument(markdown: "###### Six deep").blocks,
                       [.heading(level: 6, text: "Six deep")])
        // Seven hashes and "#tag" are not headings.
        XCTAssertEqual(MarkdownDocument(markdown: "####### Seven").blocks,
                       [.paragraph(text: "####### Seven")])
        XCTAssertEqual(MarkdownDocument(markdown: "#OpenG").blocks,
                       [.paragraph(text: "#OpenG")])
        // A heading with no text renders nothing.
        XCTAssertTrue(MarkdownDocument(markdown: "##").isEmpty)
    }

    func testBulletListsAcrossAllThreeMarkers() {
        let doc = MarkdownDocument(markdown: """
        - **Open-back banjos** — quieter.
        * Star bullet.
        + Plus bullet.
        """)
        XCTAssertEqual(doc.blocks, [
            .unorderedList(items: ["**Open-back banjos** — quieter.", "Star bullet.", "Plus bullet."]),
        ])
    }

    func testOrderedListKeepsItsStartNumber() {
        let doc = MarkdownDocument(markdown: """
        3. Increase 5 BPM
        4. Repeat
        """)
        XCTAssertEqual(doc.blocks, [.orderedList(start: 3, items: ["Increase 5 BPM", "Repeat"])])
        XCTAssertTrue(doc.plainText.contains("3. Increase 5 BPM"))
        XCTAssertTrue(doc.plainText.contains("4. Repeat"))
    }

    func testAWrappedListItemContinuesInsteadOfStartingAParagraph() {
        let doc = MarkdownDocument(markdown: """
        - Humidity changes affect the head tension
          and therefore the tuning.
        - Second item.
        """)
        XCTAssertEqual(doc.blocks, [
            .unorderedList(items: [
                "Humidity changes affect the head tension and therefore the tuning.",
                "Second item.",
            ]),
        ])
    }

    func testBlankLineEndsAList() {
        let doc = MarkdownDocument(markdown: """
        - one

        - two
        """)
        XCTAssertEqual(doc.blocks, [
            .unorderedList(items: ["one"]),
            .unorderedList(items: ["two"]),
        ])
    }

    func testOrderedAndBulletItemsDoNotMergeIntoOneList() {
        let doc = MarkdownDocument(markdown: """
        1. First
        - then a bullet
        """)
        XCTAssertEqual(doc.blocks, [
            .orderedList(start: 1, items: ["First"]),
            .unorderedList(items: ["then a bullet"]),
        ])
    }

    func testFencedCodeKeepsEveryLineVerbatim() {
        let doc = MarkdownDocument(markdown: """
        ## Example: G Chord
        ```
        D ───0───│ Open 1st
        # not a heading inside code
        1. not a list inside code
        ```
        All open strings strummed = G major.
        """)

        XCTAssertEqual(doc.blocks, [
            .heading(level: 2, text: "Example: G Chord"),
            .codeBlock(language: nil, text: """
            D ───0───│ Open 1st
            # not a heading inside code
            1. not a list inside code
            """),
            .paragraph(text: "All open strings strummed = G major."),
        ])
    }

    func testFenceInfoStringAndTildeFences() {
        XCTAssertEqual(MarkdownDocument(markdown: "```swift\nlet x = 1\n```").blocks,
                       [.codeBlock(language: "swift", text: "let x = 1")])
        XCTAssertEqual(MarkdownDocument(markdown: "~~~\ntab\n~~~").blocks,
                       [.codeBlock(language: nil, text: "tab")])
    }

    func testUnterminatedFenceRunsToTheEndOfTheDocument() {
        // CommonMark's rule, and the one the corrupted seed fence depends on: the
        // block closes at end of input, so nothing after it is lost.
        let doc = MarkdownDocument(markdown: "```\nD ───0───│\n## swallowed heading")
        XCTAssertEqual(doc.blocks, [.codeBlock(language: nil, text: "D ───0───│\n## swallowed heading")])
        XCTAssertTrue(doc.plainText.contains("## swallowed heading"))
    }

    func testUnmodelledSyntaxStillReachesTheScreen() {
        let doc = MarkdownDocument(markdown: """
        | G | G | G | G |
        <div class="tab">Cumberland Gap</div>
        ![roll diagram](roll.png)
        """)
        // Not a table, not HTML, not an image: text is preserved, never dropped.
        XCTAssertEqual(doc.blocks, [.paragraph(text: """
            | G | G | G | G | <div class="tab">Cumberland Gap</div> ![roll diagram](roll.png)
            """)])
    }

    func testQuotesAndThematicBreaks() {
        let doc = MarkdownDocument(markdown: """
        > Slow is smooth, smooth is fast.

        ---

        Keep practising.
        """)
        XCTAssertEqual(doc.blocks, [
            .quote(text: "Slow is smooth, smooth is fast."),
            .thematicBreak,
            .paragraph(text: "Keep practising."),
        ])
    }

    func testBlankAndCarriageReturnInputProducesNothing() {
        XCTAssertTrue(MarkdownDocument(markdown: "").isEmpty)
        XCTAssertTrue(MarkdownDocument(markdown: "   \n\n\t\n").isEmpty)
        XCTAssertEqual(MarkdownDocument(markdown: "# Title\r\nBody text").blocks,
                       [.heading(level: 1, text: "Title"), .paragraph(text: "Body text")])
    }

    // MARK: - Inline content (Foundation's parser)

    func testInlineBoldItalicCodeAndPlainRuns() {
        let runs = MarkdownInline.runs("Play **down** the `forward roll` *now*")
        XCTAssertEqual(runs.map(\.text).joined(), "Play down the forward roll now")
        XCTAssertTrue(runs.contains { $0.text.contains("down") && $0.isBold })
        XCTAssertTrue(runs.contains { $0.text.contains("forward roll") && $0.isCode })
        XCTAssertTrue(runs.contains { $0.text.contains("now") && $0.isItalic })
        XCTAssertTrue(runs.contains { $0.text.hasPrefix("Play") && !$0.isBold && !$0.isCode && !$0.isItalic })
    }

    func testInlineLinkRunCarriesItsDestination() throws {
        let runs = MarkdownInline.runs("See [Deering anatomy](https://www.deeringbanjos.com/pages/banjo-anatomy)")
        let link = try XCTUnwrap(runs.first(where: { $0.link != nil }))
        XCTAssertEqual(link.link, "https://www.deeringbanjos.com/pages/banjo-anatomy")
        XCTAssertEqual(link.text, "Deering anatomy")
    }

    func testMalformedInlineSyntaxDegradesToLiteralText() {
        // An unpaired marker must not throw, empty the block, or eat the sentence.
        XCTAssertEqual(MarkdownInline.plainText("**unclosed bold"), "**unclosed bold")
        XCTAssertEqual(MarkdownInline.plainText(""), "")
        XCTAssertEqual(MarkdownInline.plainText("`unclosed code"), "`unclosed code")
    }

    func testAdjacentRunsWithTheSameStyleAreMerged() {
        let markdown = "**one** plain **two** `code` plain"
        let runs = MarkdownInline.runs(markdown)

        // The merge is what keeps the view from building a `Text` per fragment.
        for pair in zip(runs, runs.dropFirst()) {
            XCTAssertFalse(pair.0.hasSameStyle(as: pair.1), "adjacent equal-style runs merged")
        }
        XCTAssertEqual(runs.map(\.text).joined(), MarkdownInline.plainText(markdown))
        XCTAssertEqual(runs.filter(\.isBold).count, 2)
        XCTAssertEqual(runs.filter(\.isCode).count, 1)
    }

    // MARK: - The shipped curriculum

    /// Acceptance criterion: all 22 lessons render. Parsed from the seeded
    /// database (the text the detail view really receives), every lesson must
    /// produce blocks, open with a level-1 heading, and keep every source line —
    /// comparison is done with whitespace and markdown punctuation removed from
    /// both sides, so the check is about content, not about marker styling.
    func testEveryLineOfEverySeededLessonRenders() async throws {
        let database = try AppDatabase.inMemory()
        let stored = try SeedDataLoader.bundled().seed(into: database)
        XCTAssertTrue(stored.inserted)
        XCTAssertEqual(stored.lessonCount, 22)

        let rows = try await LessonRepository(database: database).all()
        XCTAssertEqual(rows.count, 22)

        for lesson in rows {
            let markdown = try XCTUnwrap(lesson.contentMarkdown, "\(lesson.title) has no content")
            let document = MarkdownDocument(markdown: markdown)
            let context = "\(lesson.module)/\(lesson.title)"

            XCTAssertFalse(document.isEmpty, "empty document for \(context)")
            if case .heading(level: 1, let text)? = document.blocks.first {
                XCTAssertFalse(text.isEmpty, "\(context) opens with a blank heading")
            } else {
                XCTFail("\(context) does not open with a level-1 heading: \(String(describing: document.blocks.first))")
            }
            XCTAssertGreaterThan(document.plainText.count, 100, "\(context) rendered almost nothing")

            let rendered = Self.comparable(document.plainText)
            for line in markdown.components(separatedBy: "\n") {
                let needle = Self.comparable(line)
                guard !needle.isEmpty else { continue }
                XCTAssertTrue(rendered.contains(needle),
                              "\(context): line not rendered — \"\(line.trimmingCharacters(in: .whitespaces))\"")
            }
        }
    }

    /// The corrupted fence in `rolls/foward-roll-ariations` (its closing markers
    /// are prefixed with a stray `i`, so only the opener parses) must not cost the
    /// learner the rest of the lesson: the practice plan at the end still renders.
    func testLessonWithAnUnbalancedFenceStillRendersToTheEnd() async throws {
        let database = try AppDatabase.inMemory()
        try SeedDataLoader.bundled().seed(into: database)
        let rows = try await LessonRepository(database: database).lessons(inModule: "rolls")
        let lesson = try XCTUnwrap(rows.first(where: { $0.title.contains("Forward Roll Variations") }))

        let document = MarkdownDocument(markdown: try XCTUnwrap(lesson.contentMarkdown))
        XCTAssertTrue(document.plainText.contains("Increase 5 BPM when clean for 30 seconds"),
                      "the tail of the lesson was swallowed by the unclosed fence")
        XCTAssertTrue(document.plainText.contains("Variation 3: Foggy Mountain Roll"))
    }

    /// Whitespace and markdown punctuation removed, so a rendered block can be
    /// compared with its source line without depending on how markers are styled.
    private static func comparable(_ text: String) -> String {
        let dropped: Set<Character> = [" ", "\t", "\n", "*", "_", "`", "#", "-", ">", "|", "[", "]", "."]
        return String(text.filter { !$0.isNewline && !dropped.contains($0) })
    }
}
