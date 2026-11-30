import Foundation
import GRDB

/// Read/write access to learners' progress (`user_progress` table).
///
/// A row is keyed either by exercise (`exercise_id`) or, for lesson-level
/// completion, by lesson alone (`exercise_id IS NULL`, `lesson_id` set).
/// `recordResult` merges results instead of appending rows: best accuracy and
/// best tempo only ever improve, so the play-along scoring loop can call it on
/// every attempt.
struct ProgressRepository: Sendable {

    /// The store this repository reads and writes.
    let writer: any DatabaseWriter

    init(writer: any DatabaseWriter) {
        self.writer = writer
    }

    init(database: AppDatabase) {
        self.init(writer: database.dbQueue)
    }

    /// Repository over the database opened at launch, or `nil` when bootstrap
    /// failed.
    static func live() -> ProgressRepository? {
        AppDatabase.live.map { ProgressRepository(database: $0) }
    }

    // MARK: - Reads

    func all() async throws -> [UserProgress] {
        try await writer.read { db in try Self.fetchAll(db) }
    }

    func progress(forLesson lessonId: Int64) async throws -> [UserProgress] {
        try await writer.read { db in
            try UserProgress
                .filter(Column("lesson_id") == lessonId)
                .order(Column("id"))
                .fetchAll(db)
        }
    }

    func progress(forExercise exerciseId: Int64) async throws -> UserProgress? {
        try await writer.read { db in
            try UserProgress.filter(Column("exercise_id") == exerciseId).fetchOne(db)
        }
    }

    /// Ids of lessons marked complete. Drives the module unlock gates.
    func completedLessonIDs() async throws -> Set<Int64> {
        try await writer.read { db in
            let ids = try Int64.fetchAll(
                db,
                sql: """
                    SELECT DISTINCT lesson_id
                    FROM user_progress
                    WHERE completed = 1 AND lesson_id IS NOT NULL
                    """)
            return Set(ids)
        }
    }

    /// Lessons completed / stored, overall.
    func completionSummary() async throws -> CompletionSummary {
        try await writer.read { db in
            let total = try Lesson.fetchCount(db)
            let completed = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*)
                    FROM lessons
                    WHERE id IN (
                        SELECT lesson_id FROM user_progress
                        WHERE completed = 1 AND lesson_id IS NOT NULL
                    )
                    """) ?? 0
            return CompletionSummary(totalLessons: total, completedLessons: completed)
        }
    }

    // MARK: - Writes

    /// Inserts when `progress.id` is nil, otherwise updates the existing row.
    @discardableResult
    func save(_ progress: UserProgress) async throws -> UserProgress {
        try await writer.write { db in
            var record = progress
            if record.id == nil {
                try record.insert(db)
            } else {
                try record.update(db)
            }
            return record
        }
    }

    /// Merges one attempt into the learner's progress for an exercise (or, when
    /// `exerciseId` is nil, for a lesson).
    ///
    /// `bestAccuracy` and `bestTempo` keep the larger value; `completed` and
    /// `completedAt` are only written when completing, so re-practising a
    /// finished exercise never clears its completion. Returns the stored row.
    @discardableResult
    func recordResult(
        exerciseId: Int64? = nil,
        lessonId: Int64? = nil,
        accuracy: Double? = nil,
        tempo: Double? = nil,
        completed: Bool? = nil,
        at date: Date = Date()
    ) async throws -> UserProgress {
        try await writer.write { db in
            var record = try Self.findRow(db, exerciseId: exerciseId, lessonId: lessonId)
                ?? UserProgress(exerciseId: exerciseId, lessonId: lessonId)

            if record.exerciseId == nil { record.exerciseId = exerciseId }
            if record.lessonId == nil { record.lessonId = lessonId }
            if let accuracy { record.bestAccuracy = max(record.bestAccuracy ?? 0, accuracy) }
            if let tempo { record.bestTempo = max(record.bestTempo ?? 0, tempo) }
            if completed == true {
                record.completed = true
                record.completedAt = date
            }

            if record.id == nil {
                try record.insert(db)
            } else {
                try record.update(db)
            }
            return record
        }
    }

    /// Marks a lesson (or exercise) complete.
    @discardableResult
    func markCompleted(
        exerciseId: Int64? = nil,
        lessonId: Int64? = nil,
        at date: Date = Date()
    ) async throws -> UserProgress {
        try await recordResult(
            exerciseId: exerciseId,
            lessonId: lessonId,
            completed: true,
            at: date)
    }

    @discardableResult
    func delete(id: Int64) async throws -> Bool {
        try await writer.write { db in try UserProgress.deleteOne(db, key: id) }
    }

    // MARK: - Observations

    /// Every progress row.
    func observeAll() -> ValueObservation<ValueReducers.Fetch<[UserProgress]>> {
        ValueObservation.tracking { db in try Self.fetchAll(db) }
    }

    /// Progress rows of one lesson.
    func observeProgress(forLesson lessonId: Int64) -> ValueObservation<ValueReducers.Fetch<[UserProgress]>> {
        ValueObservation.tracking { db in
            try UserProgress
                .filter(Column("lesson_id") == lessonId)
                .order(Column("id"))
                .fetchAll(db)
        }
    }

    /// Every exercise, in insertion order. The Progress tab (ban-02f.5) joins
    /// practice entries to exercises to name them and to resolve their module
    /// for the module/exercise filters.
    func observeExercises() -> ValueObservation<ValueReducers.Fetch<[Exercise]>> {
        ValueObservation.tracking { db in try Self.fetchAllExercises(db) }
    }

    func allExercises() async throws -> [Exercise] {
        try await writer.read { db in try Self.fetchAllExercises(db) }
    }

    /// Completed-lesson count and stored-lesson count, for progress bars.
    func observeCompletionSummary() -> ValueObservation<ValueReducers.Fetch<CompletionSummary>> {
        ValueObservation.tracking { db in
            let total = try Lesson.fetchCount(db)
            let completed = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*)
                    FROM lessons
                    WHERE id IN (
                        SELECT lesson_id FROM user_progress
                        WHERE completed = 1 AND lesson_id IS NOT NULL
                    )
                    """) ?? 0
            return CompletionSummary(totalLessons: total, completedLessons: completed)
        }
    }

    // MARK: - Fetch helpers

    private static func fetchAll(_ db: Database) throws -> [UserProgress] {
        try UserProgress.order(Column("id")).fetchAll(db)
    }

    private static func fetchAllExercises(_ db: Database) throws -> [Exercise] {
        try Exercise.order(Column("id")).fetchAll(db)
    }

    private static func findRow(
        _ db: Database,
        exerciseId: Int64?,
        lessonId: Int64?
    ) throws -> UserProgress? {
        if let exerciseId {
            return try UserProgress.filter(Column("exercise_id") == exerciseId).fetchOne(db)
        }
        if let lessonId {
            return try UserProgress
                .filter(Column("exercise_id") == nil && Column("lesson_id") == lessonId)
                .fetchOne(db)
        }
        return nil
    }
}

/// How much of the learning content the learner has finished.
struct CompletionSummary: Equatable, Sendable {
    var totalLessons: Int
    var completedLessons: Int

    /// 0.0–1.0; 0 when no lessons are stored yet.
    var fraction: Double {
        totalLessons == 0 ? 0 : Double(completedLessons) / Double(totalLessons)
    }

    func isComplete(threshold: Double = 0.8) -> Bool {
        fraction >= threshold
    }
}
