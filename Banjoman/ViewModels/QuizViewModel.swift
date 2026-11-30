import Foundation
import SwiftUI

/// Model behind the quiz sheet (ban-02f.3).
///
/// Owns one attempt at one lesson's quiz: the typed answers, the submitted
/// score, and the learner's persisted best score. Scoring is local
/// (`Quiz.score(for:)`); the only I/O is the write that records the attempt in
/// `user_progress.best_accuracy` and — at or above 80% — marks the lesson
/// complete. Both go through `ProgressRepository.recordResult`, which merges
/// instead of appending, so retaking a quiz can only improve the stored best and
/// never clears an existing completion.
///
/// Because the lesson's completion is the same `user_progress` row the learning
/// hub observes, a passing quiz moves the module percentage and releases the
/// next module's 80% gate with no explicit refresh.
@MainActor
@Observable
final class QuizViewModel {

    /// The quiz being attempted.
    let quiz: Quiz

    /// Raw answers keyed by `QuizQuestion.id`.
    private(set) var responses: [Int: String] = [:]

    /// Set when the attempt has been submitted; `nil` while answering.
    private(set) var result: QuizScore?

    /// Best score already stored for this lesson (0…1), when one exists.
    private(set) var bestScore: Double?

    /// `true` while the progress write is in flight.
    private(set) var isSubmitting = false

    /// Why the attempt could not be saved, shown in the sheet. The local score is
    /// still displayed when this is set.
    private(set) var errorMessage: String?

    @ObservationIgnored private let progressRepository: ProgressRepository?

    // MARK: - Construction

    /// - parameter progressRepository: store for the best-score write; `nil`
    ///   when the learning store could not be opened, in which case the quiz can
    ///   still be taken and scored locally but nothing is persisted.
    init(quiz: Quiz, progressRepository: ProgressRepository? = nil) {
        self.quiz = quiz
        self.progressRepository = progressRepository
    }

    /// Copy shown when a score cannot be stored.
    static var storeUnavailableMessage: String {
        "The learning database is not available, so this score could not be saved."
    }

    // MARK: - Questions

    var questions: [QuizQuestion] { quiz.questions }

    var lessonTitle: String { quiz.lessonTitle }

    /// "5 questions · 80% to complete"
    var summary: String { quiz.summary }

    var passPercent: Int { quiz.passPercent }

    func question(id: Int) -> QuizQuestion? {
        questions.first { $0.id == id }
    }

    // MARK: - Answers

    /// The answer currently typed for a question ("" when untouched).
    func response(for questionID: Int) -> String {
        responses[questionID] ?? ""
    }

    func isAnswered(_ questionID: Int) -> Bool {
        !response(for: questionID).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Records a typed answer. Ignored once the attempt is submitted — the sheet
    /// reviews those answers, and a retake starts from `retake()`.
    func setResponse(_ text: String, for questionID: Int) {
        guard result == nil, question(id: questionID) != nil else { return }
        responses[questionID] = text
    }

    /// Convenience for the True/False questions.
    func setBooleanResponse(_ value: Bool, for questionID: Int) {
        setResponse(value ? "True" : "False", for: questionID)
    }

    var answeredCount: Int {
        questions.reduce(0) { $0 + (isAnswered($1.id) ? 1 : 0) }
    }

    var unansweredCount: Int { questions.count - answeredCount }

    /// `true` when every question has an answer, so submitting is meaningful.
    var isReadyToSubmit: Bool { !questions.isEmpty && unansweredCount == 0 }

    /// "3 of 5 answered"
    var answeredSummary: String {
        "\(answeredCount) of \(questions.count) answered"
    }

    // MARK: - Submission

    /// Scores the attempt, writes it to `user_progress`, and returns the result.
    ///
    /// The lesson is marked complete only when the score clears 80%; a lower
    /// score still stores the best accuracy, so the learner can retake the quiz
    /// and only ever improve their record.
    ///
    /// - returns: the score, or `nil` when the quiz has no questions, an attempt
    ///   was already submitted, or not every question is answered.
    @discardableResult
    func submit(at date: Date = Date()) async -> QuizScore? {
        guard result == nil, isReadyToSubmit else { return result }
        let score = quiz.score(for: responses)
        result = score

        guard let progressRepository else {
            errorMessage = Self.storeUnavailableMessage
            return score
        }

        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let row = try await progressRepository.recordResult(
                lessonId: quiz.lessonID,
                accuracy: score.fraction,
                completed: score.passed ? true : nil,
                at: date)
            if let stored = row.bestAccuracy {
                bestScore = max(bestScore ?? 0, stored)
            }
            errorMessage = nil
        } catch {
            errorMessage = "Your score could not be saved: \(error.localizedDescription)"
        }
        return score
    }

    /// Clears this attempt so the quiz can be taken again; the stored best score
    /// stays.
    func retake() {
        responses = [:]
        result = nil
        errorMessage = nil
    }

    // MARK: - Review

    /// `nil` until the attempt is submitted, then whether a question was right —
    /// drives the per-question review marks.
    func outcome(for questionID: Int) -> Bool? {
        guard result != nil, let question = question(id: questionID) else { return nil }
        return question.isCorrect(response(for: questionID))
    }

    /// `true` once the submitted attempt has cleared the 80% gate.
    var didPass: Bool { result?.passed == true }

    // MARK: - Best score

    /// Loads the best score already stored for this lesson. Called when the sheet
    /// appears; a read failure leaves the badge off rather than blocking the quiz.
    func loadBestScore() async {
        guard let progressRepository else { return }
        do {
            let rows = try await progressRepository.progress(forLesson: quiz.lessonID)
            let stored = rows
                .filter { $0.exerciseId == nil }
                .compactMap(\.bestAccuracy)
                .max()
            if let stored { bestScore = max(bestScore ?? 0, stored) }
        } catch {
            // Advisory only: the quiz still works without the badge.
        }
    }

    var bestPercent: Int? {
        bestScore.map { Int(($0 * 100).rounded()) }
    }

    /// "Best score 80%", or `nil` before any attempt has been stored.
    var bestSummary: String? {
        bestPercent.map { "Best score \($0)%" }
    }

    /// `true` when a previous attempt already cleared the gate.
    var hasPassedBefore: Bool {
        (bestScore ?? 0) + Quiz.passEpsilon >= Quiz.passThreshold
    }
}
