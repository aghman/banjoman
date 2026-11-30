import Foundation
import GRDB
import SwiftUI

/// View model behind the Lessons hub (ban-02f.1).
///
/// Owns the hub's tab selection, the module browser's resolved unlock states and
/// the reactive reads that drive them. It is app-owned (like
/// `MetronomeViewModel`) so switching to the Tuner and back never resets the
/// tab or re-subscribes.
///
/// Data flows the documented way: `LessonRepository` / `ProgressRepository`
/// hand out `ValueObservation`s, `ObservableQuery` delivers fresh rows on the
/// main actor, and `modules` joins them through `LearningPath`. Writing a
/// completion row therefore re-runs the gate and unlocks the next module with no
/// refresh — the acceptance criterion for this bead.
///
/// A model built without a database (store could not be opened) still renders:
/// `modules` falls back to the documented curriculum with zero lessons and
/// `isAvailable` reports `false`.
@MainActor
@Observable
final class LearningViewModel {

    /// Top-level tabs of the hub (UI_WIREFRAMES.md §4).
    enum HubTab: String, CaseIterable, Identifiable {
        case lessons
        case practiceLog
        case progress

        var id: String { rawValue }

        var title: String {
            switch self {
            case .lessons: return "Lessons"
            case .practiceLog: return "Practice Log"
            case .progress: return "Progress"
            }
        }

        var systemImage: String {
            switch self {
            case .lessons: return "book"
            case .practiceLog: return "list.bullet.clipboard"
            case .progress: return "chart.xyaxis.line"
            }
        }

        /// Cmd+Shift+1/2/3 while the hub is visible (mirrors the sidebar's Cmd+1…5).
        var keyboardKey: Character {
            switch self {
            case .lessons: return "1"
            case .practiceLog: return "2"
            case .progress: return "3"
            }
        }
    }

    // MARK: - Reactive state

    /// Every stored lesson, ordered by module then `sort_order`.
    let lessonsQuery: ObservableQuery<[Lesson]>

    /// Every `user_progress` row (lesson- and exercise-level).
    let progressQuery: ObservableQuery<[UserProgress]>

    /// The Practice Log tab's model (ban-02f.4), composed here so the hub keeps
    /// one owned model and the tab's observations survive tab switches.
    let practiceLog: PracticeLogViewModel

    /// The Progress tab's model (ban-02f.5), composed for the same reason.
    let progress: ProgressViewModel

    /// Selected hub tab. Lives here rather than in the view so module switches
    /// keep the learner where they were.
    private(set) var tab: HubTab = .lessons

    /// Module chosen in the browser; `nil` until the learner picks one. Locked
    /// modules can never become selected.
    private(set) var selectedModuleID: String?

    /// Lesson opened in the detail view (ban-02f.2); `nil` while the module's
    /// lesson list is showing. Cleared whenever the module changes.
    private(set) var selectedLessonID: Int64?

    /// `true` while a `user_progress` write is in flight, so "Mark complete"
    /// cannot fire twice for the same lesson.
    private(set) var isSavingProgress = false

    /// Last progress-write failure, shown in the detail view instead of silently
    /// doing nothing. Cleared on the next successful write or navigation.
    private(set) var progressWriteError: String?

    /// Shown when a locked module is tapped ("Complete 80% of Rolls to unlock
    /// Chords"). Cleared on the next successful selection.
    private(set) var lockedNotice: String?

    /// Setup problem (no local store), surfaced in the UI instead of crashing.
    private(set) var errorMessage: String?

    /// The path metadata (order and gates) the browser resolves against.
    let stages: [LearningStage]

    @ObservationIgnored private let progressRepository: ProgressRepository?
    @ObservationIgnored private let database: AppDatabase?

    // MARK: - Construction

