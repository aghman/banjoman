import Foundation
import GRDB
import SwiftUI

/// View model behind the hub's Practice Log tab (ban-02f.4).
///
/// Owns the reactive reads the tab renders and the editor draft behind the
/// add/edit modal:
///
/// - `sessionsQuery` follows `practise_sessions` newest-first through
///   `PractiseRepository.observeSessions()`, so a manual entry appears in the
///   list immediately — no reload (acceptance criterion).
/// - `songsQuery` / `lessonsQuery` feed the modal's "linked song / lesson"
///   pickers and name each row's subject.
/// - `logPlayback(_:)` writes a session when a player session closes
///   (`PlaybackViewModel` emits a `PlaybackSessionSummary`).
///
/// A model built without a database (store could not be opened) still renders:
/// `isAvailable` is `false` and saving reports `storeUnavailable`.
@MainActor
@Observable
final class PracticeLogViewModel {

    // MARK: - Editor draft

    /// A session being added or edited in the modal.
    ///
    /// `sessionID` is nil for a new session and the stored row's id when
    /// editing. The view binds its fields; `saveDraft()` converts minutes to
    /// `duration_seconds` and clears blank notes.
    struct SessionDraft: Identifiable, Equatable {
        /// Sheet identity; stable while the draft is open.
        let id = UUID()
        var sessionID: Int64?
        var date: Date
        /// Whole minutes, matching the modal's duration field.
        var minutes: Int
        var notes: String
        var linkedSongID: Int64?
        var linkedLessonID: Int64?

        var isEditing: Bool { sessionID != nil }

        var durationSeconds: Int { max(0, minutes) * 60 }

        init(
            sessionID: Int64? = nil,
            date: Date = Date(),
            minutes: Int = 30,
            notes: String = "",
            linkedSongID: Int64? = nil,
            linkedLessonID: Int64? = nil
        ) {
            self.sessionID = sessionID
            self.date = date
            self.minutes = minutes
            self.notes = notes
            self.linkedSongID = linkedSongID
            self.linkedLessonID = linkedLessonID
        }

        /// Draft for editing an existing session; unknown durations read as 0.
        init(session: PractiseSession) {
            self.init(
                sessionID: session.id,
                date: session.date,
                minutes: max(0, (session.durationSeconds ?? 0) / 60),
                notes: session.notes ?? "",
                linkedSongID: session.songId,
                linkedLessonID: session.lessonId)
        }
    }

    /// Shortest playback worth logging; a stray stop after a few seconds is not
    /// practice time.
    static let minimumPlaybackSeconds: TimeInterval = 30

    // MARK: - Reactive state

    /// Every session, newest first. The list renders from this.
    let sessionsQuery: ObservableQuery<[PractiseSession]>

    /// Every practice entry (play-along detail; ban-02f.5 aggregates them).
    let entriesQuery: ObservableQuery<[PractiseEntry]>

    /// Songs offered by the editor's link picker.
    let songsQuery: ObservableQuery<[Song]>

    /// Lessons offered by the editor's link picker.
    let lessonsQuery: ObservableQuery<[Lesson]>

    /// Non-nil while the add/edit modal is open.
    private(set) var draft: SessionDraft?

    /// Setup problem (no local store) or a failed write, shown in the tab.
    private(set) var errorMessage: String?

    /// Id of the session written by the last successful save, so the view can
    /// select it.
    private(set) var lastSavedSessionID: Int64?

    @ObservationIgnored private let repository: PractiseRepository?
    @ObservationIgnored private let database: AppDatabase?

    // MARK: - Construction

