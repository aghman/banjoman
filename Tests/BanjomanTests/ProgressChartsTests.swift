import XCTest
import AppKit
import SwiftUI
import GRDB
@testable import Banjoman

/// Progress-chart suite for ban-02f.5.
///
/// Acceptance criteria: charts render from seeded practice data, and filters
/// change the series. The series themselves (`accuracySeries`, `tempoSeries`,
/// `weeklyHours`) are what the Swift Charts views plot mark-for-mark, so the
/// seeded-DB tests assert them exactly; a hosted-view test additionally proves
/// `LearningProgressView` (and the `Chart` trees inside it) instantiate and lay
/// out against the real model.
@MainActor
final class ProgressChartsTests: XCTestCase {

    private var database: AppDatabase!
    private var models: [ProgressViewModel] = []
    private var hub: LearningViewModel?

    /// Fixed UTC Gregorian calendar so day/week buckets are deterministic.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// Tue 2023-11-14 22:26:40 UTC.
    private var day0: Date { Date(timeIntervalSince1970: 1_700_000_000) }
    private var day1: Date { day0.addingTimeInterval(86_400) }
    private var day8: Date { day0.addingTimeInterval(8 * 86_400) }

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
    }

    override func tearDown() {
        for model in models { model.stopObserving() }
        models = []
        hub?.stopObserving()
        hub = nil
        database = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    /// Ids written by `seedPractice()`.
    private struct Fixture {
        var rudimentsLessonID: Int64
        var rollsLessonID: Int64
        var basicRollsID: Int64
        var chopsID: Int64
        var foggyDrillID: Int64
        var unlinkedSessionID: Int64
    }

    /// Seeds two modules with lessons and exercises, three sessions spanning
    /// three days (two calendar weeks), and four scored entries:
    ///
    /// | entry | session | exercise (module) | accuracy | tempo |
    /// |-------|---------|-------------------|----------|-------|
    /// | E1    | S1 d0   | Basic rolls (rud) | 0.60     | 60    |
    /// | E2    | S1 d0   | Chops (rud)       | 0.80     | 80    |
    /// | E3    | S2 d1   | Basic rolls (rud) | 0.75     | 70    |
    /// | E4    | S3 d8   | Foggy drill (roll)| 0.40     | 90    |
    ///
    /// S1 3600 s (linked to a rudiments lesson), S2 1800 s (unlinked),
    /// S3 600 s (linked to the rolls lesson).
    @discardableResult
    private func seedPractice() async throws -> Fixture {
        let lessons = LessonRepository(database: database)
        let practise = PractiseRepository(database: database)

        let rud = try await lessons.add(
            Lesson(title: "First Rolls", module: "rudiments", sortOrder: 1))
        let rolls = try await lessons.add(
            Lesson(title: "Foggy Mountain", module: "rolls", sortOrder: 1))
        let basic = try await lessons.addExercise(
            Exercise(lessonId: rud.id, title: "Basic rolls", sortOrder: 1))
        let chops = try await lessons.addExercise(
            Exercise(lessonId: rud.id, title: "Chops", sortOrder: 2))
        let foggy = try await lessons.addExercise(
            Exercise(lessonId: rolls.id, title: "Foggy drill", sortOrder: 1))

        let s1 = try await practise.addSession(
            PractiseSession(date: day0, durationSeconds: 3600, lessonId: rud.id))
        let s2 = try await practise.addSession(
            PractiseSession(date: day1, durationSeconds: 1800))
        let s3 = try await practise.addSession(
            PractiseSession(date: day8, durationSeconds: 600, lessonId: rolls.id))

        try await practise.addEntry(PractiseEntry(
            sessionId: try XCTUnwrap(s1.id), exerciseId: basic.id,
            accuracy: 0.60, tempo: 60, durationSeconds: 300))
        try await practise.addEntry(PractiseEntry(
            sessionId: try XCTUnwrap(s1.id), exerciseId: chops.id,
            accuracy: 0.80, tempo: 80, durationSeconds: 300))
        try await practise.addEntry(PractiseEntry(
            sessionId: try XCTUnwrap(s2.id), exerciseId: basic.id,
            accuracy: 0.75, tempo: 70, durationSeconds: 600))
        try await practise.addEntry(PractiseEntry(
            sessionId: try XCTUnwrap(s3.id), exerciseId: foggy.id,
            accuracy: 0.40, tempo: 90, durationSeconds: 600))

        return Fixture(
            rudimentsLessonID: try XCTUnwrap(rud.id),
            rollsLessonID: try XCTUnwrap(rolls.id),
            basicRollsID: try XCTUnwrap(basic.id),
            chopsID: try XCTUnwrap(chops.id),
            foggyDrillID: try XCTUnwrap(foggy.id),
            unlinkedSessionID: try XCTUnwrap(s2.id))
    }

    /// Builds a model over the shared store and waits for all four
    /// observations to deliver their first values.
    private func makeModel() async -> ProgressViewModel {
        let model = ProgressViewModel(database: database, calendar: calendar)
        models.append(model)
        await waitUntil {
            model.sessionsQuery.isLoaded && model.entriesQuery.isLoaded
                && model.lessonsQuery.isLoaded && model.exercisesQuery.isLoaded
        }
        return model
    }

    // MARK: - AC 1: charts render from seeded practice data

    func testSeededPracticeDataDrivesAllThreeSeries() async throws {
        let fixture = try await seedPractice()
        let model = await makeModel()
        XCTAssertTrue(model.hasStoredPractice)
        XCTAssertTrue(model.hasVisibleData)
        XCTAssertFalse(model.isFiltering)

        // Accuracy: daily means — d0 avg(0.60, 0.80) = 0.70, then 0.75, 0.40.
        let accuracy = model.accuracySeries
        XCTAssertEqual(accuracy.count, 3)
        XCTAssertEqual(accuracy.map(\.attempts), [2, 1, 1])
        XCTAssertEqual(accuracy[0].accuracy, 0.70, accuracy: 1e-9)
        XCTAssertEqual(accuracy[0].day, calendar.startOfDay(for: day0))
        XCTAssertEqual(accuracy[1].accuracy, 0.75, accuracy: 1e-9)
        XCTAssertEqual(accuracy[2].accuracy, 0.40, accuracy: 1e-9)

        // Tempo milestones: chronological, running best, records flagged.
        let tempo = model.tempoSeries
        XCTAssertEqual(tempo.map(\.tempo), [60, 80, 70, 90])
        XCTAssertEqual(tempo.map(\.bestTempo), [60, 80, 80, 90])
        XCTAssertEqual(tempo.map(\.isRecord), [true, true, false, true])
        XCTAssertEqual(tempo.map(\.exerciseTitle),
                       ["Basic rolls", "Chops", "Basic rolls", "Foggy drill"])

        // Weekly hours: two/three weeks (depends on the calendar's week start),
        // totalling all logged time, oldest first, last week = S3's 600 s.
        let weeks = model.weeklyHours
        XCTAssertGreaterThanOrEqual(weeks.count, 2)
        XCTAssertEqual(weeks.map(\.seconds).reduce(0, +), 3600 + 1800 + 600)
        XCTAssertEqual(weeks.last?.seconds, 600)
        XCTAssertEqual(weeks.first?.weekStart,
                       ProgressViewModel.weekStart(for: day0, calendar: calendar))
        XCTAssertEqual(weeks.map(\.weekStart), weeks.map(\.weekStart).sorted())
        XCTAssertEqual(weeks.last?.hours ?? 0, 600.0 / 3600.0, accuracy: 1e-9)

        // Summary chips read the same visible data.
        XCTAssertEqual(model.visibleDurationSeconds, 6000)
        XCTAssertEqual(model.bestVisibleAccuracy ?? 0, 0.80, accuracy: 1e-9)
        XCTAssertEqual(model.bestVisibleTempo, 90)
        XCTAssertEqual(model.filteredSessions.count, 3)
        _ = fixture  // ids exercised by the filter tests below
    }

    func testSeriesUpdateLiveViaValueObservation() async throws {
        // Model first, data second: nothing reloads the model manually.
        let model = await makeModel()
        XCTAssertTrue(model.isLoading == false)
        XCTAssertFalse(model.hasStoredPractice)
        XCTAssertTrue(model.accuracySeries.isEmpty)
        XCTAssertTrue(model.tempoSeries.isEmpty)
        XCTAssertTrue(model.weeklyHours.isEmpty)

        try await seedPractice()

        await waitUntil { model.entriesQuery.value.count == 4 }
        XCTAssertEqual(model.accuracySeries.count, 3,
                       "charts fill from observed inserts without any reload")
        XCTAssertEqual(model.tempoSeries.count, 4)
        XCTAssertFalse(model.weeklyHours.isEmpty)
    }

    // MARK: - AC 2: filters change the series

    func testModuleFilterChangesSeries() async throws {
        try await seedPractice()
        let model = await makeModel()

        model.selectModule("rudiments")
        XCTAssertTrue(model.isFiltering)
        // E1–E3 are rudiments exercises; E4 (Foggy drill) drops out.
        XCTAssertEqual(model.accuracySeries.map(\.attempts), [2, 1])
        XCTAssertEqual(model.tempoSeries.map(\.tempo), [60, 80, 70])
        // Weekly hours: S1 (lesson-linked) + S2 (has a rudiments entry) = 5400.
        XCTAssertEqual(model.filteredSessions.compactMap(\.durationSeconds).sorted(),
                       [1800, 3600])
        XCTAssertEqual(model.visibleDurationSeconds, 5400)

        model.selectModule("rolls")
        // Only the Foggy Mountain week/entry remains.
        XCTAssertEqual(model.accuracySeries.count, 1)
        XCTAssertEqual(model.accuracySeries.first?.accuracy ?? 0, 0.40, accuracy: 1e-9)
        XCTAssertEqual(model.tempoSeries.map(\.tempo), [90])
        XCTAssertEqual(model.visibleDurationSeconds, 600)

        model.resetFilters()
        XCTAssertFalse(model.isFiltering)
        XCTAssertEqual(model.accuracySeries.count, 3,
                       "clearing the filter restores the unfiltered series")
        XCTAssertEqual(model.visibleDurationSeconds, 6000)
    }

    func testExerciseFilterChangesSeries() async throws {
        let fixture = try await seedPractice()
        let model = await makeModel()

        model.selectExercise(fixture.basicRollsID)
        // Basic rolls entries: E1 (d0, alone → 0.60) and E3 (d1, 0.75).
        XCTAssertEqual(model.accuracySeries.map(\.attempts), [1, 1])
        XCTAssertEqual(model.accuracySeries.map(\.accuracy), [0.60, 0.75])
        // Within this exercise both attempts are milestones (60 then 70).
        XCTAssertEqual(model.tempoSeries.map(\.tempo), [60, 70])
        XCTAssertEqual(model.tempoSeries.map(\.isRecord), [true, true])
        // Sessions S1 and S2 contain Basic rolls entries.
        XCTAssertEqual(model.visibleDurationSeconds, 5400)
        XCTAssertEqual(model.bestVisibleTempo, 70)

        model.selectExercise(fixture.foggyDrillID)
        XCTAssertEqual(model.accuracySeries.count, 1)
        XCTAssertEqual(model.visibleDurationSeconds, 600)

        model.selectExercise(nil)
        XCTAssertEqual(model.tempoSeries.count, 4)
    }

    func testSelectModuleDropsIncompatibleExerciseFilter() async throws {
        let fixture = try await seedPractice()
        let model = await makeModel()

        model.selectModule("rudiments")
        model.selectExercise(fixture.basicRollsID)
        XCTAssertEqual(model.moduleFilter, "rudiments")
        XCTAssertEqual(model.exerciseFilter, fixture.basicRollsID)

        // A rudiments exercise cannot survive a switch to the rolls module.
        model.selectModule("rolls")
        XCTAssertEqual(model.moduleFilter, "rolls")
        XCTAssertNil(model.exerciseFilter,
                     "contradictory filters would render nothing; switching drops them")

        // A compatible combination is kept.
        model.selectModule("rudiments")
        model.selectExercise(fixture.chopsID)
        model.selectModule(nil)
        XCTAssertEqual(model.exerciseFilter, fixture.chopsID,
                       "widening back to all modules keeps the exercise")
    }

    func testEmptySeriesForAFilterWithoutData() async throws {
        try await seedPractice()
        let model = await makeModel()

        XCTAssertTrue(model.hasStoredPractice, "the store itself has data")
        model.selectModule("songs")  // a seeded lesson module with no practice
        XCTAssertTrue(model.isFiltering)
        XCTAssertFalse(model.hasVisibleData, "…but this filter matches none of it")
        XCTAssertTrue(model.accuracySeries.isEmpty)
        XCTAssertTrue(model.tempoSeries.isEmpty)
        XCTAssertTrue(model.weeklyHours.isEmpty)
    }

    // MARK: - Filter option lists

    func testModuleAndExerciseOptions() async throws {
        try await seedPractice()
        let model = await makeModel()
        XCTAssertEqual(model.moduleOptions.map(\.id), ["rudiments", "rolls"],
                       "modules with practice data, in curriculum order")
        XCTAssertEqual(model.moduleOptions.map(\.title), ["Rudiments", "Rolls"])
        XCTAssertEqual(model.exerciseOptions.map(\.title),
                       ["Basic rolls", "Chops", "Foggy drill"],
                       "exercises referenced by entries, sorted by title")

        model.selectModule("rudiments")
        XCTAssertEqual(model.exerciseOptions.map(\.title), ["Basic rolls", "Chops"],
                       "exercise menu narrows to the selected module")

        // Defensive naming for ids the exercises table does not know (rows the
        // FK keeps out today, e.g. after a reseed): never a blank label.
        XCTAssertEqual(model.exerciseTitle(for: 9999), "Exercise #9999")
        XCTAssertEqual(model.exerciseTitle(for: nil), "Free practice")
    }

    // MARK: - Series maths, no database

    func testAccuracySeriesDropsEntriesWithoutSession() {
        let orphans = [PractiseEntry(sessionId: 404, accuracy: 0.9)]
        XCTAssertTrue(ProgressViewModel.accuracySeries(
            entries: orphans, sessionsByID: [:], calendar: calendar).isEmpty)
        XCTAssertTrue(ProgressViewModel.tempoSeries(
            entries: orphans, sessionsByID: [:], titleFor: { _ in "x" }).isEmpty)
    }

    func testTempoSeriesOrdersBySessionDateAndTracksRunningBest() throws {
        let early = PractiseSession(id: 1, date: day0, durationSeconds: 300)
        let late = PractiseSession(id: 2, date: day8, durationSeconds: 300)
        let byId: [Int64: PractiseSession] = [1: early, 2: late]
        let entries = [
            PractiseEntry(sessionId: 2, tempo: 100),   // chronologically last
            PractiseEntry(sessionId: 1, tempo: 50),
            PractiseEntry(sessionId: 1, tempo: 55),    // same session: id order
        ]
        let series = ProgressViewModel.tempoSeries(
            entries: entries, sessionsByID: byId, titleFor: { _ in "Drill" })
        XCTAssertEqual(series.map(\.tempo), [50, 55, 100])
        XCTAssertEqual(series.map(\.bestTempo), [50, 55, 100])
        XCTAssertEqual(series.map(\.isRecord), [true, true, true])
    }

    func testWeeklyHoursEmptyAndFill() throws {
        XCTAssertTrue(ProgressViewModel.weeklyHours(sessions: [], calendar: calendar).isEmpty)

        // Sessions three weeks apart: the weeks between read as 0.
        let sessions = [
            PractiseSession(id: 1, date: day0, durationSeconds: 1200),
            PractiseSession(id: 2, date: day0.addingTimeInterval(21 * 86_400), durationSeconds: 600),
        ]
        let weeks = ProgressViewModel.weeklyHours(sessions: sessions, calendar: calendar)
        XCTAssertEqual(weeks.count, 4)
        XCTAssertEqual(weeks.first?.seconds, 1200)
        XCTAssertEqual(weeks.last?.seconds, 600)
        XCTAssertEqual(weeks[1].seconds, 0, "empty weeks are included for rhythm")
        XCTAssertEqual(weeks[2].seconds, 0)
    }

    // MARK: - No-store mode

    func testModelWithoutDatabaseReportsUnavailable() {
        let model = ProgressViewModel(database: nil, calendar: calendar)
        models.append(model)
        XCTAssertFalse(model.isAvailable)
        XCTAssertFalse(model.hasStoredPractice)
        XCTAssertEqual(model.errorMessage, ProgressViewModel.storeUnavailableMessage)
        XCTAssertTrue(model.accuracySeries.isEmpty)
    }

    // MARK: - View wiring

    func testProgressViewKeepsNoState() {
        let model = ProgressViewModel(database: nil, calendar: calendar)
        models.append(model)
        let view = LearningProgressView(model: model)
        // Mirrors the hub rule: state lives in the model, not the view.
        XCTAssertEqual(Mirror(reflecting: view).children.compactMap(\.label), ["model"])
    }

    func testHubOwnsTheProgressModel() async throws {
        let hub = LearningViewModel(database: database)
        self.hub = hub
        await waitUntil { hub.progress.sessionsQuery.isLoaded }

        try await seedPractice()
        await waitUntil { hub.progress.entriesQuery.value.count == 4 }

        hub.selectTab(.progress)
        XCTAssertEqual(hub.tab, .progress)
        XCTAssertFalse(hub.progress.accuracySeries.isEmpty,
                       "the tab the hub renders gets its series from this model")
    }

    // MARK: - Hosted rendering (Swift Charts actually builds)

    /// XCTest memory-checker workaround, copied from the ban-9af.7 precedent:
    /// the hosted window graph stays allocated for the life of the process so
    /// the (crashing) memorygraph walk has nothing to free. This test MUST be
    /// synchronous: an async XCTest method re-entering the run loop with a
    /// hosted window SIGSEGVs XCTWaiter on this host.
    func testProgressViewHostsAndLaysOutWithSeededData() throws {
        final class Box<T> { var value: T? }
        let modelBox = Box<ProgressViewModel>()
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            do {
                try await self.seedPractice()
                modelBox.value = await self.makeModel()
            } catch {
                XCTFail("seeding failed: \(error)")
            }
            done.signal()
        }
        while true {
            if case .success = done.wait(timeout: .now() + 0.01) { break }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        let model = try XCTUnwrap(modelBox.value)
        XCTAssertFalse(model.accuracySeries.isEmpty, "the hosted view renders real series")

        let hosting = NSHostingView(rootView: LearningProgressView(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        let window = NSWindow(contentRect: hosting.frame,
                              styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        Self.retainedHosts.append(contentsOf:
            [window, hosting, model] as [AnyObject])

        pump(for: 0.5)
        XCTAssertFalse(hosting.subviews.isEmpty,
                       "the SwiftUI graph (filters + three Charts) instantiated")
        XCTAssertGreaterThan(hosting.intrinsicContentSize.height, 100,
                             "the charts occupy real vertical space")

        // Now with the filters on: the hosted view survives a module switch.
        let switched = DispatchSemaphore(value: 0)
        Task { @MainActor in
            model.selectModule("rolls")
            switched.signal()
        }
        while true {
            if case .success = switched.wait(timeout: .now() + 0.01) { break }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        pump(for: 0.3)
        XCTAssertEqual(model.tempoSeries.count, 1,
                       "the hosted model switched series after the filter change")
    }

    private static var retainedHosts: [AnyObject] = []

    private func pump(for seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    // MARK: - Helpers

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
