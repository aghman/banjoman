import XCTest
@testable import Banjoman

/// Lessons hub suite for ban-02f.1: the module browser's unlock gating driven
/// through the real repository layer and GRDB `ValueObservation`.
///
/// The acceptance criterion is behavioural — a fresh install shows only
/// Rudiments, and completing 80% of a module opens the next one *immediately* —
/// so these tests write completions and then poll the observing model. Nothing
/// here refreshes or re-reads manually; if the observation did not fire, the
/// `waitUntil` helpers time out and fail.
@MainActor
final class LearningHubTests: XCTestCase {

    private var database: AppDatabase!
    private var lessons: LessonRepository!
    /// Models created by a test, torn down (observations cancelled) afterwards.
    private var models: [LearningViewModel] = []

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        lessons = LessonRepository(database: database)
        // First launch, exactly as BanjomanApp does it.
        try SeedDataLoader.bundled().seed(into: database)
    }

    override func tearDown() {
        for model in models { model.stopObserving() }
        models = []
        lessons = nil
        database = nil
        super.tearDown()
    }

    /// Hub model over the seeded store, already showing its first observation.
    private func makeModel() async -> LearningViewModel {
        let seed = try? SeedDataLoader.bundled().load()
        let viewModel = LearningViewModel(database: database, stages: .curriculum(from: seed))
        models.append(viewModel)
        await waitUntil { viewModel.lessonsQuery.isLoaded && viewModel.progressQuery.isLoaded }
        return viewModel
    }

    /// Lesson ids of one module in `sort_order`, via the repository.
    private func lessonIDs(inModule module: String) async throws -> [Int64] {
        try await lessons.lessons(inModule: module).map { try XCTUnwrap($0.id) }
    }

    // MARK: - Acceptance criterion 1: fresh install

    func testFreshSeededStoreUnlocksOnlyRudiments() async throws {
        let model = await makeModel()
        let modules = model.modules

        XCTAssertEqual(modules.map(\.id), ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(modules.map(\.status), [.available, .locked, .locked, .locked])
        XCTAssertEqual(model.unlockedModules.map(\.id), ["rudiments"])
        XCTAssertEqual(model.lockedModules.map(\.id), ["rolls", "chords", "songs"])
        XCTAssertEqual(model.overallSummary.totalLessons, 22)
        XCTAssertEqual(model.overallSummary.completedLessons, 0)
        XCTAssertEqual(model.module(id: "rudiments")?.totalLessons, 5)
        XCTAssertEqual(model.module(id: "songs")?.lockHint, "Complete 80% of Chords to unlock Songs")
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.isAvailable)
        XCTAssertFalse(model.isLoadingContent)
    }

    func testLockedModulesRejectSelectionAndExplainTheGate() async throws {
        let model = await makeModel()

        XCTAssertFalse(model.select(moduleID: "songs"))
        XCTAssertNil(model.selectedModuleID)
        XCTAssertEqual(model.lockedNotice, "Complete 80% of Chords to unlock Songs")

        XCTAssertTrue(model.select(moduleID: "rudiments"))
        XCTAssertEqual(model.selectedModuleID, "rudiments")
        XCTAssertNil(model.lockedNotice)
        XCTAssertEqual(model.selectedModule?.title, "Rudiments")

        // Rolls is still locked on a fresh install.
        XCTAssertFalse(model.select(moduleID: "rolls"))
        XCTAssertEqual(model.selectedModuleID, "rudiments",
                       "a locked tap must not move the selection")

        model.clearSelection()
        XCTAssertNil(model.selectedModuleID)
        XCTAssertFalse(model.select(moduleID: "not-a-module"))
    }

    func testContinueLearningTargetsTheFirstUnfinishedModule() async throws {
        let model = await makeModel()

        XCTAssertEqual(model.continueModuleID, "rudiments")
        XCTAssertEqual(model.continueLearning()?.id, "rudiments")
        XCTAssertEqual(model.selectedModuleID, "rudiments")
    }

    // MARK: - Acceptance criterion 2: 80% unlocks the next module immediately

    func testCompletingEightyPercentOfRudimentsUnlocksRollsImmediately() async throws {
        let model = await makeModel()
        let ids = try await lessonIDs(inModule: "rudiments")
        XCTAssertEqual(ids.count, 5)

        // Three of five is 60%: still locked.
        for id in ids.prefix(3) {
            try await model.markLessonComplete(id: id)
        }
        await waitUntil { model.module(id: "rudiments")?.percentComplete == 60 }
        XCTAssertEqual(model.module(id: "rudiments")?.status, .inProgress)
        XCTAssertFalse(model.module(id: "rolls")?.isUnlocked ?? true, "60% of Rudiments must not open Rolls")

        // The fourth is 4/5 = exactly the 80% gate. No refresh call follows: the
        // ValueObservation alone moves it.
        try await model.markLessonComplete(id: ids[3])
        await waitUntil { model.module(id: "rolls")?.isUnlocked == true }

        XCTAssertEqual(model.module(id: "rudiments")?.percentComplete, 80)
        XCTAssertEqual(model.module(id: "rudiments")?.clearsGate, true)
        XCTAssertEqual(model.module(id: "rolls")?.status, .available)
        XCTAssertEqual(model.unlockedModules.map(\.id), ["rudiments", "rolls"])
        // Chords still waits on Rolls.
        XCTAssertEqual(model.module(id: "chords")?.isUnlocked, false)
        XCTAssertTrue(model.select(moduleID: "rolls"))
    }

    func testSixLessonModuleNeedsFiveCompletionsToOpenTheNextOne() async throws {
        let model = await makeModel()
        for id in try await lessonIDs(inModule: "rudiments") {
            try await model.markLessonComplete(id: id)
        }
        await waitUntil { model.module(id: "rolls")?.isUnlocked == true }

        let rollIDs = try await lessonIDs(inModule: "rolls")
        XCTAssertEqual(rollIDs.count, 6)
        for id in rollIDs.prefix(4) { try await model.markLessonComplete(id: id) }
        await waitUntil { model.module(id: "rolls")?.percentComplete == 67 }
        XCTAssertEqual(model.module(id: "chords")?.isUnlocked, false, "4 of 6 rolls is 67%, below the gate")

        try await model.markLessonComplete(id: rollIDs[4])
        await waitUntil { model.module(id: "chords")?.isUnlocked == true }
        XCTAssertEqual(model.module(id: "chords")?.status, .available)
        XCTAssertEqual(model.module(id: "songs")?.isUnlocked, false)
    }

    func testCompletingEveryLessonMarksTheModuleComplete() async throws {
        let model = await makeModel()
        for id in try await lessonIDs(inModule: "rudiments") {
            try await model.markLessonComplete(id: id)
        }
        await waitUntil { model.module(id: "rudiments")?.status == .complete }

        XCTAssertEqual(model.module(id: "rudiments")?.percentComplete, 100)
        XCTAssertEqual(model.module(id: "rudiments")?.lessonsRemaining, 0)
        XCTAssertEqual(model.module(id: "rudiments")?.statusHint, "All 5 lessons complete")
        XCTAssertEqual(model.overallSummary.completedLessons, 5)
        // Continue moves to the next actionable module once Rudiments is done.
        XCTAssertEqual(model.continueModuleID, "rolls")
    }

    func testExerciseLevelCompletionCountsTowardItsLesson() async throws {
        let model = await makeModel()
        // Mirrors `ProgressRepository.completedLessonIDs()`: any completed row
        // naming a lesson counts. ban-02f.3's quiz gate writes rows like this one.
        let firstID = try await lessonIDs(inModule: "rudiments")[0]
        let exercise = try await lessons.addExercise(
            Exercise(lessonId: firstID, title: "Head strokes", sortOrder: 1))
        let exerciseId = try XCTUnwrap(exercise.id)

        try await ProgressRepository(database: database)
            .markCompleted(exerciseId: exerciseId, lessonId: firstID)
        await waitUntil { model.completedLessonIDs.contains(firstID) }

        XCTAssertEqual(model.module(id: "rudiments")?.completedLessons, 1)
        XCTAssertEqual(model.module(id: "rudiments")?.percentComplete, 20)
    }

    func testMarkNextLessonCompleteWalksAModuleToItsGate() async throws {
        let model = await makeModel()

        for _ in 0..<3 {
            let next = try await model.markNextLessonComplete(moduleID: "rudiments")
            XCTAssertNotNil(next, "each call completes one more Rudiments lesson")
        }
        await waitUntil { model.module(id: "rudiments")?.percentComplete == 60 }
        XCTAssertEqual(model.module(id: "rolls")?.isUnlocked, false)

        let fourth = try await model.markNextLessonComplete(moduleID: "rudiments")
        XCTAssertNotNil(fourth)
        await waitUntil { model.module(id: "rolls")?.isUnlocked == true }

        // A locked module has nothing to complete, and never gains progress.
        let locked = try await model.markNextLessonComplete(moduleID: "songs")
        XCTAssertNil(locked)
        XCTAssertEqual(model.module(id: "songs")?.completedLessons, 0)
        // A finished module has no next lesson either.
        for _ in 0..<2 { _ = try? await model.markNextLessonComplete(moduleID: "rudiments") }
        XCTAssertEqual(model.module(id: "rudiments")?.completedLessons, 5)
        let exhausted = try await model.markNextLessonComplete(moduleID: "rudiments")
        XCTAssertNil(exhausted)
    }

    func testRepeatingACompletionDoesNotDoubleCountALesson() async throws {
        let model = await makeModel()
        let ids = try await lessonIDs(inModule: "rudiments")

        try await model.markLessonComplete(id: ids[0])
        await waitUntil { model.completedLessonIDs.count == 1 }
        try await model.markLessonComplete(id: ids[0])
        try await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertEqual(model.completedLessonIDs.count, 1)
        XCTAssertEqual(model.module(id: "rudiments")?.completedLessons, 1)
    }

    // MARK: - Hub chrome

    func testHubExposesTheThreeDocumentedTabs() async throws {
        XCTAssertEqual(LearningViewModel.HubTab.allCases.map(\.title),
                       ["Lessons", "Practice Log", "Progress"])
        let model = await makeModel()

        XCTAssertEqual(model.tab, .lessons)
        model.selectTab(.progress)
        XCTAssertEqual(model.tab, .progress)
        model.selectTab(.practiceLog)
        XCTAssertEqual(model.tab, .practiceLog)
    }

    func testEmptyStoreWithoutContentStillRendersThePath() async throws {
        let empty = try AppDatabase.inMemory()
        let fresh = LearningViewModel(database: empty, stages: .fallbackCurriculum)
        defer { fresh.stopObserving() }
        await waitUntil { fresh.lessonsQuery.isLoaded }

        XCTAssertEqual(fresh.modules.map(\.id), ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(fresh.modules.map(\.status), [.available, .locked, .locked, .locked])
        XCTAssertEqual(fresh.overallSummary.totalLessons, 0)
        XCTAssertFalse(fresh.isLoadingContent)
    }

    func testModelWithoutADatabaseFallsBackToTheDocumentedCurriculum() async throws {
        let offline = LearningViewModel(database: nil)
        defer { offline.stopObserving() }

        XCTAssertFalse(offline.isAvailable)
        XCTAssertEqual(offline.errorMessage, LearningViewModel.storeUnavailableMessage)
        XCTAssertEqual(offline.modules.map(\.id), ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(offline.modules.map(\.status), [.available, .locked, .locked, .locked])
        XCTAssertFalse(offline.select(moduleID: "rolls"))

        do {
            _ = try await offline.markLessonComplete(id: 1)
            XCTFail("writing progress without a store must fail")
        } catch let error as LearningViewModelError {
            XCTAssertEqual(error, .storeUnavailable)
        }
    }

    // MARK: - View structure

    /// The hub and browser keep state in the app-owned model, like
    /// `MetronomeView`: a `@State` tab or selection would reset whenever the
    /// learner switches sidebar modules.
    func testViewsHoldNoLocalState() async throws {
        let model = await makeModel()
        let views: [Any] = [LessonsHubView(model: model), ModuleBrowserView(model: model)]
        for view in views {
            let stored = Mirror(reflecting: view).children.compactMap(\.label)
            XCTAssertEqual(stored, ["model"],
                           "\(type(of: view)) must keep its state in the app-owned model")
        }
        let card = ModuleCardView(module: model.modules[0], isSelected: false, isNext: true) {}
        XCTAssertEqual(Mirror(reflecting: card).children.compactMap(\.label),
                       ["module", "isSelected", "isNext", "onSelect"])
    }

    // MARK: - Helpers

    /// Polls `condition` on the main actor, where GRDB observations deliver.
    private func waitUntil(
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let satisfied = await MainActor.run { condition() }
            if satisfied { break }
            if Date() >= deadline {
                XCTFail("timed out waiting for ValueObservation to emit", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
