import Foundation
import GRDB

/// Reason the seed content could not be loaded or inserted.
enum SeedDataError: Error, Equatable, LocalizedError {
    /// `seed_data.json` is not present in the app bundle.
    case resourceMissing
    /// The file's `version` is newer/older than this loader understands.
    case unsupportedVersion(Int)
    /// The file contained no modules.
    case noModules
    /// A module had no lessons (the learning path would show an empty card).
    case moduleWithoutLessons(String)
    /// Two modules share an id (`lessons.module` would be ambiguous).
    case duplicateModule(String)
    /// A lesson has a blank title.
    case lessonWithoutTitle(module: String, lesson: String)
    /// A lesson has a blank slug.
    case lessonWithoutID(module: String)
    /// Two lessons in one module share a `sort_order`.
    case duplicateSortOrder(module: String, order: Int)

    var errorDescription: String? {
        switch self {
        case .resourceMissing:
            return "seed_data.json is missing from the app bundle"
        case .unsupportedVersion(let version):
            return "seed_data.json version \(version) is not supported"
        case .noModules:
            return "seed_data.json contains no modules"
        case .moduleWithoutLessons(let module):
            return "seed_data.json module \(module) contains no lessons"
        case .duplicateModule(let module):
            return "seed_data.json declares module \(module) more than once"
        case .lessonWithoutTitle(let module, let lesson):
            return "lesson \(lesson) in module \(module) has no title"
        case .lessonWithoutID(let module):
            return "a lesson in module \(module) has no id"
        case .duplicateSortOrder(let module, let order):
            return "module \(module) declares order \(order) more than once"
        }
    }
}

/// Outcome of `SeedDataLoader.seed(into:)`.
///
/// Counts always describe the store *after* the call: on a fresh database they
/// are the number of rows just inserted, on a later launch the number already
/// there. `inserted` distinguishes the two.
struct SeedResult: Equatable {
    /// `true` when this call inserted the content, `false` when the store
    /// already had lessons and nothing was written.
    var inserted: Bool
    var moduleCount: Int
    var lessonCount: Int
    var questionCount: Int
}

/// Loads `seed_data.json` and fills the `lessons` table on first launch.
///
/// Usage:
///
/// ```swift
/// if let database = AppDatabase.bootstrap() {
///     try SeedDataLoader.bundled().seed(into: database)
/// }
/// ```
///
/// The insert runs in a single GRDB write (one transaction), so a failure part
/// way through leaves the store empty instead of half-populated. When the
/// `lessons` table already holds rows the call is a no-op, which makes it
/// idempotent across relaunches.
final class SeedDataLoader {

    /// Number of modules, lessons and questions the shipped file is expected to
    /// contain (ARCHITECTURE.md: 22 lessons, 67 quiz questions, 4 modules).
    /// Used by tests and diagnostics, never to reject content — the file is
    /// authoritative.
    static let expectedModuleCount = 4
    static let expectedLessonCount = 22
    static let expectedQuestionCount = 67

    /// Seed file formats this loader can read.
    static let supportedVersions: Set<Int> = [1]

    private let readData: () throws -> Data

    /// Loads from in-memory JSON (tests, fixtures).
    init(data: Data) {
        readData = { data }
    }

    /// Loads from a file on disk.
    init(contentsOf url: URL) {
        readData = { try Data(contentsOf: url) }
    }

    /// Loads the copy of `seed_data.json` bundled with the app target.
    static func bundled() throws -> SeedDataLoader {
        guard let url = bundledResourceURL() else {
            throw SeedDataError.resourceMissing
        }
        return SeedDataLoader(contentsOf: url)
    }

    /// Where the bundled seed file lives, if it was copied into the bundle.
    ///
    /// `Bundle.module` is the SwiftPM resource bundle for this target. The
    /// `Bundle.main` fallback covers the case where the resource is flattened
    /// into the app bundle by a future Xcode target setup.
    static func bundledResourceURL(bundle: Bundle = .module) -> URL? {
        let candidates = [
            bundle.url(forResource: "seed_data", withExtension: "json"),
            Bundle.main.url(forResource: "seed_data", withExtension: "json"),
        ]
        return candidates.compactMap { $0 }.first
    }