    /// - parameter database: store to observe, or `nil` for an unavailable mode.
    /// - parameter stages: path metadata; defaults to the documented curriculum.
    ///   `LearningViewModel.live()` passes the metadata read from the bundled
    ///   seed file.
    init(
        database: AppDatabase?,
        stages: [LearningStage] = .fallbackCurriculum,
        lessonsRepository: LessonRepository? = nil,
        progressRepository: ProgressRepository? = nil
    ) {
        self.database = database
        self.stages = stages
        self.progressRepository = progressRepository ?? database.map(ProgressRepository.init(database:))
        let lessons = lessonsRepository ?? database.map(LessonRepository.init(database:))

        lessonsQuery = ObservableQuery([])
        progressQuery = ObservableQuery([])
        practiceLog = PracticeLogViewModel(database: database)
        progress = ProgressViewModel(database: database, stages: stages)

        guard let database else {
            errorMessage = Self.unavailableMessage
            return
        }
        if let lessons {
            lessonsQuery.start(lessons.observeAll(), in: database.dbQueue)
        }
        if let progressRepository = self.progressRepository {
            progressQuery.start(progressRepository.observeAll(), in: database.dbQueue)
        }
    }

    /// Model over the database opened at launch and the module metadata from the
    /// bundled seed file. `bootstrap()` is idempotent, so calling this from a
    /// `@State` initializer before or after `BanjomanApp.init()` both work.
    static func live() -> LearningViewModel {
        LearningViewModel(database: AppDatabase.bootstrap(), stages: .curriculum(from: bundledSeedData()))
    }

    /// Parsed bundled seed content, or `nil` when it is missing or unreadable —
    /// the view model then uses `fallbackCurriculum`.
    static func bundledSeedData() -> SeedData? {
        try? SeedDataLoader.bundled().load()
    }

    private static var unavailableMessage: String { storeUnavailableMessage }

    /// Copy shown wherever the hub needs to say the store is missing.
    static var storeUnavailableMessage: String {
        "The learning database could not be opened, so lesson progress is unavailable."
    }

    // MARK: - Derived state

    /// The learning path as it stands right now: one entry per module, in order,
    /// with its locked / unlocked / in-progress / completed state and progress.
    ///
    /// Cheap to recompute (a handful of modules, tens of lessons) which keeps it
    /// correct as either observation emits.
    var modules: [LearningModule] {
        LearningPath(stages: stages).modules(
            lessons: lessonsQuery.value,
            completedLessonIDs: completedLessonIDs)
    }

    /// Distinct lessons marked complete, following the same rule as
    /// `ProgressRepository.completedLessonIDs()` (any completed row that names a
    /// lesson counts, including exercise-level rows).
    var completedLessonIDs: Set<Int64> {
        Set(progressQuery.value.compactMap { row in
            (row.completed && row.lessonId != nil) ? row.lessonId : nil
        })
    }

    /// `true` while the store is reachable.
    var isAvailable: Bool { database != nil }

    /// `true` until the first lesson row arrives, so the browser can show a
    /// loading state instead of an empty path.
    var isLoadingContent: Bool { isAvailable && !lessonsQuery.isLoaded }

    /// Completion across every module, for the hub header.
    var overallSummary: CompletionSummary {
        let all = modules
        return CompletionSummary(
            totalLessons: all.reduce(0) { $0 + $1.totalLessons },
            completedLessons: all.reduce(0) { $0 + $1.completedLessons })
    }

    /// Modules the learner can open right now.
    var unlockedModules: [LearningModule] { modules.filter(\.isUnlocked) }

    var lockedModules: [LearningModule] { modules.filter { $0.status.isLocked } }

    /// The next module worth opening — `LearningPath.continueModule`, the one
    /// shared rule the dashboard's recommendation uses too (ban-47e.2), so an
    /// unlocked module with zero lessons is skipped here exactly as there.
    var continueModuleID: String? {
        LearningPath.continueModule(in: modules)?.id
    }

    func module(id: String?) -> LearningModule? {
        guard let id else { return nil }
        return modules.first(where: { $0.id == id })
    }

    var selectedModule: LearningModule? { module(id: selectedModuleID) }

