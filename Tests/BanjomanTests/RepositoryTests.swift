import XCTest
import GRDB
@testable import Banjoman

/// Covers the repository layer (`LessonRepository`, `SongRepository`,
/// `ProgressRepository`) and the `ObservableQuery` view-model store that wires
/// GRDB `ValueObservation` to `@Observable` state on the main actor.
final class RepositoryTests: XCTestCase {

    private var database: AppDatabase!

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
    }

    override func tearDownWithError() throws {
        database = nil
    }

    // MARK: - Lessons

    func testAddingLessonGeneratesIDAndReturnsStoredRecord() async throws {
        let repository = LessonRepository(database: database)

        let stored = try await repository.add(
            Lesson(title: "The Forward Roll", module: "rolls", sortOrder: 2))

        let id = try XCTUnwrap(stored.id)
        let reloaded = try await repository.lesson(id: id)
        XCTAssertEqual(reloaded?.title, "The Forward Roll")
        XCTAssertEqual(reloaded?.module, "rolls")
    }

    func testLessonsSortByModuleThenSortOrder() async throws {
        let repository = LessonRepository(database: database)
        try await repository.add(Lesson(title: "Rolls 2", module: "rolls", sortOrder: 2))
        try await repository.add(Lesson(title: "Chords 1", module: "chords", sortOrder: 1))
        try await repository.add(Lesson(title: "Rolls 1", module: "rolls", sortOrder: 1))

        let lessons = try await repository.all()
        XCTAssertEqual(lessons.map(\.title), ["Chords 1", "Rolls 1", "Rolls 2"])
    }

    func testLessonsInModulesFollowTheCallersModuleOrder() async throws {
        let repository = LessonRepository(database: database)
        try await repository.add(Lesson(title: "Chords 1", module: "chords", sortOrder: 1))
        try await repository.add(Lesson(title: "Rudiment 2", module: "rudiments", sortOrder: 2))
        try await repository.add(Lesson(title: "Rudiment 1", module: "rudiments", sortOrder: 1))

        let lessons = try await repository.lessons(inModules: ["rudiments", "chords", "missing"])
        XCTAssertEqual(lessons.map(\.title), ["Rudiment 1", "Rudiment 2", "Chords 1"])
    }

    func testSavingLessonUpdatesTheExistingRow() async throws {
        let repository = LessonRepository(database: database)
        var lesson = try await repository.add(
            Lesson(title: "Draft", module: "rudiments", sortOrder: 1))
        lesson.title = "Forward Roll"

        try await repository.save(lesson)

        let count = try await repository.count()
        XCTAssertEqual(count, 1)
        let id = try XCTUnwrap(lesson.id)
        let reloaded = try await repository.lesson(id: id)
        XCTAssertEqual(reloaded?.title, "Forward Roll")
    }

    func testModuleIDsAreDistinctAndSorted() async throws {
        let repository = LessonRepository(database: database)
        try await repository.add(Lesson(title: "A", module: "rolls", sortOrder: 1))
        try await repository.add(Lesson(title: "B", module: "rolls", sortOrder: 2))
        try await repository.add(Lesson(title: "C", module: "chords", sortOrder: 1))

        let modules = try await repository.moduleIDs()
        let count = try await repository.count()
        XCTAssertEqual(modules, ["chords", "rolls"])
        XCTAssertEqual(count, 3)
    }

    func testExercisesAreScopedToTheirLessonAndOrdered() async throws {
        let repository = LessonRepository(database: database)
        let lesson = try await repository.add(
            Lesson(title: "Rolls", module: "rolls", sortOrder: 1))
        let other = try await repository.add(
            Lesson(title: "Chords", module: "chords", sortOrder: 1))
        let lessonId = try XCTUnwrap(lesson.id)
        let otherId = try XCTUnwrap(other.id)

        try await repository.addExercise(
            Exercise(lessonId: lessonId, title: "Second", sortOrder: 2))
        try await repository.addExercise(
            Exercise(lessonId: lessonId, title: "First", sortOrder: 1))
        try await repository.addExercise(
            Exercise(lessonId: otherId, title: "Elsewhere", sortOrder: 1))

        let exercises = try await repository.exercises(inLesson: lessonId)
        XCTAssertEqual(exercises.map(\.title), ["First", "Second"])
    }

    func testDeletingLessonCascadesExercises() async throws {
        let repository = LessonRepository(database: database)
        let lesson = try await repository.add(
            Lesson(title: "Rolls", module: "rolls", sortOrder: 1))
        let lessonId = try XCTUnwrap(lesson.id)
        try await repository.addExercise(Exercise(lessonId: lessonId, title: "Ex", sortOrder: 1))

        let deleted = try await repository.delete(id: lessonId)
        let count = try await repository.count()
        let remaining = try await repository.exercises(inLesson: lessonId)
        let deletedAgain = try await repository.delete(id: lessonId)

        XCTAssertTrue(deleted)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertFalse(deletedAgain)
    }

    // MARK: - Songs

    func testSongsSortByTitleCaseInsensitively() async throws {
        let repository = SongRepository(database: database)
        try await repository.add(Song(title: "cripple creek"))
        try await repository.add(Song(title: "Arkansas Traveler"))
        try await repository.add(Song(title: "Banjo in the Hollow"))

        let titles = try await repository.all().map(\.title)
        XCTAssertEqual(titles, ["Arkansas Traveler", "Banjo in the Hollow", "cripple creek"])
    }

    func testMarkPlayedStampsLastPlayedAt() async throws {
        let repository = SongRepository(database: database)
        let song = try await repository.add(Song(title: "Cripple Creek"))
        let id = try XCTUnwrap(song.id)
        let played = Date(timeIntervalSince1970: 1_700_000_000)

        let stamped = try await repository.markPlayed(id: id, at: played)
        let reloaded = try await repository.song(id: id)
        let recent = try await repository.recentlyPlayed()
        let stampedMissing = try await repository.markPlayed(id: 9_999)

        XCTAssertTrue(stamped)
        XCTAssertEqual(reloaded?.lastPlayedAt, played)
        XCTAssertEqual(recent.map(\.title), ["Cripple Creek"])
        XCTAssertFalse(stampedMissing)
    }

    func testSavingSongUpdatesInsteadOfDuplicating() async throws {
        let repository = SongRepository(database: database)
        var song = try await repository.add(Song(title: "Draft"))
        song.title = "Cripple Creek"

        try await repository.save(song)

        let count = try await repository.count()
        let id = try XCTUnwrap(song.id)
        let reloaded = try await repository.song(id: id)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(reloaded?.title, "Cripple Creek")
    }

    // MARK: - Progress

    func testRecordResultKeepsTheBestAccuracyAndTempo() async throws {
        let lessons = LessonRepository(database: database)
        let lesson = try await lessons.add(
            Lesson(title: "Rolls", module: "rolls", sortOrder: 1))
        let lessonId = try XCTUnwrap(lesson.id)
        let exercise = try await lessons.addExercise(
            Exercise(lessonId: lessonId, title: "Ex", sortOrder: 1))
        let exerciseId = try XCTUnwrap(exercise.id)
        let progress = ProgressRepository(database: database)

        try await progress.recordResult(
            exerciseId: exerciseId, lessonId: lessonId, accuracy: 0.62, tempo: 72)
        try await progress.recordResult(
            exerciseId: exerciseId, lessonId: lessonId, accuracy: 0.48, tempo: 90)

        let rows = try await progress.progress(forLesson: lessonId)
        XCTAssertEqual(rows.count, 1, "attempts must merge into one row")
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.bestAccuracy ?? 0, 0.62, accuracy: 0.0001)
        XCTAssertEqual(row.bestTempo ?? 0, 90, accuracy: 0.0001)
        XCTAssertFalse(row.completed)
    }

    func testMarkCompletedSurvivesLaterPractice() async throws {
        let repository = ProgressRepository(database: database)
        let lessons = LessonRepository(database: database)
        let lesson = try await lessons.add(Lesson(title: "Rolls", module: "rolls", sortOrder: 1))
        let lessonId = try XCTUnwrap(lesson.id)
        let completedAt = Date(timeIntervalSince1970: 1_700_000_000)

        try await repository.markCompleted(lessonId: lessonId, at: completedAt)
        try await repository.recordResult(lessonId: lessonId, accuracy: 0.9, tempo: 100)

        let rows = try await repository.progress(forLesson: lessonId)
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertTrue(row.completed)
        XCTAssertEqual(row.completedAt, completedAt)
        XCTAssertEqual(row.bestAccuracy ?? 0, 0.9, accuracy: 0.0001)

        let completedIDs = try await repository.completedLessonIDs()
        XCTAssertTrue(completedIDs.contains(lessonId))
    }

    func testCompletionSummaryCountsDistinctCompletedLessons() async throws {
        let lessons = LessonRepository(database: database)
        let progress = ProgressRepository(database: database)
        let firstLesson = try await lessons.add(
            Lesson(title: "A", module: "rudiments", sortOrder: 1))
        let secondLesson = try await lessons.add(
            Lesson(title: "B", module: "rudiments", sortOrder: 2))
        let first = try XCTUnwrap(firstLesson.id)
        let second = try XCTUnwrap(secondLesson.id)
        try await lessons.add(Lesson(title: "C", module: "rolls", sortOrder: 1))

        var summary = try await progress.completionSummary()
        XCTAssertEqual(summary, CompletionSummary(totalLessons: 3, completedLessons: 0))
        XCTAssertEqual(summary.fraction, 0)
        XCTAssertFalse(summary.isComplete())

        try await progress.markCompleted(lessonId: first)
        try await progress.markCompleted(lessonId: first)
        try await progress.markCompleted(lessonId: second)

        summary = try await progress.completionSummary()
        XCTAssertEqual(summary, CompletionSummary(totalLessons: 3, completedLessons: 2))
        XCTAssertEqual(summary.fraction, 2.0 / 3.0, accuracy: 0.0001)
        // 2 of 3 is below the default 80% module gate, above a 60% one.
        XCTAssertFalse(summary.isComplete())
        XCTAssertTrue(summary.isComplete(threshold: 0.6))
    }

    // MARK: - ValueObservation wiring (acceptance criteria)

    /// ban-elq.3 acceptance: inserting a lesson from a test updates an
    /// observing view model without manual refresh.
    @MainActor
    func testInsertingLessonUpdatesObservingModelWithoutRefresh() async throws {
        let repository = LessonRepository(database: database)
        let model = ObservableQuery<[Lesson]>([])
        model.start(repository.observeAll(), in: database.dbQueue)

        await waitUntil { model.isLoaded }
        XCTAssertEqual(model.value, [])
        XCTAssertNil(model.error)
        XCTAssertTrue(model.isObserving)

        let stored = try await repository.add(
            Lesson(title: "The Forward Roll", module: "rolls", sortOrder: 1))

        await waitUntil { model.value.count == 1 }
        XCTAssertEqual(model.value.map(\.title), ["The Forward Roll"])
        XCTAssertEqual(model.value.first?.id, stored.id)

        model.stop()
        XCTAssertFalse(model.isObserving)
    }

    @MainActor
    func testModuleObservationOnlySeesItsOwnLessons() async throws {
        let repository = LessonRepository(database: database)
        let model = ObservableQuery<[Lesson]>([])
        model.start(repository.observeLessons(inModule: "rolls"), in: database.dbQueue)
        await waitUntil { model.isLoaded }

        try await repository.add(Lesson(title: "Chord", module: "chords", sortOrder: 1))
        try await repository.add(Lesson(title: "Roll", module: "rolls", sortOrder: 1))

        await waitUntil { !model.value.isEmpty }
        XCTAssertEqual(model.value.map(\.title), ["Roll"])
        model.stop()
    }

    @MainActor
    func testSongInsertUpdatesObservingModel() async throws {
        let repository = SongRepository(database: database)
        let model = ObservableQuery<[Song]>([])
        model.start(repository.observeAll(), in: database.dbQueue)
        await waitUntil { model.isLoaded }

        try await repository.add(Song(title: "Cripple Creek"))

        await waitUntil { model.value.count == 1 }
        XCTAssertEqual(model.value.map(\.title), ["Cripple Creek"])
        model.stop()
    }

    @MainActor
    func testStoppingObservationStopsDeliveringUpdates() async throws {
        let repository = LessonRepository(database: database)
        let model = ObservableQuery<Int>(0)
        model.start(repository.observeCount(), in: database.dbQueue)
        await waitUntil { model.isLoaded }

        try await repository.add(Lesson(title: "One", module: "rolls", sortOrder: 1))
        await waitUntil { model.value == 1 }

        model.stop()
        try await repository.add(Lesson(title: "Two", module: "rolls", sortOrder: 2))
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(model.value, 1, "stopped observation must not deliver")
    }

    // MARK: - Helpers

    /// Polls `condition` (on the main actor, where observations deliver) until
    /// it holds or `timeout` elapses.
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
