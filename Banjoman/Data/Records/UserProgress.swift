import Foundation
import GRDB

/// Per-exercise (and/or per-lesson) learning progress (`user_progress` table).
///
/// `bestAccuracy` is 0.0–1.0; `bestTempo` is BPM.
struct UserProgress: Codable, Equatable, Identifiable {
    var id: Int64?
    var exerciseId: Int64?
    var lessonId: Int64?
    var completed: Bool
    var bestAccuracy: Double?
    var bestTempo: Double?
    var completedAt: Date?

    init(
        id: Int64? = nil,
        exerciseId: Int64? = nil,
        lessonId: Int64? = nil,
        completed: Bool = false,
        bestAccuracy: Double? = nil,
        bestTempo: Double? = nil,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.exerciseId = exerciseId
        self.lessonId = lessonId
        self.completed = completed
        self.bestAccuracy = bestAccuracy
        self.bestTempo = bestTempo
        self.completedAt = completedAt
    }
}

extension UserProgress: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "user_progress"

    enum CodingKeys: String, CodingKey {
        case id
        case completed
        case exerciseId = "exercise_id"
        case lessonId = "lesson_id"
        case bestAccuracy = "best_accuracy"
        case bestTempo = "best_tempo"
        case completedAt = "completed_at"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
