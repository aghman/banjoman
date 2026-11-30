import XCTest
@testable import Banjoman

/// Lesson list + lesson detail behaviour for ban-02f.2, driven through the real
/// repository layer and GRDB `ValueObservation` (the same path the views use).
///
/// Three things are checked here that the acceptance criteria hinge on:
///
/// - all 22 seeded lessons are reachable — 5/6/5/6 rows in module order, and each
///   one opens in the detail view;
/// - "Mark complete" writes a `user_progress` row that *survives relaunch* (the
///   store is reopened from its file URL and the seed runs again, exactly as
///   `BanjomanApp` does on launch);
/// - the write moves the module percentage and, at the 80% gate, unlocks the next
///   module with no manual refresh.
@MainActor
final class LessonDetailTests: XCTestCase {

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

    /// Hub model over the seeded store, with both observations delivered.
    private func makeModel(over database: AppDatabase? = nil) async -> LearningViewModel {
        let store = database ?? self.database
        let model = LearningViewModel(
            database: store,
            stages: .curriculum(from: LearningViewModel.bundledSeedData()))
        models.append(model)
        await waitUntil { model.lessonsQuery.isLoaded && model.progressQuery.isLoaded }
        return model
    }

    // MARK: - All 22 lessons

    func testEverySeededLessonIsListedAndOpens() async throws {
        let model = await makeModel()
        let expected = ["rudiments": 5, "rolls": 6, "chords": 5, "songs": 6]

        var opened = 0
        for (moduleID, count) in expected.sorted(by: { $0.key < $1.key }) {
            // Walk the gate: only unlocked modules have listings, so open the
            // module by completing its predecessor to 80% when needed.
            try await unlock(moduleID, in: model)
            XCTAssertTrue(model.select(moduleID: moduleID), "select(\(moduleID))")
            XCTAssertEqual(model.lessonPane, .lessonList)

            let rows = model.lessonListings
            XCTAssertEqual(rows.count, count, "\(moduleID) row count")
            XCTAssertEqual(rows.map(\.position), Array(1...count), "\(moduleID) positions")
            XCTAssertEqual(rows.map(\.count), Array(repeating: count, count: count))
            XCTAssertTrue(rows.allSatisfy { !$0.title.isEmpty }, "\(moduleID) has an untitled row")
            XCTAssertTrue(rows.allSatisfy(\.hasContent), "\(moduleID) has a lesson with no markdown")

            for row in rows {
                XCTAssertTrue(model.select(lessonID: row.id), "\(row.title) did not open")
                XCTAssertEqual(model.lessonPane, .lessonDetail)
                XCTAssertEqual(model.selectedLesson?.id, row.id)
                XCTAssertFalse(model.selectedLesson?.contentMarkdown?.isEmpty ?? true)
                opened += 1
            }
        }
        XCTAssertEqual(opened, 22, "every lesson in the curriculum opened")
    }

    /// Completes the gating modules so `moduleID` is unlocked.
    private func unlock(_ moduleID: String, in model: LearningViewModel) async throws {
        let order = ["rudiments", "rolls", "chords", "songs"]
        guard let index = order.firstIndex(of: moduleID), index > 0 else { return }
        let progress = ProgressRepository(database: database)
        for gating in order.prefix(index) {
            let ids = try await lessons.lessons(inModule: gating).map { try XCTUnwrap($0.id) }
            let needed = Int((Double(ids.count) * 0.8).rounded(.up))
            for id in ids.prefix(needed) {
                try await progress.markCompleted(lessonId: id)
            }
        }
        await waitUntil { model.module(id: moduleID)?.isUnlocked == true }
    }

    func testRowsFollowSortOrderEvenWhenRowsAreInsertedOutOfOrder() async throws {
        let store = try AppDatabase.inMemory()
        let repository = LessonRepository(database: store)
        for (order, title) in [(3, "Third"), (1, "First"), (2, "Second")] {
            _ = try await repository.add(Lesson(title: title, module: "rudiments", sortOrder: order))
        }
        let model = await makeModel(over: store)
        XCTAssertTrue(model.select(moduleID: "rudiments"))

        XCTAssertEqual(model.lessonListings.map(\.title), ["First", "Second", "Third"])
        XCTAssertEqual(model.lessonListings.map(\.order), [1, 2, 3])
        XCTAssertEqual(model.lessonListings.map(\.position), [1, 2, 3])
    }

    // MARK: - List state

