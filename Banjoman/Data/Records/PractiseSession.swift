import Foundation
import GRDB

/// One practice sitting (`practise_sessions` table). Entries hang off it.
struct PractiseSession: Codable, Equatable, Identifiable {
    var id: Int64?
    var date: Date
    var durationSeconds: Int?
    var notes: String?

    init(
        id: Int64? = nil,
        date: Date = Date(),
        durationSeconds: Int? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.date = date
        self.durationSeconds = durationSeconds
        self.notes = notes
    }
}

extension PractiseSession: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "practise_sessions"

    enum CodingKeys: String, CodingKey {
        case id
        case date
        case notes
        case durationSeconds = "duration_seconds"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
