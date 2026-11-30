import Foundation

/// One question of a lesson's quiz (ban-02f.3).
///
/// The curriculum stores a quiz as `lessons.quiz_json`, an array of
/// `{question, answer, type, accept}` objects (see `SeedData.QuizQuestion`).
/// `type` is `text`, `numeric` or `boolean`; there are no authored distractor
/// choices in the shipped content, so the engine asks each question in the form
/// its type calls for instead of inventing wrong answers:
///
/// - `boolean` renders as a two-choice True/False question (the multiple-choice
///   case the curriculum actually has);
/// - `numeric` renders as a number field, scored with a small tolerance so
///   `22` / `22.0` / `22.` all count;
/// - `text` renders as a short answer field, accepted against the canonical
///   answer plus the seed's `accept` alternatives after normalising case,
///   surrounding punctuation and whitespace.
///
/// A value type with no database or view dependency, so scoring is unit-testable
/// in isolation.
struct QuizQuestion: Identifiable, Equatable, Sendable {

    /// Answer form the question asks for.
    enum Kind: String, Hashable, Sendable {
        case text
        case numeric
        case boolean

        /// Tolerant decode of `quiz_json.type`: an unknown or missing type asks
        /// for free text rather than making the question unanswerable.
        init(seedType: String) {
            self = Kind(rawValue: seedType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                ?? .text
        }
    }

    /// Position in the lesson's quiz (0-based); stable for the life of a quiz.
    let id: Int
    /// The question text shown to the learner.
    let prompt: String
    let kind: Kind
    /// Canonical answer first, then the seed's `accept` alternatives. Compared
    /// case- and whitespace-insensitively; see `isCorrect(_:)`.
    let acceptedAnswers: [String]

    init(id: Int, prompt: String, kind: Kind, acceptedAnswers: [String]) {
        self.id = id
        self.prompt = prompt
        self.kind = kind
        self.acceptedAnswers = acceptedAnswers
    }

    init(id: Int, seed: SeedData.QuizQuestion) {
        self.init(
            id: id,
            prompt: seed.question,
            kind: Kind(seedType: seed.type),
            acceptedAnswers: [seed.answer] + (seed.accept ?? []))
    }

    // MARK: - Labels

    /// The answer shown when a question is reviewed after submitting.
    var canonicalAnswer: String { acceptedAnswers.first ?? "" }

    /// `true` when the question is asked as a choice rather than typed entry.
    var isMultipleChoice: Bool { kind == .boolean }

    /// The choices offered for a multiple-choice question (empty otherwise).
    var choices: [String] { isMultipleChoice ? ["True", "False"] : [] }

    var placeholder: String {
        switch kind {
        case .text: return "Type your answer"
        case .numeric: return "Number"
        case .boolean: return ""
        }
    }

    /// VoiceOver label: the question plus what kind of answer it expects.
    var accessibilityLabel: String {
        switch kind {
        case .text: return "\(prompt). Short answer."
        case .numeric: return "\(prompt). Number."
        case .boolean: return "\(prompt). True or false."
        }
    }

    // MARK: - Scoring

    /// `true` when `response` counts as a correct answer.
    ///
    /// Blank responses are always wrong; `numeric` compares values (not text) so
    /// formatting does not cost the learner a point; everything else compares
    /// normalised text against every accepted answer.
    func isCorrect(_ response: String) -> Bool {
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !acceptedAnswers.isEmpty else { return false }

        switch kind {
        case .boolean:
            guard let given = Self.booleanValue(trimmed) else { return false }
            return acceptedAnswers.contains { Self.booleanValue($0) == given }
        case .numeric:
            if let given = Self.numericValue(trimmed) {
                let matches = acceptedAnswers.contains { answer in
                    guard let expected = Self.numericValue(answer) else { return false }
                    return abs(given - expected) <= 1e-6 * max(1, abs(expected))
                }
                if matches { return true }
            }
            // A numeric question whose seed answer is not a number falls back to
            // text so hand-authored content is still answerable.
            return acceptedAnswers.contains { Self.normalized($0) == Self.normalized(trimmed) }
        case .text:
            let given = Self.normalized(trimmed)
            if acceptedAnswers.contains(where: { Self.normalized($0) == given }) {
                return true
            }
            // "22" typed into a text question is the same answer as 22.0.
            if let givenNumber = Self.numericValue(given) {
                return acceptedAnswers.contains { answer in
                    guard let expected = Self.numericValue(answer) else { return false }
                    return abs(givenNumber - expected) <= 1e-6 * max(1, abs(expected))
                }
            }
            return false
        }
    }

    // MARK: - Parsing helpers