    // MARK: - Lesson pane (ban-02f.2)

    /// Which pane the hub's Lessons tab shows: the module browser, the selected
    /// module's lesson list, or one lesson's detail.
    ///
    /// Derived rather than stored so the drill-down can never disagree with the
    /// selections — and so a lesson row that disappears from the database (a
    /// reseed, a delete) drops the detail pane back to the list on its own.
    enum LessonPane: Equatable, Sendable {
        case modules
        case lessonList
        case lessonDetail
    }

    var lessonPane: LessonPane {
        if selectedLesson != nil { return .lessonDetail }
        return selectedModule == nil ? .modules : .lessonList
    }

    /// Stored lessons of one module, in `sort_order` (the list's order).
    func lessons(moduleID: String?) -> [Lesson] {
        guard let moduleID else { return [] }
        return lessonsQuery.value
            .filter { $0.module == moduleID }
            .sorted { ($0.sortOrder, $0.id ?? 0) < ($1.sortOrder, $1.id ?? 0) }
    }

    /// The selected module's rows with completion applied.
    var lessonListings: [LessonListing] { lessonListings(moduleID: selectedModuleID) }

    /// Rows for one module. A locked module yields nothing, so a lesson is never
    /// reachable past its module's gate.
    func lessonListings(moduleID: String?) -> [LessonListing] {
        guard let module = module(id: moduleID), module.isUnlocked else { return [] }
        return LessonListing.listings(for: lessons(moduleID: moduleID), completed: completedLessonIDs)
    }

    /// The lesson row currently open in the detail view.
    var selectedLesson: Lesson? {
        guard let selectedLessonID else { return nil }
        return lessonsQuery.value.first(where: { $0.id == selectedLessonID })
    }

    /// The selected lesson as a list row (position, completion, estimate).
    var selectedListing: LessonListing? {
        guard let selectedLessonID else { return nil }
        return lessonListings.first(where: { $0.id == selectedLessonID })
    }

    /// `true` when the lesson has a completed `user_progress` row.
    func isComplete(lessonID: Int64?) -> Bool {
        guard let lessonID else { return false }
        return completedLessonIDs.contains(lessonID)
    }

    /// `count` for the selected module (0 before the observation has delivered).
    var lessonCount: Int { selectedModule?.totalLessons ?? 0 }

    /// The first lesson in the module that is not complete yet — the row the list
    /// badges "Up next".
    var nextIncompleteListing: LessonListing? { lessonListings.first { !$0.isCompleted } }

    var previousListing: LessonListing? { adjacentListing(offset: -1) }

    var nextListing: LessonListing? { adjacentListing(offset: 1) }

    private func adjacentListing(offset: Int) -> LessonListing? {
        guard let selectedLessonID else { return nil }
        let rows = lessonListings
        guard let index = rows.firstIndex(where: { $0.id == selectedLessonID }) else { return nil }
        let target = index + offset
        guard target >= 0, target < rows.count else { return nil }
        return rows[target]
    }

    // MARK: - Quiz (ban-02f.3)

    /// The quiz sheet's model while a quiz is open; `nil` otherwise.
    ///
    /// Held here (not in the view) so the sheet keeps one owned session across
    /// SwiftUI re-renders, and so navigation can close it deterministically.
    private(set) var quiz: QuizViewModel?

    /// `true` while the quiz sheet should be presented.
    var isPresentingQuiz: Bool { quiz != nil }

    /// The open lesson's quiz, if it has one.
    var selectedLessonQuiz: Quiz? {
        selectedLesson.flatMap { Quiz(lesson: $0) }
    }

    /// `true` when the open lesson ships quiz questions, so the detail view can
    /// enable its quiz button instead of offering an empty sheet.
    var selectedLessonHasQuiz: Bool { selectedLessonQuiz != nil }

    /// `true` when a stored lesson has a usable quiz.
    func hasQuiz(lessonID: Int64) -> Bool {
        lessonsQuery.value
            .first(where: { $0.id == lessonID })
            .flatMap { Quiz(lesson: $0) } != nil
    }

