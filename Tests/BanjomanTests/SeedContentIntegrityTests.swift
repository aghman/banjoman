import XCTest
@testable import Banjoman

/// Content-integrity checks on the bundled curriculum (ban-ex1).
///
/// The seed file once carried a stray lowercase `i` at the start of 306 lines in
/// 16 lessons (a bad edit round-trip), which broke tab/code lines and left
/// `rolls/foward-roll-ariations` with an unbalanced fence. Three lessons also had
/// an H1 that disagreed with `lessons.title`. Those are data defects, so the
/// guard belongs here — parsing them correctly is `LessonMarkdownTests`' job.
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
        XCTAssertEqual(stored.lessonCount, 22)

        let rows = try await LessonRepository(database: database).all()
        XCTAssertEqual(rows.count, 22)
        return try rows.map { lesson in
            Seeded(module: lesson.module,
                   title: lesson.title,
                   markdown: try XCTUnwrap(lesson.contentMarkdown, "\(lesson.title) has no content"))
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

    func testEveryLessonFenceIsBalanced() async throws {
        for lesson in try await seededLessons() {
            let context = "\(lesson.module)/\(lesson.title)"
            let fences = lesson.markdown
                .components(separatedBy: "\n")
                .filter { line in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    return trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
                }
            XCTAssertEqual(fences.count % 2, 0,
                           "\(context) has \(fences.count) fence markers (unbalanced)")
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
            var open = false
            for line in lesson.markdown.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { open.toggle() }
            }
            XCTAssertFalse(open, "\(lesson.module)/\(lesson.title) leaves a fence open at end of document")
        }
    }
}
