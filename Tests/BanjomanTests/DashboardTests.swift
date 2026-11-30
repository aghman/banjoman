import XCTest
import GRDB
@testable import Banjoman

/// Dashboard suite for ban-47e.1.
///
/// The acceptance criterion is behavioural: every number the cards show must
/// match what is actually stored in the practice log and the library. Each
/// test therefore seeds rows through the same repositories the writer modules
/// use, then asserts the derived dashboard values against expected results
/// computed by hand from that seeded data — never against the model's own
/// arithmetic. Reactivity is asserted the same way as the other suites: after
/// `makeModel()` nothing refreshes the model; only the observations may change
/// what it reports.
///
/// The model runs on a fixed clock (Wed 2025-11-26 12:00 UTC) and a fixed
/// Gregorian/UTC calendar, so week and day bucketing are deterministic on any
/// machine.
@MainActor
final class DashboardTests: XCTestCase {

    private var database: AppDatabase!
    private var models: [DashboardViewModel] = []

    /// Fixed "now": Wednesday 2025-11-26 12:00:00 UTC.
    private let referenceDate = Date(timeIntervalSince1970: 1_764_158_400)
    /// Gregorian calendar with a UTC timezone: weeks start Sunday
    /// (2025-11-23), days start at UTC midnight.
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// `referenceDate` minus `days`, keeping 12:00 UTC — midday avoids any
    /// boundary at the start or end of a day.
    private func daysAgo(_ days: Int) -> Date {
        referenceDate.addingTimeInterval(TimeInterval(-days * 86_400))
    }

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
    }

    override func tearDown() {
        for model in models { model.stopObserving() }
        models = []
        database = nil
        super.tearDown()
    }

    /// A dashboard model over the test store with every observation loaded.
    private func makeModel(stages: [LearningStage] = .fallbackCurriculum) async -> DashboardViewModel {
        let model = DashboardViewModel(
            database: database,
            stages: stages,
            calendar: utc,
            now: { [referenceDate] in referenceDate })
        models.append(model)
        await waitUntil { model.sessionsQuery.isLoaded && model.entriesQuery.isLoaded
            && model.recentSongsQuery.isLoaded && model.lessonsQuery.isLoaded
            && model.progressQuery.isLoaded }
        return model
    }

    // MARK: - Acceptance criterion: dashboard numbers match stored data

    func testDashboardNumbersMatchPracticeLogAndLibrary() async throws {
        let practise = PractiseRepository(database: database)
        let songs = SongRepository(database: database)
        let lessons = LessonRepository(database: database)
        let progress = ProgressRepository(database: database)

        // Practice log: four in-week sessions (Wed 1800 s, Tue 600 s,
        // Mon 900 s, Sun nil → 0) and two out-of-week ones (Fri 11-21 = 5000 s,
        // Mon 11-17 = 3600 s; their sum is 8600 s).
        let wed = try await practise.addSession(
            PractiseSession(date: daysAgo(0), durationSeconds: 1_800))
        let mon = try await practise.addSession(
            PractiseSession(date: daysAgo(2), durationSeconds: 900))
        try await practise.addSession(
            PractiseSession(date: daysAgo(3), durationSeconds: nil))   // Sun, in-week
        try await practise.addSession(
            PractiseSession(date: daysAgo(1), durationSeconds: 600))   // Tue, streak
        try await practise.addSession(PractiseSession(date: daysAgo(5), durationSeconds: 5_000))
        try await practise.addSession(PractiseSession(date: daysAgo(9), durationSeconds: 3_600))

        // Scored entries: Wed 0.9 & 0.7 (mean 0.8), Mon 0.5, Fri 1.0.
        try await practise.addEntry(PractiseEntry(sessionId: try XCTUnwrap(wed.id), accuracy: 0.9))
        try await practise.addEntry(PractiseEntry(sessionId: try XCTUnwrap(wed.id), accuracy: 0.7))
        try await practise.addEntry(PractiseEntry(sessionId: try XCTUnwrap(mon.id), accuracy: 0.5))

        // Library: six imports with distinct timestamps.
        let titles = [
            "Cripple Creek": 0,          // newest
            "Old Joe Clark": 3_600,      // -1 h
            "Boil the Cabbage Down": 2 * 86_400,
            "Shady Grove": 3 * 86_400,
            "Fireball Mail": 10 * 86_400,
            "Sailor's Hornpipe": 30 * 86_400,
        ]
        for (title, age) in titles {
            try await songs.add(Song(
                title: title,
                filePath: title.lowercased().replacingOccurrences(of: " ", with: "-") + ".mid",
                fileFormat: "mid",
                importedAt: referenceDate.addingTimeInterval(TimeInterval(-age))))
        }

        // Learning content: rudiments (3 lessons) and rolls (2); two rudiments
        // lessons complete → 2/3 = 67% < 80%, so Rolls stays locked.
        var rudiments: [Lesson] = []
        for (index, title) in ["Thumb Roll Basics", "Finger Picks", "First Roll"].enumerated() {
            rudiments.append(try await lessons.add(Lesson(
                title: title, module: "rudiments", sortOrder: index + 1, estMinutes: 15)))
        }
        for (index, title) in ["Scruggs Roll", "Foggy Mountain Roll"].enumerated() {
            try await lessons.add(Lesson(
                title: title, module: "rolls", sortOrder: index + 1, estMinutes: 20))
        }
        try await progress.markCompleted(lessonId: try XCTUnwrap(rudiments[0].id))
        try await progress.markCompleted(lessonId: try XCTUnwrap(rudiments[1].id))

        let model = await makeModel()

        // Hours this week: Wed + Tue + Mon (Sun nil → 0) = 3300 s. The two
        // out-of-week sessions (8 600 s) must not leak in.
        XCTAssertEqual(model.secondsThisWeek, 3_300)
        XCTAssertEqual(model.hoursThisWeek, 3_300.0 / 3_600, accuracy: 1e-9)
        XCTAssertEqual(model.formattedHoursThisWeek, "55 min")

        // Streak: Wed, Tue, Mon, Sun are consecutive practice days; the
        // Saturday gap stops it at 4.
        XCTAssertEqual(model.streakDays, 4)
        XCTAssertEqual(model.streakCaption, "4-day streak")

        // Accuracy trend equals the Progress tab's daily means, oldest first:
        // Mon 0.5, Wed 0.8 (the mean of 0.9 and 0.7). The out-of-week Fri
        // session has no scored entry, so no Friday point exists.
        let trend = model.accuracyTrend
        XCTAssertEqual(trend.count, 2)
        XCTAssertEqual(trend[0].day, utc.startOfDay(for: daysAgo(2)))
        XCTAssertEqual(trend[0].accuracy, 0.5, accuracy: 1e-9)
        XCTAssertEqual(trend[1].day, utc.startOfDay(for: daysAgo(0)))
        XCTAssertEqual(trend[1].accuracy, 0.8, accuracy: 1e-9)
        XCTAssertTrue(model.hasAccuracyTrend)

        // Recent imports: top 5 by imported_at desc, oldest excluded.
        XCTAssertEqual(
            model.recentImports.map(\.title),
            ["Cripple Creek", "Old Joe Clark", "Boil the Cabbage Down",
             "Shady Grove", "Fireball Mail"])

        // Next lesson: the only incomplete lesson of the in-progress module.
        let next = try XCTUnwrap(model.nextLesson)
        XCTAssertEqual(next.title, "First Roll")
        XCTAssertEqual(next.moduleID, "rudiments")
        XCTAssertEqual(next.moduleTitle, "Rudiments")
        XCTAssertEqual(next.estMinutes, 15)

        // Cross-check against a direct read of the same tables the log and
        // library own — the model must not drift from storage.
        let storedTotal = try await practise.totalDurationSeconds()
        XCTAssertEqual(storedTotal, 1_800 + 900 + 600 + 5_000 + 3_600)
        let storedRecent = try await songs.recentlyImported(limit: 5)
        XCTAssertEqual(model.recentImports.map(\.id), storedRecent.map(\.id))
    }

    // MARK: - Reactivity: writes elsewhere land in the cards with no reload

    func testDashboardUpdatesLiveAfterWrites() async throws {
        let model = await makeModel()
        XCTAssertTrue(model.hasAccuracyTrend == false)
        XCTAssertEqual(model.secondsThisWeek, 0)
        XCTAssertEqual(model.streakDays, 0)
        XCTAssertNil(model.nextLesson)
        XCTAssertTrue(model.recentImports.isEmpty)

        let practise = PractiseRepository(database: database)
        let songs = SongRepository(database: database)
        let lessons = LessonRepository(database: database)

        try await practise.addSession(
            PractiseSession(date: referenceDate, durationSeconds: 1_200))
        await waitUntil { model.secondsThisWeek == 1_200 }
        XCTAssertEqual(model.streakDays, 1, "a session today starts a streak")

        try await songs.add(Song(title: "Fireball Mail", importedAt: referenceDate))
        await waitUntil { model.recentImports.count == 1 }
        XCTAssertEqual(model.recentImports.first?.title, "Fireball Mail")

        let first = try await lessons.add(
            Lesson(title: "Holding the Pick", module: "rudiments", sortOrder: 1))
        await waitUntil { model.nextLesson?.lessonID == first.id }

        // Completing it advances the recommendation (no lesson left in the
        // unlocked module; Rolls is still locked at 0%).
        try await ProgressRepository(database: database).markCompleted(
            lessonId: try XCTUnwrap(first.id))
        await waitUntil { model.nextLesson == nil }
        XCTAssertNil(model.nextLesson)
    }

    // MARK: - Pure aggregates: week bucketing

    func testSecondsThisWeekBucketing() {
        func session(_ date: Date, _ seconds: Int?) -> PractiseSession {
            PractiseSession(date: date, durationSeconds: seconds)
        }
        let sessions = [
            session(daysAgo(0), 100),      // Wed — in week
            session(daysAgo(6), 200),      // Thu 11-20 — previous week
            session(daysAgo(3), nil),      // Sun — in week, no duration
            session(daysAgo(2), -50),      // Mon — IN week, so the clamp runs
        ]
        // Week of the reference date: Sun 2025-11-23 … Sat 2025-11-29. The
        // negative row sits inside the week (review rev-20261130-092950-2727
        // asked to move it from daysAgo(4), an out-of-week Saturday that let
        // the row drop on the date filter instead of exercising max(0,)), so
        // this total only holds if the clamp turns -50 into 0.
        XCTAssertEqual(DashboardViewModel.secondsThisWeek(
            sessions: sessions, calendar: utc, referenceDate: referenceDate), 100)
        XCTAssertEqual(DashboardViewModel.secondsThisWeek(
            sessions: [], calendar: utc, referenceDate: referenceDate), 0)

        // Interval boundaries: week start (Sun 2025-11-23 00:00 UTC) belongs
        // to this week; the first instant of next week
        // (Sun 2025-11-30 00:00 UTC) must NOT — `DateInterval.contains`
        // would have counted it in both (review rev-20261130-091932-4620 NIT).
        let boundaries = [
            session(Date(timeIntervalSince1970: 1_763_856_000), 7),   // week start
            session(Date(timeIntervalSince1970: 1_764_460_800), 11),  // next week start
        ]
        XCTAssertEqual(DashboardViewModel.secondsThisWeek(
            sessions: boundaries, calendar: utc, referenceDate: referenceDate), 7)
    }

    // MARK: - Pure aggregates: streak rules

    func testStreakRules() {
        func sessions(_ dayOffsets: [Int]) -> [PractiseSession] {
            dayOffsets.map { PractiseSession(date: daysAgo($0), durationSeconds: 60) }
        }
        XCTAssertEqual(DashboardViewModel.streakDays(
            sessions: [], calendar: utc, referenceDate: referenceDate), 0)
        XCTAssertEqual(DashboardViewModel.streakDays(
            sessions: sessions([0]), calendar: utc, referenceDate: referenceDate), 1)
        XCTAssertEqual(DashboardViewModel.streakDays(
            sessions: sessions([1]), calendar: utc, referenceDate: referenceDate), 1,
            "yesterday keeps the streak alive until today is logged")
        XCTAssertEqual(DashboardViewModel.streakDays(
            sessions: sessions([2]), calendar: utc, referenceDate: referenceDate), 0,
            "a two-day gap breaks it")
        XCTAssertEqual(DashboardViewModel.streakDays(
            sessions: sessions([0, 0, 1, 2, 4]), calendar: utc, referenceDate: referenceDate), 3,
            "same-day duplicates count once; the gap at day 3 stops the run")
    }

    // MARK: - Pure aggregates: next-lesson recommendation

    func testNextLessonRecommendationRules() throws {
        let stages = [LearningStage].fallbackCurriculum
        func lesson(_ id: Int64, _ module: String, _ sort: Int) -> Lesson {
            var value = Lesson(title: "L\(id)", module: module, sortOrder: sort)
            value.id = id
            return value
        }
        let lessons = [
            lesson(1, "rudiments", 1),
            lesson(2, "rudiments", 2),
            lesson(3, "rolls", 1),
            lesson(4, "rolls", 2),
        ]

        // Nothing complete: first lesson of the first module (sort order).
        var recommendation = try XCTUnwrap(DashboardViewModel.nextLesson(
            lessons: lessons, completedLessonIDs: [], stages: stages))
        XCTAssertEqual(recommendation.lessonID, 1)

        // Mid-way through rudiments: next incomplete, still rudiments.
        recommendation = try XCTUnwrap(DashboardViewModel.nextLesson(
            lessons: lessons, completedLessonIDs: [1], stages: stages))
        XCTAssertEqual(recommendation.lessonID, 2)

        // Rudiments complete (100% ≥ 80%) unlocks rolls; the in-progress
        // module keeps priority, and its first incomplete lesson is picked.
        recommendation = try XCTUnwrap(DashboardViewModel.nextLesson(
            lessons: lessons, completedLessonIDs: [1, 2], stages: stages))
        XCTAssertEqual(recommendation.lessonID, 3)
        XCTAssertEqual(recommendation.moduleID, "rolls")

        // Everything done: no recommendation.
        XCTAssertNil(DashboardViewModel.nextLesson(
            lessons: lessons, completedLessonIDs: [1, 2, 3, 4], stages: stages))

        // A locked module is never reachable: with rudiments fully complete
        // its gate clears, so rolls (unlocked, untouched) contributes the
        // recommendation; chords/songs stay behind their own gates.
        let onlyEarly = [lesson(1, "rudiments", 1), lesson(3, "rolls", 1)]
        recommendation = try XCTUnwrap(DashboardViewModel.nextLesson(
            lessons: onlyEarly, completedLessonIDs: [1], stages: stages))
        XCTAssertEqual(recommendation.lessonID, 3,
                       "rudiments is 1/1 = complete; the unlocked rolls module is next")
    }

    /// The gate itself is `LearningPath`'s rule; the dashboard must inherit it:
    /// a module below its threshold contributes no lesson.
    func testLockedModuleNeverRecommended() throws {
        let stages = [LearningStage].fallbackCurriculum
        var lessons: [Lesson] = []
        for id: Int64 in 1...2 {
            var value = Lesson(title: "R\(id)", module: "rudiments", sortOrder: Int(id))
            value.id = id
            lessons.append(value)
        }
        var roll = Lesson(title: "Roll 1", module: "rolls", sortOrder: 1)
        roll.id = 10
        lessons.append(roll)

        // 1/2 rudiments = 50% < 80% → rolls locked → the only unlocked
        // module with an incomplete lesson is rudiments itself.
        let recommendation = try XCTUnwrap(DashboardViewModel.nextLesson(
            lessons: lessons, completedLessonIDs: [1], stages: stages))
        XCTAssertEqual(recommendation.lessonID, 2)
        XCTAssertEqual(recommendation.moduleID, "rudiments")
    }

    // MARK: - No store

    func testModelWithoutDatabaseRendersEmpty() {
        let model = DashboardViewModel(database: nil)
        models.append(model)
        XCTAssertFalse(model.isAvailable)
        XCTAssertFalse(model.isLoading)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.secondsThisWeek, 0)
        XCTAssertEqual(model.streakDays, 0)
        XCTAssertTrue(model.accuracyTrend.isEmpty)
        XCTAssertTrue(model.recentImports.isEmpty)
        XCTAssertNil(model.nextLesson)
    }

    // MARK: - ban-47e.2 follow-ups (review rev-20261130-092950-2727)

    /// MINOR 3: the view learns "content not seeded" from the model, not by
    /// reaching into `lessonsQuery.value`.
    func testHasStoredLessonsTracksSeeding() async throws {
        let model = await makeModel()
        XCTAssertFalse(model.hasStoredLessons, "fresh store: nothing seeded")

        try await LessonRepository(database: database).add(
            Lesson(title: "Holding the Pick", module: "rudiments", sortOrder: 1))
        await waitUntil { model.hasStoredLessons }
        XCTAssertTrue(model.hasStoredLessons)
    }

    /// MINOR 5: one rule, in one place. An unlocked module with zero lessons
    /// is not a continue target; an in-progress one beats the first unlocked.
    func testContinueModuleRule() {
        func module(_ id: String, _ status: LearningModule.Status,
                    _ total: Int, _ done: Int) -> LearningModule {
            LearningModule(id: id, title: id, order: 1, status: status,
                           totalLessons: total, completedLessons: done)
        }
        XCTAssertNil(LearningPath.continueModule(in: [
            module("rudiments", .complete, 2, 2),
            module("rolls", .available, 0, 0),   // unlocked but empty
        ]), "nothing left to continue")
        XCTAssertEqual(LearningPath.continueModule(in: [
            module("rudiments", .available, 2, 0),
            module("rolls", .inProgress, 3, 1),
        ])?.id, "rolls", "in progress wins over the first unlocked")
        XCTAssertEqual(LearningPath.continueModule(in: [
            module("rudiments", .complete, 2, 2),
            module("rolls", .available, 3, 0),
            module("chords", .available, 1, 0),
        ])?.id, "rolls", "else the first unlocked module with lessons")
    }

    /// MINOR 5, end to end: when a module unlocks with zero stored lessons,
    /// the hub and the dashboard must agree that there is nothing to continue.
    func testHubAndDashboardAgreeWhenAModuleUnlocksEmpty() async throws {
        let lessonsRepo = LessonRepository(database: database)
        let progress = ProgressRepository(database: database)
        // rudiments: two lessons, both complete → the rolls gate clears, but
        // no rolls rows exist (unlocked, empty).
        for index in 1...2 {
            let lesson = try await lessonsRepo.add(Lesson(
                title: "R\(index)", module: "rudiments", sortOrder: index))
            try await progress.markCompleted(lessonId: try XCTUnwrap(lesson.id))
        }

        let dashboard = await makeModel()
        let hub = LearningViewModel(database: database, stages: .fallbackCurriculum)
        defer { hub.stopObserving() }
        await waitUntil { hub.lessonsQuery.isLoaded && hub.progressQuery.isLoaded }

        XCTAssertEqual(hub.module(id: "rolls")?.status, .available,
                       "rolls is unlocked and empty in this fixture")
        XCTAssertNil(dashboard.nextLesson,
                     "the dashboard must not recommend lessons from an empty module")
        XCTAssertNil(hub.continueModuleID,
                     "the hub shares the same rule — they cannot disagree")
    }

    /// MINOR 4 (and review rev-20261130-174517-1262 MAJOR): the dashboard's
    /// recommendation is openable through the hub's selections — tab, then
    /// module, then lesson — landing on the lesson detail even when the
    /// learner last left the hub on a different tab. This mirrors exactly
    /// what BanjomanApp's `onOpenLesson` closure does.
    func testContinueRecommendationOpensLessonDetailThroughHub() async throws {
        let lessonsRepo = LessonRepository(database: database)
        let progress = ProgressRepository(database: database)
        var rudiments: [Lesson] = []
        for index in 1...2 {
            rudiments.append(try await lessonsRepo.add(Lesson(
                title: "R\(index)", module: "rudiments", sortOrder: index)))
        }
        // 1/2 = 50% < 80%: rolls stays locked; the target is rudiments #2.
        try await progress.markCompleted(lessonId: try XCTUnwrap(rudiments[0].id))

        let dashboard = await makeModel()
        let hub = LearningViewModel(database: database, stages: .fallbackCurriculum)
        defer { hub.stopObserving() }
        await waitUntil { hub.lessonsQuery.isLoaded && hub.progressQuery.isLoaded }

        let next = try XCTUnwrap(dashboard.nextLesson)
        XCTAssertEqual(next.lessonID, rudiments[1].id)

        // The learner last left the hub on the Progress tab (review MAJOR):
        // `lessonPane` alone would pass even if navigation were swallowed.
        hub.selectTab(.progress)
        hub.selectTab(.lessons)                      // what the closure does
        XCTAssertTrue(hub.select(moduleID: next.moduleID),
                       "a recommended module is unlocked, so it selects")
        XCTAssertTrue(hub.select(lessonID: next.lessonID),
                       "a recommended lesson is in it, so it opens")
        XCTAssertEqual(hub.tab, .lessons, "the hub renders on `tab`")
        XCTAssertEqual(hub.lessonPane, .lessonDetail)
        XCTAssertEqual(hub.selectedLesson?.id, next.lessonID)

        // The hub's own Continue button recovers from a stale tab too.
        hub.backToModules()
        hub.selectTab(.practiceLog)
        XCTAssertEqual(hub.continueLearning()?.id, "rudiments")
        XCTAssertEqual(hub.tab, .lessons)
        XCTAssertEqual(hub.lessonPane, .lessonList)
    }

    // MARK: - Helpers

    /// Polls `condition` on the main actor, where GRDB observations deliver.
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
                XCTFail("condition not met within \(timeout)s", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
