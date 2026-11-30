import Foundation
import GRDB

/// View model behind the hub's Progress tab (ban-02f.5).
///
/// Charts need four joined tables, so the model observes the same rows the
/// other hub tabs use — practice sessions and entries (`PractiseRepository`),
/// lessons (`LessonRepository`) and exercises (`ProgressRepository`) — and
/// joins them in memory. The data volume is a personal practice log (tens of
/// rows), so this keeps the SQL surface at zero and lets the join rules below
/// be unit-tested without a database.
///
/// Filters (module / exercise) are model state, not view state, so the hub's
/// no-`@State` rule holds and the selections survive tab switches:
///
/// - **Accuracy over time**: daily mean of `practise_entries.accuracy`, using
///   the entry's session date.
/// - **Tempo milestones**: every timed attempt in session-date order with the
///   best-so-far tempo; an attempt is a milestone when it sets a new record.
/// - **Weekly hours**: `practise_sessions.duration_seconds` summed per calendar
///   week (empty weeks between the first and last session read as 0).
///
/// An entry belongs to a module through its exercise (`exercise → lesson →
/// module`); an entry whose exercise is unknown falls back to its session's
/// linked lesson. A session counts toward a module's weekly hours when it
/// links a lesson of that module or contains a matching entry.
///
/// A model built without a database (store could not be opened) still renders:
/// `isAvailable` is `false` and every series stays empty.
@MainActor
@Observable
final class ProgressViewModel {

    // MARK: - Chart values

    /// Mean accuracy of one day's practice, 0.0–1.0.
    struct AccuracyPoint: Identifiable, Equatable, Sendable {
        /// Start of the day the attempts were logged on.
        let day: Date
        let accuracy: Double
        /// Entries averaged into this point.
        let attempts: Int

        var id: Date { day }
    }

    /// One timed attempt on the tempo-milestones chart.
    struct TempoPoint: Identifiable, Equatable, Sendable {
        /// Position in the chronologically ordered series (stable identity).
        let sequence: Int
        let date: Date
        /// BPM of this attempt.
        let tempo: Double
        /// Best tempo seen up to and including this attempt.
        let bestTempo: Double
        /// `true` when this attempt set a new best (`bestTempo == tempo`).
        let isRecord: Bool
        let exerciseTitle: String

        var id: Int { sequence }
    }

    /// Practice time logged in one calendar week.
    struct WeeklyHoursBar: Identifiable, Equatable, Sendable {
        /// Start of the week (the chart's x value).
        let weekStart: Date
        let seconds: Int

        var id: Date { weekStart }
        var hours: Double { Double(seconds) / 3_600 }
    }

    /// One entry in the exercise filter menu.
    struct ExerciseOption: Identifiable, Equatable, Sendable {
        let id: Int64
        let title: String
        /// Module the exercise resolves to, `nil` for an unknown exercise.
        let moduleID: String?
    }

