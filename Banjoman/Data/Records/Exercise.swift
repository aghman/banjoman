import Foundation
import GRDB

/// A practice exercise belonging to a lesson (`exercises` table).
///
/// `category` is one of `tab`, `ear_training`, `chord_progression`.
/// `tabMusicXML` holds inline MusicXML used by the tab renderer.
struct Exercise: Codable, Equatable, Identifiable {
    var id: Int64?
    var lessonId: Int64?
    var title: String
    var category: String?
    var sortOrder: Int
    var contentMarkdown: String?
    var tabMusicXML: String?

    init(
        id: Int64? = nil,
        lessonId: Int64? = nil,
        title: String,
        category: String? = nil,
        sortOrder: Int = 0,
        contentMarkdown: String? = nil,
        tabMusicXML: String? = nil
    ) {
        self.id = id
        self.lessonId = lessonId
        self.title = title
        self.category = category
        self.sortOrder = sortOrder
        self.contentMarkdown = contentMarkdown
        self.tabMusicXML = tabMusicXML
    }
}

extension Exercise: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "exercises"

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case category
        case lessonId = "lesson_id"
        case sortOrder = "sort_order"
        case contentMarkdown = "content_markdown"
        case tabMusicXML = "tab_musicxml"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
