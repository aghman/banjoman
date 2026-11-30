import Foundation

/// One row of the lesson list (ban-02f.2): a stored `lesson` row joined with the
/// learner's completion state and its position inside the module, so the list and
/// the detail header can both say "Lesson 2 of 6" from one value.
///
/// `LearningPath` gates at *module* granularity and schema v1 stores no per-lesson
/// requirement (`lessons` has only `module`, `sort_order`, `content_markdown`,
/// `est_minutes`, `quiz_json`, `resources_json`), so a lesson inside an unlocked
/// module is open: `isLocked` in this bead means "its module is locked", which the
/// view model checks before handing out listings.
struct LessonListing: Identifiable, Equatable, Hashable, Sendable {

    /// `lessons.id`.
    let id: Int64
    /// `lessons.module`.
    let moduleID: String
    let title: String
    /// `lessons.sort_order` as stored.
    let order: Int
    /// 1-based position in the rendered list, which is `order` after sorting.
    let position: Int
    /// Lessons in the module.
    let count: Int
    let estMinutes: Int?
    let isCompleted: Bool
    /// `true` when `content_markdown` holds something to render.
    let hasContent: Bool

    init(
        id: Int64,
        moduleID: String,
        title: String,
        order: Int,
        position: Int,
        count: Int,
        estMinutes: Int? = nil,
        isCompleted: Bool = false,
        hasContent: Bool = true
    ) {
        self.id = id
        self.moduleID = moduleID
        self.title = title
        self.order = order
        self.position = position
        self.count = count
        self.estMinutes = estMinutes
        self.isCompleted = isCompleted
        self.hasContent = hasContent
    }

    // MARK: - Labels

    /// "Lesson 2 of 6" — the detail header's breadcrumb.
    var positionLabel: String { "Lesson \(position) of \(count)" }

    /// "5 min", or `nil` when the lesson declares no estimate.
    var timeLabel: String? {
        guard let estMinutes, estMinutes > 0 else { return nil }
        return "\(estMinutes) min"
    }

    /// Row subtitle: position, time and what is left.
    var summary: String {
        var parts = [positionLabel]
        if let timeLabel { parts.append(timeLabel) }
        parts.append(isCompleted ? "completed" : (hasContent ? "not started" : "no content yet"))
        return parts.joined(separator: " · ")
    }

    /// Accessible state for a row: the checkmark itself carries no label.
    var completionLabel: String { isCompleted ? "Completed" : "Not completed" }

    // MARK: - Building

    /// Listings for `lessons` in module order (`sort_order`, ties by id), with
    /// completion applied. Rows without an id are skipped: they were never stored,
    /// so they cannot be opened or marked complete.
    static func listings(for lessons: [Lesson], completed: Set<Int64>) -> [LessonListing] {
        let ordered = lessons
            .filter { $0.id != nil }
            .sorted { ($0.sortOrder, $0.id ?? 0) < ($1.sortOrder, $1.id ?? 0) }
        let count = ordered.count
        return ordered.enumerated().map { index, lesson in
            LessonListing(
                id: lesson.id ?? 0,
                moduleID: lesson.module,
                title: lesson.title,
                order: lesson.sortOrder,
                position: index + 1,
                count: count,
                estMinutes: lesson.estMinutes,
                isCompleted: completed.contains(lesson.id ?? 0),
                hasContent: !(lesson.contentMarkdown ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty)
        }
    }
}
