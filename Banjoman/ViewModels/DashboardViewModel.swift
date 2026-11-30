import Foundation
import GRDB

/// View model behind the dashboard (ban-47e.1).
///
/// The dashboard has no data of its own: every number is an aggregate over the
/// tables the other modules write — the practice log (`PractiseRepository`),
/// the library (`SongRepository`) and the learning content plus completion
/// (`LessonRepository` / `ProgressRepository`). It observes those rows through
/// the same `ValueObservation` → `ObservableQuery` pipeline as the rest of the
/// app, so a logged session, an import or a completed lesson updates the cards
/// with no reload.
///
/// Aggregation rules (kept identical to the Progress tab wherever the same
/// quantity appears, so a number never disagrees across the app):
///
/// - **Hours this week**: `practise_sessions.duration_seconds` summed for
///   sessions inside the calendar week containing *now* (empty durations
///   count as 0).
/// - **Streak**: consecutive calendar days that have at least one session,
///   counted backwards from today; a most-recent practice day older than
///   yesterday breaks the streak (0), so the card never shows a stale run as
///   live.
/// - **Accuracy trend**: the Progress tab's daily-mean series
///   (`ProgressViewModel.accuracySeries`) over all entries — same join rule
///   (entry → session date), so the sparkline and the full chart agree.
/// - **Recent imports**: `songs` ordered by `imported_at` desc, limit 5 —
///   literally `SongRepository.recentlyImported`, observed.
/// - **Next lesson**: the first not-yet-complete lesson (by `sort_order`) of
///   the module `LearningPath.continueModule` names — the shared "continue
///   next" rule the hub uses too (ban-47e.2), so an unlocked module in
///   progress wins and a completed or lesson-less module never suggests one.
///   Gated exactly like the hub, so a locked module is never recommended.
///
/// *Now* and the calendar are injected for deterministic tests; `live()` uses
/// the wall clock and `.current`. A model built without a database (store
/// could not be opened) still renders: `isAvailable` is `false` and every
/// value stays at its empty baseline.
@MainActor
@Observable
final class DashboardViewModel {

    /// The dashboard's "continue learning" suggestion: one lesson plus the
    /// module it lives in, resolved at compute time from observed rows.
    struct NextLesson: Equatable, Sendable {
        let lessonID: Int64
        let title: String
        let moduleID: String
        let moduleTitle: String
        /// The lesson's `est_minutes`, when the content declares one.
        let estMinutes: Int?
    }

    /// How many recent imports the card lists.
    static let recentImportLimit = 5

    // MARK: - Reactive state

    /// Every practice session (hours + streak inputs).
    let sessionsQuery: ObservableQuery<[PractiseSession]>

    /// Every practice entry (accuracy trend).
    let entriesQuery: ObservableQuery<[PractiseEntry]>

    /// The most recently imported songs, newest first.
    let recentSongsQuery: ObservableQuery<[Song]>

    /// Stored lessons, to resolve the recommendation.
    let lessonsQuery: ObservableQuery<[Lesson]>

    /// Every `user_progress` row (completion, for the recommendation).
    let progressQuery: ObservableQuery<[UserProgress]>

    /// Bucketing calendar (week of / day of). Tests pass a fixed one.
    let calendar: Calendar

    /// Module order and gates; the documented curriculum by default.
    let stages: [LearningStage]

    /// Setup problem (no local store), surfaced in the view instead of
    /// crashing.
    private(set) var errorMessage: String?

    @ObservationIgnored private let database: AppDatabase?
    @ObservationIgnored private let clock: @Sendable () -> Date

    // MARK: - Construction

