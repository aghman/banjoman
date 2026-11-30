import XCTest
@testable import Banjoman

/// Quiz engine + 80% completion gate (ban-02f.3), driven through the real
/// repository layer and GRDB `ValueObservation` — the same path the views use.
///
/// The acceptance criteria are:
///
/// - every seeded question renders (all 22 lessons, 67 questions, all three
///   answer types);
/// - the 80% threshold is enforced (4 of 5 passes, 3 of 5 does not, and a
///   failing attempt leaves the lesson incomplete for a retake);
/// - the best score persists, including across a relaunch on a file-backed store.
@MainActor
final class QuizTests: XCTestCase {

    private var database: AppDatabase!
    private var lessons: LessonRepository!
    private var models: [LearningViewModel] = []

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        lessons = LessonRepository(database: database)
        try SeedDataLoader.bundled().seed(into: database)
    }

    override func tearDown() {
        for model in models { model.stopObserving() }
        models = []
        lessons = nil
        database = nil
        super.tearDown()
    }

    private func makeModel(over database: AppDatabase? = nil) async -> LearningViewModel {
        let model = LearningViewModel(
            database: database ?? self.database,
            stages: .curriculum(from: LearningViewModel.bundledSeedData()))
        models.append(model)
        await waitUntil { model.lessonsQuery.isLoaded && model.progressQuery.isLoaded }
        return model
    }

    private func progressRepository(_ store: AppDatabase? = nil) -> ProgressRepository {
        ProgressRepository(database: store ?? database)
    }

    /// Answers every question of `session` correctly (canonical answers).
    private func answerAllCorrectly(_ session: QuizViewModel) {
        for question in session.questions {
            session.setResponse(question.canonicalAnswer, for: question.id)
        }
    }

    // MARK: - Acceptance criterion 1: every seeded question renders

    func testEverySeededLessonHasARenderableQuiz() async throws {
        let stored = try await lessons.all()
        XCTAssertEqual(stored.count, 22)

        var questionCount = 0
        var kinds = Set<QuizQuestion.Kind>()
        var lessonsWithQuiz = 0

        for lesson in stored {
            let quiz = try XCTUnwrap(Quiz(lesson: lesson), "\(lesson.title) has no quiz")
            XCTAssertFalse(quiz.questions.isEmpty, lesson.title)
            XCTAssertEqual(quiz.quizLessonID, lesson.id)

            let session = QuizViewModel(quiz: quiz)
            XCTAssertEqual(session.questions.count, quiz.questionCount)
            XCTAssertFalse(session.isReadyToSubmit, "a fresh attempt must not be submittable")
            XCTAssertEqual(session.answeredSummary, "0 of \(quiz.questionCount) answered")

            for question in quiz.questions {
                XCTAssertFalse(question.prompt.isEmpty, "\(lesson.title) has a blank prompt")
                XCTAssertFalse(question.canonicalAnswer.isEmpty, "\(lesson.title) has a blank answer")
                XCTAssertEqual(question.id, quiz.questions.firstIndex(of: question))
                kinds.insert(question.kind)
                // Every question row builds — the view has no window here.
                _ = QuizQuestionRowView(
                    question: question, response: "", outcome: nil, onChange: { _ in })
                // …and the control it offers matches its type.
                XCTAssertEqual(question.isMultipleChoice, question.kind == .boolean)
                if question.kind == .boolean {
                    XCTAssertEqual(question.choices, ["True", "False"])
                } else {
                    XCTAssertTrue(question.choices.isEmpty)
                }
            }

            // The whole sheet builds for every lesson.
            _ = QuizView(session: session)
            lessonsWithQuiz += 1
            questionCount += quiz.questionCount
        }

        XCTAssertEqual(lessonsWithQuiz, 22, "every lesson ships a quiz")
        XCTAssertEqual(questionCount, SeedDataLoader.expectedQuestionCount, "all 67 questions decode")
        XCTAssertEqual(kinds, [.text, .numeric, .boolean], "all three answer types are exercised")
    }

    func testSeededQuestionIdentifiersAreContiguousPerLesson() async throws {
        for lesson in try await lessons.all() {
            let quiz = try XCTUnwrap(Quiz(lesson: lesson))
            XCTAssertEqual(quiz.questions.map(\.id), Array(0..<quiz.questionCount), lesson.title)
        }
    }

    func testLessonWithoutQuizOffersNone() async throws {
        let plain = try await lessons.add(
            Lesson(title: "No quiz", module: "rudiments", sortOrder: 99, quizJSON: nil))
        XCTAssertNil(Quiz(lesson: plain))

        let corrupt = try await lessons.add(
            Lesson(title: "Corrupt quiz", module: "rudiments", sortOrder: 100, quizJSON: "{not json"))
        XCTAssertNil(Quiz(lesson: corrupt), "a malformed blob must not render an empty quiz")
        XCTAssertTrue(QuizQuestion.questions(fromJSON: "{not json").isEmpty)
    }

    // MARK: - Scoring

    func testTextAnswersIgnoreCaseWhitespaceAndTrailingPunctuation() {
        let question = QuizQuestion(
            id: 0, prompt: "Which string is the drone?", kind: .text,
            acceptedAnswers: ["5th string", "fifth string"])

        XCTAssertTrue(question.isCorrect("5th string"))
        XCTAssertTrue(question.isCorrect("  5th String.  "))
        XCTAssertTrue(question.isCorrect("FIFTH STRING"))
        XCTAssertFalse(question.isCorrect("4th string"))
        XCTAssertFalse(question.isCorrect(""))
        XCTAssertFalse(question.isCorrect("   "))
    }

    func testNumericAnswersCompareValuesNotSpelling() {
        let question = QuizQuestion(
            id: 0, prompt: "How many frets?", kind: .numeric, acceptedAnswers: ["22"])

        XCTAssertTrue(question.isCorrect("22"))
        XCTAssertTrue(question.isCorrect(" 22.0 "))
        XCTAssertTrue(question.isCorrect("22."))
        XCTAssertFalse(question.isCorrect("23"))
        XCTAssertFalse(question.isCorrect("twenty-two"))
        XCTAssertFalse(question.isCorrect(""))
    }

    func testBooleanAnswersAreQuestionsWithTwoChoices() {
        let question = QuizQuestion(
            id: 0, prompt: "Does the thumb lead?", kind: .boolean, acceptedAnswers: ["True"])

        XCTAssertEqual(question.choices, ["True", "False"])
        XCTAssertTrue(question.isMultipleChoice)
        XCTAssertTrue(question.isCorrect("True"))
        XCTAssertTrue(question.isCorrect("true"))
        XCTAssertTrue(question.isCorrect("yes"))
        XCTAssertTrue(question.isCorrect("1"))
        XCTAssertFalse(question.isCorrect("False"))
        XCTAssertFalse(question.isCorrect("maybe"))

        let negative = QuizQuestion(
            id: 1, prompt: "Always alternate?", kind: .boolean, acceptedAnswers: ["false"])
        XCTAssertTrue(negative.isCorrect("False"))
        XCTAssertTrue(negative.isCorrect("no"))
        XCTAssertFalse(negative.isCorrect("True"))
    }

    func testUnknownSeedTypeFallsBackToTextSoNothingIsUnanswerable() {
        let question = QuizQuestion(
            id: 0, seed: SeedData.QuizQuestion(question: "Name it", answer: "Banjo", type: "essay"))
        XCTAssertEqual(question.kind, .text)
        XCTAssertTrue(question.isCorrect("banjo"))
    }

    func testAcceptAlternativesAreCorrectAnswers() {
        let question = QuizQuestion(
            id: 0, seed: SeedData.QuizQuestion(
                question: "What is the barre chord called?",
                answer: "F-shape",
                type: "text",
                accept: ["F shape", "F chord"]))

        XCTAssertTrue(question.isCorrect("F-shape"))
        XCTAssertTrue(question.isCorrect("f shape"))
        XCTAssertTrue(question.isCorrect("F chord"))
        XCTAssertFalse(question.isCorrect("G-shape"))
    }

    func testScoreCountsUnansweredQuestionsWrong() {
        let quiz = makeQuiz(count: 5)
        var answers = correctAnswers(in: quiz, count: 3)
        // 4th question answered wrongly, 5th left blank.
        answers[3] = "wrong"
        let score = quiz.score(for: answers)

        XCTAssertEqual(score.correct, 3)
        XCTAssertEqual(score.total, 5)
        XCTAssertEqual(score.percent, 60)
        XCTAssertFalse(score.passed)
    }

    // MARK: - Acceptance criterion 2: 80% threshold

    func testFourOfFiveIsEightyPercentAndPasses() {
        let quiz = makeQuiz(count: 5)
        let score = quiz.score(for: correctAnswers(in: quiz, count: 4))

        XCTAssertEqual(score.fraction, 0.8, accuracy: 1e-12)
        XCTAssertEqual(score.percent, 80)
        XCTAssertTrue(score.passed, "4 of 5 is exactly the 80% gate")
        XCTAssertEqual(score.summary, "4 of 5 correct · 80%")
        XCTAssertFalse(score.isPerfect)
    }

    func testThreeOfFiveFailsTheGate() {
        let quiz = makeQuiz(count: 5)
        let score = quiz.score(for: correctAnswers(in: quiz, count: 3))

        XCTAssertEqual(score.percent, 60)
        XCTAssertFalse(score.passed)
        XCTAssertTrue(score.verdict.hasPrefix("Below 80%"))
    }

    func testEightyPercentBoundaryAcrossQuizSizes() {
        XCTAssertEqual(Quiz.passThreshold, 0.8)
        XCTAssertEqual(Quiz.passPercentValue, 80)

        // 2/3 is 66%, 3/3 is 100%.
        XCTAssertFalse(quizScore(correct: 2, total: 3).passed)
        XCTAssertTrue(quizScore(correct: 3, total: 3).passed)
        // 4/5 passes, 3/5 fails.
        XCTAssertTrue(quizScore(correct: 4, total: 5).passed)
        XCTAssertFalse(quizScore(correct: 3, total: 5).passed)
        // 8/10 is exactly 80%; 7/10 fails.
        XCTAssertTrue(quizScore(correct: 8, total: 10).passed)
        XCTAssertFalse(quizScore(correct: 7, total: 10).passed)
        // An empty quiz can never pass.
        XCTAssertFalse(quizScore(correct: 0, total: 0).passed)
    }

    // MARK: - Submit writes the score and the gate

    func testPassingQuizCompletesTheLessonAndUnlocksTheNextModule() async throws {
        let model = await makeModel()
        XCTAssertTrue(model.select(moduleID: "rudiments"))
        XCTAssertEqual(model.module(id: "rolls")?.isUnlocked, false)

        // Rudiments has 5 lessons; 4 is the 80% gate.
        for position in 1...4 {
            let listing = try XCTUnwrap(model.lessonListings.first { $0.position == position })
            XCTAssertTrue(model.select(lessonID: listing.id))
            XCTAssertTrue(model.startQuiz(), listing.title)

            let session = try XCTUnwrap(model.quiz)
            let expectedQuestions = try await questionCount(of: listing.id)
            XCTAssertEqual(session.questions.count, expectedQuestions)
            answerAllCorrectly(session)

            let score = try await submitted(session)
            XCTAssertTrue(score.passed, score.summary)
            XCTAssertEqual(score.percent, 100)
            XCTAssertNotNil(model.quiz, "the sheet stays open after submitting")

            model.closeQuiz()
            await waitUntil { model.isComplete(lessonID: listing.id) }
        }

        await waitUntil { model.module(id: "rolls")?.isUnlocked == true }
        XCTAssertEqual(model.module(id: "rudiments")?.percentComplete, 80)
        XCTAssertEqual(model.module(id: "rolls")?.status, .available)
    }

    func testPassingQuizWritesCompletionAndAccuracyInOneRow() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        let listing = try XCTUnwrap(model.lessonListings.first)
        model.select(lessonID: listing.id)
        XCTAssertTrue(model.startQuiz())

        let session = try XCTUnwrap(model.quiz)
        // One question wrong on a 3-question lesson is 67% — fails.
        answerAllCorrectly(session)
        let total = session.questions.count
        if total > 1 {
            session.setResponse("definitely wrong", for: session.questions[0].id)
        }
        let failing = try await submitted(session)
        XCTAssertFalse(failing.passed, "\(failing.summary)")

        let rows = try await progressRepository().progress(forLesson: listing.id)
        XCTAssertEqual(rows.count, 1)
        XCTAssertFalse(rows[0].completed)
        XCTAssertEqual(rows[0].bestAccuracy ?? 0, failing.fraction, accuracy: 1e-9)

        // Retake and pass: the same row completes, best accuracy only rises.
        session.retake()
        XCTAssertNil(session.result)
        XCTAssertEqual(session.answeredCount, 0)
        answerAllCorrectly(session)
        let passing = try await submitted(session)
        XCTAssertTrue(passing.passed)

        let merged = try await progressRepository().progress(forLesson: listing.id)
        XCTAssertEqual(merged.count, 1, "retakes merge into the lesson's row")
        XCTAssertTrue(merged[0].completed)
        XCTAssertNotNil(merged[0].completedAt)
        XCTAssertEqual(merged[0].bestAccuracy ?? 0, 1.0, accuracy: 1e-9)
        XCTAssertEqual(session.bestPercent, 100)
    }

    func testFailingQuizLeavesTheLessonOpenForARetake() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        let listing = try XCTUnwrap(model.lessonListings.first)
        model.select(lessonID: listing.id)
        model.startQuiz()
        let session = try XCTUnwrap(model.quiz)

        // 1 of 3 correct = 33% — well below the gate.
        answerAllCorrectly(session)
        for question in session.questions.dropFirst() {
            session.setResponse("nope", for: question.id)
        }
        let score = try await submitted(session)
        XCTAssertEqual(score.correct, 1)
        XCTAssertFalse(score.passed)
        XCTAssertEqual(session.outcome(for: session.questions[0].id), true)
        XCTAssertEqual(session.outcome(for: session.questions[1].id), false)

        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertFalse(model.isComplete(lessonID: listing.id))
        XCTAssertEqual(model.module(id: "rudiments")?.completedLessons, 0)

        // The retake button resets the answers but keeps the best score.
        let stored = try await progressRepository().progress(forLesson: listing.id)
        XCTAssertEqual(stored.first?.bestAccuracy ?? 0, score.fraction, accuracy: 1e-9)
        session.retake()
        XCTAssertTrue(session.responsesAreEmpty)
        XCTAssertEqual(session.bestPercent, score.percent)
    }

    func testSubmitRequiresEveryQuestionToBeAnswered() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        model.select(lessonID: try XCTUnwrap(model.lessonListings.first?.id))
        model.startQuiz()
        let session = try XCTUnwrap(model.quiz)

        XCTAssertFalse(session.isReadyToSubmit)
        let earlyScore = await session.submit()
        XCTAssertNil(earlyScore)
        XCTAssertNil(session.result, "an incomplete attempt must not be scored")
        XCTAssertEqual(session.unansweredCount, session.questions.count)

        // Answer all but one.
        let questions = session.questions
        for question in questions.dropLast() {
            session.setResponse(question.canonicalAnswer, for: question.id)
        }
        XCTAssertFalse(session.isReadyToSubmit)
        XCTAssertEqual(session.answeredSummary,
                       "\(questions.count - 1) of \(questions.count) answered")

        session.setResponse(questions.last!.canonicalAnswer, for: questions.last!.id)
        XCTAssertTrue(session.isReadyToSubmit)
    }

    func testAnswersAreFrozenAfterSubmissionUntilRetake() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        model.select(lessonID: try XCTUnwrap(model.lessonListings.first?.id))
        model.startQuiz()
        let session = try XCTUnwrap(model.quiz)

        answerAllCorrectly(session)
        let first = try await submitted(session)
        let frozen = session.response(for: session.questions[0].id)

        session.setResponse("changed after submit", for: session.questions[0].id)
        XCTAssertEqual(session.response(for: session.questions[0].id), frozen)
        XCTAssertEqual(session.result, first)

        session.retake()
        XCTAssertEqual(session.result, nil)
        XCTAssertEqual(session.response(for: session.questions[0].id), "")
    }

    // MARK: - Acceptance criterion 3: best score persists

    func testBestScoreOnlyImprovesAcrossAttempts() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        let listing = try XCTUnwrap(model.lessonListings.first)
        model.select(lessonID: listing.id)
        model.startQuiz()
        let session = try XCTUnwrap(model.quiz)
        XCTAssertNil(session.bestSummary)

        // First attempt: one wrong (2 of 3 = 67%).
        answerAllCorrectly(session)
        session.setResponse("wrong", for: session.questions[0].id)
        let weak = try await submitted(session)
        XCTAssertEqual(session.bestPercent, weak.percent)

        // Second attempt: perfect — the best rises.
        session.retake()
        answerAllCorrectly(session)
        let strong = try await submitted(session)
        XCTAssertEqual(strong.percent, 100)
        XCTAssertEqual(session.bestPercent, 100)
        XCTAssertEqual(session.bestSummary, "Best score 100%")

        // Third attempt: worse — the stored best must not fall.
        session.retake()
        for question in session.questions {
            session.setResponse("wrong", for: question.id)
        }
        let poor = try await submitted(session)
        XCTAssertEqual(poor.percent, 0)
        XCTAssertEqual(session.bestPercent, 100)

        let stored = try await progressRepository().progress(forLesson: listing.id)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored[0].bestAccuracy ?? 0, 1.0, accuracy: 1e-9)
    }

    func testBestScoreSurvivesRelaunch() async throws {
        // File-backed store, opened and reseeded exactly like BanjomanApp does.
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("ban-02f.3-\(UUID().uuidString)", isDirectory: true)
        let url = AppDatabase.databaseURL(inApplicationSupport: support)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: support) }

        // Launch 1: take the first Rudiments quiz and fail it at 67%.
        let firstStore = try AppDatabase.open(at: url)
        XCTAssertEqual(try SeedDataLoader.bundled().seed(into: firstStore).lessonCount, 22)
        let first = await makeModel(over: firstStore)
        XCTAssertTrue(first.select(moduleID: "rudiments"))
        let target = try XCTUnwrap(first.lessonListings.first)
        XCTAssertTrue(first.select(lessonID: target.id))
        XCTAssertTrue(first.startQuiz())
        let session = try XCTUnwrap(first.quiz)
        answerAllCorrectly(session)
        session.setResponse("wrong", for: session.questions[0].id)
        let score = try await submitted(session)
        XCTAssertEqual(score.percent, 67)
        XCTAssertEqual(session.bestPercent, 67)
        first.stopObserving()

        // Launch 2: a new process over the same file; the score is still there.
        let secondStore = try AppDatabase.open(at: url)
        XCTAssertFalse(try SeedDataLoader.bundled().seed(into: secondStore).inserted)
        let second = await makeModel(over: secondStore)
        XCTAssertTrue(second.select(moduleID: "rudiments"))
        XCTAssertTrue(second.select(lessonID: target.id))
        XCTAssertTrue(second.startQuiz())
        let resumed = try XCTUnwrap(second.quiz)
        await resumed.loadBestScore()
        XCTAssertEqual(resumed.bestPercent, 67, "the best score did not survive relaunch")
        XCTAssertEqual(resumed.bestSummary, "Best score 67%")
        XCTAssertFalse(resumed.hasPassedBefore)
        XCTAssertFalse(second.isComplete(lessonID: target.id))

        // …and a passing retake on the reopened store completes the lesson.
        answerAllCorrectly(resumed)
        let retakeScore = try await submitted(resumed)
        XCTAssertTrue(retakeScore.passed)
        await waitUntil { second.isComplete(lessonID: target.id) }
        XCTAssertEqual(resumed.bestPercent, 100)
    }

    // MARK: - Model wiring

    func testQuizOpensOnlyForTheOpenLessonAndClosesOnNavigation() async throws {
        let model = await makeModel()
        XCTAssertFalse(model.startQuiz(), "no lesson is open")
        XCTAssertNil(model.quiz)

        XCTAssertTrue(model.select(moduleID: "rudiments"))
        let rows = model.lessonListings
        XCTAssertTrue(model.select(lessonID: try XCTUnwrap(rows.first?.id)))
        XCTAssertTrue(model.selectedLessonHasQuiz)
        XCTAssertTrue(model.hasQuiz(lessonID: try XCTUnwrap(rows.first?.id)))
        XCTAssertTrue(model.startQuiz())
        XCTAssertTrue(model.isPresentingQuiz)
        XCTAssertEqual(model.quiz?.lessonTitle, rows.first?.title)

        // Opening another lesson discards the attempt.
        XCTAssertTrue(model.select(lessonID: try XCTUnwrap(rows.dropFirst().first?.id)))
        XCTAssertNil(model.quiz)

        model.startQuiz()
        model.closeQuiz()
        XCTAssertFalse(model.isPresentingQuiz)

        model.startQuiz()
        model.backToLessonList()
        XCTAssertNil(model.quiz, "leaving the detail closes the sheet")

        model.select(lessonID: try XCTUnwrap(rows.first?.id))
        model.startQuiz()
        model.backToModules()
        XCTAssertNil(model.quiz)
    }

    func testQuizWithoutAStoreScoresLocallyAndReportsWhyItCannotSave() async throws {
        let quiz = makeQuiz(count: 4, lessonID: 1)
        let session = QuizViewModel(quiz: quiz, progressRepository: nil)
        answerAllCorrectly(session)

        let score = try await submitted(session)
        XCTAssertTrue(score.passed)
        XCTAssertEqual(session.errorMessage, QuizViewModel.storeUnavailableMessage)
        XCTAssertNil(session.bestPercent, "nothing could be stored")
        await session.loadBestScore()
        XCTAssertNil(session.bestPercent)
    }

    func testQuizViewHoldsNoLocalState() {
        let session = QuizViewModel(quiz: makeQuiz(count: 2))
        let view = QuizView(session: session) {}
        XCTAssertEqual(Mirror(reflecting: view).children.compactMap(\.label), ["session", "onClose"])

        let row = QuizQuestionRowView(
            question: makeQuiz(count: 1).questions[0], response: "", outcome: nil, onChange: { _ in })
        XCTAssertEqual(Mirror(reflecting: row).children.compactMap(\.label),
                       ["question", "response", "outcome", "onChange"])
    }

    // MARK: - Fixtures

    private func makeQuiz(count: Int, lessonID: Int64 = 1) -> Quiz {
        Quiz(
            lessonID: lessonID,
            lessonTitle: "Fixture",
            questions: (0..<count).map { index in
                QuizQuestion(
                    id: index,
                    prompt: "Question \(index + 1)?",
                    kind: .text,
                    acceptedAnswers: ["answer\(index)"])
            })
    }

    private func correctAnswers(in quiz: Quiz, count: Int) -> [Int: String] {
        var responses: [Int: String] = [:]
        for question in quiz.questions.prefix(count) {
            responses[question.id] = question.canonicalAnswer
        }
        return responses
    }

    private func submitted(_ session: QuizViewModel) async throws -> QuizScore {
        let score = await session.submit()
        return try XCTUnwrap(score)
    }

    private func quizScore(correct: Int, total: Int) -> QuizScore {
        QuizScore(correct: correct, total: total)
    }

    private func questionCount(of lessonID: Int64) async throws -> Int {
        let lesson = try await lessons.lesson(id: lessonID)
        return try XCTUnwrap(lesson.flatMap(Quiz.init(lesson:))).questionCount
    }

    // MARK: - Helpers

    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 3,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for ValueObservation to emit", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

// MARK: - Test-only conveniences

private extension Quiz {
    /// `lessons.id` under a name that reads naturally in assertions.
    var quizLessonID: Int64? { lessonID }

    static var passPercentValue: Int { Int((passThreshold * 100).rounded()) }
}

private extension QuizViewModel {
    var responsesAreEmpty: Bool { answeredCount == 0 }
}
