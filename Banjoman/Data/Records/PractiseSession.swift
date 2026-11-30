import Foundation
import GRDB

/// One practice sitting (`practise_sessions` table). Entries hang off it.
///
/// `songId` / `lessonId` (schema v2) name what the session was about, when it
/// was about one thing; both are optional and set to NULL if the referenced
/// row is deleted.
struct PractiseSession: Codable, Equatable, Identifiable {
    var id: Int64?
    var date: Date
    var durationSeconds: Int?
    var notes: String?
    var songId: Int64?
    var lessonId: Int64?

    init(
        id: Int64? = nil,
        date: Date = Date(),
        durationSeconds: Int? = nil,
        notes: String? = nil,
        songId: Int64? = nil,
        lessonId: Int64? = nil
    ) {
        self.id = id
        self.date = date
        self.durationSeconds = durationSeconds
        self.notes = notes
        self.songId = songId
        self.lessonId = lessonId
    }
}

extension PractiseSession: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "practise_sessions"

    enum CodingKeys: String, CodingKey {
        case id
        case date
        case notes
        case durationSeconds = "duration_seconds"
        case songId = "song_id"
        case lessonId = "lesson_id"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