    /// Opens the quiz for the lesson currently in the detail pane.
    ///
    /// - returns: `false` when no lesson is open or the lesson has no quiz; the
    ///   sheet is then not presented at all.
    @discardableResult
    func startQuiz() -> Bool {
        guard let quiz = selectedLessonQuiz else { return false }
        self.quiz = QuizViewModel(quiz: quiz, progressRepository: progressRepository)
        progressWriteError = nil
        return true
    }

    /// Dismisses the quiz sheet. An unfinished attempt is discarded; a submitted
    /// one has already been written to `user_progress`.
    func closeQuiz() {
        quiz = nil
    }

    // MARK: - Play-along (ban-02f.6)

    /// `true` while the `.mid` file chooser is open. Held on the model so the
    /// detail view stays stateless, like the quiz sheet.
    private(set) var isChoosingPlayAlongFile = false

    /// The MIDI file the play-along sheet is scoring, if one is open.
    private(set) var playAlongFile: URL?

    /// Lesson the open play-along attempt is recorded against.
    private(set) var playAlongLessonID: Int64?

    /// `true` while the play-along sheet should be presented.
    var isPresentingPlayAlong: Bool { playAlongFile != nil }

    /// Opens the file chooser for the lesson currently in the detail pane.
    func choosePlayAlongFile(for lessonID: Int64) {
        playAlongLessonID = lessonID
        isChoosingPlayAlongFile = true
    }

    func setChoosingPlayAlongFile(_ presented: Bool) {
        isChoosingPlayAlongFile = presented
    }

    /// Presents the player for a chosen MIDI file.
    func openPlayAlong(fileURL: URL) {
        playAlongFile = fileURL
        isChoosingPlayAlongFile = false
    }

    /// Dismisses the play-along sheet.
    func closePlayAlong() {
        playAlongFile = nil
        playAlongLessonID = nil
    }

    // MARK: - Navigation

    func selectTab(_ tab: HubTab) {
        self.tab = tab
    }

    /// Selects a module in the browser.
    ///
    /// - returns: `false` and sets `lockedNotice` when the module is still
    ///   locked, so a locked card is never navigable.
    @discardableResult
    func select(moduleID: String) -> Bool {
        guard let module = modules.first(where: { $0.id == moduleID }) else {
            return false
        }
        guard module.isUnlocked else {
            lockedNotice = module.lockHint ?? "This module is still locked."
            return false
        }
        lockedNotice = nil
        selectedModuleID = moduleID
        selectedLessonID = nil
        quiz = nil
        progressWriteError = nil
        return true
    }

    /// Opens one lesson of the selected module in the detail view.
    ///
    /// - returns: `false` when the lesson is not in the selected (unlocked)
    ///   module, so a lesson of a locked module can never be opened directly.
    @discardableResult
    func select(lessonID: Int64) -> Bool {
        guard lessonListings.contains(where: { $0.id == lessonID }) else { return false }
        selectedLessonID = lessonID
        quiz = nil
        progressWriteError = nil
        return true
    }

    /// Leaves the detail view; the module list stays open.
    func backToLessonList() {
        selectedLessonID = nil
        quiz = nil
        progressWriteError = nil
    }

    /// Leaves the lesson list too, returning to the module browser.
    func backToModules() {
        clearSelection()
    }

    /// Opens the lesson before/after the current one. `-returns:` the lesson
    /// opened, or `nil` at the ends of the module.
    @discardableResult
    func goToPreviousLesson() -> LessonListing? {
        guard let listing = previousListing else { return nil }
        select(lessonID: listing.id)
        return listing
    }

    @discardableResult
    func goToNextLesson() -> LessonListing? {
        guard let listing = nextListing else { return nil }
        select(lessonID: listing.id)
        return listing
    }

    func clearSelection() {
        selectedModuleID = nil
        selectedLessonID = nil
        quiz = nil
        lockedNotice = nil
        progressWriteError = nil
    }