    init(
        database: AppDatabase?,
        repository: PractiseRepository? = nil,
        songRepository: SongRepository? = nil,
        lessonRepository: LessonRepository? = nil
    ) {
        self.database = database
        self.repository = repository ?? database.map(PractiseRepository.init(database:))
        let songs = songRepository ?? database.map(SongRepository.init(database:))
        let lessons = lessonRepository ?? database.map(LessonRepository.init(database:))

        sessionsQuery = ObservableQuery([])
        entriesQuery = ObservableQuery([])
        songsQuery = ObservableQuery([])
        lessonsQuery = ObservableQuery([])

        guard let database else {
            errorMessage = Self.storeUnavailableMessage
            return
        }
        if let repository = self.repository {
            sessionsQuery.start(repository.observeSessions(), in: database.dbQueue)
            entriesQuery.start(repository.observeEntries(), in: database.dbQueue)
        }
        if let songs {
            songsQuery.start(songs.observeAll(), in: database.dbQueue)
        }
        if let lessons {
            lessonsQuery.start(lessons.observeAll(), in: database.dbQueue)
        }
    }

    /// Model over the database opened at launch. `bootstrap()` is idempotent.
    static func live() -> PracticeLogViewModel {
        PracticeLogViewModel(database: AppDatabase.bootstrap())
    }

    private static var storeUnavailableMessage: String { storeMessage }

    /// Copy shown wherever the practice log needs to say the store is missing.
    static var storeMessage: String {
        "The practice database could not be opened, so sessions cannot be saved."
    }

    // MARK: - Derived state

    var isAvailable: Bool { database != nil }

    /// `true` until the first session read lands, so the tab can show a loading
    /// state instead of "no practice yet".
    var isLoading: Bool { isAvailable && !sessionsQuery.isLoaded }

    var sessions: [PractiseSession] { sessionsQuery.value }

    var isEmpty: Bool { sessionsQuery.isLoaded && sessionsQuery.value.isEmpty }

    /// Total logged time, all sessions.
    var totalDurationSeconds: Int {
        sessionsQuery.value.reduce(0) { $0 + max(0, $1.durationSeconds ?? 0) }
    }

    /// Logged time today, for the tab's summary line.
    func durationSeconds(onDayContaining date: Date = Date()) -> Int {
        let calendar = Calendar.current
        return sessionsQuery.value
            .filter { calendar.isDate($0.date, inSameDayAs: date) }
            .reduce(0) { $0 + max(0, $1.durationSeconds ?? 0) }
    }

    /// Song referenced by a row or draft, when it still exists.
    func song(id: Int64?) -> Song? {
        guard let id else { return nil }
        return songsQuery.value.first { $0.id == id }
    }

    func lesson(id: Int64?) -> Lesson? {
        guard let id else { return nil }
        return lessonsQuery.value.first { $0.id == id }
    }

    /// What the session was about: song title, then lesson title, then a
    /// generic label.
    func subject(for session: PractiseSession) -> String {
        if let song = song(id: session.songId) { return song.title }
        if let lesson = lesson(id: session.lessonId) {
            return "\(lesson.module.capitalized) · \(lesson.title)"
        }
        if let songId = session.songId { return "Song #\(songId)" }
        if let lessonId = session.lessonId { return "Lesson #\(lessonId)" }
        return "Free practice"
    }

    /// Number of entries recorded inside a session (play-along detail).
    func entryCount(forSessionID id: Int64?) -> Int {
        guard let id else { return 0 }
        return entriesQuery.value.filter { $0.sessionId == id }.count
    }

    /// "1h 05m", "45 min", "40s".
    static func formattedDuration(seconds: Int) -> String {
        let total = max(0, seconds)
        if total >= 3_600 {
            let hours = total / 3_600
            let minutes = (total % 3_600) / 60
            return String(format: "%dh %02dm", hours, minutes)
        }
        if total >= 60 {
            return "\(total / 60) min"
        }
        return "\(total)s"
    }

    // MARK: - Editor

    /// Opens the modal for a new session dated `date`.
    func beginNewSession(at date: Date = Date()) {
        errorMessage = isAvailable ? nil : Self.storeUnavailableMessage
        draft = SessionDraft(date: date)
    }