    /// Case-folded text with collapsed whitespace and trailing sentence
    /// punctuation removed, so "  Mylar. " and "mylar" compare equal.
    static func normalized(_ text: String) -> String {
        let collapsed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        var result = collapsed
        while let last = result.last, ".,!?;:".contains(last) {
            result.removeLast()
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// `Double` for "22", "22.0", ".5" or "0.5" (commas tolerated as decimal
    /// separators); `nil` when the text is not a number.
    static func numericValue(_ text: String) -> Double? {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty else { return nil }
        return Double(cleaned)
    }

    /// Boolean read of the usual spellings ("true"/"t"/"yes"/"1",
    /// "false"/"f"/"no"/"0"); `nil` for anything else.
    static func booleanValue(_ text: String) -> Bool? {
        switch normalized(text) {
        case "true", "t", "yes", "y", "1": return true
        case "false", "f", "no", "n", "0": return false
        default: return nil
        }
    }
}

/// A lesson's whole quiz: its questions in curriculum order plus the pass rule.
///
/// The 80% gate is the learning path's unlock threshold (ARCHITECTURE.md,
/// `LearningPath.defaultUnlockThreshold`): a score at or above it completes the
/// lesson, below it leaves the lesson open for a retake.
struct Quiz: Equatable, Sendable {

    /// Fraction of questions that must be correct to complete the lesson.
    static let passThreshold: Double = LearningPath.defaultUnlockThreshold

    /// Slack for the `fraction >= threshold` comparison, so 4 of 5 correct is
    /// exactly 80% and cannot be lost to binary division.
    static let passEpsilon: Double = LearningPath.gateEpsilon

    /// `lessons.id` the quiz belongs to.
    let lessonID: Int64
    let lessonTitle: String
    let questions: [QuizQuestion]

    init(lessonID: Int64, lessonTitle: String, questions: [QuizQuestion]) {
        self.lessonID = lessonID
        self.lessonTitle = lessonTitle
        self.questions = questions
    }

    /// Builds the quiz stored on `lesson`'s `quiz_json`.
    ///
    /// - returns: `nil` when the lesson is unstored, has no quiz, or its blob
    ///   does not decode — the detail view then offers no quiz rather than an
    ///   empty one.
    init?(lesson: Lesson) {
        guard let id = lesson.id, let quizJSON = lesson.quizJSON else { return nil }
        let questions = QuizQuestion.questions(fromJSON: quizJSON)
        guard !questions.isEmpty else { return nil }
        self.init(lessonID: id, lessonTitle: lesson.title, questions: questions)
    }

    var questionCount: Int { questions.count }

    var isEmpty: Bool { questions.isEmpty }

    /// Percentage form of `passThreshold` ("80").
    var passPercent: Int { Int((Self.passThreshold * 100).rounded()) }

    /// "5 questions · 80% to complete"
    var summary: String {
        "\(questionCount) question\(questionCount == 1 ? "" : "s") · \(passPercent)% to complete"
    }

    /// Scores `responses`, keyed by `QuizQuestion.id`; unanswered questions are
    /// wrong. Duplicate or out-of-range ids are ignored.
    func score(for responses: [Int: String]) -> QuizScore {
        let correct = questions.reduce(0) { total, question in
            total + (question.isCorrect(responses[question.id] ?? "") ? 1 : 0)
        }
        return QuizScore(correct: correct, total: questionCount)
    }
}

/// Result of one submitted attempt.
struct QuizScore: Equatable, Sendable {
    let correct: Int
    let total: Int

    /// 0…1; 0 when the quiz has no questions.
    var fraction: Double {
        total == 0 ? 0 : Double(correct) / Double(total)
    }

    var percent: Int { Int((fraction * 100).rounded()) }

    /// `true` at or above `Quiz.passThreshold` (80%).
    var passed: Bool {
        total > 0 && fraction + Quiz.passEpsilon >= Quiz.passThreshold
    }

    var isPerfect: Bool { total > 0 && correct == total }

    /// "4 of 5 correct · 80%"
    var summary: String {
        "\(correct) of \(total) correct · \(percent)%"
    }

    /// Verdict line shown in the result banner.
    var verdict: String {
        if passed {
            return isPerfect ? "Perfect score — lesson complete."
                : "Passed — lesson complete."
        }
        return "Below \(Int((Quiz.passThreshold * 100).rounded()))% — try again to complete the lesson."
    }
}

// MARK: - Decoding

extension QuizQuestion {

    /// Questions decoded from a `lessons.quiz_json` blob, in stored order.
    ///
    /// Entries with a blank prompt or no answer are dropped so a malformed row
    /// can never render an unanswerable question; the indices of the kept
    /// questions are re-numbered, which keeps `id` contiguous for `responses`.
    static func questions(fromJSON json: String?) -> [QuizQuestion] {
        guard let json, let data = json.data(using: .utf8) else { return [] }
        guard let seeds = try? JSONDecoder().decode([SeedData.QuizQuestion].self, from: data) else {
            return []
        }
        let answered = seeds.filter {
            !$0.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return answered.enumerated().map { QuizQuestion(id: $0.offset, seed: $0.element) }
    }
}