    init(
        database: AppDatabase?,
        stages: [LearningStage] = .fallbackCurriculum,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        practiseRepository: PractiseRepository? = nil,
        songRepository: SongRepository? = nil,
        lessonRepository: LessonRepository? = nil,
        progressRepository: ProgressRepository? = nil
    ) {
        self.database = database
        self.stages = stages
        self.calendar = calendar
        self.clock = now

        sessionsQuery = ObservableQuery([])
        entriesQuery = ObservableQuery([])
        recentSongsQuery = ObservableQuery([])
        lessonsQuery = ObservableQuery([])
        progressQuery = ObservableQuery([])

        guard let database else {
            errorMessage = Self.storeUnavailableMessage
            return
        }
        let practise = practiseRepository ?? PractiseRepository(database: database)
        let songs = songRepository ?? SongRepository(database: database)
        let lessons = lessonRepository ?? LessonRepository(database: database)
        let progress = progressRepository ?? ProgressRepository(database: database)

        sessionsQuery.start(practise.observeSessions(), in: database.dbQueue)
        entriesQuery.start(practise.observeEntries(), in: database.dbQueue)
        recentSongsQuery.start(
            songs.observeRecentlyImported(limit: Self.recentImportLimit),
            in: database.dbQueue)
        lessonsQuery.start(lessons.observeAll(), in: database.dbQueue)
        progressQuery.start(progress.observeAll(), in: database.dbQueue)
    }

    /// Model over the database opened at launch, with the module metadata from
    /// the bundled seed file. `bootstrap()` is idempotent.
    static func live() -> DashboardViewModel {
        DashboardViewModel(
            database: AppDatabase.bootstrap(),
            stages: .curriculum(from: LearningViewModel.bundledSeedData()))
    }

    /// Copy shown when the store is missing.
    static var storeUnavailableMessage: String {
        "The practice database could not be opened, so the dashboard has no data."
    }

    // MARK: - Derived state

    /// `true` while the store is reachable.
    var isAvailable: Bool { database != nil }

    /// `true` until every observation has delivered its first value, so the
    /// view shows a loading state instead of false zeros.
    var isLoading: Bool {
        isAvailable && !(sessionsQuery.isLoaded && entriesQuery.isLoaded
                         && recentSongsQuery.isLoaded && lessonsQuery.isLoaded
                         && progressQuery.isLoaded)
    }

    /// The dashboard's notion of "now" (injectable for tests).
    var now: Date { clock() }

    /// Practice time logged in the current calendar week, seconds.
    var secondsThisWeek: Int {
        Self.secondsThisWeek(sessions: sessionsQuery.value, calendar: calendar, referenceDate: now)
    }

    /// `secondsThisWeek` in hours, for the card's headline number.
    var hoursThisWeek: Double { Double(secondsThisWeek) / 3_600 }

    /// "2h 15m"-style headline (falls back to the shared duration formatter).
    var formattedHoursThisWeek: String {
        PracticeLogViewModel.formattedDuration(seconds: secondsThisWeek)
    }

    /// Consecutive practice days ending today (or yesterday). 0 when broken.
    var streakDays: Int {
        Self.streakDays(sessions: sessionsQuery.value, calendar: calendar, referenceDate: now)
    }

    /// Streak copy: "12-day streak" / "4-day streak" / "Start a streak".
    var streakCaption: String {
        streakDays == 0 ? "No streak yet — practice today" : "\(streakDays)-day streak"
    }

    /// `true` once at least one session is logged, whatever its recency.
    var hasStoredPractice: Bool { !sessionsQuery.value.isEmpty }

    /// `true` once at least one lesson row is stored, so the view can tell
    /// "content not seeded" from "everything complete" through the model
    /// instead of reaching into the observation (review MINOR 3).
    var hasStoredLessons: Bool { !lessonsQuery.value.isEmpty }

    /// Daily mean accuracy of scored entries, oldest day first — the same
    /// series the Progress tab charts.
    var accuracyTrend: [ProgressViewModel.AccuracyPoint] {
        Self.accuracyTrend(
            entries: entriesQuery.value,
            sessions: sessionsQuery.value,
            calendar: calendar)
    }

    /// `true` when the trend has at least two points (a line worth drawing).
    var hasAccuracyTrend: Bool { accuracyTrend.count >= 2 }

    /// Recent imports, newest first (max `recentImportLimit`).
    var recentImports: [Song] { recentSongsQuery.value }

    /// The lesson the learner should open next, or `nil` when every unlocked
    /// lesson is complete (or none is stored yet).
    var nextLesson: NextLesson? {
        Self.nextLesson(
            lessons: lessonsQuery.value,
            completedLessonIDs: completedLessonIDs,
            stages: stages)
    }