    /// One entry in the module filter menu.
    struct ModuleOption: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
    }

    // MARK: - Reactive state

    /// Every practice session (time axis + weekly hours).
    let sessionsQuery: ObservableQuery<[PractiseSession]>

    /// Every practice entry (accuracy + tempo series).
    let entriesQuery: ObservableQuery<[PractiseEntry]>

    /// Lessons, to resolve a module for a session link or exercise.
    let lessonsQuery: ObservableQuery<[Lesson]>

    /// Exercises, to name entries and resolve their module.
    let exercisesQuery: ObservableQuery<[Exercise]>

    /// Selected module filter (`nil` = all modules).
    private(set) var moduleFilter: String?

    /// Selected exercise filter (`nil` = all exercises).
    private(set) var exerciseFilter: Int64?

    /// Module order and display names; the documented curriculum by default.
    let stages: [LearningStage]

    /// Week/day bucketing calendar. Tests pass a fixed one so buckets are
    /// deterministic regardless of the machine's locale.
    let calendar: Calendar

    /// Setup problem (no local store), surfaced in the tab instead of crashing.
    private(set) var errorMessage: String?

    @ObservationIgnored private let database: AppDatabase?

    // MARK: - Construction

    init(
        database: AppDatabase?,
        stages: [LearningStage] = .fallbackCurriculum,
        calendar: Calendar = .current,
        practiseRepository: PractiseRepository? = nil,
        lessonRepository: LessonRepository? = nil,
        progressRepository: ProgressRepository? = nil
    ) {
        self.database = database
        self.stages = stages
        self.calendar = calendar

        sessionsQuery = ObservableQuery([])
        entriesQuery = ObservableQuery([])
        lessonsQuery = ObservableQuery([])
        exercisesQuery = ObservableQuery([])

        guard let database else {
            errorMessage = Self.storeUnavailableMessage
            return
        }
        let practise = practiseRepository ?? PractiseRepository(database: database)
        let lessons = lessonRepository ?? LessonRepository(database: database)
        let progress = progressRepository ?? ProgressRepository(database: database)

        sessionsQuery.start(practise.observeSessions(), in: database.dbQueue)
        entriesQuery.start(practise.observeEntries(), in: database.dbQueue)
        lessonsQuery.start(lessons.observeAll(), in: database.dbQueue)
        exercisesQuery.start(progress.observeExercises(), in: database.dbQueue)
    }

    /// Model over the database opened at launch. `bootstrap()` is idempotent.
    static func live() -> ProgressViewModel {
        ProgressViewModel(
            database: AppDatabase.bootstrap(),
            stages: .curriculum(from: LearningViewModel.bundledSeedData()))
    }

    /// Copy shown when the store is missing.
    static var storeUnavailableMessage: String {
        "The practice database could not be opened, so progress charts are unavailable."
    }

    // MARK: - Derived state

    /// `true` while the store is reachable.
    var isAvailable: Bool { database != nil }

    /// `true` until every observation has delivered its first value, so the
    /// tab shows a loading state instead of a false "no practice yet".
    var isLoading: Bool {
        isAvailable && !(sessionsQuery.isLoaded && entriesQuery.isLoaded
                         && lessonsQuery.isLoaded && exercisesQuery.isLoaded)
    }

    /// Any stored practice at all, regardless of filters. `false` is the
    /// tab-wide empty state; `true` with all-empty visible series is the
    /// "nothing matches these filters" state.
    var hasStoredPractice: Bool {
        !sessionsQuery.value.isEmpty || !entriesQuery.value.isEmpty
    }

    var sessions: [PractiseSession] { sessionsQuery.value }
    var entries: [PractiseEntry] { entriesQuery.value }

    /// Sessions left by the filters (drives the weekly-hours chart).
    var filteredSessions: [PractiseSession] {
        sessionsQuery.value.filter { sessionMatchesFilters($0) }
    }

    /// Entries left by the filters (drive the accuracy and tempo charts).
    var filteredEntries: [PractiseEntry] {
        entriesQuery.value.filter { entryMatchesFilters($0) }
    }

    var hasVisibleData: Bool { !filteredSessions.isEmpty || !filteredEntries.isEmpty }

    /// Daily mean accuracy of the visible entries, oldest day first.
    var accuracySeries: [AccuracyPoint] {
        Self.accuracySeries(
            entries: filteredEntries,
            sessionsByID: sessionsByID,
            calendar: calendar)
    }

    /// Timed visible attempts with best-so-far tempo, oldest first.
    var tempoSeries: [TempoPoint] {
        Self.tempoSeries(
            entries: filteredEntries,
            sessionsByID: sessionsByID,
            titleFor: { self.exerciseTitle(for: $0) })
    }

    /// Visible session time per calendar week (0-hour weeks filled between the
    /// first and last sessions), oldest week first.
    var weeklyHours: [WeeklyHoursBar] {
        Self.weeklyHours(sessions: filteredSessions, calendar: calendar)
    }

    /// Modules represented anywhere in the stored practice data, in curriculum
    /// order (unknown modules appended alphabetically).
    var moduleOptions: [ModuleOption] {
        var ids = Set<String>()
        for session in sessionsQuery.value {
            if let module = session.lessonId.flatMap(moduleID(ofLesson:)) { ids.insert(module) }
        }
        for entry in entriesQuery.value {
            if let module = moduleOf(entry: entry) { ids.insert(module) }
        }
        let ordered = stages
            .filter { ids.contains($0.id) }
            .map { ModuleOption(id: $0.id, title: $0.title) }
        let known = Set(ordered.map(\.id))
        let extra = ids.subtracting(known).sorted().map {
            ModuleOption(id: $0, title: $0.capitalized)
        }
        return ordered + extra
    }

    /// Exercises referenced by stored entries, narrowed to the module filter,
    /// sorted by title. Unknown exercise ids still appear (as "Exercise #n")
    /// so a filter never silently hides data.
    var exerciseOptions: [ExerciseOption] {
        var seen = Set<Int64>()
        var options: [ExerciseOption] = []
        for entry in entriesQuery.value {
            guard let id = entry.exerciseId, !seen.contains(id) else { continue }
            seen.insert(id)
            let module = moduleOf(exerciseID: id)
            if let filter = moduleFilter, module != filter { continue }
            options.append(ExerciseOption(id: id, title: exerciseTitle(for: id), moduleID: module))
        }
        return options.sorted { $0.title < $1.title }
    }

    // MARK: - Summary chips

    /// Total visible practice time in seconds.
    var visibleDurationSeconds: Int {
        filteredSessions.reduce(0) { $0 + max(0, $1.durationSeconds ?? 0) }
    }

    /// Best visible entry accuracy, 0.0–1.0, or `nil` when nothing timed it.
    var bestVisibleAccuracy: Double? {
        filteredEntries.compactMap(\.accuracy).max()
    }

    /// Best visible entry tempo in BPM, or `nil`.
    var bestVisibleTempo: Double? {
        filteredEntries.compactMap(\.tempo).max()
    }

    /// Date of the most recent visible session, or `nil`.
    var lastPracticeDate: Date? {
        filteredSessions.map(\.date).max()
    }

    // MARK: - Filters

    /// Selects a module filter. An exercise that does not belong to the new
    /// module is dropped so the two filters can never contradict each other;
    /// widening back to all modules keeps any exercise.
    func selectModule(_ id: String?) {
        moduleFilter = id
        guard let id, let exerciseFilter else { return }
        if moduleOf(exerciseID: exerciseFilter) != id {
            self.exerciseFilter = nil
        }
    }

    func selectExercise(_ id: Int64?) {
        exerciseFilter = id
    }

    func resetFilters() {
        moduleFilter = nil
        exerciseFilter = nil
    }

    var isFiltering: Bool { moduleFilter != nil || exerciseFilter != nil }

    /// Display name of a module filter value ("Rolls"), falling back to the
    /// capitalised id.
    func moduleTitle(id: String?) -> String {
        guard let id else { return "All modules" }
        return stages.first(where: { $0.id == id })?.title ?? id.capitalized
    }

    /// Exercise title from the exercises table, or "Exercise #n" for an id the
    /// table does not know (an entry whose exercise row was deleted).
    func exerciseTitle(for exerciseID: Int64?) -> String {
        guard let exerciseID else { return "Free practice" }
        if let title = exercisesQuery.value.first(where: { $0.id == exerciseID })?.title {
            return title
        }
        return "Exercise #\(exerciseID)"
    }

    // MARK: - Lifecycle

    func stopObserving() {
        sessionsQuery.stop()
        entriesQuery.stop()
        lessonsQuery.stop()
        exercisesQuery.stop()
    }

    // MARK: - Join helpers

    private var sessionsByID: [Int64: PractiseSession] {
        Dictionary(sessionsQuery.value.compactMap { session in
            session.id.map { ($0, session) }
        }, uniquingKeysWith: { first, _ in first })
    }

    private func moduleID(ofLesson lessonID: Int64?) -> String? {
        guard let lessonID else { return nil }
        return lessonsQuery.value.first(where: { $0.id == lessonID })?.module
    }

    /// `exercise → lesson → module`; `nil` when the exercise (or its lesson)
    /// is unknown.
    private func moduleOf(exerciseID: Int64?) -> String? {
        guard let exerciseID else { return nil }
        let lessonID = exercisesQuery.value.first(where: { $0.id == exerciseID })?.lessonId
        return moduleID(ofLesson: lessonID)
    }

    /// An entry's module: through its exercise first, then its session's
    /// linked lesson.
    private func moduleOf(entry: PractiseEntry) -> String? {
        return moduleOf(exerciseID: entry.exerciseId)
            ?? sessionsByID[entry.sessionId]?.lessonId.flatMap(moduleID(ofLesson:))
    }

    private func entryMatchesFilters(_ entry: PractiseEntry) -> Bool {
        if let exerciseFilter, entry.exerciseId != exerciseFilter { return false }
        if let moduleFilter, moduleOf(entry: entry) != moduleFilter { return false }
        return true
    }

    private func sessionMatchesFilters(_ session: PractiseSession) -> Bool {
        if let moduleFilter {
            let linked = session.lessonId.flatMap(moduleID(ofLesson:)) == moduleFilter
            let hasMatchingEntry = entriesQuery.value.contains { entry in
                entry.sessionId == session.id && moduleOf(entry: entry) == moduleFilter
            }
            if !linked && !hasMatchingEntry { return false }
        }
        if let exerciseFilter {
            let hasEntry = entriesQuery.value.contains { entry in
                entry.sessionId == session.id && entry.exerciseId == exerciseFilter
            }
            if !hasEntry { return false }
        }
        return true
    }

    // MARK: - Series maths (pure; tested directly and through the queries)

    /// Daily mean accuracy, oldest day first. Entries whose session is missing
    /// (no date) are dropped.
    static func accuracySeries(
        entries: [PractiseEntry],
        sessionsByID: [Int64: PractiseSession],
        calendar: Calendar
    ) -> [AccuracyPoint] {
        var sums: [Date: (total: Double, count: Int)] = [:]
        for entry in entries {
            guard let accuracy = entry.accuracy,
                  let session = sessionsByID[entry.sessionId] else { continue }
            let day = calendar.startOfDay(for: session.date)
            let bucket = sums[day] ?? (0, 0)
            sums[day] = (bucket.total + accuracy, bucket.count + 1)
        }
        return sums
            .map { day, bucket in
                AccuracyPoint(
                    day: day,
                    accuracy: bucket.total / Double(bucket.count),
                    attempts: bucket.count)
            }
            .sorted { $0.day < $1.day }
    }

    /// Timed attempts in session-date order with a running best tempo; the
    /// attempts that raised it are the milestones. Attempts without a known
    /// session are dropped.
    static func tempoSeries(
        entries: [PractiseEntry],
        sessionsByID: [Int64: PractiseSession],
        titleFor: (Int64?) -> String
    ) -> [TempoPoint] {
        let ordered = entries
            .filter { $0.tempo != nil && sessionsByID[$0.sessionId] != nil }
            .sorted {
                let lhs = sessionsByID[$0.sessionId]!.date
                let rhs = sessionsByID[$1.sessionId]!.date
                if lhs != rhs { return lhs < rhs }
                return ($0.id ?? 0) < ($1.id ?? 0)
            }
        var best = -Double.infinity
        return ordered.enumerated().map { index, entry in
            let tempo = entry.tempo!
            let isRecord = tempo > best
            if isRecord { best = tempo }
            return TempoPoint(
                sequence: index,
                date: sessionsByID[entry.sessionId]!.date,
                tempo: tempo,
                bestTempo: best,
                isRecord: isRecord,
                exerciseTitle: titleFor(entry.exerciseId))
        }
    }

    /// Visible session seconds per week, oldest week first. Whole empty weeks
    /// between the first and last session are included as 0 so the bars keep
    /// their weekly rhythm; a span longer than 260 weeks is not filled.
    static func weeklyHours(
        sessions: [PractiseSession],
        calendar: Calendar
    ) -> [WeeklyHoursBar] {
        var sums: [Date: Int] = [:]
        for session in sessions {
            guard let week = weekStart(for: session.date, calendar: calendar) else { continue }
            sums[week, default: 0] += max(0, session.durationSeconds ?? 0)
        }
        guard let first = sums.keys.min(), let last = sums.keys.max() else { return [] }

        var weeks: [Date] = [first]
        // Advance by calendar weeks (not fixed seconds) so DST weeks still
        // land on the same starts the bucketing above produced.
        var cursor = first
        while let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor),
              next <= last {
            weeks.append(next)
            cursor = next
            if weeks.count > 261 { break }  // pathological span: stop filling
        }
        return weeks.map { weekStart in
            WeeklyHoursBar(weekStart: weekStart, seconds: sums[weekStart] ?? 0)
        }
    }

    /// Start of the calendar week containing `date`, or `nil` when the
    /// calendar defines no week interval (guarded; `dateInterval` can fail).
    static func weekStart(for date: Date, calendar: Calendar) -> Date? {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start
    }
}