    func testOpeningAModuleShowsItsLessonList() async throws {
        let model = await makeModel()
        XCTAssertEqual(model.lessonPane, .modules)

        XCTAssertTrue(model.select(moduleID: "rudiments"))
        XCTAssertEqual(model.lessonPane, .lessonList)
        XCTAssertEqual(model.lessonCount, 5)
        XCTAssertEqual(model.lessonListings.first?.title, "Parts of the Banjo")
        XCTAssertEqual(model.lessonListings.first?.positionLabel, "Lesson 1 of 5")
        XCTAssertEqual(model.lessonListings.first?.summary, "Lesson 1 of 5 · 5 min · not started")
        XCTAssertEqual(model.nextIncompleteListing?.position, 1)

        model.backToModules()
        XCTAssertNil(model.selectedModuleID)
        XCTAssertEqual(model.lessonPane, .modules)
    }

    func testLockedModulesExposeNoLessons() async throws {
        let model = await makeModel()
        // Songs is gated behind Chords on a fresh install.
        XCTAssertFalse(model.select(moduleID: "songs"))
        XCTAssertTrue(model.lessonListings(moduleID: "songs").isEmpty)
        XCTAssertEqual(model.lessonPane, .modules)

        let songLesson = try await lessons.lessons(inModule: "songs").first
        let songLessonID = try XCTUnwrap(songLesson?.id)
        // Even with Rudiments open, a locked module's lesson cannot be selected.
        model.select(moduleID: "rudiments")
        XCTAssertFalse(model.select(lessonID: songLessonID))
        XCTAssertNil(model.selectedLessonID)
    }