    /// Distinct lessons marked complete — the same rule the hub and
    /// `ProgressRepository.completedLessonIDs()` use.
    var completedLessonIDs: Set<Int64> {
        Set(progressQuery.value.compactMap { row in
            (row.completed && row.lessonId != nil) ? row.lessonId : nil
        })
    }

    // MARK: - Lifecycle

    func stopObserving() {
        sessionsQuery.stop()
        entriesQuery.stop()
        recentSongsQuery.stop()
        lessonsQuery.stop()
        progressQuery.stop()
    }

    // MARK: - Pure aggregates (the numbers the cards show)

    /// Seconds summed over sessions whose date falls inside the calendar week
    /// containing `referenceDate`. Nil durations count as 0; negative values
    /// (hand-edited rows) are clamped so one bad row cannot shrink the total.
    static func secondsThisWeek(
        sessions: [PractiseSession],
        calendar: Calendar,
        referenceDate: Date
    ) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: referenceDate) else {
            return 0
        }
        // [start, end): `DateInterval.contains` is end-inclusive and the end
        // of a week interval is the *next* week's first instant, so a session
        // stamped exactly then would count in two weeks. Compare explicitly.
        return sessions
            .filter { $0.date >= week.start && $0.date < week.end }
            .reduce(0) { $0 + max(0, $1.durationSeconds ?? 0) }
    }

    /// Consecutive days (each containing at least one session) ending at
    /// today. When nothing was logged today the run is counted from
    /// yesterday — the learner is not penalised for the current day being
    /// young — and a longer gap resets the streak to 0.
    static func streakDays(
        sessions: [PractiseSession],
        calendar: Calendar,
        referenceDate: Date
    ) -> Int {
        let days = Set(sessions.map { calendar.startOfDay(for: $0.date) })
        guard !days.isEmpty else { return 0 }
        let today = calendar.startOfDay(for: referenceDate)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else {
            return 0
        }
        var cursor: Date?
        if days.contains(today) {
            cursor = today
        } else if days.contains(yesterday) {
            cursor = yesterday
        } else {
            return 0
        }
        var streak = 0
        while let day = cursor, days.contains(day) {
            streak += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: day)
        }
        return streak
    }

    /// Daily mean accuracy over all entries, via the Progress tab's join.
    static func accuracyTrend(
        entries: [PractiseEntry],
        sessions: [PractiseSession],
        calendar: Calendar
    ) -> [ProgressViewModel.AccuracyPoint] {
        let sessionsByID = Dictionary(sessions.compactMap { session in
            session.id.map { ($0, session) }
        }, uniquingKeysWith: { first, _ in first })
        return ProgressViewModel.accuracySeries(
            entries: entries,
            sessionsByID: sessionsByID,
            calendar: calendar)
    }

    /// The recommendation itself. See the header comment for the rule;
    /// `stages` decides module order and gates, and the target module comes
    /// from `LearningPath.continueModule` — the same rule the hub's
    /// "Continue learning" uses, so the two never diverge (ban-47e.2).
    static func nextLesson(
        lessons: [Lesson],
        completedLessonIDs: Set<Int64>,
        stages: [LearningStage]
    ) -> NextLesson? {
        let modules = LearningPath(stages: stages)
            .modules(lessons: lessons, completedLessonIDs: completedLessonIDs)
        guard let target = LearningPath.continueModule(in: modules) else {
            return nil
        }
        let candidates = lessons
            .filter { lesson in
                lesson.module == target.id
                    && (lesson.id.map { !completedLessonIDs.contains($0) } ?? true)
            }
            .sorted(by: Self.lessonOrder)
        guard let lesson = candidates.first, let id = lesson.id else {
            return nil
        }
        return NextLesson(
            lessonID: id,
            title: lesson.title,
            moduleID: target.id,
            moduleTitle: target.title,
            estMinutes: lesson.estMinutes)
    }

    /// Lesson ordering inside a module: `sort_order`, ties broken by id.
    private static func lessonOrder(_ lhs: Lesson, _ rhs: Lesson) -> Bool {
        (lhs.sortOrder, lhs.id ?? 0) < (rhs.sortOrder, rhs.id ?? 0)
    }
}