    /// Opens the modal for an existing session.
    func beginEditing(_ session: PractiseSession) {
        errorMessage = isAvailable ? nil : Self.storeUnavailableMessage
        draft = SessionDraft(session: session)
    }

    /// Closes the modal without writing.
    func cancelEditing() {
        draft = nil
    }

    /// Writes the draft — insert for a new session, update when editing — and
    /// closes the modal. The insert lands in `sessionsQuery` through its
    /// observation, so the list updates with no reload.
    @discardableResult
    func saveDraft() async throws -> PractiseSession {
        guard let draft else { throw PracticeLogViewModelError.noDraft }
        return try await save(draft)
    }

    /// Writes an explicit draft. Used by the modal, which binds a local copy of
    /// the draft and hands it back on Save.
    @discardableResult
    func save(_ draft: SessionDraft) async throws -> PractiseSession {
        guard let repository else {
            errorMessage = Self.storeUnavailableMessage
            throw PracticeLogViewModelError.storeUnavailable
        }
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = PractiseSession(
            id: draft.sessionID,
            date: draft.date,
            durationSeconds: draft.durationSeconds,
            notes: notes.isEmpty ? nil : notes,
            songId: draft.linkedSongID,
            lessonId: draft.linkedLessonID)
        do {
            let stored = try await repository.saveSession(session)
            self.draft = nil
            lastSavedSessionID = stored.id
            errorMessage = nil
            return stored
        } catch {
            errorMessage = "Could not save the session: \(error.localizedDescription)"
            throw error
        }
    }

    /// Deletes a session and its entries.
    @discardableResult
    func deleteSession(id: Int64) async throws -> Bool {
        guard let repository else {
            throw PracticeLogViewModelError.storeUnavailable
        }
        do {
            let deleted = try await repository.deleteSession(id: id)
            if draft?.sessionID == id { draft = nil }
            return deleted
        } catch {
            errorMessage = "Could not delete the session: \(error.localizedDescription)"
            throw error
        }
    }

    // MARK: - Playback auto-log

    /// Logs the time a closed player session was actually playing.
    ///
    /// Sessions shorter than `minimumPlaybackSeconds` are ignored, and no store
    /// means nothing can be logged. Returns the stored session (nil when
    /// skipped) so callers and tests can assert on the written row.
    @discardableResult
    func logPlayback(_ summary: PlaybackSessionSummary) async throws -> PractiseSession? {
        let seconds = Int(summary.elapsed.rounded())
        guard seconds >= Int(Self.minimumPlaybackSeconds) else { return nil }
        guard let repository else {
            errorMessage = Self.storeUnavailableMessage
            throw PracticeLogViewModelError.storeUnavailable
        }
        let session = PractiseSession(
            date: summary.endedAt,
            durationSeconds: seconds,
            notes: nil,
            songId: summary.track?.id,
            lessonId: nil)
        do {
            return try await repository.addSession(session)
        } catch {
            errorMessage = "Could not log playback time: \(error.localizedDescription)"
            throw error
        }
    }

    /// Fire-and-forget variant of `logPlayback(_:)`, for the playback hook:
    /// the player must never wait on a database write while it closes.
    func recordPlayback(_ summary: PlaybackSessionSummary) {
        Task { [weak self] in
            try? await self?.logPlayback(summary)
        }
    }

    // MARK: - Lifecycle

    func stopObserving() {
        sessionsQuery.stop()
        entriesQuery.stop()
        songsQuery.stop()
        lessonsQuery.stop()
    }
}

/// Why a practice-log action could not run.
enum PracticeLogViewModelError: Error, Equatable, LocalizedError {
    /// The model was built without a database.
    case storeUnavailable
    /// `saveDraft()` was called with no draft open.
    case noDraft

    var errorDescription: String? {
        switch self {
        case .storeUnavailable:
            return "The practice database is not available."
        case .noDraft:
            return "There is no session draft to save."
        }
    }
}
