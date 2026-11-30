import XCTest
@testable import Banjoman

/// Content-integrity checks on the bundled curriculum (ban-ex1).
///
/// The seed file once carried a stray lowercase `i` at the start of 306 lines in
/// 17 lessons (a bad edit round-trip), which broke tab/code lines and left
/// `rolls/foward-roll-ariations` with an unbalanced fence. Two lessons also had an
/// H1 (or a title) that disagreed with the other — `bare-chords` shipped the
/// misspelled title "Bare Chords" against the correct heading. Those are data
/// defects, so the guard belongs here — parsing the content correctly is
/// `LessonMarkdownTests`' job.
final class SeedContentIntegrityTests: XCTestCase {

    private struct Seeded {
        let module: String
        let title: String
        let markdown: String
    }

    private func seededLessons() async throws -> [Seeded] {
        let database = try AppDatabase.inMemory()
        let stored = try SeedDataLoader.bundled().seed(into: database)
        XCTAssertTrue(stored.inserted)
        XCTAssertEqual(stored.lessonCount, SeedDataLoader.expectedLessonCount)

        let rows = try await LessonRepository(database: database).all()
        XCTAssertEqual(rows.count, SeedDataLoader.expectedLessonCount)
        return try rows.map { lesson in
            Seeded(module: lesson.module,
                   title: lesson.title,
                   markdown: try XCTUnwrap(lesson.contentMarkdown, "\(lesson.title) has no content"))
        }
    }

    /// The fence markers of a lesson, in reading order (` ``` ` or `~~~`).
    private func fenceMarkers(in markdown: String) -> [String] {
        markdown.components(separatedBy: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { return "```" }
            if trimmed.hasPrefix("~~~") { return "~~~" }
            return nil
        }
    }

    func testNoLessonLineBeginsWithAStrayI() async throws {
        for lesson in try await seededLessons() {
            let context = "\(lesson.module)/\(lesson.title)"
            for (number, line) in lesson.markdown.components(separatedBy: "\n").enumerated() {
                XCTAssertFalse(line.hasPrefix("i"),
                               "\(context) line \(number + 1) begins with a stray 'i': \"\(line)\"")
            }
        }
    }

    /// Fences must pair *with their own marker*: a ` ``` ` opener "closed" by
    /// `~~~` leaves the block open for `MarkdownDocument`, which would swallow the
    /// rest of the lesson.
    func testEveryLessonFenceIsBalanced() async throws {
        for lesson in try await seededLessons() {
            let context = "\(lesson.module)/\(lesson.title)"
            let markers = fenceMarkers(in: lesson.markdown)
            XCTAssertEqual(markers.count % 2, 0, "\(context) has \(markers.count) fence markers (unbalanced)")

            let backticks = markers.filter { $0 == "```" }.count
            let tildes = markers.filter { $0 == "~~~" }.count
            XCTAssertEqual(backticks % 2, 0, "\(context) has \(backticks) ``` markers")
            XCTAssertEqual(tildes % 2, 0, "\(context) has \(tildes) ~~~ markers")

            // Fences do not nest here, so the markers must alternate opener/closer
            // and each pair must use the same marker.
            for index in stride(from: 0, to: markers.count - 1, by: 2) {
                XCTAssertEqual(markers[index], markers[index + 1],
                               "\(context) fence #\(index / 2 + 1) opens \(markers[index]) and closes \(markers[index + 1])")
            }
        }
    }

    func testEveryLessonH1MatchesItsTitle() async throws {
        for lesson in try await seededLessons() {
            let h1 = lesson.markdown
                .components(separatedBy: "\n")
                .first { $0.hasPrefix("# ") }
            let text = h1.map { $0.dropFirst(2).trimmingCharacters(in: .whitespaces) }
            XCTAssertEqual(text, lesson.title,
                           "\(lesson.module)/\(lesson.title) opens with H1 \(text ?? "none")")
        }
    }

    /// The renderer guarantees an unterminated fence runs to the end of the
    /// document; the seeded content must not need that path.
    func testNoLessonReliesOnTheUnterminatedFenceFallback() async throws {
        let document = MarkdownDocument(markdown: """
        ```
        D ───0───│
        ## swallowed heading
        """)
        XCTAssertEqual(document.blocks.count, 1)

        for lesson in try await seededLessons() {
            var open: String?
            for marker in fenceMarkers(in: lesson.markdown) {
                if open == marker { open = nil } else if open == nil { open = marker }
            }
            XCTAssertNil(open, "\(lesson.module)/\(lesson.title) leaves a fence open at end of document")
        }
    }
}
