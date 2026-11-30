import Foundation
import GRDB

/// What was actually practised inside a session (`practise_entries` table).
///
/// Points at either a song, an exercise, or both. `accuracy` is 0.0–1.0;
/// `tempo` is BPM.
struct PractiseEntry: Codable, Equatable, Identifiable {
    var id: Int64?
    var sessionId: Int64
    var songId: Int64?
    var exerciseId: Int64?
    var accuracy: Double?
    var tempo: Double?
    var durationSeconds: Int?

    init(
        id: Int64? = nil,
        sessionId: Int64,
        songId: Int64? = nil,
        exerciseId: Int64? = nil,
        accuracy: Double? = nil,
        tempo: Double? = nil,
        durationSeconds: Int? = nil
    ) {
        self.id = id
        self.sessionId = sessionId
        self.songId = songId
        self.exerciseId = exerciseId
        self.accuracy = accuracy
        self.tempo = tempo
        self.durationSeconds = durationSeconds
    }
}

extension PractiseEntry: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "practise_entries"

    enum CodingKeys: String, CodingKey {
        case id
        case accuracy
        case tempo
        case sessionId = "session_id"
        case songId = "song_id"
        case exerciseId = "exercise_id"
        case durationSeconds = "duration_seconds"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
