import Foundation
import GRDB

/// A song imported into the local library (`songs` table).
///
/// The media file itself lives in the sandbox Documents directory; `filePath`
/// is relative to it. `tags` is a JSON array encoded as text (e.g. `["bluegrass"]`).
struct Song: Codable, Equatable, Identifiable {
    var id: Int64?
    var title: String
    var artist: String?
    var tuning: String?
    var difficulty: Int?
    var filePath: String?
    var fileFormat: String?
    var importedAt: Date
    var lastPlayedAt: Date?
    var tags: String

    init(
        id: Int64? = nil,
        title: String,
        artist: String? = nil,
        tuning: String? = nil,
        difficulty: Int? = nil,
        filePath: String? = nil,
        fileFormat: String? = nil,
        importedAt: Date = Date(),
        lastPlayedAt: Date? = nil,
        tags: String = "[]"
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.tuning = tuning
        self.difficulty = difficulty
        self.filePath = filePath
        self.fileFormat = fileFormat
        self.importedAt = importedAt
        self.lastPlayedAt = lastPlayedAt
        self.tags = tags
    }
}

extension Song: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "songs"

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case artist
        case tuning
        case difficulty
        case tags
        case filePath = "file_path"
        case fileFormat = "file_format"
        case importedAt = "imported_at"
        case lastPlayedAt = "last_played_at"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