    // MARK: - Parsing

    /// Decodes and validates the seed content.
    func load() throws -> SeedData {
        let data = try readData()
        let content = try JSONDecoder().decode(SeedData.self, from: data)
        try Self.validate(content)
        return content
    }

    /// Structural checks that keep a corrupt or hand-edited file from reaching
    /// the database. Content values (titles, wording) are not policed.
    static func validate(_ content: SeedData) throws {
        guard supportedVersions.contains(content.version) else {
            throw SeedDataError.unsupportedVersion(content.version)
        }
        guard !content.modules.isEmpty else {
            throw SeedDataError.noModules
        }

        var seenModules = Set<String>()
        for module in content.modules {
            guard seenModules.insert(module.id).inserted else {
                throw SeedDataError.duplicateModule(module.id)
            }
            guard !module.lessons.isEmpty else {
                throw SeedDataError.moduleWithoutLessons(module.id)
            }

            var seenOrders = Set<Int>()
            for lesson in module.lessons {
                guard !lesson.id.isEmpty else {
                    throw SeedDataError.lessonWithoutID(module: module.id)
                }
                guard !lesson.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SeedDataError.lessonWithoutTitle(module: module.id, lesson: lesson.id)
                }
                guard seenOrders.insert(lesson.order).inserted else {
                    throw SeedDataError.duplicateSortOrder(module: module.id, order: lesson.order)
                }
            }
        }
    }

    // MARK: - Seeding

    /// Inserts every module's lessons in one transaction, or does nothing when
    /// the `lessons` table already has rows.
    ///
    /// Module metadata (id, title, order, unlock requirement) is not persisted:
    /// schema v1 has no modules table, so a module is the set of lessons sharing
    /// `lessons.module`. Call `load()` when the learning hub needs that metadata.
    @discardableResult
    func seed(into database: AppDatabase) throws -> SeedResult {
        // Parse outside the write so a malformed file never opens a transaction.
        let content = try load()

        return try database.dbQueue.write { db in
            let existing = try Self.storeCounts(db)
            guard existing.lessons == 0 else {
                return SeedResult(
                    inserted: false,
                    moduleCount: existing.modules,
                    lessonCount: existing.lessons,
                    questionCount: existing.questions)
            }

            for module in content.modules.sorted(by: { ($0.order, $0.id) < ($1.order, $1.id) }) {
                for seedLesson in module.lessons.sorted(by: { $0.order < $1.order }) {
                    var record = try makeLessonRecord(seedLesson, module: module.id)
                    try record.insert(db)
                }
            }

            let stored = try Self.storeCounts(db)
            return SeedResult(
                inserted: true,
                moduleCount: stored.modules,
                lessonCount: stored.lessons,
                questionCount: stored.questions)
        }
    }

    // MARK: - Counting

    /// Lessons, distinct modules and quiz questions currently stored.
    ///
    /// Questions live inside `lessons.quiz_json`, so they are counted by
    /// decoding each blob rather than by SQL.
    struct StoreCounts: Equatable {
        var modules: Int
        var lessons: Int
        var questions: Int
    }

    static func storeCounts(_ db: Database) throws -> StoreCounts {
        let lessons = try Lesson.fetchAll(db)
        let modules = Set(lessons.map(\.module)).count
        let questions = lessons.reduce(0) { total, lesson in
            total + quizQuestionCount(in: lesson.quizJSON)
        }
        return StoreCounts(modules: modules, lessons: lessons.count, questions: questions)
    }

    private static func quizQuestionCount(in quizJSON: String?) -> Int {
        guard let quizJSON, let data = quizJSON.data(using: .utf8) else { return 0 }
        return (try? JSONDecoder().decode([SeedData.QuizQuestion].self, from: data).count) ?? 0
    }
}