    func testSelectingAnUnknownLessonIsRejected() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        XCTAssertFalse(model.select(lessonID: 99_999))
        XCTAssertNil(model.selectedListing)
    }

    func testChangingModulesClosesTheOpenLesson() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        let rudimentsLesson = try XCTUnwrap(model.lessonListings.first?.id)
        model.select(lessonID: rudimentsLesson)
        XCTAssertEqual(model.lessonPane, .lessonDetail)

        try await unlock("rolls", in: model)
        XCTAssertTrue(model.select(moduleID: "rolls"))
        XCTAssertNil(model.selectedLessonID)
        XCTAssertEqual(model.lessonPane, .lessonList)
        XCTAssertEqual(model.selectedModule?.title, "Rolls")
    }

    func testBackFromTheDetailKeepsTheModuleOpen() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        model.select(lessonID: try XCTUnwrap(model.lessonListings.first?.id))
        model.backToLessonList()
        XCTAssertNil(model.selectedLessonID)
        XCTAssertEqual(model.selectedModuleID, "rudiments")
        XCTAssertEqual(model.lessonPane, .lessonList)
    }

    // MARK: - Next / previous navigation

    func testNextAndPreviousWalkTheModuleOrder() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        let titles = model.lessonListings.map(\.title)
        XCTAssertEqual(titles.count, 5)

        // First lesson: no previous, next is the second.
        XCTAssertTrue(model.select(lessonID: try XCTUnwrap(model.lessonListings.first?.id)))
        XCTAssertNil(model.previousListing)
        XCTAssertEqual(model.nextListing?.position, 2)

        let advanced = try XCTUnwrap(model.goToNextLesson())
        XCTAssertEqual(advanced.title, titles[1])
        XCTAssertEqual(model.selectedListing?.title, titles[1])
        XCTAssertEqual(model.previousListing?.title, titles[0])

        XCTAssertNotNil(model.goToPreviousLesson())
        XCTAssertEqual(model.selectedListing?.title, titles[0])

        // Walk to the end: the last lesson has no next.
        for _ in 0..<4 { model.goToNextLesson() }
        XCTAssertEqual(model.selectedListing?.title, titles[4])
        XCTAssertEqual(model.selectedListing?.positionLabel, "Lesson 5 of 5")
        XCTAssertNil(model.nextListing)
        XCTAssertNil(model.goToNextLesson())
    }

    // MARK: - Mark complete → user_progress

    func testMarkCompleteWritesAProgressRowAndUpdatesModuleProgress() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        let listing = try XCTUnwrap(model.lessonListings.first)
        XCTAssertFalse(model.isComplete(lessonID: listing.id))

        let outcome = await model.complete(lessonID: listing.id)
        XCTAssertTrue(outcome)
        XCTAssertNil(model.progressWriteError)

        // The row exists in the database, not only in the model.
        let rows = try await ProgressRepository(database: database).progress(forLesson: listing.id)
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows[0].completed)
        XCTAssertEqual(rows[0].lessonId, listing.id)
        XCTAssertNotNil(rows[0].completedAt)
        XCTAssertFalse(model.isSavingProgress)

        // …and the observed state follows: list row, module %, hub summary.
        await waitUntil { model.isComplete(lessonID: listing.id) }
        XCTAssertEqual(model.lessonListings.first?.isCompleted, true)
        XCTAssertEqual(model.module(id: "rudiments")?.completedLessons, 1)
        XCTAssertEqual(model.module(id: "rudiments")?.percentComplete, 20)
        XCTAssertEqual(model.module(id: "rudiments")?.status, .inProgress)
        XCTAssertEqual(model.overallSummary.completedLessons, 1)
        XCTAssertEqual(model.nextIncompleteListing?.position, 2)
    }

    func testCompletingTheSameLessonTwiceKeepsOneRowAndOneCompletion() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        let id = try XCTUnwrap(model.lessonListings.first?.id)

        await model.complete(lessonID: id)
        await waitUntil { model.isComplete(lessonID: id) }
        await model.complete(lessonID: id)
        try await Task.sleep(nanoseconds: 150_000_000)

        let rows = try await ProgressRepository(database: database).progress(forLesson: id)
        XCTAssertEqual(rows.count, 1, "the completion merges into the existing row")
        XCTAssertEqual(model.completedLessonIDs, [id])
        XCTAssertEqual(model.module(id: "rudiments")?.completedLessons, 1)
    }

    /// The gate itself, driven only through the lesson detail's action: four of
    /// five Rudiments lessons is 80%, which opens Rolls without any refresh call.
    func testCompletingLessonsThroughTheDetailViewUnlocksTheNextModule() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")

        for position in 1...4 {
            let listing = try XCTUnwrap(model.lessonListings.first { $0.position == position })
            await model.complete(lessonID: listing.id)
        }
        await waitUntil { model.module(id: "rolls")?.isUnlocked == true }

        XCTAssertEqual(model.module(id: "rudiments")?.percentComplete, 80)
        XCTAssertEqual(model.module(id: "rolls")?.status, .available)
        XCTAssertTrue(model.select(moduleID: "rolls"))
        XCTAssertEqual(model.lessonListings.count, 6)

        // The fifth lesson finishes the module.
        let last = try XCTUnwrap(model.lessonListings(moduleID: "rudiments").first { !$0.isCompleted })
        await model.complete(lessonID: last.id)
        await waitUntil { model.module(id: "rudiments")?.status == .complete }
        XCTAssertEqual(model.module(id: "rudiments")?.percentComplete, 100)
    }

    func testMarkCompleteForAMissingLessonReportsWhy() async throws {
        let model = await makeModel()
        let ok = await model.complete(lessonID: 98_765)
        XCTAssertFalse(ok)
        XCTAssertEqual(model.progressWriteError,
                       "That lesson is not in the library, so it could not be marked complete.")
    }

    func testMarkCompleteWithoutAStoreReportsTheFailure() async throws {
        let offline = LearningViewModel(database: nil)
        defer { offline.stopObserving() }
        // No store, so there is no lesson row either; the write must fail loudly.
        let ok = await offline.complete(lessonID: 1)
        XCTAssertFalse(ok)
        XCTAssertNotNil(offline.progressWriteError)
    }

    func testWritingThroughTheModelWithoutAStoreStillThrows() async throws {
        let offline = LearningViewModel(database: nil)
        defer { offline.stopObserving() }
        do {
            _ = try await offline.markLessonComplete(id: 1)
            XCTFail("expected storeUnavailable")
        } catch let error as LearningViewModelError {
            XCTAssertEqual(error, .storeUnavailable)
        }
    }

    // MARK: - Acceptance criterion: survives relaunch

    func testMarkingCompleteSurvivesRelaunchAndStillDrivesProgress() async throws {
        // A file-backed store, like the one BanjomanApp opens at launch.
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("ban-02f.2-\(UUID().uuidString)", isDirectory: true)
        let url = AppDatabase.databaseURL(inApplicationSupport: support)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: support) }

        // Launch 1: open the file store, seed it, complete one lesson.
        let firstStore = try AppDatabase.open(at: url)
        let seeded = try SeedDataLoader.bundled().seed(into: firstStore)
        XCTAssertEqual(seeded.lessonCount, 22)
        let first = await makeModel(over: firstStore)
        XCTAssertTrue(first.select(moduleID: "rudiments"))
        let target = try XCTUnwrap(first.lessonListings.first)
        let completed = await first.complete(lessonID: target.id)
        XCTAssertTrue(completed)
        await waitUntil { first.module(id: "rudiments")?.percentComplete == 20 }
        first.stopObserving()

        // Launch 2: a new process over the same file, seed called again.
        let secondStore = try AppDatabase.open(at: url)
        let reseed = try SeedDataLoader.bundled().seed(into: secondStore)
        XCTAssertFalse(reseed.inserted, "relaunch must not re-insert the curriculum")
        XCTAssertEqual(reseed.lessonCount, 22)

        let second = await makeModel(over: secondStore)
        XCTAssertTrue(second.completedLessonIDs.contains(target.id),
                      "the completion did not survive relaunch")
        XCTAssertTrue(second.select(moduleID: "rudiments"))
        let row = try XCTUnwrap(second.lessonListings.first { $0.id == target.id })
        XCTAssertTrue(row.isCompleted)
        XCTAssertEqual(row.summary, "Lesson 1 of 5 · 5 min · completed")
        XCTAssertEqual(second.module(id: "rudiments")?.percentComplete, 20)
        XCTAssertEqual(second.module(id: "rolls")?.isUnlocked, false)

        // One more through the reopened store: the gate still moves.
        for position in 2...4 {
            let listing = try XCTUnwrap(second.lessonListings.first { $0.position == position })
            await second.complete(lessonID: listing.id)
        }
        await waitUntil { second.module(id: "rolls")?.isUnlocked == true }
        XCTAssertEqual(second.module(id: "rudiments")?.percentComplete, 80)
    }

    // MARK: - Rows and views

    func testLessonWithoutContentIsListedButFlagged() async throws {
        let store = try AppDatabase.inMemory()
        _ = try await LessonRepository(database: store)
            .add(Lesson(title: "Stub lesson", module: "rudiments", sortOrder: 1))
        let model = await makeModel(over: store)
        model.select(moduleID: "rudiments")

        let row = try XCTUnwrap(model.lessonListings.first)
        XCTAssertFalse(row.hasContent)
        XCTAssertNil(row.timeLabel)
        XCTAssertEqual(row.summary, "Lesson 1 of 1 · no content yet")
    }

    func testListingsIgnoreRowsWithoutAnId() {
        let rows = LessonListing.listings(
            for: [Lesson(id: nil, title: "Stored", module: "rudiments", sortOrder: 1)],
            completed: [])
        XCTAssertTrue(rows.isEmpty, "an unstored lesson cannot be opened or completed")
    }

    /// House convention (ban-02f.1): hub views keep their state in the app-owned
    /// model, so the lesson stays open across sidebar switches.
    func testLessonViewsHoldNoLocalState() async throws {
        let model = await makeModel()
        model.select(moduleID: "rudiments")
        for view: Any in [LessonListView(model: model), LessonDetailView(model: model)] {
            XCTAssertEqual(Mirror(reflecting: view).children.compactMap(\.label), ["model"],
                           "\(type(of: view)) must keep its state in the app-owned model")
        }
        let row = LessonRowView(listing: model.lessonListings[0], isUpNext: true) {}
        XCTAssertEqual(Mirror(reflecting: row).children.compactMap(\.label),
                       ["listing", "isUpNext", "onSelect"])
    }

    /// The views render off the model, so constructing them for all 22 lessons
    /// exercises the markdown plumbing without a window.
    func testContentViewsBuildForEverySeededLesson() async throws {
        let model = await makeModel()
        try await unlock("songs", in: model)

        var built = 0
        for moduleID in ["rudiments", "rolls", "chords", "songs"] {
            guard model.select(moduleID: moduleID) else { continue }
            for row in model.lessonListings where model.select(lessonID: row.id) {
                let lesson = try XCTUnwrap(model.selectedLesson)
                let document = MarkdownDocument(markdown: lesson.contentMarkdown ?? "")
                _ = LessonListView(model: model)
                _ = LessonDetailView(model: model)
                _ = MarkdownContentView(document: document)
                XCTAssertFalse(document.blocks.isEmpty, row.title)
                built += 1
            }
        }
        XCTAssertEqual(built, 22)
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
