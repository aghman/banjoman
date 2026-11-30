import Foundation
import GRDB

/// A lesson in the learning hub (`lessons` table).
///
/// `module` is one of `rudiments`, `rolls`, `chords`, `songs`. `quizJSON` and
/// `resourcesJSON` hold the JSON blobs described in ARCHITECTURE.md; they are
/// kept as text so the seed loader can store them verbatim.
struct Lesson: Codable, Equatable, Identifiable {
    var id: Int64?
    var title: String
    var module: String
    var sortOrder: Int
    var contentMarkdown: String?
    var estMinutes: Int?
    var quizJSON: String?
    var resourcesJSON: String?

    init(
        id: Int64? = nil,
        title: String,
        module: String,
        sortOrder: Int,
        contentMarkdown: String? = nil,
        estMinutes: Int? = nil,
        quizJSON: String? = nil,
        resourcesJSON: String? = nil
    ) {
        self.id = id
        self.title = title
        self.module = module
        self.sortOrder = sortOrder
        self.contentMarkdown = contentMarkdown
        self.estMinutes = estMinutes
        self.quizJSON = quizJSON
        self.resourcesJSON = resourcesJSON
    }
}

extension Lesson: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "lessons"

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case module
        case sortOrder = "sort_order"
        case contentMarkdown = "content_markdown"
        case estMinutes = "est_minutes"
        case quizJSON = "quiz_json"
        case resourcesJSON = "resources_json"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
