import Foundation

/// Decoded form of `seed_data.json` — the bundled learning content that fills
/// the `lessons` table on first launch (see ARCHITECTURE.md "Seeding Strategy").
///
/// The file describes 4 modules (rudiments, rolls, chords, songs) containing 22
/// lessons, each with a free-form quiz and optional resource links. Modules and
/// quizzes have no tables of their own in schema v1: a module is the
/// `lessons.module` value, and a quiz is the lesson's `quiz_json` blob. This
/// type therefore exists to parse, validate and count the content, and to hand
/// module metadata (order, unlock gate) to the learning hub.
///
/// Key names in the file are snake_case; `unlock_requirement` is spelled
/// `unlock_equirement` in two of the four modules, so `Module` accepts either.
struct SeedData: Decodable, Equatable {

    /// Format version of the seed file. The loader refuses versions it does not
    /// understand rather than importing half-shaped content.
    var version: Int
    var modules: [Module]

    struct Module: Decodable, Equatable {
        /// Stable identifier stored in `lessons.module` (e.g. `"rudiments"`).
        var id: String
        var title: String
        /// 1-based position of the module in the learning path.
        var order: Int
        /// Gate that must be cleared before the module unlocks, if any.
        var unlockRequirement: UnlockRequirement?
        var lessons: [Lesson]

        private enum CodingKeys: String, CodingKey {
            case id, title, order, lessons
            case unlockRequirement = "unlock_requirement"
            case unlockRequirementMisspelled = "unlock_equirement"
        }

        init(
            id: String,
            title: String,
            order: Int,
            unlockRequirement: UnlockRequirement? = nil,
            lessons: [Lesson]
        ) {
            self.id = id
            self.title = title
            self.order = order
            self.unlockRequirement = unlockRequirement
            self.lessons = lessons
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            title = try container.decode(String.self, forKey: .title)
            order = try container.decode(Int.self, forKey: .order)
            lessons = try container.decode([Lesson].self, forKey: .lessons)
            // `unlock_equirement` appears in the shipped content; read whichever
            // spelling is present so a corrected file also loads.
            unlockRequirement = try container.decodeIfPresent(
                UnlockRequirement.self,
                forKey: .unlockRequirement)
                ?? container.decodeIfPresent(
                    UnlockRequirement.self,
                    forKey: .unlockRequirementMisspelled)
        }
    }

    struct UnlockRequirement: Decodable, Equatable {
        /// Module that must be completed first (e.g. `"rudiments"`).
        var module: String
        /// Completion percentage (0...100) required in that module.
        var completionPct: Int

        private enum CodingKeys: String, CodingKey {
            case module
            case completionPct = "completion_pct"
        }
    }

    struct Lesson: Decodable, Equatable {
        /// Stable slug used only inside the seed file; the database assigns the
        /// integer primary key.
        var id: String
        var title: String
        /// 1-based position within its module; stored as `lessons.sort_order`.
        var order: Int
        var estMinutes: Int?
        var contentMarkdown: String?
        var quiz: [QuizQuestion]
        var resources: [Resource]

        private enum CodingKeys: String, CodingKey {
            case id, title, order, quiz, resources
            case estMinutes = "est_minutes"
            case contentMarkdown = "content_markdown"
        }

        init(
            id: String,
            title: String,
            order: Int,
            estMinutes: Int? = nil,
            contentMarkdown: String? = nil,
            quiz: [QuizQuestion] = [],
            resources: [Resource] = []
        ) {
            self.id = id
            self.title = title
            self.order = order
            self.estMinutes = estMinutes
            self.contentMarkdown = contentMarkdown
            self.quiz = quiz
            self.resources = resources
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            title = try container.decode(String.self, forKey: .title)
            order = try container.decode(Int.self, forKey: .order)
            estMinutes = try container.decodeIfPresent(Int.self, forKey: .estMinutes)
            contentMarkdown = try container.decodeIfPresent(String.self, forKey: .contentMarkdown)
            // Absent arrays mean "none", not a malformed file.
            quiz = try container.decodeIfPresent([QuizQuestion].self, forKey: .quiz) ?? []
            resources = try container.decodeIfPresent([Resource].self, forKey: .resources) ?? []
        }
    }

    /// One quiz question. Answers are typed free text (`text`), a number
    /// (`numeric`) or `true`/`false` (`boolean`); `accept` lists alternative
    /// correct answers for free-text questions.
    struct QuizQuestion: Codable, Equatable {
        var question: String
        var answer: String
        var type: String
        var accept: [String]?

        init(question: String, answer: String, type: String, accept: [String]? = nil) {
            self.question = question
            self.answer = answer
            self.type = type
            self.accept = accept
        }
    }

    struct Resource: Codable, Equatable {
        var title: String
        var url: String
    }

    // MARK: - Content counts

    var lessonCount: Int { modules.reduce(0) { $0 + $1.lessons.count } }
    var questionCount: Int { modules.reduce(0) { $0 + $1.lessons.reduce(0) { $0 + $1.quiz.count } } }
}

// MARK: - Database mapping

/// Row to insert for a seed lesson. `module` is the enclosing module's id;
/// quiz and resources are stored as JSON text.
func makeLessonRecord(_ lesson: SeedData.Lesson, module: String) throws -> Lesson {
    Lesson(
        title: lesson.title,
        module: module,
        sortOrder: lesson.order,
        contentMarkdown: lesson.contentMarkdown,
        estMinutes: lesson.estMinutes,
        quizJSON: lesson.quiz.isEmpty ? nil : try SeedData.jsonString(for: lesson.quiz),
        resourcesJSON: lesson.resources.isEmpty ? nil : try SeedData.jsonString(for: lesson.resources))
}

extension SeedData {
    /// Canonical JSON text for a value, used for the `quiz_json` /
    /// `resources_json` columns. Keys stay sorted so stored blobs are stable.
    static func jsonString<T: Encodable>(for value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return string
    }
}
