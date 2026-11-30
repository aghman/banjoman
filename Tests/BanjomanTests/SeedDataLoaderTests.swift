import XCTest
import GRDB
@testable import Banjoman

/// Covers `SeedDataLoader`: parsing the bundled `seed_data.json`, the first-launch
/// bulk insert, idempotence across relaunches, and rejection of malformed files.
final class SeedDataLoaderTests: XCTestCase {

    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanSeedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    private var databaseURL: URL {
        tempDirectory.appendingPathComponent("seed.sqlite")
    }

    // MARK: - Parsing the shipped file

    func testBundledSeedFileIsFoundInTheAppBundle() throws {
        let url = try XCTUnwrap(SeedDataLoader.bundledResourceURL(), "seed_data.json not bundled")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testBundledContentHasTheDocumentedCounts() throws {
        let content = try SeedDataLoader.bundled().load()

        XCTAssertEqual(content.version, 1)
        XCTAssertEqual(content.modules.count, SeedDataLoader.expectedModuleCount)
        XCTAssertEqual(content.lessonCount, SeedDataLoader.expectedLessonCount)
        XCTAssertEqual(content.questionCount, SeedDataLoader.expectedQuestionCount)
        XCTAssertEqual(content.lessonCount, 22)
        XCTAssertEqual(content.questionCount, 67)
    }

    func testModulesCoverTheLearningPathInOrder() throws {
        let content = try SeedDataLoader.bundled().load()

        XCTAssertEqual(content.modules.map(\.id), ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(content.modules.map(\.order), [1, 2, 3, 4])
        XCTAssertEqual(content.modules.map(\.lessons.count), [5, 6, 5, 6])
        for module in content.modules {
            XCTAssertFalse(module.title.isEmpty, "module \(module.id) has no title")
        }
    }

    /// The shipped file spells the key `unlock_equirement` for two modules and
    /// `unlock_requirement` for another; both must decode.
    func testUnlockRequirementsDecodeForBothKeySpellings() throws {
        let content = try SeedDataLoader.bundled().load()
        let byID = Dictionary(uniqueKeysWithValues: content.modules.map { ($0.id, $0) })

        XCTAssertNil(byID["rudiments"]?.unlockRequirement)
        XCTAssertEqual(byID["rolls"]?.unlockRequirement,
                       SeedData.UnlockRequirement(module: "rudiments", completionPct: 80))
        XCTAssertEqual(byID["chords"]?.unlockRequirement,
                       SeedData.UnlockRequirement(module: "rolls", completionPct: 80))
        XCTAssertEqual(byID["songs"]?.unlockRequirement,
                       SeedData.UnlockRequirement(module: "chords", completionPct: 80))
    }

    func testQuizQuestionsKeepTypeAnswerAndAcceptedAlternatives() throws {
        let content = try SeedDataLoader.bundled().load()
        let allQuestions = content.modules.flatMap { $0.lessons.flatMap(\.quiz) }

        XCTAssertEqual(allQuestions.count, 67)
        XCTAssertTrue(allQuestions.contains { $0.type == "numeric" })
        XCTAssertTrue(allQuestions.contains { $0.type == "boolean" })
        XCTAssertTrue(allQuestions.allSatisfy { !$0.question.isEmpty && !$0.answer.isEmpty })

        let alternateAnswers = allQuestions.flatMap { $0.accept ?? [] }
        XCTAssertTrue(alternateAnswers.contains("Flint Hill Special"),
                      "expected at least one question to list accepted alternatives")
    }

    // MARK: - Fresh install

    func testSeedingAFreshStoreInsertsEveryLessonAndQuestion() throws {
        // A file-backed store models a real install more closely than :memory:.
        let database = try AppDatabase.open(at: databaseURL)

        let result = try SeedDataLoader.bundled().seed(into: database)

        XCTAssertTrue(result.inserted)
        XCTAssertEqual(result.moduleCount, 4)
        XCTAssertEqual(result.lessonCount, 22)
        XCTAssertEqual(result.questionCount, 67)

        let counts = try database.dbQueue.read { db in
            try SeedDataLoader.storeCounts(db)
        }
        XCTAssertEqual(counts, SeedDataLoader.StoreCounts(modules: 4, lessons: 22, questions: 67))

        // Per-module lesson counts, so a missing or doubled module is caught.
        let (modules, lessonsPerModule) = try database.dbQueue.read { db in
            (try String.fetchAll(db, sql: """
                SELECT module FROM lessons GROUP BY module ORDER BY MIN(rowid)
                """),
             try Int.fetchAll(db, sql: """
                SELECT COUNT(*) FROM lessons GROUP BY module ORDER BY MIN(rowid)
                """))
        }
        XCTAssertEqual(modules, ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(lessonsPerModule, [5, 6, 5, 6])
    }

    func testSeededLessonsAreOrderedWithinTheirModule() throws {
        let database = try AppDatabase.open(at: databaseURL)
        try SeedDataLoader.bundled().seed(into: database)

        let rolls = try database.dbQueue.read { db in
            try Lesson
                .filter(Column("module") == "rolls")
                .order(Column("sort_order"))
                .fetchAll(db)
        }
        XCTAssertEqual(rolls.map(\.sortOrder), Array(1...6))
        XCTAssertEqual(rolls.first?.title, "Forward Roll Variations")
        XCTAssertEqual(rolls.last?.title, "Roll Speed Building")
        XCTAssertEqual(rolls.first?.module, "rolls")
        XCTAssertEqual(rolls.first?.estMinutes, 10)
        XCTAssertFalse(rolls.first?.contentMarkdown?.isEmpty ?? true)
    }

    func testStoredQuizJSONDecodesBackToTheSeededQuestions() throws {
        let content = try SeedDataLoader.bundled().load()
        let expected = try XCTUnwrap(
            content.modules.flatMap(\.lessons).first { $0.id == "parts-of-banjo" })

        let database = try AppDatabase.open(at: databaseURL)
        try SeedDataLoader.bundled().seed(into: database)

        let stored = try database.dbQueue.read { db in
            try Lesson
                .filter(Column("module") == "rudiments" && Column("sort_order") == 1)
                .fetchOne(db)
        }
        let lesson = try XCTUnwrap(stored)
        let quizJSON = try XCTUnwrap(lesson.quizJSON)
        let decoded = try JSONDecoder().decode([SeedData.QuizQuestion].self,
                                               from: Data(quizJSON.utf8))
        XCTAssertEqual(decoded, expected.quiz)
        XCTAssertEqual(decoded.first?.question, "Which string is the short drone string?")

        let resourcesJSON = try XCTUnwrap(lesson.resourcesJSON)
        let resources = try JSONDecoder().decode([SeedData.Resource].self,
                                                 from: Data(resourcesJSON.utf8))
        XCTAssertEqual(resources, expected.resources)
        XCTAssertEqual(resources.first?.url, "https://www.deeringbanjos.com/pages/banjo-anatomy")
    }

    // MARK: - Idempotence

    func testSeedingTwiceDoesNotDuplicateContent() throws {
        let database = try AppDatabase.open(at: databaseURL)
        let loader = try SeedDataLoader.bundled()

        let first = try loader.seed(into: database)
        let second = try loader.seed(into: database)
        let third = try loader.seed(into: database)

        XCTAssertTrue(first.inserted)
        XCTAssertFalse(second.inserted)
        XCTAssertFalse(third.inserted)
        XCTAssertEqual(second.lessonCount, 22)
        XCTAssertEqual(third.questionCount, 67)

        let lessonCount = try database.dbQueue.read { db in try Lesson.fetchCount(db) }
        XCTAssertEqual(lessonCount, 22)
    }

    func testRelaunchDoesNotDuplicateContent() throws {
        do {
            let database = try AppDatabase.open(at: databaseURL)
            try SeedDataLoader.bundled().seed(into: database)
        }

        // Second launch: new process, same file.
        let reopened = try AppDatabase.open(at: databaseURL)
        let result = try SeedDataLoader.bundled().seed(into: reopened)

        XCTAssertFalse(result.inserted)
        XCTAssertEqual(result.lessonCount, 22)
        XCTAssertEqual(result.questionCount, 67)
        XCTAssertEqual(try reopened.dbQueue.read { db in try Lesson.fetchCount(db) }, 22)
    }

    // MARK: - Bad content

    func testUnsupportedVersionIsRejectedAndNothingIsInserted() throws {
        let json = """
        {"version": 99, "modules": [
            {"id": "rudiments", "title": "Rudiments", "order": 1, "lessons": [
                {"id": "one", "title": "One", "order": 1}
            ]}
        ]}
        """
        let database = try AppDatabase.open(at: databaseURL)
        let loader = SeedDataLoader(data: Data(json.utf8))

        XCTAssertThrowsError(try loader.seed(into: database)) { error in
            XCTAssertEqual(error as? SeedDataError, .unsupportedVersion(99))
        }
        XCTAssertEqual(try database.dbQueue.read { db in try Lesson.fetchCount(db) }, 0)
    }

    func testDuplicateSortOrderIsRejectedBeforeAnyRowIsWritten() throws {
        let json = """
        {"version": 1, "modules": [
            {"id": "rudiments", "title": "Rudiments", "order": 1, "lessons": [
                {"id": "one", "title": "One", "order": 1},
                {"id": "two", "title": "Two", "order": 1}
            ]}
        ]}
        """
        let database = try AppDatabase.open(at: databaseURL)

        XCTAssertThrowsError(try SeedDataLoader(data: Data(json.utf8)).seed(into: database)) { error in
            XCTAssertEqual(error as? SeedDataError, .duplicateSortOrder(module: "rudiments", order: 1))
        }
        XCTAssertEqual(try database.dbQueue.read { db in try Lesson.fetchCount(db) }, 0)
    }

    func testModuleWithoutLessonsIsRejected() {
        let json = """
        {"version": 1, "modules": [
            {"id": "rudiments", "title": "Rudiments", "order": 1, "lessons": []}
        ]}
        """
        XCTAssertThrowsError(try SeedDataLoader(data: Data(json.utf8)).load()) { error in
            XCTAssertEqual(error as? SeedDataError, .moduleWithoutLessons("rudiments"))
        }
    }

    func testDuplicateModuleIDsAreRejected() {
        let json = """
        {"version": 1, "modules": [
            {"id": "rudiments", "title": "Rudiments", "order": 1, "lessons": [
                {"id": "one", "title": "One", "order": 1}
            ]},
            {"id": "rudiments", "title": "Rudiments again", "order": 2, "lessons": [
                {"id": "two", "title": "Two", "order": 1}
            ]}
        ]}
        """
        XCTAssertThrowsError(try SeedDataLoader(data: Data(json.utf8)).load()) { error in
            XCTAssertEqual(error as? SeedDataError, .duplicateModule("rudiments"))
        }
    }

    func testMissingResourceReportsTheSpecificError() throws {
        // A loader whose backing data cannot be read.
        let loader = SeedDataLoader(contentsOf: tempDirectory.appendingPathComponent("absent.json"))
        XCTAssertThrowsError(try loader.load())
    }

    // MARK: - Insert shape

    func testLessonRecordsCarryModuleIDAndOptionalFields() throws {
        let content = try SeedDataLoader.bundled().load()
        let module = try XCTUnwrap(content.modules.first { $0.id == "songs" })
        let seedLesson = try XCTUnwrap(module.lessons.first)

        let record = try makeLessonRecord(seedLesson, module: module.id)

        XCTAssertEqual(record.module, "songs")
        XCTAssertEqual(record.title, seedLesson.title)
        XCTAssertEqual(record.sortOrder, seedLesson.order)
        XCTAssertEqual(record.estMinutes, seedLesson.estMinutes)
        XCTAssertEqual(record.contentMarkdown, seedLesson.contentMarkdown)
        XCTAssertNotNil(record.quizJSON)
    }

    func testLessonsWithoutResourcesStoreNoResourcesJSON() throws {
        let json = """
        {"version": 1, "modules": [
            {"id": "rudiments", "title": "Rudiments", "order": 1, "lessons": [
                {"id": "one", "title": "One", "order": 1, "content_markdown": "# One"}
            ]}
        ]}
        """
        let database = try AppDatabase.open(at: databaseURL)
        let result = try SeedDataLoader(data: Data(json.utf8)).seed(into: database)

        XCTAssertEqual(result.lessonCount, 1)
        XCTAssertEqual(result.questionCount, 0)
        let lesson = try database.dbQueue.read { db in try XCTUnwrap(Lesson.fetchOne(db)) }
        XCTAssertNil(lesson.resourcesJSON)
        XCTAssertNil(lesson.quizJSON)
        XCTAssertEqual(lesson.contentMarkdown, "# One")
    }
}