    /// Selects "continue where you left off"; returns the module opened.
    ///
    /// Also switches the hub to the Lessons tab: the button lives in the
    /// header and is reachable from Progress / Practice Log, and the hub
    /// renders on `tab` (review rev-20261130-174517-1262 MAJOR context).
    @discardableResult
    func continueLearning() -> LearningModule? {
        guard let id = continueModuleID else { return nil }
        tab = .lessons
        select(moduleID: id)
        return module(id: id)
    }

    // MARK: - Progress writes

    /// Marks a lesson complete and returns the stored row.
    ///
    /// This is the write path the learning modules use (lesson detail in
    /// ban-02f.2, the quiz gate in ban-02f.3). Because the gate is derived from
    /// the observed `user_progress` rows, the completion lands in `modules` as
    /// soon as the observation fires — no reload, and an 80% module opens the
    /// next one immediately.
    @discardableResult
    func markLessonComplete(id: Int64, at date: Date = Date()) async throws -> UserProgress {
        guard let progressRepository else {
            throw LearningViewModelError.storeUnavailable
        }
        return try await progressRepository.markCompleted(lessonId: id, at: date)
    }

    /// The detail view's "Mark complete" action.
    ///
    /// Writes through `markLessonComplete(id:)` so the lesson detail and any
    /// future caller share one row shape, and keeps the outcome in observable
    /// state instead of throwing at the view: `isSavingProgress` disables the
    /// button while the write runs, `progressWriteError` explains a failure, and
    /// the observed `user_progress` rows update the row's checkmark, the module
    /// percentage and the next module's gate as soon as GRDB emits.
    ///
    /// Repeating it for a finished lesson is a no-op on the counts:
    /// `ProgressRepository.recordResult` merges into the existing row.
    ///
    /// - returns: `true` when the row was written.
    @discardableResult
    func complete(lessonID: Int64, at date: Date = Date()) async -> Bool {
        guard lessonsQuery.value.contains(where: { $0.id == lessonID }) else {
            progressWriteError = "That lesson is not in the library, so it could not be marked complete."
            return false
        }
        isSavingProgress = true
        defer { isSavingProgress = false }
        do {
            try await markLessonComplete(id: lessonID, at: date)
            progressWriteError = nil
            return true
        } catch let error as LearningViewModelError {
            progressWriteError = error.errorDescription
            return false
        } catch {
            progressWriteError = error.localizedDescription
            return false
        }
    }

    /// Completes the first not-yet-finished lesson of a module.
    ///
    /// Convenience for callers that advance a module one lesson at a time (the
    /// lesson list in ban-02f.2, and tests that walk a module to its gate); it
    /// writes through the same path as `markLessonComplete(id:)`.
    ///
    /// - returns: the completed lesson, or `nil` when the module is locked, has
    ///   no lessons, or is already finished.
    @discardableResult
    func markNextLessonComplete(moduleID: String, at date: Date = Date()) async throws -> Lesson? {
        guard let module = modules.first(where: { $0.id == moduleID }), module.isUnlocked else {
            return nil
        }
        let completed = completedLessonIDs
        guard let next = lessonsQuery.value.first(where: {
            $0.module == moduleID && $0.id.map { !completed.contains($0) } ?? true
        }), let id = next.id else {
            return nil
        }
        try await markLessonComplete(id: id, at: date)
        return next
    }

    // MARK: - Lifecycle

    /// Stops both observations. Called when the hub goes away for good; the app
    /// normally keeps this model alive instead.
    func stopObserving() {
        lessonsQuery.stop()
        progressQuery.stop()
        practiceLog.stopObserving()
        progress.stopObserving()
    }
}

/// Why a learning action could not run.
enum LearningViewModelError: Error, Equatable, LocalizedError {
    /// The model was built without a database.
    case storeUnavailable

    var errorDescription: String? {
        switch self {
        case .storeUnavailable:
            return "The learning database is not available."
        }
    }
}
