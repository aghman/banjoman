import Foundation
import GRDB

/// Read/write access to the learning content tables (`lessons`,
/// `exercises`).
///
/// Every view model reads through a repository — never through SQL. Reads are
/// `async` and run off the caller's actor on the GRDB queue; writes return the
/// stored record so the caller sees the generated `id`.
///
/// Ordering: lessons sort by `module` then `sort_order`. Schema v1 has no
/// module table, so the learning-path order of the modules (rudiments → rolls
/// → chords → songs) is not stored; callers that need it pass the module order
/// they want (see `lessons(inModules:)`).
struct LessonRepository: Sendable {

    /// The store this repository reads and writes.
    let writer: any DatabaseWriter

    init(writer: any DatabaseWriter) {
        self.writer = writer
    }

    init(database: AppDatabase) {
        self.init(writer: database.dbQueue)
    }

    /// Repository over the database opened at launch, or `nil` when bootstrap
    /// failed (the app then runs without learning content).
    static func live() -> LessonRepository? {
        AppDatabase.live.map { LessonRepository(database: $0) }
    }

    // MARK: - Reads

    func all() async throws -> [Lesson] {
        try await writer.read { db in try Self.fetchAll(db) }
    }

    func lessons(inModule module: String) async throws -> [Lesson] {
        try await writer.read { db in try Self.fetchLessons(inModule: module, db) }
    }

    /// Lessons for several modules, in the caller's module order and each
    /// module's `sort_order`. Unknown modules are skipped.
    func lessons(inModules modules: [String]) async throws -> [Lesson] {
        let byModule = try await writer.read { db in
            let lessons = try Self.fetchAll(db)
            return Dictionary(grouping: lessons, by: \.module)
        }
        return modules.flatMap { byModule[$0] ?? [] }
    }

    func lesson(id: Int64) async throws -> Lesson? {
        try await writer.read { db in try Lesson.fetchOne(db, key: id) }
    }

    func exercises(inLesson lessonId: Int64) async throws -> [Exercise] {
        try await writer.read { db in
            try Exercise
                .filter(Column("lesson_id") == lessonId)
                .order(Column("sort_order"))
                .fetchAll(db)
        }
    }

    func count() async throws -> Int {
        try await writer.read { db in try Lesson.fetchCount(db) }
    }

    /// Distinct module ids currently stored, alphabetically (schema v1 keeps no
    /// module order).
    func moduleIDs() async throws -> [String] {
        try await writer.read { db in
            try String.fetchAll(db, sql: "SELECT DISTINCT module FROM lessons ORDER BY module")
        }
    }

    // MARK: - Writes

    /// Inserts `lesson` and returns it with the generated `id`.
    @discardableResult
    func add(_ lesson: Lesson) async throws -> Lesson {
        try await writer.write { db in
            var record = lesson
            try record.insert(db)
            return record
        }
    }

    /// Inserts when `lesson.id` is nil, otherwise updates the existing row.
    @discardableResult
    func save(_ lesson: Lesson) async throws -> Lesson {
        try await writer.write { db in
            var record = lesson
            if record.id == nil {
                try record.insert(db)
            } else {
                try record.update(db)
            }
            return record
        }
    }

    /// Deletes the lesson (its exercises and progress cascade) and reports
    /// whether a row was removed.
    @discardableResult
    func delete(id: Int64) async throws -> Bool {
        try await writer.write { db in try Lesson.deleteOne(db, key: id) }
    }

    /// Inserts an exercise and returns it with the generated `id`.
    @discardableResult
    func addExercise(_ exercise: Exercise) async throws -> Exercise {
        try await writer.write { db in
            var record = exercise
            try record.insert(db)
            return record
        }
    }

    // MARK: - Observations

    /// All lessons, ordered by module then `sort_order`.
    func observeAll() -> ValueObservation<ValueReducers.Fetch<[Lesson]>> {
        ValueObservation.tracking { db in try Self.fetchAll(db) }
    }

    /// Lessons of one module, ordered by `sort_order`.
    func observeLessons(inModule module: String) -> ValueObservation<ValueReducers.Fetch<[Lesson]>> {
        ValueObservation.tracking { db in try Self.fetchLessons(inModule: module, db) }
    }

    /// Lesson count — cheap enough to observe from the dashboard.
    func observeCount() -> ValueObservation<ValueReducers.Fetch<Int>> {
        ValueObservation.tracking { db in try Lesson.fetchCount(db) }
    }

    // MARK: - Fetch helpers

    private static func fetchAll(_ db: Database) throws -> [Lesson] {
        try Lesson
            .order(Column("module"), Column("sort_order"))
            .fetchAll(db)
    }

    private static func fetchLessons(inModule module: String, _ db: Database) throws -> [Lesson] {
        try Lesson
            .filter(Column("module") == module)
            .order(Column("sort_order"))
            .fetchAll(db)
    }
}
